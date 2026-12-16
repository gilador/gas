import XCTest
@testable import UsageCore
@testable import UsageEngine

final class ScriptedReader: LineReader, @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [String]

    init(_ lines: [String]) { remaining = lines }

    func readLine() -> String? {
        lock.lock(); defer { lock.unlock() }
        return remaining.isEmpty ? nil : remaining.removeFirst()
    }
}

final class RecordingWriter: LineWriter, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func write(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        stored.append(line)
    }

    var lines: [String] { lock.lock(); defer { lock.unlock() }; return stored }
}

final class BrokenWriter: LineWriter, @unchecked Sendable {
    struct Closed: Error {}
    private let lock = NSLock()
    private var count = 0

    func write(_ line: String) throws {
        lock.lock(); defer { lock.unlock() }
        count += 1
        throw Closed()
    }

    var attempts: Int { lock.lock(); defer { lock.unlock() }; return count }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0

    func increment() { lock.lock(); stored += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return stored }
}

final class StdioLoopTests: XCTestCase {
    private func engine(writer: any LineWriter, onBroken: @escaping @Sendable () -> Void = {}) -> Engine {
        let clock = TestClock()
        let folder = temporaryDirectory()
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        return Engine(EngineDependencies(providers: [claude], store: SnapshotStore(containerURL: folder),
                                         settings: SettingsStore(fileURL: folder.appendingPathComponent("settings.json"),
                                                                 providers: EnginePlatform.windows.providers),
                                         alertStore: nil, clock: clock.closure, sink: LineSink(writer: writer, onBroken: onBroken),
                                         appVersion: "1.2.3", platform: .windows))
    }

    private func types(_ lines: [String]) -> [String] {
        lines.compactMap { line in
            (try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)))?["type"]?.stringValue
        }
    }

    func testGarbageIsIgnoredAndEndOfInputEndsTheLoop() async {
        let writer = RecordingWriter()
        let reader = ScriptedReader(["garbage", "", "   ", "{\"type\":", #"{"type":"refresh"}"#, "\u{FEFF}???",
                                     #"{"type":"menuOpened"}"#, #"{"type":"copyDiagnostics"}"# + "\r"])
        await StdioLoop.run(engine: engine(writer: writer), reader: reader, pollInterval: 0.05)
        let lines = writer.lines
        XCTAssertEqual(types(lines).first, "hello")
        XCTAssertEqual(types(lines).count, lines.count, "every line is one JSON message")
        XCTAssertTrue(types(lines).contains("state"))
        XCTAssertTrue(types(lines).contains("diagnostics"))
        XCTAssertFalse(lines.contains { $0.contains("\n") })
    }

    func testQuitEndsTheLoopBeforeLaterLines() async {
        let writer = RecordingWriter()
        let reader = ScriptedReader([#"{"type":"quit"}"#, #"{"type":"copyDiagnostics"}"#])
        await StdioLoop.run(engine: engine(writer: writer), reader: reader, pollInterval: 0.05)
        XCTAssertEqual(types(writer.lines).first, "hello")
        XCTAssertFalse(types(writer.lines).contains("diagnostics"))
    }

    func testABrokenOutputIsReportedOnceAndLaterLinesAreDropped() async {
        let writer = BrokenWriter()
        let broken = Counter()
        let reader = ScriptedReader([#"{"type":"refresh"}"#, #"{"type":"copyDiagnostics"}"#, #"{"type":"menuOpened"}"#])
        await StdioLoop.run(engine: engine(writer: writer, onBroken: { broken.increment() }), reader: reader, pollInterval: 0.05)
        XCTAssertEqual(broken.value, 1)
        XCTAssertEqual(writer.attempts, 1)
    }

    #if os(Windows)
    func testWritingToAClosedPipeFailsAtOnce() throws {
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        let writer = StandardOutputWriter(handle: pipe.fileHandleForWriting)
        let started = Date()
        XCTAssertThrowsError(try writer.write(#"{"type":"state"}"#))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
    #endif
}
