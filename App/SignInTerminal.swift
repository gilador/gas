import AppKit
import UsageCore

/// Opens Terminal on a script file instead of scripting it, so macOS asks for no Automation permission.
enum SignInTerminal {
    static func marker(for tool: CLITool) -> URL {
        directory.appendingPathComponent("sign-in-\(tool.rawValue).done")
    }

    static func open(_ tool: CLITool, executable: URL) async -> Bool {
        let marker = marker(for: tool)
        try? FileManager.default.removeItem(at: marker)
        guard !FileManager.default.fileExists(atPath: marker.path),
              let script = try? write(SignInScript.text(for: tool, executable: executable.path, marker: marker.path),
                                      name: "sign-in-\(tool.rawValue).command") else { return false }
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        do {
            _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal,
                                                  configuration: NSWorkspace.OpenConfiguration())
            return true
        } catch {
            return false
        }
    }

    private static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("gas-sign-in", isDirectory: true)

    private static func write(_ text: String, name: String) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let url = directory.appendingPathComponent(name)
        try? files.removeItem(at: url)
        guard files.createFile(atPath: url.path, contents: Data(text.utf8),
                               attributes: [.posixPermissions: 0o700]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }
}
