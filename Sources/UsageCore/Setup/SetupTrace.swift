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
}

public struct LookupStep: Equatable, Sendable {
    public let source: String
    public let path: String
    public let check: LookupCheck

    public init(source: String, path: String, check: LookupCheck) {
        self.source = source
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
                           pathLookup: () async -> [String]?) async -> LookupTrace {
        var steps: [LookupStep] = []
        for path in known {
            let result = check(path)
            steps.append(LookupStep(source: "known", path: path, check: result))
            if result == .usable { return LookupTrace(steps: steps, used: path) }
        }
        guard let lines = await pathLookup() else {
            steps.append(LookupStep(source: "PATH", path: "", check: .missing))
            return LookupTrace(steps: steps, used: nil)
        }
        var used: String?
        for line in lines {
            let path = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.isEmpty { continue }
            let result = check(path)
            steps.append(LookupStep(source: "PATH", path: path, check: result))
            if used == nil, result == .usable { used = path }
        }
        return LookupTrace(steps: steps, used: used)
    }
}

public enum InstallOutcome: String, Codable, Sendable {
    case ok
    case failed
    case timedOut = "timed out"
    case notStarted = "did not start"

    public static func from(exitCode: Int32?, output: String, seconds: Int, timeout: Int) -> InstallOutcome {
        if output == InstallText.notStarted { return .notStarted }
        if output == InstallText.timedOut { return .timedOut }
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

    public func recordLookup(_ tool: CLITool, _ trace: LookupTrace) {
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
