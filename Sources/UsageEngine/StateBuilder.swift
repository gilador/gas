import Foundation
import UsageCore

public struct ActiveAlert: Equatable, Sendable {
    public var start: Date
    public var critical: Bool
    public var lowFuel: Bool

    public init(start: Date, critical: Bool, lowFuel: Bool) {
        self.start = start
        self.critical = critical
        self.lowFuel = lowFuel
    }
}

/// Everything the `state` message is made from, so it can be built without a running engine.
public struct StateInput {
    public var now: Date
    public var board: UsageBoard
    public var history: UsageHistory
    public var settings: SettingsStore
    public var nextRefresh: [ProviderID: Date]
    public var manualDebounceEnd: Date?
    public var inFlight: Bool
    public var alerts: [ProviderID: ActiveAlert]
    public var alertsEndAt: Date?
    public var calendar: Calendar
    public var platform: EnginePlatform
    public var whatsNew: WhatsNewInput
    public var setup: SetupInput?
    public var update: UpdateInput
    public var seasonOverride: SeasonOverride?
    public var resets: [ProviderID: OfferedResets]

    public init(now: Date, board: UsageBoard, history: UsageHistory, settings: SettingsStore,
                nextRefresh: [ProviderID: Date] = [:], manualDebounceEnd: Date? = nil, inFlight: Bool = false,
                alerts: [ProviderID: ActiveAlert] = [:], alertsEndAt: Date? = nil,
                calendar: Calendar = .current, platform: EnginePlatform = .current,
                whatsNew: WhatsNewInput = WhatsNewInput(), setup: SetupInput? = nil,
                update: UpdateInput = UpdateInput(), seasonOverride: SeasonOverride? = nil,
                resets: [ProviderID: OfferedResets] = [:]) {
        self.now = now
        self.board = board
        self.history = history
        self.settings = settings
        self.nextRefresh = nextRefresh
        self.manualDebounceEnd = manualDebounceEnd
        self.inFlight = inFlight
        self.alerts = alerts
        self.alertsEndAt = alertsEndAt
        self.calendar = calendar
        self.platform = platform
        self.whatsNew = whatsNew
        self.setup = setup
        self.update = update
        self.seasonOverride = seasonOverride
        self.resets = resets
    }
}

public struct UpdateInput: Equatable, Sendable {
    public var phase: UpdatePhase
    public var installedVersion: String

    public init(phase: UpdatePhase = .idle, installedVersion: String = "") {
        self.phase = phase
        self.installedVersion = installedVersion
    }
}

public enum StateBuilder {
    static let trayPlaceholder = "–"
    static let trayTooltipLimit = 119

    public static func build(_ input: StateInput) -> StateMessage {
        let settings = input.settings
        let visible = input.board.snapshots.filter { settings.providers.contains($0.provider) && settings.isEnabled($0.provider) }
        let providers = visible.map { provider($0, input: input) }
        let enabled = settings.enabledProviders
        let setup = input.setup.map { SetupRows.block($0, settings: settings, platform: input.platform,
                                                       now: input.now, calendar: input.calendar) }
        let season = SeasonOverride.theme(now: input.now, calendar: input.calendar, override: input.seasonOverride)
        let whatsNew = WhatsNewNotes.state(settings: settings, input: input.whatsNew, season: season)
        let update = UpdateTexts.state(input.update.phase, installed: input.update.installedVersion)
        return StateMessage(
            generatedAt: input.now,
            loading: input.board.isEmpty,
            providers: providers,
            availableProviders: settings.providers.map { id in
                AvailableProvider(id: id.rawValue, name: settingsName(id), enabled: settings.isEnabled(id),
                                  canDisable: !(enabled == [id]), helpText: providerHelp(id, platform: input.platform))
            },
            footerText: footer(input: input, visible: visible),
            tray: tray(input: input, visible: visible, dot: update.dot || whatsNew.unseen),
            settings: settings.values,
            refresh: RefreshState(inFlight: input.inFlight,
                                  manualAllowed: input.manualDebounceEnd == nil,
                                  manualAllowedAt: input.manualDebounceEnd,
                                  manualWaitText: input.manualDebounceEnd.map { waitText(until: $0, now: input.now) }),
            alerts: AlertsState(active: !input.alerts.isEmpty, endsAt: input.alerts.isEmpty ? nil : input.alertsEndAt,
                                blinkPeriod: AlertBlink.period, blinks: AlertBlink.blinks),
            setup: setup,
            firstRun: firstRun(input: input, setup: setup),
            whatsNew: whatsNew,
            update: update,
            panel: FloatingPanelState(seasonalTheme: settings.showsHolidayDecoration ? season : nil))
    }

    /// Present until the UI reports that it handled the first launch (`setupShown`).
    static func firstRun(input: StateInput, setup: SetupBlock?) -> FirstRunState? {
        guard let setup, let ready = input.setup?.firstRunReady, !input.settings.bool(SettingKey.setupShown) else { return nil }
        return FirstRunState(ready: ready, openSetup: ready && setup.needsAttention)
    }

    static func settingsName(_ provider: ProviderID) -> String {
        provider == .xai ? "xAI (Grok)" : provider.displayName
    }

    static func providerHelp(_ provider: ProviderID, platform: EnginePlatform) -> String? {
        switch provider {
        case .xai:
            let path = platform == .windows ? #"%USERPROFILE%\.grok\auth.json"# : "~/.grok/auth.json"
            return "Reads the Grok CLI's sign-in from \(path) to show your Grok usage."
        case .gemini:
            let path = platform == .windows ? #"%USERPROFILE%\.gemini"# : "~/.gemini"
            return "Reads the Antigravity (agy) or Gemini CLI sign-in from \(path) to show your Gemini usage."
        case .claude, .openai:
            return nil
        }
    }

    static func signInHint(_ provider: ProviderID, platform: EnginePlatform) -> String {
        guard platform == .windows else { return provider.signInHint }
        switch provider {
        case .claude: return provider.signInHint
        case .openai: return "Run codex login in PowerShell"
        case .xai: return "Run grok login in PowerShell"
        case .gemini: return "Run agy login (or gemini) in PowerShell"
        }
    }

    // MARK: provider

    static func provider(_ snapshot: UsageSnapshot, input: StateInput) -> ProviderState {
        let now = input.now
        let mode = input.settings.usageDisplay
        let emptyAts = emptyAt(snapshot, input: input)
        let limits = snapshot.limits.map { limit(raw: $0, emptyAt: emptyAts[$0.id], input: input) }
        let lowFuelTime = lowFuelTime(snapshot, input: input)
        let message = statusMessage(snapshot, platform: input.platform, now: now)
        let headline = snapshot.headlineLimit
        let next = input.nextRefresh[snapshot.provider] ?? now
        let resets = input.resets[snapshot.provider]
        let lowFuelText = lowFuelTime.flatMap { $0 > now ? UsageForecast.text(until: $0, now: now) : nil }
        return ProviderState(
            id: snapshot.provider.rawValue,
            name: snapshot.provider.displayName,
            enabled: true,
            status: status(snapshot.status, message: message),
            fetchedAt: snapshot.fetchedAt,
            ageText: RelativeAge.compact(from: snapshot.fetchedAt, now: now),
            dataFromText: snapshot.status == .ok ? nil : "Data from \(dataDate(snapshot.fetchedAt, input: input))",
            emptyText: snapshot.limits.isEmpty && message == nil ? "Waiting for first data…" : nil,
            placeholderLabels: snapshot.limits.isEmpty ? ["Session (5h)", "Weekly"] : [],
            nextRefreshAt: next,
            nextRefreshText: RefreshCountdown.text(until: next, now: now),
            limits: limits,
            headlineLimitId: headline.map { Sanitizer.label($0.id) },
            sessionLimitId: snapshot.sessionLimit.map { Sanitizer.label($0.id) },
            weeklyLimitId: snapshot.weeklyLimit.map { Sanitizer.label($0.id) },
            scopedLimitId: snapshot.provider == .gemini ? nil : snapshot.scopedLimit.map { Sanitizer.label($0.id) },
            panel: panel(snapshot, mode: mode, lowFuelTime: lowFuelTime, resets: resets?.state, now: now),
            lowFuel: lowFuelTime != nil,
            lowFuelText: lowFuelText,
            alert: input.alerts[snapshot.provider].map(alert),
            helpText: helpText(snapshot, message: message, input: input),
            resets: resets.map { self.resets($0, provider: snapshot.provider) })
    }

    static func resets(_ offered: OfferedResets, provider: ProviderID) -> ResetsState {
        let state = offered.state
        let page = state.result?.pageURL
        return ResetsState(
            countText: state.countText,
            countHelp: state.countHelp,
            rowText: state.rowText,
            isNew: state.glows,
            canUse: offered.offer != nil,
            offer: offered.offer,
            working: state.button == .checking,
            resultText: state.result?.text,
            fallbackURL: page?.absoluteString,
            fallbackText: page == nil ? nil : ResetText.openPage(provider),
            useText: ResetText.use,
            checkingText: ResetText.checking,
            confirmTitle: ResetText.confirmationTitle(provider),
            confirmDetail: ResetText.confirmationDetail(provider),
            cancelText: ResetText.cancel)
    }

    static func emptyAt(_ snapshot: UsageSnapshot, input: StateInput) -> [String: Date] {
        guard input.settings.showsTimeToEmpty, snapshot.status == .ok else { return [:] }
        var result: [String: Date] = [:]
        for limit in snapshot.limits {
            let samples = input.history.samples(for: snapshot.provider, limitID: limit.id)
            if let date = UsageForecast.emptyAt(limit: limit, samples: samples, now: input.now) { result[limit.id] = date }
        }
        return result
    }

    static func lowFuelTime(_ snapshot: UsageSnapshot, input: StateInput) -> Date? {
        guard input.settings.showsTimeToEmpty else { return nil }
        return UsageForecast.lowFuelTime(for: snapshot, history: input.history, now: input.now)
    }

    static func status(_ status: FetchStatus, message: String?) -> StatusState {
        let kind: StatusState.Kind
        let tone: StatusState.Tone
        var until: Date?
        switch status {
        case .ok: kind = .ok; tone = .normal
        case .stale: kind = .stale; tone = .warning
        case .needsSignIn: kind = .needsSignIn; tone = .warning
        case .keychainDenied: kind = .accessDenied; tone = .error
        case .error: kind = .error; tone = .error
        case .rateLimited(let date, _): kind = .rateLimited; tone = .warning; until = date
        }
        return StatusState(kind: kind, message: message, tone: tone, offersSignIn: status.offersSignIn,
                           offersSetup: status.needsSetup, until: until)
    }

    static func statusMessage(_ snapshot: UsageSnapshot, platform: EnginePlatform, now: Date) -> String? {
        switch Sanitizer.status(snapshot.status) {
        case .ok: return nil
        case .stale(let reason, _): return reason
        case .needsSignIn: return "Not logged in. \(signInHint(snapshot.provider, platform: platform))."
        case .keychainDenied:
            return platform == .windows ? "Sign-in file access denied — check its permissions." : "Keychain access denied — grant access."
        case .error(let message): return message
        case .rateLimited(let until, _):
            return "Rate limited — next try \(RefreshCountdown.text(until: until, now: now))"
        }
    }

    // MARK: limit

    static func limit(raw: UsageLimit, emptyAt: Date?, input: StateInput) -> LimitState {
        let now = input.now
        let mode = input.settings.usageDisplay
        let percent = mode.percent(for: raw)
        let lowFuel = emptyAt.map { UsageForecast.isLowFuel($0, now: now) } ?? false
        let countdown = input.settings.showsResetCountdown
        let label = Sanitizer.label(raw.label)
        return LimitState(
            id: Sanitizer.label(raw.id),
            label: label,
            percentUsed: raw.percentUsed,
            displayPercent: percent,
            percentText: "\(percent)%" + (mode == .remaining ? " left" : ""),
            shortPercentText: "\(percent)%",
            barFraction: mode.fraction(for: raw),
            severity: raw.severity,
            palette: palette(raw),
            purpleLevel: palette(raw) == .purple ? min(max(raw.percentUsed, 0), 100) / 100 : nil,
            barLetter: barLetter(raw),
            resetsAt: raw.resetsAt,
            resetText: raw.resetsAt.map { "Resets \(countdown ? ResetTime.countdown(until: $0, now: now) : resetDate($0, input: input))" },
            resetHint: raw.resetsAt.map { countdown ? "Resets \(resetDate($0, input: input))" : ResetTime.remaining(until: $0, now: now) },
            forecastText: emptyAt.flatMap { $0 > now && !lowFuel ? "empty in \(UsageForecast.text(until: $0, now: now))" : nil },
            lowFuel: lowFuel,
            lowFuelHint: lowFuel ? emptyAt.map { "Empty in \(UsageForecast.text(until: $0, now: now)) at this pace" } : nil,
            helpText: "\(label): \(percent)% \(mode == .used ? "used" : "left")")
    }

    static func palette(_ limit: UsageLimit) -> LimitState.Palette {
        if limit.id.hasPrefix("weekly_scoped") { return .purple }
        switch limit.severity {
        case .critical: return .red
        case .warning: return .orange
        case .normal:
            switch limit.id {
            case "session": return .green
            case "weekly_all": return .white
            case let id where id.hasPrefix("daily"): return .green
            default: return .purple
            }
        }
    }

    static func barLetter(_ limit: UsageLimit) -> String {
        switch limit.id {
        case "session": return "h"
        case "weekly_all": return "w"
        case let id where id.hasPrefix("daily"): return "d"
        default: return ""
        }
    }

    static func resetDate(_ reset: Date, input: StateInput) -> String {
        ResetTime.text(for: reset, now: input.now, calendar: input.calendar)
    }

    static func dataDate(_ date: Date, input: StateInput) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = input.calendar
        formatter.timeZone = input.calendar.timeZone
        formatter.dateFormat = "MMM d, h:mm a"
        return formatter.string(from: date)
    }

    // MARK: panel

    static func panel(_ snapshot: UsageSnapshot, mode: UsageDisplay, lowFuelTime: Date?, resets: ResetState?, now: Date) -> PanelState {
        let headline = snapshot.headlineLimit
        let pair = [snapshot.sessionLimit, snapshot.weeklyLimit].compactMap { $0 }
        // Gemini's 5h window stays near full even when weekly is nearly empty, so a second layer would hide the limit that blocks.
        let layered = (pair.isEmpty || snapshot.provider == .gemini ? [headline].compactMap { $0 } : pair)
            .sorted { mode.fraction(for: $0) > mode.fraction(for: $1) }
        let slots = pair.isEmpty ? [headline].compactMap { $0 } : pair
        let percentText = headline.map { "\(mode.percent(for: $0))%" } ?? "—"
        let minimized = MinimizedNumber(percentText: percentText, lowFuelTime: lowFuelTime, now: now)
        return PanelState(
            percentText: percentText,
            backLimitId: layered.count > 1 ? Sanitizer.label(layered[0].id) : nil,
            frontLimitId: (layered.count > 1 ? layered[1] : layered.first).map { Sanitizer.label($0.id) },
            doubleBarLimitIds: slots.map { Sanitizer.label($0.id) },
            minimizedText: minimized.text,
            minimizedLowFuel: minimized.lowFuel,
            resetsText: resets?.countText,
            resetsHelp: resets?.countHelp,
            resetsNew: resets?.countText == nil ? nil : resets?.glows)
    }

    static func alert(_ alert: ActiveAlert) -> ProviderAlert {
        let badge: ProviderAlert.Badge = alert.lowFuel && !alert.critical ? .lowFuel : alert.critical ? .critical : .warning
        return ProviderAlert(startedAt: alert.start, critical: alert.critical, lowFuel: alert.lowFuel, badge: badge)
    }

    static func helpText(_ snapshot: UsageSnapshot, message: String?, input: StateInput) -> String {
        let mode = input.settings.usageDisplay
        var lines = snapshot.limits.map { limit -> String in
            var line = "\(Sanitizer.label(limit.label)) · \(mode.percent(for: limit))% \(mode == .used ? "used" : "left")"
            if let reset = limit.resetsAt {
                line += " · resets \(input.settings.showsResetCountdown ? ResetTime.countdown(until: reset, now: input.now) : resetDate(reset, input: input))"
            }
            return line
        }
        if let message { lines.insert(message, at: 0) }
        lines.append("Data from \(dataDate(snapshot.fetchedAt, input: input))")
        return lines.joined(separator: "\n")
    }

    // MARK: footer, tray, refresh

    static func footer(input: StateInput, visible: [UsageSnapshot]) -> String? {
        guard let updated = input.board.latestFetchedAt else { return nil }
        let updatedText = "Updated \(RelativeAge.compact(from: updated, now: input.now))"
        guard let next = visible.compactMap({ input.nextRefresh[$0.provider] }).min() else { return updatedText }
        return "\(updatedText) · Next refresh \(RefreshCountdown.text(until: next, now: input.now))"
    }

    static func tray(input: StateInput, visible: [UsageSnapshot], dot: Bool) -> TrayState {
        let mode = input.settings.usageDisplay
        var closest: (snapshot: UsageSnapshot, limit: UsageLimit)?
        for snapshot in visible {
            guard let headline = snapshot.headlineLimit else { continue }
            if closest == nil || headline.percentUsed > closest!.limit.percentUsed { closest = (snapshot, headline) }
        }
        let lowFuel = visible.contains { lowFuelTime($0, input: input).map { $0 > input.now } ?? false }
        let lines = input.settings.enabledProviders.map { provider -> String in
            guard let snapshot = visible.first(where: { $0.provider == provider }) else {
                return "\(provider.displayName): —"
            }
            if let fuel = lowFuelTime(snapshot, input: input), fuel > input.now {
                return "\(provider.displayName): empty in \(UsageForecast.text(until: fuel, now: input.now))"
            }
            let percent = snapshot.headlineLimit.map { "\(mode.percent(for: $0))% \(mode == .used ? "used" : "left")" } ?? "—"
            return snapshot.status == .ok ? "\(provider.displayName): \(percent)" : "\(provider.displayName): \(percent) (\(shortStatus(snapshot.status)))"
        }
        var tooltip = (["gas"] + lines).joined(separator: "\n")
        if tooltip.count > trayTooltipLimit { tooltip = String(tooltip.prefix(trayTooltipLimit - 1)) + "…" }
        return TrayState(text: closest.map { "\(mode.percent(for: $0.limit))" } ?? trayPlaceholder,
                         providerId: closest?.snapshot.provider.rawValue,
                         severity: closest?.limit.severity ?? .normal,
                         lowFuel: lowFuel,
                         dot: dot,
                         tooltip: tooltip)
    }

    static func shortStatus(_ status: FetchStatus) -> String {
        switch status {
        case .ok: return "ok"
        case .stale: return "old data"
        case .needsSignIn: return "not logged in"
        case .keychainDenied: return "no access"
        case .error: return "error"
        case .rateLimited: return "rate limited"
        }
    }

    static func waitText(until end: Date, now: Date) -> String {
        let seconds = max(1, Int(end.timeIntervalSince(now).rounded(.up)))
        return "Try again in \(seconds) second\(seconds == 1 ? "" : "s")"
    }
}
