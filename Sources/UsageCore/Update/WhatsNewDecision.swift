import Foundation

public enum WhatsNewDecision {
    /// lastSeen: the highest notes revision the user has seen, nil if never stored.
    /// latest: the newest notes revision in this build. freshInstall: no earlier gas ran on this Mac.
    public static func shouldShow(lastSeen: Int?, latest: Int, freshInstall: Bool) -> Bool {
        guard !freshInstall else { return false }
        guard let lastSeen else { return true }
        return lastSeen < latest
    }
}

public enum PrivacyNoticeDecision {
    public static func shouldShow(lastSeen: Int?, latest: Int) -> Bool {
        guard let lastSeen else { return true }
        return lastSeen < latest
    }
}
