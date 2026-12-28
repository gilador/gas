import XCTest
@testable import UsageCore

private actor ScriptedChannel: LineChannel {
    struct Broken: Error {}

    private let answers: [String: [String]]
    private let failingMethod: String?
    private let onRead: @Sendable () -> Void
    private var queue: [String] = []
    private(set) var sent: [String] = []
    private(set) var log: [String] = []
    private(set) var closeCount = 0

    init(_ answers: [String: [String]], failingMethod: String? = nil, onRead: @escaping @Sendable () -> Void = {}) {
        self.answers = answers
        self.failingMethod = failingMethod
        self.onRead = onRead
    }

    func send(_ line: String) async throws {
        sent.append(line)
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        let method = object?["method"] as? String ?? ""
        log.append("send \(method)")
        if method == failingMethod { throw Broken() }
        queue += answers[method] ?? []
    }

    func nextLine(before deadline: Date) async -> String? {
        onRead()
        guard !queue.isEmpty else { return nil }
        log.append("read")
        return queue.removeFirst()
    }

    func close() async { closeCount += 1 }

    var consumeLines: [String] { sent.filter { $0.contains("consume") } }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
}

private final class ConnectCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

final class CodexResetClientTests: XCTestCase {
    private static let marker = "MARKER-cli-text"
    private static let account = "account-1"
    private static let tag = ResetSummary.accountTag(for: account)
    private static let initializeMethod = "initialize"
    private static let readMethod = "account/rateLimits/read"
    private static let consumeMethod = "account/rateLimitResetCredit/consume"

    private let key = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let clock = TestClock()

    private static func readAnswer(account: String? = account, available: Int = 1, credits: String = "[]") -> String {
        let accountField = account.map { #","accountId":"\#($0)""# } ?? ""
        return #"{"id":2,"result":{"rateLimitResetCredits":{"availableCount":\#(available),"credits":\#(credits)}\#(accountField),"rateLimits":{}}}"#
    }

    private static func outcomeAnswer(_ outcome: String) -> String {
        #"{"id":3,"result":{"outcome":"\#(outcome)"}}"#
    }

    private func script(initialize: [String] = [#"{"id":1,"result":{"userAgent":"x"}}"#],
                        read: [String] = [readAnswer()], consume: [String] = []) -> [String: [String]] {
        [Self.initializeMethod: initialize, Self.readMethod: read, Self.consumeMethod: consume]
    }

    private func client(_ channel: ScriptedChannel, appVersion: String = "1.2.3") -> CodexResetClient {
        CodexResetClient(channel: channel, now: { [clock] in clock.now }, appVersion: appVersion)
    }

    private func consume(_ channel: ScriptedChannel) async -> ResetOutcome {
        await client(channel).consume(idempotencyKey: key, expectedAccountTag: ResetSummary.accountTag(for: Self.account),
                                      timeout: CodexResetClient.consumeTimeLimit)
    }

    private func assertNotConsumed(_ channel: ScriptedChannel, file: StaticString = #filePath, line: UInt = #line) async {
        let outcome = await consume(channel)
        let written = await channel.consumeLines
        let closes = await channel.closeCount
        XCTAssertEqual(outcome, .failed, file: file, line: line)
        XCTAssertEqual(written, [], file: file, line: line)
        XCTAssertEqual(closes, 1, file: file, line: line)
    }

    private func assertConsumedOnce(_ channel: ScriptedChannel, gives expected: ResetOutcome,
                                    file: StaticString = #filePath, line: UInt = #line) async {
        let outcome = await consume(channel)
        let written = await channel.consumeLines
        let closes = await channel.closeCount
        XCTAssertEqual(outcome, expected, file: file, line: line)
        XCTAssertEqual(written, [
            #"{"jsonrpc":"2.0","id":3,"method":"account/rateLimitResetCredit/consume","params":{"idempotencyKey":"\#(key.uuidString)"}}"#
        ], file: file, line: line)
        XCTAssertEqual(closes, 1, file: file, line: line)
    }

    func testTimeLimits() {
        XCTAssertEqual(CodexResetClient.detailsTimeLimit, 15)
        XCTAssertEqual(CodexResetClient.consumeTimeLimit, 60)
    }

    func testRenewSignInAsksForTheLimitsAndNeverConsumes() async {
        let channel = ScriptedChannel(script())
        let answered = await client(channel).renewSignIn(timeout: CodexRenewer.timeLimit)
        let log = await channel.log
        let closes = await channel.closeCount
        XCTAssertTrue(answered)
        XCTAssertEqual(log.filter { $0.hasPrefix("send") }, ["send initialize", "send initialized", "send \(Self.readMethod)"])
        XCTAssertEqual(closes, 1)
    }

    func testRenewSignInWithoutAnAnswerIsFalseAndCloses() async {
        let channel = ScriptedChannel(script(read: [#"{"id":2,"error":{"code":-32603,"message":"\#(Self.marker)"}}"#]))
        let answered = await client(channel).renewSignIn(timeout: CodexRenewer.timeLimit)
        let closes = await channel.closeCount
        XCTAssertFalse(answered)
        XCTAssertEqual(closes, 1)
    }

    func testTheRenewerTriesAtMostOncePerHour() async {
        let connects = ConnectCounter()
        let renewer = CodexRenewer(connect: { [self] in
            connects.add()
            return client(ScriptedChannel(script()))
        }, now: { [clock] in clock.now })
        let first = await renewer.renew()
        clock.advance(30 * 60)
        let tooSoon = await renewer.renew()
        XCTAssertEqual([first, tooSoon], [.renewed, .renewed])
        XCTAssertEqual(connects.value, 1)
        clock.advance(31 * 60)
        _ = await renewer.renew()
        XCTAssertEqual(connects.value, 2)
    }

    func testTheRenewerWithoutCodexIsUnavailable() async {
        let result = await CodexRenewer(connect: { nil }).renew()
        XCTAssertEqual(result, .unavailable)
    }

    func testEachOutcomeMaps() async {
        let outcomes: [(String, ResetOutcome)] = [
            ("reset", .reset), ("alreadyRedeemed", .alreadyRedeemed),
            ("nothingToReset", .nothingToReset), ("noCredit", .noCredit), ("somethingNew", .unconfirmed),
        ]
        for (text, expected) in outcomes {
            await assertConsumedOnce(ScriptedChannel(script(consume: [Self.outcomeAnswer(text)])), gives: expected)
        }
    }

    func testAnErrorAfterConsumeKeepsTheKeyForTheNextClick() async throws {
        for code in [-32600, -32601, -32602] {
            let error = #"{"id":3,"error":{"code":\#(code),"message":"\#(Self.marker)"}}"#
            let channel = ScriptedChannel(script(consume: [error]))
            let store = ResetAttemptStore(fileURL: nil)
            let center = ResetCenter(store: store, clock: { [clock] in clock.now }, makeClient: { [self] _ in client(channel) })
            for _ in 0..<2 {
                clock.advance(1)
                let reading = UsageSnapshot(provider: .openai, fetchedAt: clock.now, limits: [], status: .ok,
                                            resets: ResetSummary(available: 1, items: [], accountTag: Self.tag))
                center.received(reading)
                let use = await center.use(reading)
                XCTAssertEqual(use, ResetUse(outcome: .unconfirmed, needsRefresh: true), "\(code)")
                XCTAssertEqual(store.pendingAvailable(.openai, account: Self.tag), 1, "\(code)")
            }
            let written = await channel.consumeLines
            XCTAssertEqual(written.count, 2)
            XCTAssertEqual(Set(written).count, 1, "\(code)")
        }
    }

    func testUnclearAnswerToConsumeIsUnconfirmed() async {
        let answers = [
            #"{"id":3,"error":{"code":-32600,"message":"\#(Self.marker)"}}"#,
            #"{"id":3,"error":{"code":-32601,"message":"\#(Self.marker)"}}"#,
            #"{"id":3,"error":{"code":-32602,"message":"\#(Self.marker)"}}"#,
            #"{"id":3,"error":{"code":-32000,"message":"\#(Self.marker)"}}"#,
            #"{"id":3,"error":{"code":-32603,"message":"\#(Self.marker)"}}"#,
            #"{"id":3,"error":{"code":"-32600"}}"#,
            #"{"id":3,"error":{}}"#,
            #"{"id":3,"error":"\#(Self.marker)"}"#,
            #"{"id":3,"result":{}}"#,
            #"{"id":3,"result":null}"#,
        ]
        for answer in answers {
            await assertConsumedOnce(ScriptedChannel(script(consume: [answer])), gives: .unconfirmed)
        }
    }

    func testExactRequestsInOrder() async {
        let channel = ScriptedChannel(script(consume: [Self.outcomeAnswer("reset")]))
        _ = await consume(channel)
        let sent = await channel.sent
        XCTAssertEqual(sent, [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"gas","version":"1.2.3"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":false}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"account/rateLimitResetCredit/consume","params":{"idempotencyKey":"\#(key.uuidString)"}}"#,
        ])
        let log = await channel.log
        XCTAssertEqual(log, [
            "send initialize", "read", "send initialized", "send account/rateLimits/read", "read",
            "send account/rateLimitResetCredit/consume", "read",
        ])
    }

    func testVersionIsEscaped() async throws {
        let channel = ScriptedChannel([:])
        _ = await client(channel, appVersion: #"1"2\3"#).details(expectedAccountTag: Self.tag, timeout: 15)
        let first = await channel.sent.first
        let object = try JSONSerialization.jsonObject(with: Data(XCTUnwrap(first).utf8)) as? [String: Any]
        let info = (object?["params"] as? [String: Any])?["clientInfo"] as? [String: String]
        XCTAssertEqual(info?["version"], #"1"2\3"#)
    }

    func testOtherLinesAreSkipped() async {
        let noise = [
            "starting up", "", "[]", "{\"id\":3,\"result\":{\"outcome\":\"res",
            #"{"method":"account/updated","params":{"outcome":"noCredit"}}"#,
            #"{"id":"3","result":{"outcome":"noCredit"}}"#,
            #"{"id":3,"method":"item/tool/call","params":{}}"#,
            #"{"id":3}"#,
            #"{"id":9,"result":{"outcome":"noCredit"}}"#,
        ]
        let early = [Self.outcomeAnswer("noCredit")]
        let channel = ScriptedChannel(script(initialize: noise + early + [#"{"id":1,"result":{}}"#],
                                             read: noise + early + [Self.readAnswer()],
                                             consume: noise + [Self.outcomeAnswer("reset")]))
        await assertConsumedOnce(channel, gives: .reset)
    }

    func testAnotherAccountIsNeverConsumed() async {
        await assertNotConsumed(ScriptedChannel(script(read: [Self.readAnswer(account: "account-2")])))
        await assertNotConsumed(ScriptedChannel(script(read: [Self.readAnswer(account: nil)])))
    }

    func testNoAvailableResetIsNeverConsumed() async {
        await assertNotConsumed(ScriptedChannel(script(read: [Self.readAnswer(available: 0)])))
        await assertNotConsumed(ScriptedChannel(script(read: [#"{"id":2,"result":{"accountId":"account-1","rateLimits":{}}}"#])))
    }

    func testFailedReadIsNeverConsumed() async {
        await assertNotConsumed(ScriptedChannel(script(read: [])))
        await assertNotConsumed(ScriptedChannel(script(read: [#"{"id":2,"error":{"code":1,"message":"no"}}"#])))
        await assertNotConsumed(ScriptedChannel(script(read: [#"{"id":2,"result":"text"}"#])))
        await assertNotConsumed(ScriptedChannel(script(), failingMethod: Self.readMethod))
    }

    func testNoInitializeAnswerFails() async {
        await assertNotConsumed(ScriptedChannel(script(initialize: [])))
        await assertNotConsumed(ScriptedChannel(script(initialize: [#"{"id":1,"error":{"code":1,"message":"no"}}"#])))
        await assertNotConsumed(ScriptedChannel(script(), failingMethod: Self.initializeMethod))
        let channel = ScriptedChannel(script(initialize: []))
        _ = await consume(channel)
        let log = await channel.log
        XCTAssertEqual(log, ["send initialize"])
    }

    func testNoAnswerToConsumeIsUnconfirmed() async {
        await assertConsumedOnce(ScriptedChannel(script()), gives: .unconfirmed)
    }

    func testChildThatDiesMidAnswerIsUnconfirmed() async {
        await assertConsumedOnce(ScriptedChannel(script(consume: [#"{"id":3,"result":{"outc"#])), gives: .unconfirmed)
    }

    func testConsumeThatFailsWhileSendingIsUnconfirmed() async {
        await assertConsumedOnce(ScriptedChannel(script(), failingMethod: Self.consumeMethod), gives: .unconfirmed)
    }

    func testChattyChildCannotHoldTheCallPastTheDeadline() async {
        let chatter = Array(repeating: #"{"method":"account/updated"}"#, count: 100)
        let channel = ScriptedChannel(script(consume: chatter + [Self.outcomeAnswer("reset")]),
                                      onRead: { [clock] in clock.advance(1) })
        await assertConsumedOnce(channel, gives: .unconfirmed)
    }

    func testReadThatAnswersAfterTheDeadlineIsNeverConsumed() async {
        let channel = ScriptedChannel(script(consume: [Self.outcomeAnswer("reset")]),
                                      onRead: { [clock] in clock.advance(31) })
        await assertNotConsumed(channel)
    }

    func testDetailsKeepsAvailableResets() async {
        let credits = """
        [{"id":"a","resetType":"codexRateLimits","status":"available","grantedAt":1795000000,"expiresAt":1798264740},\
        {"id":"b","resetType":"codexRateLimits","status":"redeemed","grantedAt":1795000000,"expiresAt":1798264741},\
        {"id":"c","resetType":"brandNew","status":"available","grantedAt":1795000000,"expiresAt":null}]
        """
        let channel = ScriptedChannel(script(read: [Self.readAnswer(credits: credits)]))
        let items = await client(channel).details(expectedAccountTag: Self.tag, timeout: CodexResetClient.detailsTimeLimit)
        XCTAssertEqual(items, [
            ResetItem(kind: nil, expiresAt: Date(timeIntervalSince1970: 1_798_264_740)),
            ResetItem(kind: nil, expiresAt: nil),
        ])
        let written = await channel.consumeLines
        let closes = await channel.closeCount
        XCTAssertEqual(written, [])
        XCTAssertEqual(closes, 1)
    }

    func testDetailsOfAnotherOrUnknownAccountAreNil() async {
        let credits = #"[{"id":"a","resetType":"codexRateLimits","status":"available","expiresAt":1798264740}]"#
        for (account, count) in [(Self.account, 1), ("account-2", nil), (nil, nil)] as [(String?, Int?)] {
            let channel = ScriptedChannel(script(read: [Self.readAnswer(account: account, credits: credits)]))
            let items = await client(channel).details(expectedAccountTag: Self.tag, timeout: 15)
            let closes = await channel.closeCount
            XCTAssertEqual(items?.count, count, "\(account ?? "none")")
            XCTAssertEqual(closes, 1)
        }
    }

    func testDetailsWithoutAnAnswerIsNil() async {
        for read in [[], [#"{"id":2,"error":{"code":1,"message":"no"}}"#], [Self.readAnswer(credits: "null")]] {
            let channel = ScriptedChannel(script(read: read))
            let items = await client(channel).details(expectedAccountTag: Self.tag, timeout: 15)
            let closes = await channel.closeCount
            XCTAssertNil(items)
            XCTAssertEqual(closes, 1)
        }
    }

    func testNoCLITextIsReturned() async {
        let credits = """
        [{"id":"\(Self.marker)","resetType":"\(Self.marker)","status":"available","grantedAt":1,"expiresAt":2,\
        "title":"\(Self.marker)","description":"\(Self.marker)"}]
        """
        let read = Self.readAnswer(credits: credits)
        let items = await client(ScriptedChannel(script(read: [Self.marker, read]))).details(expectedAccountTag: Self.tag, timeout: 15)
        XCTAssertEqual(items?.count, 1)
        XCTAssertFalse(String(describing: items).contains(Self.marker))
        let answers = [
            #"{"id":3,"error":{"code":1,"message":"\#(Self.marker)","data":"\#(Self.marker)"}}"#,
            #"{"id":3,"error":{"code":-32600,"message":"\#(Self.marker)","data":"\#(Self.marker)"}}"#,
            Self.outcomeAnswer(Self.marker),
            #"{"id":3,"result":{"outcome":"reset","title":"\#(Self.marker)"}}"#,
        ]
        for answer in answers {
            let outcome = await consume(ScriptedChannel(script(read: [read], consume: [answer])))
            XCTAssertFalse(String(describing: outcome).contains(Self.marker))
        }
    }
}

final class FileAccess: @unchecked Sendable {
    private let lock = NSLock()
    private var failures: Int
    private var count = 0

    init(failures: Int) { self.failures = failures }

    var reads: Int { lock.withLock { count } }
    func allow() { lock.withLock { failures = 0 } }

    @Sendable
    func read(_ url: URL) throws -> Data {
        try lock.withLock {
            count += 1
            guard failures == 0 else {
                failures -= 1
                throw CocoaError(.fileReadNoPermission)
            }
        }
        return try Data(contentsOf: url)
    }
}

final class ResetAttemptStoreTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("reset-attempts-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    func testKeyStaysUntilFinish() throws {
        let store = ResetAttemptStore(fileURL: url)
        let first = try XCTUnwrap(store.claim(.openai, account: "a", available: 1)?.key)
        XCTAssertEqual(store.claim(.openai, account: "a", available: 1)?.key, first)
        XCTAssertEqual(store.claim(.openai, account: "a", available: 1)?.reused, true)
        XCTAssertNotEqual(store.claim(.claude, account: "a", available: 1)?.key, first)
        XCTAssertEqual(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key, first)
        store.finish(.openai, account: "a")
        XCTAssertNotEqual(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key, first)
        XCTAssertNotEqual(store.claim(.openai, account: "a", available: 1)?.key, first)
    }

    func testPendingAvailableIsTheCountOfTheFirstClaim() {
        let store = ResetAttemptStore(fileURL: url)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        _ = store.claim(.openai, account: "a", available: 2)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        XCTAssertNil(store.pendingAvailable(.claude, account: "a"))
        _ = store.claim(.openai, account: "a", available: 5)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        XCTAssertEqual(ResetAttemptStore(fileURL: url).pendingAvailable(.openai, account: "a"), 2)
        store.finish(.openai, account: "a")
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        XCTAssertNil(ResetAttemptStore(fileURL: url).pendingAvailable(.openai, account: "a"))
    }

    func testEachAccountHasItsOwnAttempt() throws {
        let store = ResetAttemptStore(fileURL: url)
        let first = try XCTUnwrap(store.claim(.openai, account: "a", available: 2)?.key)
        let second = try XCTUnwrap(store.claim(.openai, account: "b", available: 1)?.key)
        XCTAssertNotEqual(first, second)
        store.finish(.openai, account: "b")
        let restarted = ResetAttemptStore(fileURL: url)
        XCTAssertEqual(restarted.pendingAvailable(.openai, account: "a"), 2)
        XCTAssertNil(restarted.pendingAvailable(.openai, account: "b"))
        XCTAssertEqual(restarted.claim(.openai, account: "a", available: 1)?.key, first)
    }

    func testNewMarkIsSavedUntilCleared() {
        let store = ResetAttemptStore(fileURL: url)
        XCTAssertNil(store.newMark(.openai))
        store.markNew(.openai, account: "a")
        XCTAssertEqual(ResetAttemptStore(fileURL: url).newMark(.openai), ResetMark(account: "a"))
        XCTAssertNil(store.newMark(.claude))
        store.clearNewMark(.openai)
        XCTAssertNil(ResetAttemptStore(fileURL: url).newMark(.openai))
    }

    func testOldFormatLoadsEmpty() throws {
        try #"{"openai":{"key":"11111111-2222-3333-4444-555555555555","available":2}}"#
            .write(to: url, atomically: true, encoding: .utf8)
        let key = ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key
        XCTAssertNotEqual(key, UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
    }

    func testFileHoldsOnlyTheKeyAndTheCount() throws {
        let key = try XCTUnwrap(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 2)?.key)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary
        XCTAssertEqual(saved, ["attempts": ["openai#a": ["key": key.uuidString, "available": 2]], "new": [:]])
    }

    func testCorruptFileLoadsEmpty() throws {
        for text in ["not json", #"{"attempts":{"openai#a":{"key":"not a uuid","available":1}},"new":{}}"#] {
            try text.write(to: url, atomically: true, encoding: .utf8)
            let store = ResetAttemptStore(fileURL: url)
            XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
            let key = try XCTUnwrap(store.claim(.openai, account: "a", available: 1)?.key)
            XCTAssertEqual(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key, key)
        }
    }

    func testAFileThatCannotBeReadGivesNoKeyAndStaysAsItIs() throws {
        let first = ResetAttemptStore(fileURL: url)
        let key = try XCTUnwrap(first.claim(.openai, account: "a", available: 2)?.key)
        first.markNew(.openai, account: "a")
        let bytes = try Data(contentsOf: url)
        let access = FileAccess(failures: .max)
        let store = ResetAttemptStore(fileURL: url, read: access.read)
        XCTAssertNil(store.claim(.openai, account: "a", available: 2)?.key)
        XCTAssertNil(store.claim(.openai, account: "b", available: 1)?.key)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        XCTAssertNil(store.newMark(.openai))
        store.finish(.openai, account: "a")
        store.markNew(.openai, account: "b")
        store.clearNewMark(.openai)
        XCTAssertEqual(try Data(contentsOf: url), bytes)

        access.allow()
        XCTAssertEqual(store.claim(.openai, account: "a", available: 1)?.key, key)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        XCTAssertEqual(store.newMark(.openai), ResetMark(account: "a"))
    }

    func testAFailedReadIsTriedOnceMore() throws {
        let key = try XCTUnwrap(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key)
        let once = FileAccess(failures: 1)
        XCTAssertEqual(ResetAttemptStore(fileURL: url, read: once.read).claim(.openai, account: "a", available: 1)?.key, key)
        XCTAssertEqual(once.reads, 2)
        let always = FileAccess(failures: .max)
        XCTAssertNil(ResetAttemptStore(fileURL: url, read: always.read).claim(.openai, account: "a", available: 1)?.key)
        XCTAssertEqual(always.reads, 2)
    }

    #if !os(Windows)
    func testAFileWithoutReadPermissionIsNotEmpty() throws {
        let key = try XCTUnwrap(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        XCTAssertNil(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        XCTAssertEqual(ResetAttemptStore(fileURL: url).claim(.openai, account: "a", available: 1)?.key, key)
    }
    #endif

    func testMissingFolderIsCreated() throws {
        let nested = url.appendingPathComponent("a/reset-attempts.json")
        let key = try XCTUnwrap(ResetAttemptStore(fileURL: nested).claim(.openai, account: "a", available: 1)?.key)
        XCTAssertEqual(ResetAttemptStore(fileURL: nested).claim(.openai, account: "a", available: 1)?.key, key)
    }

    func testKeyThatCannotBeSavedIsNotGiven() throws {
        try Data().write(to: url)
        let store = ResetAttemptStore(fileURL: url.appendingPathComponent("reset-attempts.json"))
        XCTAssertNil(store.claim(.openai, account: "a", available: 1)?.key)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        XCTAssertNil(store.claim(.openai, account: "a", available: 1)?.key)
    }

    func testWithoutAFileTheKeyStaysInMemory() throws {
        let store = ResetAttemptStore(fileURL: nil)
        let key = try XCTUnwrap(store.claim(.openai, account: "a", available: 1)?.key)
        XCTAssertEqual(store.claim(.openai, account: "a", available: 1)?.key, key)
        store.finish(.openai, account: "a")
        XCTAssertNotEqual(store.claim(.openai, account: "a", available: 1)?.key, key)
    }
}
