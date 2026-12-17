import XCTest
@testable import UsageCore

final class WindowsEnvironmentTests: XCTestCase {
    private let needed = ["SystemRoot", "windir", "SystemDrive", "ComSpec", "Path", "PATHEXT", "TEMP", "TMP", "USERPROFILE",
                          "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "ProgramData", "ProgramFiles", "ProgramFiles(x86)",
                          "ProgramW6432", "CommonProgramFiles", "CommonProgramFiles(x86)", "CommonProgramW6432", "PUBLIC",
                          "ALLUSERSPROFILE", "PROCESSOR_ARCHITECTURE", "NUMBER_OF_PROCESSORS", "OS", "PSModulePath"]

    private let secrets = ["OPENAI_API_KEY", "ANTHROPIC_API_KEY", "XAI_API_KEY", "GH_TOKEN", "GITHUB_TOKEN", "AWS_SECRET_ACCESS_KEY",
                           "HTTPS_PROXY", "http_proxy", "ALL_PROXY", "NO_PROXY", "CLAUDE_CONFIG_DIR", "CODEX_HOME", "GAS_STATE_DIR",
                           "GAS_DEBUG_UPDATE", "NPM_CONFIG_USERCONFIG", "PSExecutionPolicyPreference", "USERNAME", "USERDOMAIN",
                           "COMPUTERNAME", "SomeApp_Password"]

    func testTheInstallerGetsTheSystemVariablesAndNothingElse() {
        var environment: [String: String] = [:]
        for name in needed + secrets { environment[name] = "value-of-\(name)" }
        let kept = WindowsEnvironment.installer(from: environment)
        XCTAssertEqual(Set(kept.keys), Set(needed))
        for name in needed { XCTAssertEqual(kept[name], "value-of-\(name)", name) }
    }

    func testNamesAreMatchedWithoutCase() {
        let kept = WindowsEnvironment.installer(from: ["SYSTEMROOT": "a", "systemdrive": "b", "Openai_Api_Key": "c", "gh_token": "d"])
        XCTAssertEqual(kept, ["SYSTEMROOT": "a", "systemdrive": "b"])
    }

    func testTheBlockIsSortedWithoutCaseAndEndsInTwoNULs() {
        let block = WindowsEnvironment.block(["windir": "W", "Path": "P", "ALLUSERSPROFILE": "A", "ProgramFiles(x86)": "X",
                                              "ProgramFiles": "F", "_x": "U", "ÄB": "Z"])
        let expected = ["ALLUSERSPROFILE=A", "Path=P", "ProgramFiles=F", "ProgramFiles(x86)=X", "windir=W", "_x=U", "ÄB=Z"]
            .flatMap { Array($0.utf16) + [UInt16(0)] } + [UInt16(0)]
        XCTAssertEqual(block, expected as [UInt16])
        XCTAssertEqual(block.suffix(2), [0, 0])
    }

    func testAnEmptyBlockIsTwoNULs() {
        XCTAssertEqual(WindowsEnvironment.block([:]), [0, 0])
    }

    func testTheBlockDropsBrokenEntriesAndKeepsOneSpellingOfAName() {
        let block = WindowsEnvironment.block(["": "x", "A=B": "x", "=C:": "C:\\", "N\u{0}": "x", "V": "a\u{0}b", "Path": "1", "PATH": "2"])
        let text = String(decoding: block, as: UTF16.self)
        XCTAssertEqual(text.split(separator: "\u{0}").map(String.init), ["PATH=2"])
        XCTAssertEqual(block.suffix(2), [0, 0])
    }
}
