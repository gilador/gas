import Foundation

public enum SignInScript {
    public static func text(for tool: CLITool, executable: String, marker: String) -> String {
        let command = ([executable] + tool.loginArguments(for: executable)).map(quoted).joined(separator: " ")
        let binURL = URL(fileURLWithPath: executable)
        let binDir = binURL.deletingLastPathComponent().path
        let isAntigravity = tool == .gemini && (binURL.lastPathComponent == "agy" || binURL.lastPathComponent == "antigravity")
        let label = isAntigravity ? "Antigravity CLI" : tool.displayName
        let pathLine = tool == .gemini ? "export PATH=\(quoted(binDir)):/opt/homebrew/bin:/usr/local/bin:\"$PATH\"\n" : ""
        return """
        #!/bin/zsh
        clear
        \(pathLine)echo \(quoted("Signing in to \(label)…"))
        \(command) && : > \(quoted(marker))
        echo \(quoted("You can close this window."))

        """
    }

    /// Escaped quotes sit between quoted runs, so the result never holds `''`, which RC_QUOTES would read as a quote.
    public static func quoted(_ value: String) -> String {
        guard !value.isEmpty else { return "''" }
        return value.split(separator: "'", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : "'\($0)'" }
            .joined(separator: #"\'"#)
    }
}
