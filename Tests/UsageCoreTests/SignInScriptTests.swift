import XCTest
@testable import UsageCore

final class SignInScriptTests: XCTestCase {
    func testScriptRunsTheLoginCommandOfEachTool() {
        XCTAssertEqual(SignInScript.text(for: .claude, executable: "/Users/me/.local/bin/claude",
                                         marker: "/tmp/gas-sign-in/sign-in-claude.done"), """
        #!/bin/zsh
        clear
        echo 'Signing in to Claude Code…'
        '/Users/me/.local/bin/claude' 'auth' 'login' '--claudeai' && : > '/tmp/gas-sign-in/sign-in-claude.done'
        echo 'You can close this window.'

        """)
        XCTAssertTrue(SignInScript.text(for: .codex, executable: "/opt/homebrew/bin/codex", marker: "/t/codex.done")
            .contains("\n'/opt/homebrew/bin/codex' 'login' && : > '/t/codex.done'\n"))
        XCTAssertTrue(SignInScript.text(for: .grok, executable: "/Users/me/.grok/bin/grok", marker: "/t/grok.done")
            .contains("\necho 'Signing in to Grok CLI…'\n'/Users/me/.grok/bin/grok' 'login' && : > '/t/grok.done'\n"))
        XCTAssertTrue(SignInScript.text(for: .gemini, executable: "/opt/homebrew/bin/gemini", marker: "/t/gemini.done")
            .contains("\nexport PATH='/opt/homebrew/bin':/opt/homebrew/bin:/usr/local/bin:\"$PATH\"\necho 'Signing in to Gemini CLI…'\n'/opt/homebrew/bin/gemini' && : > '/t/gemini.done'\n"))
        XCTAssertTrue(SignInScript.text(for: .gemini, executable: "/opt/homebrew/bin/agy", marker: "/t/gemini.done")
            .contains("\nexport PATH='/opt/homebrew/bin':/opt/homebrew/bin:/usr/local/bin:\"$PATH\"\necho 'Signing in to Antigravity CLI…'\n'/opt/homebrew/bin/agy' 'login' && : > '/t/gemini.done'\n"))
    }

    func testMarkerPathIsQuotedLikeTheExecutable() {
        XCTAssertTrue(SignInScript.text(for: .codex, executable: "/opt/codex", marker: "/Users/o'neil/T/x y.done")
            .contains(#"&& : > '/Users/o'\''neil/T/x y.done'"#))
    }

    func testScriptWritesTheMarkerOnlyWhenTheLoginSucceeds() throws {
        #if os(Windows)
        throw XCTSkip("Runs the script with /bin/zsh")
        #endif
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SignInScriptTests-\(UUID().uuidString)/it's here", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        for (executable, created) in [("/usr/bin/true", true), ("/usr/bin/false", false)] {
            let marker = directory.appendingPathComponent("\(created).done")
            let script = directory.appendingPathComponent("\(created).command")
            try SignInScript.text(for: .codex, executable: executable, marker: marker.path)
                .replacingOccurrences(of: "clear\n", with: "")
                .write(to: script, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", script.path]
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(FileManager.default.fileExists(atPath: marker.path), created, executable)
        }
    }

    func testQuotingWrapsPlainTextAndSpaces() {
        XCTAssertEqual(SignInScript.quoted("/usr/local/bin/claude"), "'/usr/local/bin/claude'")
        XCTAssertEqual(SignInScript.quoted("/Users/me/My Tools/claude"), "'/Users/me/My Tools/claude'")
    }

    func testQuotingEscapesSingleQuotesOutsideTheQuotedRuns() {
        XCTAssertEqual(SignInScript.quoted("/Users/o'neil/claude"), #"'/Users/o'\''neil/claude'"#)
        XCTAssertEqual(SignInScript.quoted("a''b"), #"'a'\'\''b'"#)
        XCTAssertEqual(SignInScript.quoted("'start"), #"\''start'"#)
        XCTAssertEqual(SignInScript.quoted("end'"), #"'end'\'"#)
        XCTAssertEqual(SignInScript.quoted(""), "''")
    }

    func testZshReadsQuotedPathsBackUnchanged() throws {
        #if os(Windows)
        throw XCTSkip("Runs the script with /bin/zsh")
        #endif
        let paths = ["/Users/me/My Tools/claude", "/Users/o'neil/bin/claude", "/tmp/a''b/$(touch x)/`id`/$HOME/\\n/\"q\"",
                     "/tmp/line\nbreak/claude", "'", "''"]
        for options in ["", "setopt RC_QUOTES; "] {
            for path in paths {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-f", "-c", "\(options)print -rn -- \(SignInScript.quoted(path))"]
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                let pipe = Pipe()
                process.standardOutput = pipe
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0, "\(options)\(path)")
                XCTAssertEqual(String(decoding: data, as: UTF8.self), path, "\(options)\(path)")
            }
        }
    }
}
