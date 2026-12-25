import XCTest
@testable import UsageCore

final class ServiceEndpointsTests: XCTestCase {
    func testAReleaseBuildAlwaysUsesTheProductionEndpoints() {
        let environment = ["ANTHROPIC_BASE_URL": "https://gateway.example.com", "CHATGPT_BASE_URL": "http://localhost:4000"]
        XCTAssertEqual(ServiceEndpoints.resolve(environment: environment, isDebug: false), .production)
        XCTAssertEqual(ServiceEndpoints.resolve(environment: [:], isDebug: false), .production)
        XCTAssertEqual(ServiceEndpoints.production.claude.absoluteString, "https://api.anthropic.com")
        XCTAssertEqual(ServiceEndpoints.production.openAI.absoluteString, "https://chatgpt.com")
    }

    func testADebugBuildTakesOnlyHTTPSOrLoopbackOverrides() {
        let accepted = ["https://gateway.example.com", "HTTPS://Gateway.Example.com:8443/base", "http://127.0.0.1:4000",
                        "http://localhost:4000", "http://LOCALHOST"]
        for value in accepted {
            let endpoints = ServiceEndpoints.resolve(environment: ["ANTHROPIC_BASE_URL": value, "CHATGPT_BASE_URL": value], isDebug: true)
            XCTAssertEqual(endpoints.claude.absoluteString, value, value)
            XCTAssertEqual(endpoints.openAI.absoluteString, value, value)
        }
        let rejected = ["", " ", "http://gateway.example.com", "http://192.168.1.5:4000", "http://[::2]:4000",
                        "http://localhost.example.com", "http://127.0.0.1@evil.example", "https://user:pass@gateway.example.com",
                        "ftp://localhost", "file:///C:/x", "javascript:alert(1)", "localhost:4000", "api.anthropic.com",
                        "https://", "https:///path", "not a url", "://localhost"]
        for value in rejected {
            let endpoints = ServiceEndpoints.resolve(environment: ["ANTHROPIC_BASE_URL": value, "CHATGPT_BASE_URL": value], isDebug: true)
            XCTAssertEqual(endpoints, .production, value)
        }
        XCTAssertEqual(ServiceEndpoints.resolve(environment: [:], isDebug: true), .production)
    }
}
