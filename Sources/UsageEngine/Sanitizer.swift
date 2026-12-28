import Foundation
import UsageCore

/// Everything that crosses to the UI or into diagnostics passes here first, so server text cannot.
public enum Sanitizer {
    static let knownMessages: Set<String> = [
        "Keychain access error",
        "Token expired — open Claude Code to refresh",
        "Couldn't renew — sign in to Claude Code",
        "Unauthorized — open Claude Code to refresh",
        "Network unavailable — retrying",
        "Couldn't read usage data",
        "Unexpected error",
        SetupState.rejectedSignIn,
        "Fetch failed",
        "Can't read Codex credentials",
        "Token expired — open Codex to refresh",
        "Couldn't renew — sign in to Codex",
        "Unauthorized — open Codex to refresh",
        "Can't read Grok sign-in",
        "Open Grok CLI to renew its sign-in",
        "Grok denied access",
        "Grok returned no usage",
        "Can't read Gemini sign-in",
        "Gemini requires Google sign-in",
        "Open Gemini CLI to renew its sign-in",
        "Open agy to renew its sign-in",
        "Gemini denied access",
        "Gemini returned no usage"
    ]
    static let fallbackMessage = "Couldn't read usage data"
    static let maximumLabelLength = 40
    static let knownResetKinds: Set<String> = []

    public static func message(_ text: String) -> String {
        if knownMessages.contains(text) { return text }
        if text.count == 8, text.hasPrefix("HTTP "), Int(text.dropFirst(5)) != nil { return text }
        return fallbackMessage
    }

    public static func label(_ text: String) -> String {
        let redacted = UsageLog.redact(text)
        let printable = String(redacted.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        return printable.count > maximumLabelLength ? String(printable.prefix(maximumLabelLength - 1)) + "…" : printable
    }

    public static func status(_ status: FetchStatus) -> FetchStatus {
        switch status {
        case .stale(let reason, let fix): return .stale(reason: message(reason), fix: fix)
        case .error(let text): return .error(message: message(text))
        default: return status
        }
    }

    public static func limit(_ limit: UsageLimit) -> UsageLimit {
        UsageLimit(id: label(limit.id), label: label(limit.label), percentUsed: limit.percentUsed,
                   resetsAt: limit.resetsAt, severity: limit.severity)
    }

    public static func resets(_ summary: ResetSummary) -> ResetSummary {
        let items = summary.items.map { item in
            ResetItem(kind: item.kind.flatMap { knownResetKinds.contains($0) ? $0 : nil }, expiresAt: item.expiresAt)
        }
        return ResetSummary(available: summary.available, items: items, accountTag: nil)
    }

    public static func snapshot(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt,
                      limits: snapshot.limits.map(limit), status: status(snapshot.status), resets: snapshot.resets.map(resets))
    }

    public static func board(_ board: UsageBoard) -> UsageBoard {
        var clean = board
        for snapshot in board.snapshots { clean.replace(Self.snapshot(snapshot)) }
        return clean
    }
}
