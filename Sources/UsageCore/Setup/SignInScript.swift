import Foundation

public enum SignInScript {
    public static func text(for tool: CLITool, executable: String, marker: String) -> String {
        let command = ([executable] + tool.loginArguments).map(quoted).joined(separator: " ")
        return """
        #!/bin/zsh
        clear
        echo \(quoted("Signing in to \(tool.displayName)…"))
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
