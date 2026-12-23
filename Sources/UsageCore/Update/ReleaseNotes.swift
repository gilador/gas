import Foundation

/// What's new: what the next release adds, and what each earlier release added.
public struct ReleaseNotes<Item> {
    public struct Release {
        public var version: String
        public var items: [Item]

        public init(version: String, items: [Item]) {
            self.version = version
            self.items = items
        }
    }

    public var latest: [Item]
    public var history: [Release]

    public init(latest: [Item], history: [Release]) {
        self.latest = latest
        self.history = history
    }

    public var problems: [String] {
        var found: [String] = []
        if latest.isEmpty { found.append("latest has no items") }
        var newer: AppVersion?
        for release in history {
            if release.items.isEmpty { found.append("release \(release.version) has no items") }
            guard let version = AppVersion(release.version), version.parts.count == 3,
                  version.description == release.version else {
                found.append("version '\(release.version)' is not N.N.N")
                continue
            }
            if let newer, version >= newer { found.append("version \(version) is not older than \(newer)") }
            newer = version
        }
        return found
    }
}

extension ReleaseNotes.Release: Equatable where Item: Equatable {}
extension ReleaseNotes.Release: Sendable where Item: Sendable {}
extension ReleaseNotes: Equatable where Item: Equatable {}
extension ReleaseNotes: Sendable where Item: Sendable {}
