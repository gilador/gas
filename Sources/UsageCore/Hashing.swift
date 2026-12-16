import Foundation
#if canImport(CryptoKit)
import CryptoKit
#elseif os(Windows)
import WinSDK
#endif

enum Hashing {
    static func sha256(_ data: Data) -> [UInt8] {
        #if canImport(CryptoKit)
        return Array(SHA256.hash(data: data))
        #elseif os(Windows)
        var algorithm: BCRYPT_ALG_HANDLE?
        let opened = "SHA256".withCString(encodedAs: UTF16.self) {
            BCryptOpenAlgorithmProvider(&algorithm, $0, nil, 0)
        }
        precondition(opened >= 0, "SHA-256 is unavailable")
        defer { BCryptCloseAlgorithmProvider(algorithm, 0) }
        var input = [UInt8](data)
        var digest = [UInt8](repeating: 0, count: 32)
        let status = input.withUnsafeMutableBufferPointer { input in
            digest.withUnsafeMutableBufferPointer { digest in
                BCryptHash(algorithm, nil, 0, input.baseAddress, ULONG(input.count), digest.baseAddress, ULONG(digest.count))
            }
        }
        precondition(status >= 0, "SHA-256 failed")
        return digest
        #endif
    }
}
