import Foundation

/// The Windows sign-in script, run by Windows PowerShell 5.1 in its own console window.
public enum PowerShellSignInScript {
    public static func text(for tool: CLITool, executable: String, marker: String) -> String {
        let command = (["& " + quoted(executable)] + tool.loginArguments(for: executable).map(quoted)).joined(separator: " ")
        let label = tool == .gemini && CLITool.isAntigravity(executable) ? "Antigravity CLI" : tool.displayName
        return [
            "Clear-Host",
            "Write-Host \(quoted("Signing in to \(label)…"))",
            command,
            "if ($LASTEXITCODE -eq 0) { [System.IO.File]::WriteAllText(\(quoted(marker)), '') }",
            "Write-Host \(quoted("You can close this window."))",
            "try { [void](Read-Host) } catch { }",
            ""
        ].joined(separator: "\r\n")
    }

    /// UTF-8 with a byte order mark, without which Windows PowerShell 5.1 reads the file in the ANSI code page.
    public static func data(for tool: CLITool, executable: String, marker: String) -> Data {
        Data([0xEF, 0xBB, 0xBF]) + Data(text(for: tool, executable: executable, marker: marker).utf8)
    }

    /// PowerShell also reads the curly single quotes as quotes, so they are doubled too.
    public static func quoted(_ value: String) -> String {
        var result = "'"
        for character in value {
            if singleQuotes.contains(character) { result.append(character) }
            result.append(character)
        }
        return result + "'"
    }

    static let singleQuotes: Set<Character> = ["'", "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"]
}
