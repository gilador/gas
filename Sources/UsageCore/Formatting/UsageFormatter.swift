import Foundation

public enum UsageFormatter {
    public static func compactLabel(for board: UsageBoard) -> String {
        ProviderID.displayOrder.map { provider in
            let percent = board.snapshot(for: provider)?.tightestLimit
                .map { "\($0.displayPercent)%" } ?? "—"
            return "\(provider.glyph)\(percent)"
        }.joined(separator: "|")
    }

    public static func shortAccountName(_ account: String) -> String? {
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let at = trimmed.firstIndex(of: "@") {
            let local = trimmed[..<at].trimmingCharacters(in: .whitespacesAndNewlines)
            return local.isEmpty ? nil : local
        }
        return trimmed
    }
}
