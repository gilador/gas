#if !os(Windows)
import XCTest
@testable import UsageCore

final class CLIEnvironmentTests: XCTestCase {
    private func path(_ executable: String, resolved: String, app: String?) -> String? {
        var base = ["HOME": "/Users/x"]
        base["PATH"] = app
        return CLIEnvironment.forExecutable(URL(fileURLWithPath: executable), resolved: URL(fileURLWithPath: resolved), from: base)["PATH"]
    }

    func testTheFoldersOfTheToolAndItsTargetComeFirst() {
        XCTAssertEqual(path("/Users/x/n/bin/codex", resolved: "/Users/x/n/lib/codex/bin/codex.js", app: "/usr/bin:/custom"),
                       "/Users/x/n/bin:/Users/x/n/lib/codex/bin:/usr/bin:/custom:/opt/homebrew/bin:/usr/local/bin:/bin")
    }

    func testNoFolderIsListedTwice() {
        XCTAssertEqual(path("/opt/homebrew/bin/codex", resolved: "/opt/homebrew/bin/codex",
                            app: "/usr/bin:/opt/homebrew/bin::/usr/bin:/bin"),
                       "/opt/homebrew/bin:/usr/bin:/bin:/usr/local/bin")
    }

    func testWithoutAPathTheUsualFoldersAreUsed() {
        XCTAssertEqual(path("/a/codex", resolved: "/a/codex", app: nil), "/a:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
    }

    func testTheRestOfTheEnvironmentIsKept() {
        let url = URL(fileURLWithPath: "/a/codex")
        let environment = CLIEnvironment.forExecutable(url, resolved: url, from: ["HOME": "/Users/x", "HTTPS_PROXY": "p", "PATH": "/bin"])
        XCTAssertEqual(environment["HOME"], "/Users/x")
        XCTAssertEqual(environment["HTTPS_PROXY"], "p")
        XCTAssertEqual(environment.count, 3)
    }
}
#endif
