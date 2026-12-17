import Foundation
import XCTest
@testable import UsageCore
@testable import UsageEngine
#if os(Windows)
import WinSDK
#endif

/// A save that fails while `failing` is on, or for its first `failures` tries; counts every try.
final class FlakyDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private var always: Bool
    private var tries: [String] = []
    private var waits: [TimeInterval] = []

    init(failures: Int = 0, failing: Bool = false) {
        remaining = failures
        always = failing
    }

    var failing: Bool {
        get { lock.lock(); defer { lock.unlock() }; return always }
        set { lock.lock(); defer { lock.unlock() }; always = newValue }
    }

    var attempts: [String] { lock.lock(); defer { lock.unlock() }; return tries }
    var pauses: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return waits }

    func attempts(_ name: String) -> Int { attempts.filter { $0 == name }.count }

    var writer: FileWriter {
        FileWriter(pause: { [self] seconds in
            lock.lock(); defer { lock.unlock() }
            waits.append(seconds)
        }, attempt: { [self] url, save in
            lock.lock()
            tries.append(url.lastPathComponent)
            let fail = always || remaining > 0
            if remaining > 0 { remaining -= 1 }
            lock.unlock()
            if fail { throw CocoaError(.fileWriteNoPermission) }
            try save()
        })
    }
}

/// The log lines written after it was made.
struct LogWindow {
    private let marker = "log window \(UInt32.random(in: .min ... .max)) opened"

    init() { UsageLog.note(marker) }

    var lines: [String] {
        let all = UsageLog.recentLines()
        guard let start = all.lastIndex(where: { $0.contains(marker) }) else { return all }
        return Array(all[all.index(after: start)...])
    }

    func count(_ text: String) -> Int { lines.filter { $0.contains(text) }.count }
}

func leftovers(_ folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(".dat.nosync") }.sorted()
}

final class FileWriterTests: XCTestCase {
    private func settings(_ folder: URL, _ disk: FlakyDisk) -> SettingsStore {
        SettingsStore(fileURL: folder.appendingPathComponent("settings.json"), providers: EnginePlatform.windows.providers,
                      writer: disk.writer)
    }

    func testASaveThatFailsAFewTimesIsTriedAgainAndLands() {
        let folder = temporaryDirectory()
        let disk = FlakyDisk(failures: 2)
        let log = LogWindow()
        var store = settings(folder, disk)
        XCTAssertEqual(store.set("warningThreshold", .number(70)), .changed)
        XCTAssertEqual(disk.attempts("settings.json"), 3)
        XCTAssertEqual(disk.pauses.count, 2)
        XCTAssertFalse(store.needsSave)
        XCTAssertEqual(SettingsStore(fileURL: folder.appendingPathComponent("settings.json"),
                                     providers: EnginePlatform.windows.providers).warningThreshold, 70)
        XCTAssertEqual(log.count("could not save"), 0)
    }

    func testTheRetriesAreFiveTriesOverAboutASecond() {
        let writer = FileWriter()
        XCTAssertEqual(writer.waits.count + 1, 5)
        XCTAssertEqual(writer.waits.reduce(0, +), 1, accuracy: 0.25)
    }

    func testSettingsThatCannotBeSavedStayInMemoryAndAreSavedLater() throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("settings.json")
        let disk = FlakyDisk(failing: true)
        let log = LogWindow()
        var store = settings(folder, disk)
        XCTAssertEqual(store.set("warningThreshold", .number(70)), .changed)
        XCTAssertEqual(disk.attempts("settings.json"), 5)
        XCTAssertTrue(store.needsSave)
        XCTAssertEqual(store.warningThreshold, 70)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        store.set("usageDisplay", .string("used"))
        store.retrySave()
        XCTAssertTrue(store.needsSave)
        XCTAssertEqual(log.count("engine could not save settings"), 1)
        disk.failing = false
        store.retrySave()
        XCTAssertFalse(store.needsSave)
        let saved = SettingsStore(fileURL: url, providers: EnginePlatform.windows.providers)
        XCTAssertEqual(saved.warningThreshold, 70)
        XCTAssertEqual(saved.usageDisplay, .used)
        XCTAssertEqual(log.count("engine saved settings"), 1)
        let tries = disk.attempts.count
        store.retrySave()
        XCTAssertEqual(disk.attempts.count, tries)
        disk.failing = true
        store.set("warningThreshold", .number(75))
        XCTAssertEqual(log.count("engine could not save settings"), 2)
    }

    func testAnAlertStateThatCannotBeSavedReportsIt() {
        let folder = temporaryDirectory()
        let disk = FlakyDisk(failing: true)
        let store = AlertStateStore(fileURL: folder.appendingPathComponent("alert_state.json"), writer: disk.writer)
        XCTAssertFalse(store.save(NotificationState(fired: ["claude#session#warning": 1000])))
        disk.failing = false
        XCTAssertTrue(store.save(NotificationState(fired: ["claude#session#warning": 1000])))
        XCTAssertEqual(store.load().fired["claude#session#warning"], 1000)
    }

    func testTheEngineSavesWhatFailedOnALaterTick() async throws {
        let clock = TestClock()
        let disk = FlakyDisk(failing: true)
        let claude = ScriptedProvider(.claude, clock: clock, limits: [("session", "Session", 90)])
        let openai = ScriptedProvider(.openai, clock: clock, limits: [("weekly", "Weekly", 10)])
        let log = LogWindow()
        let harness = EngineHarness(providers: [claude, openai], clock: clock, writer: disk.writer)
        await harness.start()
        await harness.send(.setSetting(key: "setupShown", value: .bool(true)))
        let folder = harness.folder
        for name in ["settings.json", "alert_state.json", "usage_board.json", "usage_history.json"] {
            XCTAssertGreaterThan(disk.attempts(name), 0, name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), name)
        }
        await harness.advance(1)
        await harness.advance(Engine.saveRetry)
        XCTAssertEqual(log.count("engine could not save settings"), 1)
        XCTAssertEqual(log.count("engine could not save alert state"), 1)
        XCTAssertEqual(log.count("engine could not save usage board"), 1)
        XCTAssertEqual(log.count("engine could not save usage history"), 1)
        XCTAssertEqual(harness.sink.lastState?.settings["setupShown"], .bool(true))

        let tries = disk.attempts("settings.json")
        await harness.advance(1)
        XCTAssertEqual(disk.attempts("settings.json"), tries, "a retry waits for its interval")

        disk.failing = false
        await harness.advance(Engine.saveRetry)
        for name in ["settings.json", "alert_state.json", "usage_board.json", "usage_history.json"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), name)
        }
        XCTAssertEqual(SettingsStore(fileURL: folder.appendingPathComponent("settings.json"),
                                     providers: EnginePlatform.windows.providers).bool("setupShown"), true)
        XCTAssertNotNil(SnapshotStore(containerURL: folder).load()?.snapshot(for: .claude))
        for label in ["settings", "alert state", "usage board", "usage history"] {
            XCTAssertEqual(log.count("engine saved \(label)"), 1, label)
        }
        let after = disk.attempts.count
        await harness.advance(Engine.saveRetry)
        XCTAssertEqual(disk.attempts.count, after)
    }

    func testLeftoverTemporaryFilesAreRemovedAtStartup() throws {
        let folder = temporaryDirectory()
        let fm = FileManager.default
        let demo = folder.appendingPathComponent("demo", isDirectory: true)
        let signIn = folder.appendingPathComponent("sign-in", isDirectory: true)
        let tempFolder = folder.appendingPathComponent(".dat.nosyncfolder", isDirectory: true)
        for sub in [demo, signIn, tempFolder] { try fm.createDirectory(at: sub, withIntermediateDirectories: true) }
        for file in [folder.appendingPathComponent(".dat.nosync123.abc"), folder.appendingPathComponent("dat.nosync.keep"),
                     demo.appendingPathComponent(".dat.nosync9.x"), signIn.appendingPathComponent(".dat.nosync1.a"),
                     tempFolder.appendingPathComponent("inside")] {
            try Data("{}".utf8).write(to: file)
        }
        _ = EngineBootstrap.make(options: EngineOptions(stateDirectory: folder, appVersion: "1", demo: true),
                                 environment: [:], sink: RecordingSink(), platform: .windows)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(),
                       [".dat.nosyncfolder", "dat.nosync.keep", "demo", "sign-in"])
        XCTAssertEqual(leftovers(demo), [])
        XCTAssertEqual(leftovers(signIn), [".dat.nosync1.a"])
        XCTAssertTrue(fm.fileExists(atPath: tempFolder.appendingPathComponent("inside").path))
    }

    func testCleanupDoesNotFollowALinkedFolder() throws {
        let folder = temporaryDirectory()
        let outside = temporaryDirectory()
        try Data("{}".utf8).write(to: outside.appendingPathComponent(".dat.nosync5.b"))
        let link = folder.appendingPathComponent("demo")
        #if os(Windows)
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ComSpec"] ?? #"C:\Windows\System32\cmd.exe"#)
        mklink.arguments = ["/c", "mklink", "/J", link.path.replacingOccurrences(of: "/", with: "\\"),
                            outside.path.replacingOccurrences(of: "/", with: "\\")]
        mklink.standardOutput = FileHandle.nullDevice
        try mklink.run()
        mklink.waitUntilExit()
        XCTAssertEqual(mklink.terminationStatus, 0)
        #else
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #endif
        XCTAssertEqual(leftovers(link), [".dat.nosync5.b"])
        StateFolder.removeLeftovers(in: link)
        XCTAssertEqual(leftovers(outside), [".dat.nosync5.b"])
    }

    #if os(Windows)
    func testASaveLandsWhenWindowsRefusesTheRenameForAMoment() throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: url)
        let handle = url.path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        XCTAssertNotEqual(handle, INVALID_HANDLE_VALUE)
        let raw = Int(bitPattern: handle)
        let released = expectation(description: "released")
        Thread {
            Thread.sleep(forTimeInterval: 0.3)
            CloseHandle(HANDLE(bitPattern: raw))
            released.fulfill()
        }.start()
        var store = SettingsStore(fileURL: url, providers: EnginePlatform.windows.providers)
        let started = Date()
        XCTAssertEqual(store.set("warningThreshold", .number(70)), .changed)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.25, "the first try should have been refused")
        XCTAssertFalse(store.needsSave)
        wait(for: [released], timeout: 5)
        XCTAssertEqual(SettingsStore(fileURL: url, providers: EnginePlatform.windows.providers).warningThreshold, 70)
        XCTAssertEqual(leftovers(folder), [])
    }
    #endif
}
