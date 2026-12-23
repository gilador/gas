import XCTest
@testable import UsageCore

final class GeminiInstallPlanTests: XCTestCase {
    private let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew")
    private let npm = URL(fileURLWithPath: "/Users/me/.volta/bin/npm")

    func testHomebrewWinsWhenBothAreFound() {
        XCTAssertEqual(GeminiInstallPlan(homebrew: brew, npm: npm), .homebrew(brew))
    }

    func testNpmIsUsedWithoutHomebrew() {
        XCTAssertEqual(GeminiInstallPlan(homebrew: nil, npm: npm), .npm(npm))
    }

    func testWithNeitherTheUserInstallsByHand() {
        let plan = GeminiInstallPlan(homebrew: nil, npm: nil)
        XCTAssertEqual(plan, .manual)
        XCTAssertNil(plan.executable)
        XCTAssertNil(plan.arguments)
    }

    func testHomebrewInstallsTheLatestGeminiCLIWithoutAShell() {
        let plan = GeminiInstallPlan.homebrew(brew)
        XCTAssertEqual(plan.executable, brew)
        XCTAssertEqual(plan.arguments, ["install", "gemini-cli"])
    }

    func testNpmInstallsTheLatestGeminiCLIGlobally() {
        let plan = GeminiInstallPlan.npm(npm)
        XCTAssertEqual(plan.executable, npm)
        XCTAssertEqual(plan.arguments, ["install", "-g", "@google/gemini-cli"])
    }

    func testThePackageManagersFolderComesFirstOnPathSoNodeIsFound() {
        let environment = GeminiInstallPlan.npm(npm).environment(base: ["PATH": "/usr/bin:/bin", "HOME": "/Users/me"])
        XCTAssertEqual(environment?["PATH"], "/Users/me/.volta/bin:/usr/bin:/bin")
        XCTAssertEqual(environment?["HOME"], "/Users/me")
    }

    func testAMissingPathGetsTheSystemFolders() {
        let environment = GeminiInstallPlan.homebrew(brew).environment(base: [:])
        XCTAssertEqual(environment?["PATH"], "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }

    func testManualHasNoEnvironment() {
        XCTAssertNil(GeminiInstallPlan.manual.environment(base: ["PATH": "/usr/bin"]))
    }

    func testPackageManagersAreFoundAtKnownPathsFirst() async {
        let found = await PackageManager.homebrew.locate(home: "/tmp/home",
                                                         isExecutable: { $0 == "/usr/local/bin/brew" },
                                                         shellLookup: { _ in XCTFail("no shell when a known path exists"); return nil })
        XCTAssertEqual(found?.path, "/usr/local/bin/brew")
    }

    func testNpmFallsBackToTheLoginShellLookup() async {
        var asked: [String] = []
        let found = await PackageManager.npm.locate(home: "/tmp/home",
                                                    isExecutable: { $0 == "/Users/me/.nvm/versions/node/v22/bin/npm" },
                                                    shellLookup: { name in
            asked.append(name)
            return "/Users/me/.nvm/versions/node/v22/bin/npm\n"
        })
        XCTAssertEqual(asked, ["npm"])
        XCTAssertEqual(found?.path, "/Users/me/.nvm/versions/node/v22/bin/npm")
    }

    func testNothingFoundWhenTheShellReturnsNoPath() async {
        let found = await PackageManager.homebrew.locate(home: "/tmp/home", isExecutable: { _ in false },
                                                         shellLookup: { _ in "brew not found" })
        XCTAssertNil(found)
    }
}

final class GeminiWindowsInstallTests: XCTestCase {
    private let environment = [
        "USERPROFILE": #"C:\Users\Jo Ann"#,
        "APPDATA": #"C:\Users\Jo Ann\AppData\Roaming"#,
        "ProgramFiles": #"D:\Programs"#,
        "Path": #"C:\Windows\System32;C:\Users\Jo Ann\AppData\Roaming\npm"#,
        "SystemRoot": #"C:\Windows"#,
        "GEMINI_API_KEY": "SECRET-MARKER-GEMINI",
        "NPM_TOKEN": "SECRET-MARKER-NPM",
        "HTTPS_PROXY": "http://user:SECRET-MARKER-PROXY@proxy.invalid:8080"
    ]

    func testNpmInstallsTheLatestGeminiCLIGlobally() {
        XCTAssertEqual(GeminiWindowsInstall.arguments, ["install", "-g", "@google/gemini-cli"])
    }

    func testNodeJSsNpmIsFoundAtItsInstallFolderFirst() async {
        var asked: [String] = []
        let found = await GeminiWindowsInstall.locateNpm(environment: environment, isExecutable: { path in
            asked.append(path)
            return true
        }, whereLookup: { _ in XCTFail("no lookup when a known path exists"); return nil })
        XCTAssertEqual(found, #"D:\Programs\nodejs\npm.cmd"#)
        XCTAssertEqual(asked, [#"D:\Programs\nodejs\npm.cmd"#])
        XCTAssertEqual(GeminiWindowsInstall.npmKnownPaths(environment: [:]), [#"C:\Program Files\nodejs\npm.cmd"#])
    }

    func testOtherwiseWhereFindsTheFirstAbsoluteNpmCmd() async {
        var looked: [String] = []
        let output = "npm\r\nrelative\\npm.cmd\r\nC:\\nvm\\nodejs\\npm\r\nC:\\nvm\\nodejs\\npm.cmd\r\nD:\\other\\npm.cmd\r\n"
        let found = await GeminiWindowsInstall.locateNpm(environment: environment,
                                                         isExecutable: { [#"C:\nvm\nodejs\npm.cmd"#, #"D:\other\npm.cmd"#].contains($0) },
                                                         whereLookup: { name in looked.append(name); return output })
        XCTAssertEqual(looked, ["npm"])
        XCTAssertEqual(found, #"C:\nvm\nodejs\npm.cmd"#)
        let missing = await GeminiWindowsInstall.locateNpm(environment: environment, isExecutable: { _ in false },
                                                           whereLookup: { _ in nil })
        XCTAssertNil(missing)
    }

    func testNpmRunsWithItsFolderFirstOnPathAndNoSecret() {
        let variables = GeminiWindowsInstall.environment(npm: #"D:\Programs\nodejs\npm.cmd"#, from: environment)
        XCTAssertEqual(variables["Path"], #"D:\Programs\nodejs;C:\Windows\System32;C:\Users\Jo Ann\AppData\Roaming\npm"#)
        XCTAssertEqual(variables.keys.filter { $0.uppercased() == "PATH" }, ["Path"])
        XCTAssertEqual(variables["APPDATA"], #"C:\Users\Jo Ann\AppData\Roaming"#)
        XCTAssertEqual(variables["USERPROFILE"], #"C:\Users\Jo Ann"#)
        for (name, value) in variables {
            XCTAssertFalse(value.contains("SECRET-MARKER"), name)
        }
        XCTAssertNil(variables["GEMINI_API_KEY"])
        XCTAssertNil(variables["NPM_TOKEN"])
        XCTAssertNil(variables["HTTPS_PROXY"])
    }

    func testAMissingPathIsJustNpmsFolder() {
        let variables = GeminiWindowsInstall.environment(npm: #"C:\Program Files\nodejs\npm.cmd"#, from: ["SystemRoot": #"C:\Windows"#])
        XCTAssertEqual(variables["PATH"], #"C:\Program Files\nodejs"#)
        XCTAssertEqual(variables["SystemRoot"], #"C:\Windows"#)
    }

    func testOnlyAbsoluteWindowsPathsCount() {
        for path in [#"C:\x"#, "c:/x", #"\\server\share\x"#] {
            XCTAssertTrue(CLITool.isAbsoluteWindowsPath(path), path)
        }
        for path in ["", "C:", "C:x", "relative\\x", "/usr/bin/npm", "1:\\x", "é:\\x"] {
            XCTAssertFalse(CLITool.isAbsoluteWindowsPath(path), path)
        }
    }
}
