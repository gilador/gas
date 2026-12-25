import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol UsageHTTPClient: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse)
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPClient: UsageHTTPClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        try await send(url, method: "GET", headers: headers, body: nil)
    }

    public func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        try await send(url, method: "POST", headers: headers, body: body)
    }

    private func send(_ url: URL, method: String, headers: [String: String],
                      body: Data?) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}
