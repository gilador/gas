#if os(Windows)
import Foundation
import WinSDK
import XCTest

enum WindowsFileACL {
    static let everyone = "S-1-1-0"
    static let users = "S-1-5-32-545"
    static let authenticatedUsers = "S-1-5-11"
    static let system = "S-1-5-18"
    static let administrators = "S-1-5-32-544"

    static let currentUserSID: String = {
        let output = (try? run("whoami.exe", ["/user", "/fo", "csv", "/nh"]).output) ?? ""
        let fields = output.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" \r\n")) }
        guard let sid = fields.last, sid.hasPrefix("S-1-") else { fatalError("could not read the current user's SID") }
        return sid
    }()

    static func nativePath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { String(cString: $0!) }
    }

    static func restrictToCurrentUser(_ url: URL, also others: [String] = []) throws {
        try icacls([url.path, "/setowner", "*\(currentUserSID)"])
        var arguments = [url.path, "/inheritance:r", "/grant:r", "*\(currentUserSID):F"]
        for sid in others { arguments += ["/grant", "*\(sid):F"] }
        try icacls(arguments)
    }

    static func grant(_ url: URL, _ sid: String, _ rights: String = "R") throws {
        try icacls([url.path, "/grant", "*\(sid):\(rights)"])
    }

    static func deny(_ url: URL, _ sid: String, _ rights: String = "W") throws {
        try icacls([url.path, "/deny", "*\(sid):\(rights)"])
    }

    static func icacls(_ arguments: [String]) throws {
        let result = try run("icacls.exe", arguments)
        guard result.status == 0 else { throw XCTSkip("icacls failed with status \(result.status)") }
    }

    static func setSecurity(_ url: URL, sddl: String, information: Int32) -> Bool {
        var descriptor: PSECURITY_DESCRIPTOR?
        let converted = sddl.withCString(encodedAs: UTF16.self) {
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &descriptor, nil)
        }
        guard converted, let descriptor else { return false }
        defer { LocalFree(descriptor) }
        return url.path.withCString(encodedAs: UTF16.self) {
            SetFileSecurityW($0, SECURITY_INFORMATION(information), descriptor)
        }
    }

    static func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let system32 = ProcessInfo.processInfo.environment["SystemRoot"].map { $0 + #"\System32"# } ?? #"C:\Windows\System32"#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: system32).appendingPathComponent(tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
#endif
