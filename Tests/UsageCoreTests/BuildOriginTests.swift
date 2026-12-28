import XCTest
@testable import UsageCore

final class BuildOriginTests: XCTestCase {
    func testOnlyTheReleaseStampMakesABuildOfficial() {
        XCTAssertTrue(BuildOrigin.isOfficial(info: ["GASOfficialRelease": true]))
        XCTAssertFalse(BuildOrigin.isOfficial(info: ["GASOfficialRelease": false]))
        XCTAssertFalse(BuildOrigin.isOfficial(info: ["GASOfficialRelease": "yes"]))
        XCTAssertFalse(BuildOrigin.isOfficial(info: ["CFBundleShortVersionString": "1.0.45"]))
        XCTAssertFalse(BuildOrigin.isOfficial(info: nil))
    }

    func testTheVersionTextNamesADevBuild() {
        XCTAssertEqual(BuildOrigin.versionText("gas 1.0.45 (49)", isOfficial: false), "gas 1.0.45 (49) · Dev build")
        XCTAssertEqual(BuildOrigin.versionText("gas 1.0.45 (49)", isOfficial: true), "gas 1.0.45 (49)")
    }
}
