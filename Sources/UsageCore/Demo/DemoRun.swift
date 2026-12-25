import Foundation

public struct DemoRun: Equatable, Sendable {
    public let isOn: Bool
    public let storage: URL?

    public static func resolve(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild,
                               temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> DemoRun {
        guard isDebug else { return DemoRun(isOn: false, storage: nil) }
        let isOn = environment["GAS_DEBUG_DEMO"].map { !$0.isEmpty } ?? false
        let folder = environment["GAS_STATE_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let fallback = isOn ? temporaryDirectory.appendingPathComponent("gas-demo", isDirectory: true) : nil
        return DemoRun(isOn: isOn, storage: folder ?? fallback)
    }
}
