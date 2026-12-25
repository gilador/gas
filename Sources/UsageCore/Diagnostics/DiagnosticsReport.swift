import Foundation
#if canImport(Security)
import Security
#endif

public struct KeychainEntrySummary: Equatable, Sendable {
    public let service: String
    public let account: String
    public let modified: Date?

    public init(service: String, account: String, modified: Date?) {
        self.service = service
        self.account = account
        self.modified = modified
    }
}

public struct CredentialFileSummary: Equatable, Sendable {
    public let client: String
    public let path: String
    public let exists: Bool

    public init(client: String, path: String, exists: Bool) {
        self.client = client
        self.path = path
        self.exists = exists
    }
}

/// How a sign-in file appears in a report people paste into public issues: never a full path or the user's name.
public enum DiagnosticsPath {
    public static let customFolder = "custom folder"

    /// Windows paths ignore case and take either slash, so both sides are compared as component lists.
    public static func windows(_ path: String, home: String) -> String {
        guard let target = components(path), let base = components(home), let name = base.last?.lowercased(),
              target.count > base.count,
              zip(base, target).allSatisfy({ $0.lowercased() == $1.lowercased() }) else { return customFolder }
        let rest = target.dropFirst(base.count)
        guard !rest.contains(where: { $0 == "." || $0 == ".." || $0.lowercased().contains(name) }) else { return customFolder }
        return "~\\" + rest.joined(separator: "\\")
    }

    /// Like `windows`, but a path outside home keeps its file name, so a tool in a custom folder stays recognisable.
    public static func keepingName(_ path: String, home: String, windows: Bool, known: Bool = false) -> String {
        guard !path.isEmpty else { return "nothing found" }
        let shown = keepingNameUnchecked(path, home: home, windows: windows, known: known)
        return shown.unicodeScalars.contains(where: { unsafe.contains($0) }) ? customFolder : shown
    }

    private static let unsafe = CharacterSet(charactersIn: "=\"'`$;|&<>").union(.controlCharacters)

    private static func keepingNameUnchecked(_ path: String, home: String, windows: Bool, known: Bool) -> String {
        let separator = windows ? "\\" : "/"
        let name = home.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map { $0.lowercased() } ?? ""
        let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        guard !home.isEmpty, !name.isEmpty else { return customFolder }
        if windows {
            let shown = Self.windows(path, home: home)
            if shown != customFolder { return shown }
        } else if path.hasPrefix(home + "/") {
            let rest = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
            if !rest.contains(where: { $0 == "." || $0 == ".." || $0.lowercased().contains(name) }) {
                return "~/" + rest.joined(separator: "/")
            }
            return customFolder
        } else if known, path.hasPrefix("/"), !path.lowercased().contains(name) {
            // Known Mac paths outside home are gas's own constants, such as /opt/homebrew/bin/codex.
            return path
        }
        guard let file = parts.last.map(String.init), !file.lowercased().contains(name) else { return customFolder }
        return customFolder + separator + file
    }

    private static func components(_ path: String) -> [String]? {
        var text = path.replacingOccurrences(of: "/", with: "\\")
        if text.hasPrefix("\\"), text.dropFirst().dropFirst().hasPrefix(":") { text.removeFirst() }
        let unc = text.hasPrefix("\\\\") && !text.hasPrefix("\\\\?\\") && !text.hasPrefix("\\\\.\\")
        let drive = text.count >= 3 && text.first!.isLetter && text.first!.isASCII && text.dropFirst().hasPrefix(":\\")
        guard unc || drive else { return nil }
        let parts = text.split(separator: "\\").map(String.init)
        return parts.count >= (unc ? 3 : 2) ? parts : nil
    }
}

/// A plain-text report a user can paste into a chat; holds no tokens.
public enum DiagnosticsReport {
    public static func tokenStatus(_ result: Result<ClaudeToken, Error>, now: Date) -> String {
        switch result {
        case .success(let token):
            guard let expiry = token.expiresAt else { return "ok · no expiry" }
            return expiry > now ? "ok · expires \(iso(expiry))" : "expired · \(iso(expiry))"
        case .failure(TokenReaderError.notFound): return "not found"
        case .failure(TokenReaderError.accessDenied): return "access denied"
        case .failure: return "unreadable"
        }
    }

    public static func render(appVersion: String, osVersion: String, now: Date,
                              keychainEntries: [KeychainEntrySummary], tokenStatus: String,
                              board: UsageBoard, recentLog: [String], setup: [String] = []) -> String {
        var lines = ["gas \(appVersion) · macOS \(osVersion) · \(iso(now))", "", "== Keychain (Claude Code entries, names only)"]
        if keychainEntries.isEmpty { lines.append("no Claude Code entries") }
        for entry in keychainEntries {
            lines.append("\(entry.service) · account \(entry.account) · modified \(entry.modified.map(iso) ?? "?")")
        }
        lines.append("gas reads: Claude Code-credentials · \(tokenStatus)")
        if !setup.isEmpty { lines += [""] + setup }
        lines += ["", "== State", boardJSON(board), "", "== Requests since launch (newest last)"]
        lines += recentLog.isEmpty ? ["no requests since launch"] : recentLog
        return lines.joined(separator: "\n")
    }

    public static func render(appVersion: String, system: String, osVersion: String, now: Date,
                              credentialFiles: [CredentialFileSummary],
                              board: UsageBoard, recentLog: [String], setup: [String] = []) -> String {
        var lines = ["gas \(appVersion) · \(system) \(osVersion) · \(iso(now))", "", "== Sign-in files (presence only)"]
        for file in credentialFiles {
            let path = file.path.hasPrefix("~") ? file.path : DiagnosticsPath.customFolder
            lines.append("\(file.client) · \(path) · \(file.exists ? "found" : "not found")")
        }
        if !setup.isEmpty { lines += [""] + setup }
        lines += ["", "== State", boardJSON(board), "", "== Requests since launch (newest last)"]
        lines += recentLog.isEmpty ? ["no requests since launch"] : recentLog
        return lines.joined(separator: "\n")
    }

    public static func setupSection(tools: [CLITool], lookups: [CLITool: LookupTrace],
                                    installs: [CLITool: InstallRecord], home: String, windows: Bool) -> [String] {
        var lines = ["== Setup"]
        for tool in tools {
            let name = tool.provider.clientName
            let trace = lookups[tool]
            let known = Set((trace?.steps ?? []).filter { $0.source == "known" }.map(\.path))
            let display = { (path: String) in
                DiagnosticsPath.keepingName(path, home: home, windows: windows, known: known.contains(path))
            }
            if let trace {
                lines.append(trace.used.map { "\(tool.displayName(for: $0)) · found at \(display($0))" } ?? "\(name) · not found")
            } else {
                lines.append("\(name) · not checked yet")
            }
            for step in trace?.steps ?? [] {
                let source = step.source == "PATH" ? (step.name.map { "PATH \($0) · " } ?? "PATH · ") : ""
                lines.append("  " + source + stepText(step, display: display))
            }
            if let install = installs[tool] {
                let shell = install.shellVersion.map { "PowerShell \($0) " } ?? ""
                let code = install.exitCode.map { "exit \($0)" } ?? "exit none"
                lines.append("  last install · \(iso(install.startedAt)) · \(shell)\(install.method) · \(code) · \(install.seconds) s · \(install.outcome.rawValue)")
            }
        }
        return lines.map(UsageLog.redact)
    }

    private static func stepText(_ step: LookupStep, display: (String) -> String) -> String {
        switch step.check {
        case .notAPath: return "a line that is not a path · skipped"
        case .lookupFailed(let code): return "lookup failed (exit \(code))"
        case .lookupUnfinished: return "lookup did not finish"
        case _ where step.path.isEmpty: return "nothing found"
        case .usable: return "\(display(step.path)) · found"
        case .missing: return "\(display(step.path)) · not found"
        case .skipped(let reason): return "\(display(step.path)) · skipped: \(reason)"
        }
    }

    private static func boardJSON(_ board: UsageBoard) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(board)).map { String(decoding: $0, as: UTF8.self) } ?? "unreadable"
    }

    private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}

#if canImport(Security)
public enum ClaudeKeychainEntries {
    /// Attributes only, so no Keychain prompt; newest change first.
    public static func list() -> [KeychainEntrySummary] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecMatchLimit as String: kSecMatchLimitAll,
                                    kSecReturnAttributes as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { item -> KeychainEntrySummary? in
            guard let service = item[kSecAttrService as String] as? String, service.hasPrefix("Claude Code") else { return nil }
            return KeychainEntrySummary(service: service,
                                        account: item[kSecAttrAccount as String] as? String ?? "?",
                                        modified: item[kSecAttrModificationDate as String] as? Date)
        }
        .sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
    }
}
#endif
