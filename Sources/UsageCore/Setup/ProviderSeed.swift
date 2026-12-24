/// The on/off flags the user has not chosen follow what is installed.
public enum ProviderSeed {
    public static func flags(providers: [ProviderID], chosen: [ProviderID: Bool],
                             installed: Set<ProviderID>) -> [ProviderID: Bool] {
        var flags: [ProviderID: Bool] = [:]
        for provider in providers where chosen[provider] == nil { flags[provider] = installed.contains(provider) }
        // With every provider off gas has nothing to show, so the defaults stay and setup asks.
        guard providers.contains(where: { chosen[$0] ?? flags[$0] ?? false }) else { return [:] }
        return flags
    }

    /// A flag without the automatic mark is the user's, also one an older version stored.
    public static func chosen(stored: [ProviderID: Bool], automatic: Set<ProviderID>) -> [ProviderID: Bool] {
        stored.filter { !automatic.contains($0.key) }
    }

    /// A lookup that finds nothing can take seconds, so they run at the same time.
    public static func installed(among providers: [ProviderID],
                                 find: @escaping @Sendable (ProviderID) async -> Bool) async -> Set<ProviderID> {
        await withTaskGroup(of: ProviderID?.self) { group in
            for provider in providers { group.addTask { await find(provider) ? provider : nil } }
            var found: Set<ProviderID> = []
            for await case let provider? in group { found.insert(provider) }
            return found
        }
    }

    /// Whether the last fetch found a sign-in to use, even when the CLI is not found.
    public static func works(_ status: FetchStatus?) -> Bool {
        switch status {
        case .ok, .stale, .rateLimited: return true
        case .needsSignIn, .keychainDenied, .error, nil: return false
        }
    }
}
