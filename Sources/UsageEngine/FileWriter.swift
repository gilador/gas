import Foundation
import UsageCore
#if os(Windows)
import WinSDK
#endif

/// Saves the engine's files. On Windows the rename that ends an atomic write can be refused for a moment,
/// for example while a scanner holds the new file, so a failed save is tried again a few times.
public struct FileWriter: Sendable {
    public typealias Attempt = @Sendable (URL, () throws -> Void) throws -> Void

    public let waits: [TimeInterval]
    private let pause: @Sendable (TimeInterval) -> Void
    private let attempt: Attempt

    public init(waits: [TimeInterval] = [0.05, 0.1, 0.25, 0.5],
                pause: @escaping @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
                attempt: @escaping Attempt = { _, save in try save() }) {
        self.waits = waits
        self.pause = pause
        self.attempt = attempt
    }

    /// Runs `save` for the file at `url` until it succeeds or the tries run out; true when it succeeded.
    @discardableResult
    public func save(_ url: URL, _ save: () throws -> Void) -> Bool {
        var failed = false
        defer { if failed { StateFolder.removeLeftovers(in: url.deletingLastPathComponent()) } }
        var remaining = waits[...]
        while true {
            do {
                try attempt(url, save)
                return true
            } catch {
                failed = true
            }
            guard let wait = remaining.popFirst() else { return false }
            pause(wait)
        }
    }

    @discardableResult
    public func write(_ data: Data, to url: URL) -> Bool {
        save(url) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }
}

public enum StateFolder {
    static let leftoverPrefix = ".dat.nosync"

    /// Removes the temporary files a refused atomic write leaves behind, directly in `folder` only.
    public static func removeLeftovers(in folder: URL) {
        let fm = FileManager.default
        guard isPlain(folder, directory: true), let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(leftoverPrefix) {
            let file = folder.appendingPathComponent(name)
            if isPlain(file, directory: false) { try? fm.removeItem(at: file) }
        }
    }

    /// False for links; on Windows Foundation reports a junction as a plain folder, so its reparse flag is checked.
    private static func isPlain(_ url: URL, directory: Bool) -> Bool {
        #if os(Windows)
        let attributes = url.path.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
        guard attributes != INVALID_FILE_ATTRIBUTES, attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 else { return false }
        return (attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0) == directory
        #else
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        return type == (directory ? .typeDirectory : .typeRegular)
        #endif
    }
}

/// Whether a file's last save failed; logs once when saving starts to fail and once when it works again.
struct SaveStatus {
    let label: String
    private(set) var failing = false

    init(_ label: String) { self.label = label }

    mutating func record(saved: Bool) {
        if !saved, !failing { UsageLog.note("engine could not save \(label), will try again") }
        if saved, failing { UsageLog.note("engine saved \(label) after an earlier failure") }
        failing = !saved
    }
}
