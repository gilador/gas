import Foundation

public enum UsageRefresher {
    /// Inside the shared wait a manual refresh fetches nothing, unless `asking` names a provider the user just acted on.
    /// The last answer of a provider in `signedIn` came from the old sign-in, so its own debounce does not hold it back.
    public static func refresh(_ board: UsageBoard, providers: [any UsageProvider],
                               now: Date = Date(), manual: Bool = false,
                               urgent: Set<ProviderID> = [], asking: Set<ProviderID> = [],
                               signedIn: Set<ProviderID> = []) async -> UsageBoard {
        let waiting = manual && manualWaitEnd(board, providers: providers, now: now) != nil
        let dueProviders = providers.filter { provider in
            if waiting, asking.isEmpty { return false }
            if case .rateLimited(let until, _)? = board.snapshot(for: provider.id)?.status, until > now {
                return accountChanged(provider, since: board)
            }
            if signedIn.contains(provider.id) { return true }
            return nextRequestDate(board, provider: provider, now: now, manual: manual, urgent: urgent) <= now
        }
        // Clearing a remembered Keychain denial can bring its prompt back, so only for a provider the user asked for.
        for provider in dueProviders where manual && (!waiting || asking.contains(provider.id)) {
            provider.prepareForManualRefresh()
        }

        let fetched = await withTaskGroup(of: FetchOutcome.self, returning: [FetchOutcome].self) { group in
            for provider in dueProviders {
                group.addTask {
                    do {
                        return try await provider.fetch()
                    } catch {
                        // Unknown whether a request went out, so it counts.
                        return FetchOutcome(snapshot: UsageSnapshot(provider: provider.id, fetchedAt: Date(), limits: [],
                                                                    status: .error(message: "Fetch failed")),
                                            requestSent: true)
                    }
                }
            }
            var results: [FetchOutcome] = []
            for await result in group { results.append(result) }
            return results
        }

        var updated = board
        for outcome in fetched where outcome.requestSent {
            updated.markRequested(outcome.snapshot.provider, at: now)
        }
        for outcome in fetched {
            let snapshot = outcome.snapshot
            let previous = board.snapshot(for: snapshot.provider)
            let normalized: UsageSnapshot
            if case .rateLimited(_, let headerWait) = snapshot.status {
                let wait = RateLimitBackoff.wait(retryAfter: headerWait, previous: previous?.status)
                normalized = UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt,
                                           limits: snapshot.limits,
                                           status: .rateLimited(until: snapshot.fetchedAt.addingTimeInterval(wait), wait: wait),
                                           resets: snapshot.resets)
                updated.setRateLimitedCredential(outcome.credentialFingerprint, for: snapshot.provider)
            } else {
                normalized = snapshot
                updated.setRateLimitedCredential(nil, for: snapshot.provider)
            }
            updated.setFailure(outcome.failure, for: snapshot.provider)
            updated.replace(normalized.mergingLastGood(previous: previous, requestSent: outcome.requestSent))
        }
        return updated
    }

    public static func nextRequestDate(_ board: UsageBoard, provider: any UsageProvider,
                                       now: Date = Date(), manual: Bool = false,
                                       urgent: Set<ProviderID> = []) -> Date {
        var next = now
        let interval: TimeInterval
        if manual {
            interval = provider.manualMinimumInterval
        } else if urgent.contains(provider.id) {
            interval = provider.fastMinimumInterval ?? provider.minimumInterval
        } else {
            interval = provider.minimumInterval
        }
        if let last = board.lastRequest(for: provider.id) {
            next = max(next, last.addingTimeInterval(interval))
        }
        if case .rateLimited(let until, _)? = board.snapshot(for: provider.id)?.status {
            next = max(next, until)
        }
        return next
    }

    public static func nextRefreshDate(_ board: UsageBoard, providers: [any UsageProvider],
                                       now: Date = Date(), manual: Bool = false,
                                       urgent: Set<ProviderID> = []) -> Date? {
        let soonest = providers.map { nextRequestDate(board, provider: $0, now: now, manual: manual, urgent: urgent) }.min()
        guard manual, let soonest, let end = manualWaitEnd(board, providers: providers, now: now) else { return soonest }
        return max(soonest, end)
    }

    /// When the wait between two manual refreshes ends, counted from the latest request of any provider; nil when it is over.
    public static func manualWaitEnd(_ board: UsageBoard, providers: [any UsageProvider], now: Date = Date()) -> Date? {
        providers.compactMap { provider in
            // A clock set back leaves a request in the future.
            board.lastRequest(for: provider.id).flatMap { $0 > now ? nil : $0.addingTimeInterval(provider.manualMinimumInterval) }
        }.max().flatMap { $0 > now ? $0 : nil }
    }

    private static func accountChanged(_ provider: any UsageProvider, since board: UsageBoard) -> Bool {
        guard let limited = board.rateLimitedCredential(for: provider.id),
              let current = provider.credentialFingerprint() else { return false }
        return current != limited
    }
}
