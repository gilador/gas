#if os(Windows)
import Foundation
import WinSDK

/// Reads another tool's sign-in file through one handle, and only when it is a plain file that only the user,
/// SYSTEM and Administrators can open, owned by the user.
enum SignInFileWindows {
    enum Outcome: Equatable {
        case data(Data)
        case notFound
        case busy
        case tooLarge
        case refused
    }

    static func read(_ url: URL, maximumSize: Int) -> Outcome {
        guard let path = url.withUnsafeFileSystemRepresentation({ $0.map { String(cString: $0) } }) else {
            return .refused
        }
        // SQOS keeps a planted named pipe from impersonating gas; it is ignored for files.
        let flags = DWORD(FILE_FLAG_OPEN_REPARSE_POINT) | DWORD(SECURITY_SQOS_PRESENT) | DWORD(SecurityAnonymous.rawValue) << 16
        let handle = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                        DWORD(OPEN_EXISTING), flags, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            switch Int32(GetLastError()) {
            case ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND: return .notFound
            case ERROR_SHARING_VIOLATION: return .busy
            default: return .refused
            }
        }
        defer { CloseHandle(handle) }
        if let refusal = check(handle, maximumSize: maximumSize) { return refusal }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while data.count <= maximumSize {
            let wanted = min(buffer.count, maximumSize + 1 - data.count)
            var count: DWORD = 0
            let read = buffer.withUnsafeMutableBytes { ReadFile(handle, $0.baseAddress, DWORD(wanted), &count, nil) }
            guard read else {
                return Int32(GetLastError()) == ERROR_LOCK_VIOLATION ? .busy : .refused
            }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<Int(count)])
        }
        guard data.count <= maximumSize else { return .tooLarge }
        return .data(data)
    }

    private static func check(_ handle: HANDLE, maximumSize: Int) -> Outcome? {
        guard GetFileType(handle) == DWORD(FILE_TYPE_DISK) else { return .refused }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { return .refused }
        guard info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY) == 0 else { return .refused }
        guard isPrivate(handle) else { return .refused }
        let size = UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow)
        return size <= UInt64(maximumSize) ? nil : .tooLarge
    }

    private static func isPrivate(_ handle: HANDLE) -> Bool {
        guard var user = currentUserSID(),
              var system = wellKnownSID(WinLocalSystemSid),
              var administrators = wellKnownSID(WinBuiltinAdministratorsSid) else { return false }
        var owner: PSID?
        var dacl: PACL?
        var descriptor: PSECURITY_DESCRIPTOR?
        let status = GetSecurityInfo(handle, SE_FILE_OBJECT,
                                     SECURITY_INFORMATION(OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION),
                                     &owner, nil, &dacl, nil, &descriptor)
        defer { if let descriptor { LocalFree(descriptor) } }
        // A missing or NULL DACL grants everyone full access.
        guard status == ERROR_SUCCESS, let owner, let dacl else { return false }
        return user.withUnsafeMutableBytes { user in
            system.withUnsafeMutableBytes { system in
                administrators.withUnsafeMutableBytes { administrators in
                    guard let user = user.baseAddress, let system = system.baseAddress,
                          let administrators = administrators.baseAddress,
                          EqualSid(owner, user) else { return false }
                    return allowsOnly(dacl, [user, system, administrators])
                }
            }
        }
    }

    private static func allowsOnly(_ acl: PACL, _ trusted: [PSID]) -> Bool {
        var size = ACL_SIZE_INFORMATION()
        guard GetAclInformation(acl, &size, DWORD(MemoryLayout<ACL_SIZE_INFORMATION>.size), AclSizeInformation) else {
            return false
        }
        guard let sidOffset = MemoryLayout<ACCESS_ALLOWED_ACE>.offset(of: \.SidStart) else { return false }
        for index in 0..<size.AceCount {
            var ace: LPVOID?
            guard GetAce(acl, index, &ace), let ace else { return false }
            switch ace.load(as: ACE_HEADER.self).AceType {
            case BYTE(ACCESS_DENIED_ACE_TYPE):
                continue
            case BYTE(ACCESS_ALLOWED_ACE_TYPE):
                let sid = ace.advanced(by: sidOffset)
                guard IsValidSid(sid), trusted.contains(where: { EqualSid(sid, $0) }) else { return false }
            default:
                return false
            }
        }
        return true
    }

    private static func currentUserSID() -> [UInt8]? {
        var token: HANDLE?
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var needed: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &needed)
        guard needed >= DWORD(MemoryLayout<TOKEN_USER>.size) else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(needed))
        return buffer.withUnsafeMutableBytes { raw -> [UInt8]? in
            guard GetTokenInformation(token, TokenUser, raw.baseAddress, needed, &needed),
                  let sid = raw.load(as: TOKEN_USER.self).User.Sid, IsValidSid(sid) else { return nil }
            return Array(UnsafeRawBufferPointer(start: sid, count: Int(GetLengthSid(sid))))
        }
    }

    private static func wellKnownSID(_ type: WELL_KNOWN_SID_TYPE) -> [UInt8]? {
        var size: DWORD = 68
        var sid = [UInt8](repeating: 0, count: Int(size))
        let made = sid.withUnsafeMutableBytes { CreateWellKnownSid(type, nil, $0.baseAddress, &size) }
        return made ? Array(sid.prefix(Int(size))) : nil
    }
}
#endif
