import Foundation

public enum ResetOutcome: Equatable, Sendable {
    case reset, alreadyRedeemed, nothingToReset, noCredit, unconfirmed, failed
}

/// One conversation with `codex app-server`; the channel is closed when a call returns.
public struct CodexResetClient: Sendable {
    public static let detailsTimeLimit: TimeInterval = 15
    public static let consumeTimeLimit: TimeInterval = 60

    // JSON-RPC codes for a request that was refused before it ran.
    private static let refusedCodes: Set<Int> = [-32600, -32601, -32602]
    private static let kinds: [String: String?] = ["codexRateLimits": nil]

    private let channel: any LineChannel
    private let now: @Sendable () -> Date
    private let appVersion: String

    public init(channel: any LineChannel, now: @escaping @Sendable () -> Date, appVersion: String) {
        self.channel = channel
        self.now = now
        self.appVersion = appVersion
    }

    public func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? {
        let account = await readAccount(before: now().addingTimeInterval(timeout))
        await channel.close()
        guard let account, let accountID = account.accountId,
              ResetSummary.accountTag(for: accountID) == expectedAccountTag else { return nil }
        return account.rateLimitResetCredits?.credits?
            .filter { $0.status == "available" }
            .map { credit in
                ResetItem(kind: credit.resetType.flatMap { Self.kinds[$0] ?? nil },
                          expiresAt: credit.expiresAt.map(Date.init(timeIntervalSince1970:)))
            }
    }

    public func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
        let outcome = await redeem(idempotencyKey: idempotencyKey, expectedAccountTag: expectedAccountTag,
                                   before: now().addingTimeInterval(timeout))
        await channel.close()
        return outcome
    }

    private func redeem(idempotencyKey: UUID, expectedAccountTag: String, before deadline: Date) async -> ResetOutcome {
        guard let account = await readAccount(before: deadline),
              let accountID = account.accountId, ResetSummary.accountTag(for: accountID) == expectedAccountTag,
              let available = account.rateLimitResetCredits?.availableCount, available > 0,
              now() < deadline else { return .failed }
        do {
            try await channel.send(#"{"jsonrpc":"2.0","id":3,"method":"account/rateLimitResetCredit/consume","params":{"idempotencyKey":"\#(idempotencyKey.uuidString)"}}"#)
        } catch {
            // The CLI may have the line even when the write reports an error.
            return .unconfirmed
        }
        guard let answer = await answer(to: 3, as: ConsumeResult.self, before: deadline) else { return .unconfirmed }
        if let code = answer.errorCode, Self.refusedCodes.contains(code) { return .failed }
        switch answer.result?.outcome {
        case "reset": return .reset
        case "alreadyRedeemed": return .alreadyRedeemed
        case "nothingToReset": return .nothingToReset
        case "noCredit": return .noCredit
        default: return .unconfirmed
        }
    }

    private func readAccount(before deadline: Date) async -> AccountResult? {
        do {
            let version = String(decoding: try JSONEncoder().encode(appVersion), as: UTF8.self)
            try await channel.send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"gas","version":\#(version)}}}"#)
            guard await answer(to: 1, as: InitializeResult.self, before: deadline)?.result != nil else { return nil }
            try await channel.send(#"{"jsonrpc":"2.0","method":"initialized"}"#)
            try await channel.send(#"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":false}}"#)
        } catch {
            return nil
        }
        return await answer(to: 2, as: AccountResult.self, before: deadline)?.result
    }

    private func answer<Result: Decodable>(to id: Int, as type: Result.Type, before deadline: Date) async -> Answer<Result>? {
        while now() < deadline, let line = await channel.nextLine(before: deadline) {
            if let answer = try? JSONDecoder().decode(Answer<Result>.self, from: Data(line.utf8)), answer.id == id {
                return answer
            }
        }
        return nil
    }
}

private struct Answer<Result: Decodable>: Decodable {
    let id: Int
    let result: Result?
    let errorCode: Int?

    private struct Failure: Decodable { let code: Int }

    enum CodingKeys: String, CodingKey { case id, method, result, error }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        // The server's own requests also carry an id.
        guard !container.contains(.method), container.contains(.result) || container.contains(.error) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "not an answer"))
        }
        let failed = container.contains(.error) && (try? container.decodeNil(forKey: .error)) != true
        errorCode = (try? container.decode(Failure.self, forKey: .error))?.code
        result = failed ? nil : try? container.decode(Result.self, forKey: .result)
    }
}

private struct InitializeResult: Decodable {}

private struct AccountResult: Decodable {
    struct Credits: Decodable {
        let availableCount: Int
        let credits: [Credit]?
    }

    struct Credit: Decodable {
        let resetType: String?
        let status: String?
        let expiresAt: Double?
    }

    let accountId: String?
    let rateLimitResetCredits: Credits?
}

private struct ConsumeResult: Decodable {
    let outcome: String
}
