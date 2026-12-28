import XCTest
@testable import UsageCore
@testable import UsageEngine

final class StubReleaseSource: ReleaseSource, @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<ReleaseInfo, Error>
    private var count = 0

    init(_ result: Result<ReleaseInfo, Error>) { self.result = result }

    func answer(_ result: Result<ReleaseInfo, Error>) {
        lock.lock(); defer { lock.unlock() }
        self.result = result
    }

    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }

    func latest() async throws -> ReleaseInfo {
        lock.lock()
        count += 1
        let result = self.result
        lock.unlock()
        return try result.get()
    }
}

final class UpdateNetwork: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [URL: Result<Data, Error>] = [:]
    private var requested: [URL] = []

    func answer(_ url: URL, _ result: Result<Data, Error>) {
        lock.lock(); defer { lock.unlock() }
        answers[url] = result
    }

    var calls: [URL] { lock.lock(); defer { lock.unlock() }; return requested }

    var fetch: UpdateDownloader.Fetch {
        { [self] url in
            lock.lock()
            requested.append(url)
            let answer = answers[url]
            lock.unlock()
            guard let answer else { throw URLError(.fileDoesNotExist) }
            return try answer.get()
        }
    }
}

final class InstallerRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [URL] = []
    private var contents: [Data?] = []
    var result = true

    var launched: [URL] { lock.lock(); defer { lock.unlock() }; return files }
    var contentsAtLaunch: [Data?] { lock.lock(); defer { lock.unlock() }; return contents }

    var launch: @Sendable (URL) -> Bool {
        { [self] file in
            lock.lock(); defer { lock.unlock() }
            files.append(file)
            contents.append(try? Data(contentsOf: file))
            return result
        }
    }
}

func windowsRelease(_ version: String) -> ReleaseInfo {
    let installer = ReleaseClient.downloadPrefix + "v\(version)/gas-\(version)-windows-x64.exe"
    return ReleaseInfo(version: AppVersion(version)!,
                       pageURL: URL(string: "https://github.com/gilador/gas/releases/tag/v\(version)")!,
                       pkgURL: URL(string: installer)!, checksumURL: URL(string: installer + ".sha256")!)
}

final class UpdateTests: XCTestCase {
    private let installer = Data("installer bytes".utf8)
    private let digest = "e34210a6de4f653edf588301431c3d69a633638cbf587345cc50a7fed9f38f4c"

    private struct Rig {
        let harness: EngineHarness
        let source: StubReleaseSource
        let network: UpdateNetwork
        let installer: InstallerRecorder

        var update: UpdateState? { harness.sink.lastState?.update }
        var updatesFolder: URL { harness.folder.appendingPathComponent("updates", isDirectory: true) }
    }

    private func rig(_ result: Result<ReleaseInfo, Error> = .success(windowsRelease("1.3.0")), folder: URL = temporaryDirectory(),
                     initialPhase: UpdatePhase = .idle,
                     configure: @escaping (inout SettingsStore) -> Void = { $0.set(SettingKey.setupShown, .bool(true)) }) -> Rig {
        let clock = TestClock()
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        let source = StubReleaseSource(result)
        let network = UpdateNetwork()
        let recorder = InstallerRecorder()
        let services = UpdateServices(source: source, fetch: network.fetch, launch: recorder.launch, initialPhase: initialPhase)
        let harness = EngineHarness(providers: [claude], clock: clock, folder: folder, updates: services) {
            configure(&$0)
            $0.markWhatsNewSeen(WhatsNewNotes.revision)
        }
        return Rig(harness: harness, source: source, network: network, installer: recorder)
    }

    private func serve(_ rig: Rig, _ release: ReleaseInfo, installer: Data? = nil, checksum: String? = nil) {
        let name = release.pkgURL.lastPathComponent
        rig.network.answer(release.checksumURL, .success(Data((checksum ?? "\(digest)  \(name)\n").utf8)))
        rig.network.answer(release.pkgURL, .success(installer ?? self.installer))
    }

    private func storedSettings(_ folder: URL) -> JSONValue? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("settings.json")) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    // MARK: timing

    func testTheFirstCheckIsAMinuteAfterStartThenEverySixHours() async {
        let rig = rig(.success(windowsRelease("1.2.3")))
        await rig.harness.start()
        XCTAssertEqual(rig.source.calls, 0)
        await rig.harness.advance(59)
        XCTAssertEqual(rig.source.calls, 0)
        await rig.harness.advance(1)
        XCTAssertEqual(rig.source.calls, 1)
        await rig.harness.advance(6 * 3600 - 61)
        XCTAssertEqual(rig.source.calls, 1)
        await rig.harness.advance(1)
        XCTAssertEqual(rig.source.calls, 2)
        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.source.calls, 3)
    }

    func testALongSleepGivesOneCheckNotOnePerMissedPeriod() async {
        let rig = rig(.success(windowsRelease("1.2.3")))
        await rig.harness.start()
        await rig.harness.advance(60)
        await rig.harness.advance(3 * 86_400)
        XCTAssertEqual(rig.source.calls, 2)
        await rig.harness.advance(60)
        XCTAssertEqual(rig.source.calls, 2)
    }

    func testAutomaticChecksFollowTheSettingButAManualCheckAlwaysRuns() async {
        let rig = rig { $0.set(SettingKey.checkForUpdates, .bool(false)) }
        await rig.harness.start()
        await rig.harness.advance(60)
        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.source.calls, 0)
        XCTAssertEqual(rig.update?.phase, .idle)

        await rig.harness.send(.update(.check))
        XCTAssertEqual(rig.source.calls, 1)
        XCTAssertEqual(rig.update?.phase, .available)

        await rig.harness.send(.setSetting(key: SettingKey.checkForUpdates, value: .bool(true)))
        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.source.calls, 2)
    }

    // MARK: phases and texts

    func testIdleShowsTheVersionAndNoDot() async {
        let rig = rig()
        await rig.harness.start()
        let update = rig.update
        XCTAssertEqual(update?.phase, .idle)
        XCTAssertNil(update?.version)
        XCTAssertEqual(update?.dot, false)
        XCTAssertNil(update?.banner)
        XCTAssertEqual(update?.statusText, "Version 1.2.3")
        XCTAssertEqual(update?.checkLabel, "Check for updates")
        XCTAssertEqual(update?.checkEnabled, true)
        XCTAssertNil(update?.installLabel)
        XCTAssertEqual(update?.releasePageUrl, "https://github.com/gilador/gas/releases/latest")
        XCTAssertEqual(rig.harness.sink.lastState?.tray.dot, false)
    }

    func testANewerReleaseIsOfferedWithTheMacBannerAndTheDot() async {
        let rig = rig()
        await rig.harness.start()
        await rig.harness.advance(60)
        let update = rig.update
        XCTAssertEqual(update?.phase, .available)
        XCTAssertEqual(update?.version, "1.3.0")
        XCTAssertEqual(update?.dot, true)
        XCTAssertEqual(update?.banner, UpdateBanner(text: "gas 1.3.0 is available", tone: .normal, busy: false, buttons: [
            UpdateButton(id: "later", label: "Later", style: .secondary),
            UpdateButton(id: "install", label: "Update", style: .primary)
        ]))
        XCTAssertEqual(update?.statusText, "gas 1.3.0 is available")
        XCTAssertEqual(update?.installLabel, "Update available")
        XCTAssertEqual(rig.harness.sink.lastState?.tray.dot, true)
    }

    func testTheTrayDotIsUpdateOrWhatsNew() async {
        let rig = rig { $0.set(SettingKey.setupShown, .bool(true)) }
        await rig.harness.start()
        XCTAssertEqual(rig.harness.sink.lastState?.tray.dot, false)
        await rig.harness.send(.update(.check))
        XCTAssertEqual(rig.harness.sink.lastState?.whatsNew.unseen, false)
        XCTAssertEqual(rig.harness.sink.lastState?.tray.dot, true)
        await rig.harness.send(.update(.later))
        XCTAssertEqual(rig.harness.sink.lastState?.tray.dot, false)
    }

    func testAnAutomaticCheckThatFindsNothingStaysQuiet() async {
        let rig = rig(.success(windowsRelease("1.2.3")))
        await rig.harness.start()
        await rig.harness.advance(60)
        XCTAssertEqual(rig.update?.phase, .idle)
        XCTAssertEqual(rig.update?.statusText, "Version 1.2.3")
    }

    func testAManualCheckShowsCheckingThenUpToDate() async {
        let rig = rig(.success(windowsRelease("1.2.3")))
        await rig.harness.start()
        rig.harness.sink.clear()
        await rig.harness.send(.update(.check))
        let phases = rig.harness.sink.states.map(\.update.phase)
        XCTAssertTrue(phases.contains(.checking))
        let checking = rig.harness.sink.states.first { $0.update.phase == .checking }?.update
        XCTAssertEqual(checking?.statusText, "Checking…")
        XCTAssertEqual(checking?.checkEnabled, false)
        XCTAssertEqual(checking?.dot, false)
        XCTAssertEqual(rig.update?.phase, .upToDate)
        XCTAssertEqual(rig.update?.statusText, "Up to date (1.2.3)")
        XCTAssertEqual(rig.update?.dot, false)
    }

    func testAnOlderReleaseIsNotOffered() async {
        let rig = rig(.success(windowsRelease("1.2.2")))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        XCTAssertEqual(rig.update?.phase, .upToDate)
    }

    func testAReleaseWithoutWindowsFilesMeansNoUpdate() async {
        let rig = rig(.failure(ReleaseCheckError.noUsableRelease))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        XCTAssertEqual(rig.update?.phase, .upToDate)
        await rig.harness.advance(60)
        XCTAssertEqual(rig.update?.phase, .idle)
    }

    func testAFailedManualCheckSaysWhyWithAFixedText() async {
        let cases: [(Error, String)] = [
            (ReleaseCheckError.http(403), "Couldn't check: GitHub answered HTTP 403"),
            (ReleaseCheckError.busy(until: nil), "GitHub is busy, try again later"),
            (ReleaseCheckError.unreadable, "Couldn't check: GitHub's answer could not be read"),
            (URLError(.notConnectedToInternet), "Couldn't check: GitHub could not be reached")
        ]
        for (error, text) in cases {
            let rig = rig(.failure(error))
            await rig.harness.start()
            await rig.harness.send(.update(.check))
            XCTAssertEqual(rig.update?.phase, .checkFailed)
            XCTAssertEqual(rig.update?.statusText, text)
            XCTAssertEqual(rig.update?.dot, false)
            XCTAssertNil(rig.update?.banner)
        }
    }

    func testABusyGitHubSaysWhenToTryAgain() async throws {
        let until = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-25T17:35:43Z"))
        let rig = rig(.failure(ReleaseCheckError.busy(until: until)))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        XCTAssertEqual(rig.update?.phase, .checkFailed)
        XCTAssertEqual(rig.update?.statusText, "GitHub is busy, try again at 5:36pm")
        XCTAssertEqual(rig.update?.checkEnabled, true)
    }

    func testAFailedAutomaticCheckKeepsThePhaseAndWaitsForTheNextPeriod() async {
        let rig = rig()
        await rig.harness.start()
        await rig.harness.advance(60)
        XCTAssertEqual(rig.update?.phase, .available)
        rig.source.answer(.failure(ReleaseCheckError.http(429)))
        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.update?.phase, .available)
        XCTAssertEqual(rig.source.calls, 2)
        await rig.harness.advance(3600)
        XCTAssertEqual(rig.source.calls, 2)
    }

    func testANewerAutomaticFindingReplacesAnOlderOne() async {
        let rig = rig()
        await rig.harness.start()
        await rig.harness.advance(60)
        rig.source.answer(.success(windowsRelease("1.4.0")))
        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.update?.version, "1.4.0")
    }

    func testADevBuildNeverChecks() async {
        let clock = TestClock()
        let source = StubReleaseSource(.success(windowsRelease("1.3.0")))
        let folder = temporaryDirectory()
        let settings = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"), providers: [.claude])
        let engine = Engine(EngineDependencies(providers: [], store: nil, settings: settings, alertStore: nil,
                                               clock: clock.closure, sink: RecordingSink(), appVersion: "dev",
                                               updates: UpdateServices(source: source, fetch: { _ in Data() }, launch: { _ in false })))
        await engine.start()
        clock.advance(60)
        await engine.poll()
        await engine.handle(.update(.check))
        await engine.waitForIdle()
        XCTAssertEqual(source.calls, 0)
        let state = await engine.currentState()
        XCTAssertEqual(state.update.statusText, "Version dev")
    }

    // MARK: later

    func testLaterSkipsThatVersionUntilANewerOneButAManualCheckStillOffersIt() async {
        let folder = temporaryDirectory()
        let rig = rig(folder: folder)
        await rig.harness.start()
        await rig.harness.advance(60)
        await rig.harness.send(.update(.later))
        XCTAssertEqual(rig.update?.phase, .idle)
        XCTAssertEqual(rig.update?.dot, false)
        XCTAssertEqual(storedSettings(folder)?[UpdateSettings.skippedKey], .string("1.3.0"))

        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.update?.phase, .idle)

        await rig.harness.send(.update(.check))
        XCTAssertEqual(rig.update?.phase, .available)
        await rig.harness.send(.update(.later))

        rig.source.answer(.success(windowsRelease("1.3.1")))
        await rig.harness.advance(6 * 3600)
        XCTAssertEqual(rig.update?.phase, .available)
        XCTAssertEqual(rig.update?.version, "1.3.1")
    }

    func testTheSkippedVersionLastsAcrossARestartAndSetSettingCannotChangeIt() async {
        let folder = temporaryDirectory()
        let first = rig(folder: folder)
        await first.harness.start()
        await first.harness.send(.update(.check))
        await first.harness.send(.update(.later))
        await first.harness.send(.setSetting(key: UpdateSettings.skippedKey, value: .string("0.1")))
        XCTAssertEqual(storedSettings(folder)?[UpdateSettings.skippedKey], .string("1.3.0"))
        XCTAssertNil(first.harness.sink.lastState?.settings[UpdateSettings.skippedKey])

        let second = rig(folder: folder)
        await second.harness.start()
        await second.harness.advance(60)
        XCTAssertEqual(second.source.calls, 1)
        XCTAssertEqual(second.update?.phase, .idle)
    }

    func testLaterOnlyActsOnAnOffer() async {
        let rig = rig(.success(windowsRelease("1.2.3")))
        await rig.harness.start()
        await rig.harness.send(.update(.later))
        XCTAssertNil(storedSettings(rig.harness.folder)?[UpdateSettings.skippedKey])
    }

    // MARK: install

    func testInstallDownloadsChecksAndStartsTheInstallerFromThePrivateUpdatesFolder() async {
        let rig = rig()
        let release = windowsRelease("1.3.0")
        serve(rig, release)
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        rig.harness.sink.clear()
        await rig.harness.send(.update(.install))

        let downloading = rig.harness.sink.states.first { $0.update.phase == .downloading }?.update
        XCTAssertEqual(downloading?.banner, UpdateBanner(text: "Downloading gas 1.3.0…", tone: .normal, busy: true, buttons: []))
        XCTAssertEqual(downloading?.statusText, "Downloading…")
        XCTAssertEqual(downloading?.checkEnabled, false)
        XCTAssertEqual(downloading?.dot, true)

        XCTAssertEqual(rig.network.calls, [release.checksumURL, release.pkgURL])
        let expected = rig.updatesFolder.appendingPathComponent("gas-1.3.0-windows-x64.exe")
        XCTAssertEqual(rig.installer.launched.map(\.standardizedFileURL), [expected.standardizedFileURL])
        XCTAssertEqual(rig.installer.contentsAtLaunch, [installer])

        let update = rig.update
        XCTAssertEqual(update?.phase, .installing)
        XCTAssertEqual(update?.version, "1.3.0")
        XCTAssertEqual(update?.banner, UpdateBanner(text: "Installing gas 1.3.0… gas will restart.", tone: .normal, busy: true, buttons: []))
        XCTAssertEqual(update?.statusText, "Installing…")
        XCTAssertEqual(update?.checkEnabled, false)
        XCTAssertEqual(update?.dot, true)
    }

    func testAMismatchedInstallerIsNeverSavedOrRun() async {
        let rig = rig()
        serve(rig, windowsRelease("1.3.0"), installer: Data("tampered".utf8))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.installer.launched, [])
        XCTAssertEqual(rig.update?.phase, .failed)
        XCTAssertEqual(rig.update?.version, "1.3.0")
        XCTAssertEqual(rig.update?.banner, UpdateBanner(text: "Update failed: the checksum does not match", tone: .warning,
                                                       busy: false, buttons: [
            UpdateButton(id: "openReleasePage", label: "Open release page", style: .secondary),
            UpdateButton(id: "install", label: "Try again", style: .primary)
        ]))
        XCTAssertEqual(rig.update?.statusText, "Update failed: the checksum does not match")
        XCTAssertEqual(rig.update?.dot, true)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: rig.updatesFolder.path)) ?? [], [])
    }

    func testAnInstallerURLNamingAnotherFileIsNeverSavedOrRun() async {
        let base = ReleaseClient.downloadPrefix + "v1.3.0/"
        let evil = ReleaseInfo(version: AppVersion("1.3.0")!, pageURL: windowsRelease("1.3.0").pageURL,
                               pkgURL: URL(string: base + "..%2F..%2Fevil.exe")!, checksumURL: URL(string: base + "..%2F..%2Fevil.exe.sha256")!)
        let rig = rig(.success(evil))
        serve(rig, evil)
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.installer.launched, [])
        XCTAssertEqual(rig.network.calls, [])
        XCTAssertEqual(rig.update?.statusText, "Update failed: the download did not finish")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: rig.updatesFolder.path)) ?? [], [])
        let escaped = rig.updatesFolder.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("evil.exe")
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path))
    }

    func testEachDownloadFailureHasAFixedText() async {
        let release = windowsRelease("1.3.0")
        let cases: [(installer: Data?, checksum: String?, text: String)] = [
            (nil, "\(digest)  gas-1.3.0-windows-x64.exe", "Update failed: the download did not finish"),
            (installer, "not a checksum", "Update failed: the release has no checksum"),
            (installer, "\(digest)  gas-1.3.0.pkg", "Update failed: the release has no checksum")
        ]
        for item in cases {
            let rig = rig()
            rig.network.answer(release.checksumURL, .success(Data(item.checksum!.utf8)))
            if let data = item.installer {
                rig.network.answer(release.pkgURL, .success(data))
            } else {
                rig.network.answer(release.pkgURL, .failure(URLError(.networkConnectionLost)))
            }
            await rig.harness.start()
            await rig.harness.send(.update(.check))
            await rig.harness.send(.update(.install))
            XCTAssertEqual(rig.update?.statusText, item.text)
            XCTAssertEqual(rig.installer.launched, [])
        }
    }

    func testTryAgainAfterAFailureInstalls() async {
        let rig = rig()
        let release = windowsRelease("1.3.0")
        rig.network.answer(release.checksumURL, .failure(URLError(.timedOut)))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.update?.phase, .failed)
        serve(rig, release)
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.update?.phase, .installing)
        XCTAssertEqual(rig.installer.launched.count, 1)
    }

    func testAnInstallerThatDoesNotStartIsAFailure() async {
        let rig = rig()
        rig.installer.result = false
        serve(rig, windowsRelease("1.3.0"))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.update?.phase, .failed)
        XCTAssertEqual(rig.update?.statusText, "Update failed: the installer did not start")
    }

    func testAnInstallerThatNeverClosesGasBecomesAFailureAfterTenMinutes() async {
        let rig = rig()
        serve(rig, windowsRelease("1.3.0"))
        await rig.harness.start()
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        await rig.harness.advance(599)
        XCTAssertEqual(rig.update?.phase, .installing)
        await rig.harness.advance(1)
        XCTAssertEqual(rig.update?.phase, .failed)
        XCTAssertEqual(rig.update?.statusText, "Update failed: the installer did not finish")
    }

    func testCommandsThatDoNotFitThePhaseAreIgnored() async {
        let rig = rig()
        serve(rig, windowsRelease("1.3.0"))
        await rig.harness.start()
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.network.calls, [])
        XCTAssertEqual(rig.update?.phase, .idle)

        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        let calls = rig.source.calls
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.later))
        await rig.harness.send(.update(.install))
        XCTAssertEqual(rig.source.calls, calls)
        XCTAssertEqual(rig.update?.phase, .installing)
        XCTAssertEqual(rig.installer.launched.count, 1)
        XCTAssertNil(storedSettings(rig.harness.folder)?[UpdateSettings.skippedKey])
    }

    func testOldDownloadsAreRemovedAtStartAndBeforeADownload() async throws {
        let folder = temporaryDirectory()
        let updates = folder.appendingPathComponent("updates", isDirectory: true)
        try FileManager.default.createDirectory(at: updates, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: updates.appendingPathComponent("gas-1.0.0-windows-x64.exe"))
        let rig = rig(folder: folder)
        await rig.harness.start()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: updates.path), [])

        try Data("old".utf8).write(to: updates.appendingPathComponent("gas-1.1.0-windows-x64.exe"))
        serve(rig, windowsRelease("1.3.0"))
        await rig.harness.send(.update(.check))
        await rig.harness.send(.update(.install))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: updates.path), ["gas-1.3.0-windows-x64.exe"])
    }

    // MARK: protocol and debug

    func testTheCommandDecodesAndEncodes() {
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"update","action":"check"}"#), .update(.check))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"update","action":"install"}"#), .update(.install))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"update","action":"later"}"#), .update(.later))
        XCTAssertNil(MessageCodec.decodeInbound(#"{"type":"update"}"#))
        XCTAssertNil(MessageCodec.decodeInbound(#"{"type":"update","action":"run","file":"C:\\x.exe"}"#))
        for action in [UpdateAction.check, .install, .later] {
            XCTAssertEqual(MessageCodec.decodeInbound(MessageCodec.encodeInbound(.update(action))), .update(action))
        }
    }

    func testTheDebugReleaseWorksOnlyInDebugBuilds() {
        XCTAssertNil(UpdateServices.debugRelease(environment: ["GAS_DEBUG_UPDATE": "9.9.9"], isDebug: false))
        XCTAssertNil(UpdateServices.debugRelease(environment: [:], isDebug: true))
        XCTAssertNil(UpdateServices.debugRelease(environment: ["GAS_DEBUG_UPDATE": "soon"], isDebug: true))
        XCTAssertNil(UpdateServices.debugRelease(environment: ["GAS_DEBUG_UPDATE": "9.9.9:exploded"], isDebug: true))
        let plain = UpdateServices.debugRelease(environment: ["GAS_DEBUG_UPDATE": "9.9.9"], isDebug: true)
        XCTAssertEqual(plain?.release.version, AppVersion("9.9.9"))
        XCTAssertEqual(plain?.release.pkgURL.lastPathComponent, "gas-9.9.9-windows-x64.exe")
        XCTAssertEqual(plain?.phase, .idle)
        for (name, phase) in [("available", UpdatePhase.available(windowsRelease("9.9.9"))),
                              ("downloading", .downloading(windowsRelease("9.9.9"))),
                              ("failed", .failed(windowsRelease("9.9.9"), .download))] {
            XCTAssertEqual(UpdateServices.debugRelease(environment: ["GAS_DEBUG_UPDATE": "9.9.9:\(name)"], isDebug: true)?.phase,
                           phase, name)
        }
    }

    func testTheDebugServicesNeverTouchTheNetworkOrRunAnything() async throws {
        let services = try XCTUnwrap(UpdateServices.debug(environment: ["GAS_DEBUG_UPDATE": "9.9.9"], isDebug: true))
        let release = try await services.source.latest()
        XCTAssertEqual(release.version, AppVersion("9.9.9"))
        do {
            _ = try await services.fetch(release.checksumURL)
            XCTFail("the debug fetch must fail")
        } catch {}
        XCTAssertFalse(services.launch(URL(fileURLWithPath: "C:/Windows/System32/notepad.exe")))
        XCTAssertNil(UpdateServices.debug(environment: ["GAS_DEBUG_UPDATE": "9.9.9"], isDebug: false))
    }

    func testDemoModeFindsNoReleaseAndAReleaseEngineIgnoresTheDebugRelease() async {
        let demo = EngineOptions(stateDirectory: temporaryDirectory(), appVersion: "1.2.3", demo: true)
        let services = EngineBootstrap.updateServices(options: demo, environment: [:], isDebug: true)
        do {
            _ = try await services.source.latest()
            XCTFail("demo mode must find no release")
        } catch {
            XCTAssertEqual(error as? ReleaseCheckError, .noUsableRelease)
        }
        let release = EngineBootstrap.updateServices(options: demo, environment: ["GAS_DEBUG_UPDATE": "9.9.9:available"], isDebug: false)
        XCTAssertEqual(release.initialPhase, .idle)
        XCTAssertNil(release.fallbackInstalled)
        let debug = EngineBootstrap.updateServices(options: demo, environment: ["GAS_DEBUG_UPDATE": "9.9.9:available"], isDebug: true)
        XCTAssertEqual(debug.initialPhase.release?.version, AppVersion("9.9.9"))
    }

    func testAPinnedPhaseShowsAtStart() async {
        let rig = rig(initialPhase: .failed(windowsRelease("9.9.9"), .download))
        await rig.harness.start()
        XCTAssertEqual(rig.update?.phase, .failed)
        XCTAssertEqual(rig.update?.version, "9.9.9")
        XCTAssertEqual(rig.harness.sink.states.first?.update.phase, .failed)
    }

    func testTheLiveFetchOnlyTakesTheReposReleaseDownloads() async {
        for url in ["https://example.com/gas-1.3.0-windows-x64.exe",
                    "http://github.com/gilador/gas/releases/download/v1.3.0/gas-1.3.0-windows-x64.exe",
                    "https://github.com/someone/gas/releases/download/v1.3.0/gas-1.3.0-windows-x64.exe"] {
            do {
                _ = try await UpdateFetch.live()(URL(string: url)!)
                XCTFail("expected \(url) to be refused")
            } catch {}
        }
    }

    func testTheSizeLimits() {
        XCTAssertEqual(UpdateFetch.limit(for: URL(string: ReleaseClient.downloadPrefix + "v1/gas-1-windows-x64.exe.sha256")!), 64 * 1024)
        XCTAssertEqual(UpdateFetch.limit(for: URL(string: ReleaseClient.downloadPrefix + "v1/gas-1-windows-x64.exe")!), 512 * 1024 * 1024)
    }

    #if os(Windows)
    func testTheInstallerRunsSilentlyWithAQuotedPath() {
        let file = URL(fileURLWithPath: #"C:\Users\A B\AppData\Local\gas\updates\gas-1.3.0-windows-x64.exe"#)
        XCTAssertEqual(InstallerLauncher.commandLine(file),
                       #""C:\Users\A B\AppData\Local\gas\updates\gas-1.3.0-windows-x64.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART"#)
    }

    func testTheStartedProcessSeesOnlyTheAllowListEnvironment() async throws {
        let folder = temporaryDirectory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("names.txt")
        var environment = ProcessInfo.processInfo.environment
        environment["OPENAI_API_KEY"] = "SECRET-MARKER-1"
        environment["GH_TOKEN"] = "SECRET-MARKER-2"
        environment["HTTPS_PROXY"] = "http://SECRET-MARKER-3"
        let root = environment["SystemRoot"] ?? environment["SYSTEMROOT"] ?? #"C:\Windows"#
        let cmd = URL(fileURLWithPath: root + #"\System32\cmd.exe"#)
        let partial = SignInConsole.windowsPath(folder.appendingPathComponent("partial.txt"))
        XCTAssertTrue(InstallerLauncher.start(cmd, arguments: ["/d", "/c", "set > \(partial) && move \(partial) \(SignInConsole.windowsPath(out)) > nul"],
                                              environment: environment))
        var text: String?
        for _ in 0..<300 {
            if let data = try? Data(contentsOf: out), !data.isEmpty {
                text = String(decoding: data, as: UTF8.self)
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let lines = try XCTUnwrap(text, "the started process did not write its environment").split(whereSeparator: \.isNewline)
        let names = Set(lines.compactMap { $0.split(separator: "=", maxSplits: 1).first.map { $0.uppercased() } })
        XCTAssertFalse(text!.contains("SECRET-MARKER"))
        let added: Set<String> = ["PROMPT"]
        XCTAssertTrue(names.subtracting(added).isSubset(of: WindowsEnvironment.installerNames),
                      "\(names.subtracting(added).subtracting(WindowsEnvironment.installerNames))")
        XCTAssertTrue(names.isSuperset(of: ["SYSTEMROOT", "PATH", "TEMP", "LOCALAPPDATA"]))
    }
    #endif
}
