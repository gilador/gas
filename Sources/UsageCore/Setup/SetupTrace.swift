import Foundation

public enum InstallText {
    public static let failed = "the installer stopped with an error"
    public static let timedOut = "the installer took too long"
    public static let notStarted = "the installer could not start"
    public static let all: Set<String> = [failed, timedOut, notStarted]

    public static func output(exitCode: Int32?, started: Bool) -> ProcessOutput {
        guard started else { return ProcessOutput(exitCode: nil, output: notStarted) }
        guard let exitCode else { return ProcessOutput(exitCode: nil, output: timedOut) }
        return ProcessOutput(exitCode: exitCode, output: exitCode == 0 ? "" : failed)
    }
}

public enum LookupCheck: Equatable, Sendable {
    case usable
    case missing
    case skipped(String)
    case notAPath
    case lookupFailed(Int32)
    case lookupUnfinished
}

/// What the login shell or where.exe answered; both exit 1 when they find nothing.
public enum PathLookup: Equatable, Sendable {
    case lines([String])
    case failed(Int32)
    case unfinished

    public static func from(_ output: ProcessOutput) -> PathLookup {
        guard let code = output.exitCode else { return .unfinished }
        switch code {
        case 0: return .lines(output.output.split(whereSeparator: \.isNewline).map(String.init))
        case 1: return .lines([])
        default: return .failed(code)
        }
    }
}

public struct LookupStep: Equatable, Sendable {
    public let source: String
    /// Set only for a tool that is looked up under more than one name.
    public let name: String?
    public let path: String
    public let check: LookupCheck

    public init(source: String, name: String? = nil, path: String, check: LookupCheck) {
        self.source = source
        self.name = name
        self.path = path
        self.check = check
    }
}

public struct LookupTrace: Equatable, Sendable {
    public let steps: [LookupStep]
    public let used: String?

    public init(steps: [LookupStep], used: String?) {
        self.steps = steps
        self.used = used
    }
}

public enum CLILookup {
    public static func run(known: [String], check: (String) -> LookupCheck,
                           pathLookup: () async -> PathLookup) async -> LookupTrace {
        await run(known: known, check: check, names: [""], pathLookup: { _ in await pathLookup() })
    }

    /// Asks for each name in order and stops at the first that gives a usable path.
    public static func run(known: [String], check: (String) -> LookupCheck, names: [String],
                           pathLookup: (String) async -> PathLookup) async -> LookupTrace {
        var steps: [LookupStep] = []
        for path in known {
            let result = check(path)
            steps.append(LookupStep(source: "known", path: result == .notAPath ? "" : path, check: result))
            if result == .usable { return LookupTrace(steps: steps, used: path) }
        }
        for name in names {
            let shownName = names.count > 1 ? name : nil
            let lines: [String]
            switch await pathLookup(name) {
            case .lines(let found): lines = found
            case .failed(let code):
                steps.append(LookupStep(source: "PATH", name: shownName, path: "", check: .lookupFailed(code)))
                continue
            case .unfinished:
                steps.append(LookupStep(source: "PATH", name: shownName, path: "", check: .lookupUnfinished))
                continue
            }
            var used: String?
            var looked = false
            for line in lines {
                let path = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if path.isEmpty { continue }
                looked = true
                let result = check(path)
                // A shell alias prints its whole definition, which can hold a token.
                steps.append(LookupStep(source: "PATH", name: shownName, path: result == .notAPath ? "" : path, check: result))
                if used == nil, result == .usable { used = path }
            }
            if !looked { steps.append(LookupStep(source: "PATH", name: shownName, path: "", check: .missing)) }
            if let used { return LookupTrace(steps: steps, used: used) }
        }
        return LookupTrace(steps: steps, used: nil)
    }
}

public enum InstallOutcome: String, Codable, Sendable {
    case ok
    case failed
    case timedOut = "timed out"
    case notStarted = "did not start"
    case cancelled

    public static func from(exitCode: Int32?, output: String, seconds: Int, timeout: Int,
                            cancelled: Bool = false) -> InstallOutcome {
        if output == InstallText.notStarted { return .notStarted }
        if output == InstallText.timedOut { return .timedOut }
        if cancelled, exitCode == nil { return .cancelled }
        guard let exitCode else { return seconds >= timeout - 1 ? .timedOut : .notStarted }
        return exitCode == 0 ? .ok : .failed
    }
}

public struct InstallRecord: Codable, Equatable, Sendable {
    public let method: String
    public let startedAt: Date
    public let seconds: Int
    public let exitCode: Int32?
    public let outcome: InstallOutcome
    public let shellVersion: String?

    public init(method: String, startedAt: Date, seconds: Int, exitCode: Int32?, outcome: InstallOutcome, shellVersion: String?) {
        self.method = method
        self.startedAt = startedAt
        self.seconds = seconds
        self.exitCode = exitCode
        self.outcome = outcome
        self.shellVersion = shellVersion
    }
}

public final class SetupTraceStore: @unchecked Sendable {
    public static let shared = SetupTraceStore()

    private let lock = NSLock()
    private var url: URL?
    private var storedLookups: [CLITool: LookupTrace] = [:]
    private var storedInstalls: [CLITool: InstallRecord] = [:]

    public init() {}

    public var lookups: [CLITool: LookupTrace] { lock.lock(); defer { lock.unlock() }; return storedLookups }
    public var installs: [CLITool: InstallRecord] { lock.lock(); defer { lock.unlock() }; return storedInstalls }

    public func load(from url: URL) {
        lock.lock(); defer { lock.unlock() }
        self.url = url
        storedInstalls = [:]
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let records = try? decoder.decode([String: InstallRecord].self, from: data) else { return }
        for (key, record) in records {
            if let tool = CLITool(rawValue: key) { storedInstalls[tool] = record }
        }
    }

    /// Cancelling stops the shell lookup early, so a cancelled trace says nothing about the tool.
    public func recordLookup(_ tool: CLITool, _ trace: LookupTrace) {
        guard !Task.isCancelled else { return }
        lock.lock(); defer { lock.unlock() }
        storedLookups[tool] = trace
    }

    public func recordInstall(_ tool: CLITool, _ record: InstallRecord) {
        lock.lock(); defer { lock.unlock() }
        storedInstalls[tool] = record
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let records = Dictionary(uniqueKeysWithValues: storedInstalls.map { ($0.key.rawValue, $0.value) })
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
