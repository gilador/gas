import Foundation
import UsageCore

public enum EngineBootstrap {
    public static let settingsFile = "settings.json"
    public static let alertStateFile = "alert_state.json"
    public static let boardFile = "usage_board.json"
    public static let historyFile = "usage_history.json"
    public static let setupTraceFile = "setup-trace.json"
    public static let resetAttemptsFile = "reset-attempts.json"
    public static let demoFolder = "demo"

    /// The engine as `gas-engine` runs it: real providers and the state folder, or canned providers and a `demo` folder in demo mode.
    public static func make(options: EngineOptions, environment: [String: String], sink: any MessageSink,
                            platform: EnginePlatform = .current) -> Engine {
        let folder = options.demo ? options.stateDirectory.appendingPathComponent(demoFolder, isDirectory: true)
                                  : options.stateDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        StateFolder.removeLeftovers(in: options.stateDirectory)
        StateFolder.removeLeftovers(in: options.stateDirectory.appendingPathComponent(demoFolder, isDirectory: true))
        if !options.demo { SetupTraceStore.shared.load(from: folder.appendingPathComponent(setupTraceFile)) }
        let settingsURL = folder.appendingPathComponent(settingsFile)
        let settings = SettingsStore(fileURL: settingsURL, providers: platform.providers)
        let backend: any SetupBackend = options.demo ? DemoSetupBackend() : liveSetupBackend(folder: folder, environment: environment)
        let providers = options.demo
            ? DemoProvider.all(providers: platform.providers)
            : ProviderFactory.live(environment: environment, platform: platform,
                                   claudeRenewer: claudeRenewer(backend: backend, settingsURL: settingsURL, platform: platform),
                                   codexRenewer: codexRenewer(backend: backend, settingsURL: settingsURL, platform: platform,
                                                              environment: environment, appVersion: options.appVersion))
        return Engine(EngineDependencies(
            providers: providers,
            store: options.demo ? nil : SnapshotStore(containerURL: folder),
            settings: settings,
            alertStore: options.demo ? nil : AlertStateStore(fileURL: folder.appendingPathComponent(alertStateFile)),
            sink: sink,
            appVersion: options.appVersion,
            platform: platform,
            credentialFiles: {
                options.demo ? [] : ProviderFactory.credentialFiles(environment: environment, platform: platform)
            },
            setupBackend: backend,
            whatsNewForced: WhatsNewNotes.forcedUnseen(environment: environment),
            updates: updateServices(options: options, environment: environment),
            seasonOverride: SeasonOverride.debug(environment: environment),
            resets: resetServices(options: options, folder: folder, environment: environment, backend: backend)))
    }

    static func resetServices(options: EngineOptions, folder: URL, environment: [String: String], backend: any SetupBackend,
                              isDebug: Bool = ServiceEndpoints.isDebugBuild) -> ResetServices {
        var services = ResetServices.disabled
        services.demo = isDebug ? ResetDemo(environment: environment) : nil
        if services.demo != nil || options.demo { return services }
        return .live(attemptsFile: folder.appendingPathComponent(resetAttemptsFile), environment: environment,
                     appVersion: options.appVersion, backend: backend)
    }

    /// Demo mode never goes to the network, so it finds no release unless the debug release is set.
    static func updateServices(options: EngineOptions, environment: [String: String],
                               isDebug: Bool = ServiceEndpoints.isDebugBuild) -> UpdateServices {
        if let debug = UpdateServices.debug(environment: environment, isDebug: isDebug) { return debug }
        return options.demo ? .disabled : .live(appVersion: options.appVersion)
    }

    static func liveSetupBackend(folder: URL, environment: [String: String]) -> any SetupBackend {
        #if os(Windows)
        return WindowsSetupBackend(stateDirectory: folder, environment: environment)
        #else
        return UnsupportedSetupBackend()
        #endif
    }

    /// The setting is read from the file each time, so a change in Settings counts at once.
    static func claudeRenewer(backend: any SetupBackend, settingsURL: URL, platform: EnginePlatform) -> TokenRenewer? {
        #if os(Windows)
        return ClaudeCodeRenewer(isEnabled: { SettingsStore(fileURL: settingsURL, providers: platform.providers).renewsClaudeToken },
                                 locate: { await backend.locate(.claude) },
                                 run: WindowsSetupBackend.renewRunner)
        #else
        return nil
        #endif
    }

    static func codexRenewer(backend: any SetupBackend, settingsURL: URL, platform: EnginePlatform,
                             environment: [String: String], appVersion: String) -> TokenRenewer? {
        #if os(Windows)
        return CodexRenewer(isEnabled: { SettingsStore(fileURL: settingsURL, providers: platform.providers).renewsOpenAIToken },
                            connect: { await ResetServices.codexClient(environment: environment, appVersion: appVersion, backend: backend) })
        #else
        return nil
        #endif
    }
}
