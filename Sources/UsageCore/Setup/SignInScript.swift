import Foundation

public enum SignInScript {
    public static func text(for tool: CLITool, executable: String, marker: String) -> String {
        let command = ([executable] + tool.loginArguments(for: executable)).map(quoted).joined(separator: " ")
        let binDir = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        let pathLine = tool == .gemini ? "export PATH=\(quoted(binDir)):/opt/homebrew/bin:/usr/local/bin:\"$PATH\"\n" : ""
        return """
        #!/bin/zsh
        clear
        \(pathLine)echo \(quoted("Signing in to \(tool.displayName(for: executable))…"))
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
