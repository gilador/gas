import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol AnalyticsTransport: Sendable {
    func post(_ url: URL, body: Data) async throws -> HTTPURLResponse
}

public struct URLSessionAnalyticsTransport: AnalyticsTransport {
    private let session: URLSession

    public init() {
        session = URLSession(configuration: .ephemeral)
    }

    public func post(_ url: URL, body: Data) async throws -> HTTPURLResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return http
    }
}

public struct AnalyticsClient: Sendable {
    public static let endpoint = URL(string: "https://eu.i.posthog.com/batch/")!

    private let transport: AnalyticsTransport

    public init(transport: AnalyticsTransport) {
        self.transport = transport
    }

    public func send(_ body: Data) async -> Bool {
        do {
            let response = try await transport.post(Self.endpoint, body: body)
            guard (200..<300).contains(response.statusCode) else {
                UsageLog.note("analytics HTTP \(response.statusCode) \(UsageLog.category(response.statusCode))")
                return false
            }
            return true
        } catch {
            let code = (error as? URLError)?.code.rawValue ?? -1
            UsageLog.note("analytics network error \(code)")
            return false
        }
    }
}
