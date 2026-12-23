import Foundation

/// A package manager gas can install Gemini CLI with, found on the user's Mac.
public enum PackageManager: String, CaseIterable, Sendable {
    case homebrew = "brew"
    case npm

    func knownPaths(home: String) -> [String] {
        switch self {
        case .homebrew: return ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        case .npm: return ["/opt/homebrew/bin/npm", "/usr/local/bin/npm", "\(home)/.volta/bin/npm"]
        }
    }

    public func locate(home: String, isExecutable: (String) -> Bool,
                       shellLookup: (String) async -> String?) async -> URL? {
        if let path = knownPaths(home: home).first(where: isExecutable) {
            return URL(fileURLWithPath: path)
        }
        guard let output = await shellLookup(rawValue),
              let path = output.split(whereSeparator: \.isNewline).map(String.init)
                .first(where: { $0.hasPrefix("/") && isExecutable($0) }) else { return nil }
        return URL(fileURLWithPath: path)
    }

    public func locate() async -> URL? {
        await locate(home: FileManager.default.homeDirectoryForCurrentUser.path,
                     isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
                     shellLookup: CLITool.loginShellLookup)
    }
}

/// How Gemini CLI gets installed: the latest release through Homebrew, else npm, else by the user.
public enum GeminiInstallPlan: Equatable, Sendable {
    case homebrew(URL)
    case npm(URL)
    case manual

    public init(homebrew: URL?, npm: URL?) {
        if let homebrew {
            self = .homebrew(homebrew)
        } else if let npm {
            self = .npm(npm)
        } else {
            self = .manual
        }
    }

    public static func find() async -> GeminiInstallPlan {
        if let homebrew = await PackageManager.homebrew.locate() { return .homebrew(homebrew) }
        return GeminiInstallPlan(homebrew: nil, npm: await PackageManager.npm.locate())
    }

    public var executable: URL? {
        switch self {
        case .homebrew(let url), .npm(let url): return url
        case .manual: return nil
        }
    }

    public var arguments: [String]? {
        switch self {
        case .homebrew: return ["install", "gemini-cli"]
        case .npm: return ["install", "-g", "@google/gemini-cli"]
        case .manual: return nil
        }
    }

    /// An app's PATH is minimal, and npm is a script that runs `node` from its own folder.
    public func environment(base: [String: String]) -> [String: String]? {
        guard let executable else { return nil }
        var environment = base
        let path = base["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = executable.deletingLastPathComponent().path + ":" + path
        return environment
    }
}

/// On Windows Gemini CLI installs only through npm (`npm.cmd`); without npm the user installs it by hand.
public enum GeminiWindowsInstall {
    public static let arguments = ["install", "-g", "@google/gemini-cli"]

    public static func npmKnownPaths(environment: [String: String]) -> [String] {
        let programs = environment.first { $0.key.uppercased() == "PROGRAMFILES" }?.value
        let folder = programs.flatMap { CLITool.isAbsoluteWindowsPath($0) ? $0 : nil } ?? #"C:\Program Files"#
        return [(folder.hasSuffix("\\") ? String(folder.dropLast()) : folder) + #"\nodejs\npm.cmd"#]
    }

    public static func locateNpm(environment: [String: String], isExecutable: (String) -> Bool,
                                 whereLookup: (String) async -> String?) async -> String? {
        if let path = npmKnownPaths(environment: environment).first(where: isExecutable) { return path }
        guard let output = await whereLookup("npm") else { return nil }
        return output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { path in
                let lower = path.lowercased()
                return CLITool.isAbsoluteWindowsPath(path) && (lower.hasSuffix(".cmd") || lower.hasSuffix(".exe")) && isExecutable(path)
            }
    }

    /// The allow-listed system variables, with npm's folder first on PATH so `npm.cmd` finds its `node.exe`.
    public static func environment(npm: String, from environment: [String: String]) -> [String: String] {
        var result = WindowsEnvironment.installer(from: environment)
        let folder = npm.lastIndex { $0 == "\\" || $0 == "/" }.map { String(npm[..<$0]) } ?? npm
        let pathKey = result.keys.first { $0.uppercased() == "PATH" } ?? "PATH"
        let path = result[pathKey].flatMap { $0.isEmpty ? nil : $0 }
        result[pathKey] = path.map { folder + ";" + $0 } ?? folder
        return result
    }
}

extension CLITool {
    static func isAbsoluteWindowsPath(_ path: String) -> Bool {
        if path.hasPrefix("\\\\") { return true }
        let scalars = Array(path.unicodeScalars.prefix(3))
        guard scalars.count == 3, scalars[0].isASCII, CharacterSet.letters.contains(scalars[0]) else { return false }
        return scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/")
    }
}
