import XCTest
import Foundation
@testable import UsageCore

final class GeminiUsageMapperTests: XCTestCase {
    func testMapsFixtureIntoProFlashAndFlashLiteTiers() throws {
        let response = try JSONDecoder().decode(GeminiQuotaResponse.self, from: try Fixtures.data("gemini_quota_response"))
        let limits = GeminiUsageMapper.map(response.buckets, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["daily_pro", "daily_flash", "daily_flash_lite"])
        XCTAssertEqual(limits.map(\.label), ["Pro (24h)", "Flash (24h)", "Flash Lite (24h)"])
        XCTAssertEqual(limits[0].percentUsed, 28, accuracy: 0.001)
        XCTAssertEqual(limits[1].percentUsed, 10, accuracy: 0.001)
        XCTAssertEqual(limits[2].percentUsed, 2, accuracy: 0.001)
        XCTAssertEqual(limits[0].resetsAt, ISO8601DateFormatter().date(from: "2026-01-06T09:00:00Z"))
        XCTAssertEqual(limits[0].severity, .normal)
    }

    func testPicksLowestRemainingFractionPerTier() {
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-2.5-pro", remainingFraction: 0.80,
                                       resetTime: "2026-01-06T12:00:00Z", tokenType: "REQUESTS"),
            GeminiQuotaResponse.Bucket(modelId: "gemini-3-pro-preview", remainingFraction: 0.15,
                                       resetTime: "2026-01-06T10:00:00Z", tokenType: "REQUESTS")
        ]
        let limits = GeminiUsageMapper.map(buckets, warning: 80, critical: 95)
        XCTAssertEqual(limits.count, 1)
        XCTAssertEqual(limits[0].id, "daily_pro")
        XCTAssertEqual(limits[0].percentUsed, 85, accuracy: 0.001)
        XCTAssertEqual(limits[0].severity, .warning)
        XCTAssertEqual(limits[0].resetsAt, ISO8601DateFormatter().date(from: "2026-01-06T10:00:00Z"))
    }

    func testTieBreaksByEarliestResetTime() {
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-2.5-flash", remainingFraction: 0.50,
                                       resetTime: "2026-01-06T12:00:00Z", tokenType: "REQUESTS"),
            GeminiQuotaResponse.Bucket(modelId: "gemini-3-flash-preview", remainingFraction: 0.50,
                                       resetTime: "2026-01-06T08:00:00Z", tokenType: "REQUESTS")
        ]
        let limits = GeminiUsageMapper.map(buckets, warning: 80, critical: 95)
        XCTAssertEqual(limits.first?.resetsAt, ISO8601DateFormatter().date(from: "2026-01-06T08:00:00Z"))
    }

    func testClampsOutOfRangeFractionsAndDerivesCriticalSeverity() {
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-2.5-pro", remainingFraction: -0.2,
                                       resetTime: nil, tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "gemini-2.5-flash", remainingFraction: 1.5,
                                       resetTime: nil, tokenType: nil)
        ]
        let limits = GeminiUsageMapper.map(buckets, warning: 80, critical: 95)
        XCTAssertEqual(limits[0].percentUsed, 100, accuracy: 0.001)
        XCTAssertEqual(limits[0].severity, .critical)
        XCTAssertEqual(limits[1].percentUsed, 0, accuracy: 0.001)
        XCTAssertEqual(limits[1].severity, .normal)
    }

    func testUnrecognizedModelFallsBackToDailyLimit() {
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-exp-custom", remainingFraction: 0.40,
                                       resetTime: nil, tokenType: nil)
        ]
        let limits = GeminiUsageMapper.map(buckets, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["daily"])
        XCTAssertEqual(limits.map(\.label), ["Daily (Gemini)"])
        XCTAssertEqual(limits[0].percentUsed, 60, accuracy: 0.001)
    }

    func testSkipsIncompleteBucketsAndReturnsEmptyForNilOrEmpty() {
        let incomplete = [
            GeminiQuotaResponse.Bucket(modelId: nil, remainingFraction: 0.5, resetTime: nil, tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "", remainingFraction: 0.5, resetTime: nil, tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "gemini-2.5-pro", remainingFraction: nil, resetTime: nil, tokenType: nil)
        ]
        XCTAssertTrue(GeminiUsageMapper.map(incomplete, warning: 80, critical: 95).isEmpty)
        XCTAssertTrue(GeminiUsageMapper.map([], warning: 80, critical: 95).isEmpty)
        XCTAssertTrue(GeminiUsageMapper.map(nil, warning: 80, critical: 95).isEmpty)
    }

    func testMapsProto3OmittedZeroWithResetTimeAsExhausted() {
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-2.5-pro", remainingFraction: nil,
                                       resetTime: "2026-01-06T09:00:00Z", tokenType: "REQUESTS")
        ]
        let limits = GeminiUsageMapper.map(buckets, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["daily_pro"])
        XCTAssertEqual(limits[0].displayPercent, 100)
        XCTAssertEqual(limits[0].severity, .critical)
        XCTAssertEqual(limits[0].resetsAt, ISO8601DateFormatter().date(from: "2026-01-06T09:00:00Z"))
    }

    func testMapsAntigravitySummaryFixtureIntoSessionWeeklyAndScopedLimits() throws {
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self,
                                               from: try Fixtures.data("antigravity_quota_summary"))
        XCTAssertTrue(GeminiUsageMapper.hasGeminiGroup(summary.resolvedGroups))
        let limits = GeminiUsageMapper.mapSummary(summary.resolvedGroups, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all", "weekly_scoped#Claude & GPT"])
        XCTAssertEqual(limits.map(\.label), ["Session (5h)", "Weekly", "Weekly (Claude & GPT)"])
        XCTAssertEqual(limits[0].percentUsed, 2, accuracy: 0.001)
        XCTAssertEqual(limits[0].severity, .normal)
        XCTAssertEqual(limits[1].percentUsed, 98, accuracy: 0.001)
        XCTAssertEqual(limits[1].severity, .critical)
        XCTAssertEqual(limits[2].percentUsed, 100, accuracy: 0.001)
        XCTAssertEqual(limits[2].severity, .critical)
    }

    func testMapSummarySkipsDisabledAndMissingRemainingBuckets() throws {
        let json = #"{"groups":[{"displayName":"Gemini Models","buckets":[{"window":"5h","disabled":true,"remainingFraction":0.5},{"window":"weekly"}]}]}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(json.utf8))
        XCTAssertFalse(GeminiUsageMapper.hasGeminiGroup(summary.resolvedGroups))
        XCTAssertTrue(GeminiUsageMapper.mapSummary(summary.resolvedGroups, warning: 80, critical: 95).isEmpty)
    }

    func testMapSummaryDoesNotPromoteClaudeGroupToPrimaryWeekly() throws {
        let json = #"{"groups":[{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","window":"weekly","remainingFraction":0.0}]}]}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(json.utf8))
        XCTAssertFalse(GeminiUsageMapper.hasGeminiGroup(summary.resolvedGroups))
        let limits = GeminiUsageMapper.mapSummary(summary.resolvedGroups, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["weekly_scoped#Claude & GPT"])
        XCTAssertEqual(limits[0].percentUsed, 100, accuracy: 0.001)
    }

    func testMapSummaryPrefersMainGeminiGroupOverArgon() throws {
        let json = #"{"groups":[{"displayName":"Gemini 4 Argon","buckets":[{"bucketId":"gemini-argon-wtu-weekly","window":"weekly","remainingFraction":0.0}]},{"displayName":"Gemini Models","buckets":[{"bucketId":"gemini-weekly","window":"weekly","remainingFraction":0.03},{"bucketId":"gemini-5h","window":"5h","remainingFraction":0.98}]}]}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(json.utf8))
        let limits = GeminiUsageMapper.mapSummary(summary.resolvedGroups, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all", "weekly_scoped#Gemini 4 Argon"])
        XCTAssertEqual(limits[0].displayPercent, 2)
        XCTAssertEqual(limits[1].displayPercent, 97)
    }

    func testMapAntigravityPerModelSeparatesFiveHourAndWeeklyGeminiBuckets() {
        let now = ISO8601DateFormatter().date(from: "2026-12-09T05:00:00Z")!
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-3.8-flash", remainingFraction: 0.98,
                                       resetTime: "2026-12-09T09:46:00Z", tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "gemini-4-pro", remainingFraction: 0.03,
                                       resetTime: "2026-12-13T01:59:00Z", tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "gemini-4-argon-high", remainingFraction: nil,
                                       resetTime: "2026-12-12T00:00:00Z", tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "claude-sonnet-5-5", remainingFraction: 0.0,
                                       resetTime: "2026-12-10T04:06:00Z", tokenType: nil)
        ]
        let limits = GeminiUsageMapper.mapAntigravityPerModel(buckets, now: now, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all", "weekly_scoped#Gemini 4 Argon"])
        XCTAssertEqual(limits[0].displayPercent, 2)
        XCTAssertEqual(limits[1].displayPercent, 97)
        XCTAssertEqual(limits[2].displayPercent, 100)
    }

    func testMapSummaryTreatsProto3OmittedZeroWithResetTimeAsExhausted() throws {
        let json = #"{"groups":[{"displayName":"Gemini Models","buckets":[{"bucketId":"gemini-weekly","displayName":"Limit","resetTime":"2026-12-13T01:59:00Z"},{"bucketId":"gemini-5h","displayName":"Limit","remainingFraction":0.98,"resetTime":"2026-12-09T09:46:00Z"}]}]}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(json.utf8))
        let limits = GeminiUsageMapper.mapSummary(summary.resolvedGroups, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all"])
        XCTAssertEqual(limits[0].displayPercent, 2)
        XCTAssertEqual(limits[1].displayPercent, 100)
        XCTAssertEqual(limits[1].severity, .critical)
    }

    func testMapSummaryDeduplicatesIdenticalSecondaryGroupNames() throws {
        let json = #"{"groups":[{"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":0.5}]},{"displayName":"","buckets":[{"window":"weekly","remainingFraction":0.2}]},{"displayName":"","buckets":[{"window":"weekly","remainingFraction":0.1}]}]}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(json.utf8))
        let limits = GeminiUsageMapper.mapSummary(summary.resolvedGroups, warning: 80, critical: 95)
        XCTAssertEqual(Set(limits.map(\.id)).count, limits.count)
        XCTAssertEqual(limits.map(\.id), ["weekly_all", "weekly_scoped#Other", "weekly_scoped#Other_2"])
    }

    func testHasGeminiGroupIgnoresArgonOnlySummary() throws {
        let json = #"{"groups":[{"displayName":"Gemini 4 Argon","buckets":[{"bucketId":"gemini-argon-weekly","window":"weekly","remainingFraction":0.0}]},{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","window":"weekly","remainingFraction":0.0}]}]}"#
        let summary = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: Data(json.utf8))
        XCTAssertFalse(GeminiUsageMapper.hasGeminiGroup(summary.resolvedGroups))
    }

    func testMapAntigravityPerModelKeepsWeeklySeparateNearWeeklyResetForSameModel() {
        let now = ISO8601DateFormatter().date(from: "2026-12-09T05:00:00Z")!
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-4-pro", remainingFraction: 0.90,
                                       resetTime: "2026-12-09T07:00:00Z", tokenType: nil),
            GeminiQuotaResponse.Bucket(modelId: "gemini-4-pro", remainingFraction: 0.05,
                                       resetTime: "2026-12-09T10:00:00Z", tokenType: nil)
        ]
        let limits = GeminiUsageMapper.mapAntigravityPerModel(buckets, now: now, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all"])
        XCTAssertEqual(limits[0].displayPercent, 10)
        XCTAssertEqual(limits[1].displayPercent, 95)
    }

    func testMapAntigravityPerModelPrefersExplicitWindowOrBucketIDOverResetTime() {
        let now = ISO8601DateFormatter().date(from: "2026-12-09T05:00:00Z")!
        let buckets = [
            GeminiQuotaResponse.Bucket(modelId: "gemini-4-pro", remainingFraction: 0.05,
                                       resetTime: "2026-12-09T06:00:00Z", tokenType: nil,
                                       bucketId: "gemini-weekly"),
            GeminiQuotaResponse.Bucket(modelId: "gemini-4-pro", remainingFraction: 0.90,
                                       resetTime: "2026-12-09T09:00:00Z", tokenType: nil,
                                       window: "5h")
        ]
        let limits = GeminiUsageMapper.mapAntigravityPerModel(buckets, now: now, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all"])
        XCTAssertEqual(limits[0].displayPercent, 10)
        XCTAssertEqual(limits[1].displayPercent, 95)
    }
}
