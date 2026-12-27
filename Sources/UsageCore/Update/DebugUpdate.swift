/// `GAS_DEBUG_UPDATE=<version>[:<phase>]`; each app decides which phases it has.
public struct DebugUpdate: Equatable, Sendable {
    public let version: AppVersion
    public let phase: String

    public static func parse(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild) -> DebugUpdate? {
        guard isDebug, let raw = environment["GAS_DEBUG_UPDATE"] else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        guard let first = parts.first, let version = AppVersion(first) else { return nil }
        return DebugUpdate(version: version, phase: parts.count > 1 ? parts[1] : "")
    }
}
