#if os(Windows)
import Foundation
import WinSDK

final class LoopbackHTTPServer: @unchecked Sendable {
    typealias Responder = (_ request: String, _ connection: Connection) -> Void

    struct Connection {
        let send: (Data) -> Bool
        let peerClosed: (_ within: TimeInterval) -> Bool
    }

    let port: UInt16
    private let listener: SOCKET
    private let responder: Responder
    private let lock = NSLock()
    private var _requests: [String] = []
    private let done = DispatchGroup()

    var requests: [String] { lock.lock(); defer { lock.unlock() }; return _requests }

    init(responder: @escaping Responder) throws {
        var wsa = WSADATA()
        guard WSAStartup(0x0202, &wsa) == 0 else { throw URLError(.cannotConnectToHost) }
        let listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP.rawValue)
        guard listener != INVALID_SOCKET else { throw URLError(.cannotConnectToHost) }
        var address = sockaddr_in()
        address.sin_family = ADDRESS_FAMILY(AF_INET)
        address.sin_port = 0
        address.sin_addr.S_un.S_addr = UInt32(0x7F00_0001).bigEndian
        var length = Int32(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer -> Bool in
                bind(listener, pointer, length) == 0 && listen(listener, 8) == 0
                    && getsockname(listener, pointer, &length) == 0
            }
        }
        guard bound else {
            closesocket(listener)
            throw URLError(.cannotConnectToHost)
        }
        self.listener = listener
        self.port = UInt16(bigEndian: address.sin_port)
        self.responder = responder
        done.enter()
        Thread { [self] in serve() }.start()
    }

    var baseURL: String { "http://127.0.0.1:\(port)" }

    func stop() {
        closesocket(listener)
        _ = done.wait(timeout: .now() + 5)
    }

    private func serve() {
        defer { done.leave() }
        while true {
            let connection = accept(listener, nil, nil)
            guard connection != INVALID_SOCKET else { return }
            handle(connection)
            closesocket(connection)
        }
    }

    private func handle(_ connection: SOCKET) {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while received.range(of: Data("\r\n\r\n".utf8)) == nil, received.count < 64 * 1024 {
            let count = buffer.withUnsafeMutableBytes { recv(connection, $0.baseAddress, Int32($0.count), 0) }
            guard count > 0 else { break }
            received.append(contentsOf: buffer[0..<Int(count)])
        }
        let request = String(decoding: received, as: UTF8.self)
        lock.lock(); _requests.append(request); lock.unlock()
        let write: (Data) -> Bool = { data in
            var offset = 0
            while offset < data.count {
                let sent = data.withUnsafeBytes { raw in
                    send(connection, raw.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self),
                         Int32(data.count - offset), 0)
                }
                guard sent > 0 else { return false }
                offset += Int(sent)
            }
            return true
        }
        responder(request, Connection(send: write) { within in
            var readable = fd_set()
            readable.fd_count = 1
            readable.fd_array.0 = connection
            var timeout = timeval(tv_sec: Int32(within), tv_usec: 0)
            guard select(0, &readable, nil, nil, &timeout) == 1 else { return false }
            var byte: CChar = 0
            return recv(connection, &byte, 1, 0) <= 0
        })
    }

    static func response(status: Int, reason: String, headers: [String: String] = [:], body: Data = Data()) -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\nConnection: close\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }
}
#endif
