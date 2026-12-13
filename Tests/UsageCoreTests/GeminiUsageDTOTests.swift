import XCTest
import Foundation
@testable import UsageCore

final class GeminiUsageDTOTests: XCTestCase {
    func testDecodesQuotaFixture() throws {
        let response = try JSONDecoder().decode(GeminiQuotaResponse.self, from: try Fixtures.data("gemini_quota_response"))
        XCTAssertEqual(response.buckets?.count, 4)
        XCTAssertEqual(response.buckets?.first?.modelId, "gemini-2.5-pro")
        XCTAssertEqual(response.buckets?.first?.remainingFraction, 0.72)
        XCTAssertEqual(response.buckets?.first?.resetTime, "2026-01-06T09:00:00Z")
        XCTAssertEqual(response.buckets?.first?.tokenType, "REQUESTS")
    }

    func testDecodesEmptyObjectWithoutThrowing() throws {
        let response = try JSONDecoder().decode(GeminiQuotaResponse.self, from: Data("{}".utf8))
        XCTAssertNil(response.buckets)
    }

    func testDecodesLoadCodeAssistProject() throws {
        let response = try JSONDecoder().decode(GeminiLoadCodeAssistResponse.self,
                                                from: Data(#"{"cloudaicompanionProject":"my-project-123"}"#.utf8))
        XCTAssertEqual(response.cloudaicompanionProject, "my-project-123")
    }

    func testDecodesAntigravityQuotaSummaryFixture() throws {
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self,
                                               from: try Fixtures.data("antigravity_quota_summary"))
        XCTAssertEqual(summary.resolvedGroups.count, 2)
        XCTAssertEqual(summary.resolvedGroups[0].resolvedName, "Gemini Models")
        XCTAssertEqual(summary.resolvedGroups[0].buckets?.count, 2)
        XCTAssertEqual(summary.resolvedGroups[0].buckets?[0].resolvedRemainingFraction, 0.02)
        XCTAssertEqual(summary.resolvedGroups[0].buckets?[1].resolvedRemainingFraction, 0.98)
        XCTAssertEqual(summary.resolvedGroups[1].buckets?[1].disabled, true)
    }

    func testDecodesWrappedAndSnakeCaseQuotaSummary() throws {
        let wrapped = #"{"response":{"groups":[{"name":"Gemini Models","buckets":[{"id":"b1","window":"5h","remaining":{"case":"remainingFraction","value":0.75},"reset_time":"2026-12-09T10:00:00Z"}]}]}}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(wrapped.utf8))
        XCTAssertEqual(summary.resolvedGroups.first?.buckets?.first?.resolvedRemainingFraction, 0.75)
        XCTAssertEqual(summary.resolvedGroups.first?.buckets?.first?.resolvedResetTime, "2026-12-09T10:00:00Z")
    }
}
