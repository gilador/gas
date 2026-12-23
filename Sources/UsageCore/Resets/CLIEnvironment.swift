#if !os(Windows)
import Foundation

public enum CLIEnvironment {
    private static let usualFolders = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    /// `base` with a PATH that finds `node` for a CLI from npm: an app opened from Finder gets only the system folders.
    public static func forExecutable(_ executable: URL, resolved: URL, from base: [String: String]) -> [String: String] {
        let inherited = (base["PATH"] ?? "").split(separator: ":").map(String.init)
        let folders = [executable, resolved].map { $0.deletingLastPathComponent().path } + inherited + usualFolders
        var seen = Set<String>()
        var environment = base
        environment["PATH"] = folders.filter { seen.insert($0).inserted }.joined(separator: ":")
        return environment
    }
}
#endif
