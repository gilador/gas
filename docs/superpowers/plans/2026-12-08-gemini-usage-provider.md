# Gemini Usage Provider — Implementation Plan

1. **ADR & Docs**
   - Record ADR 0024 (`docs/adr/0024-gemini-usage-over-http-not-the-cli.md`) and link it in `docs/adr/index.md`.
   - Document Gemini in `README.md` and read-only credentials in `AGENTS.md`.
2. **Core models & HTTP client (`UsageCore`)**
   - Add `ProviderID.gemini` (`displayOrder`, `isEnabledByDefault`, `displayName`, `glyph`, `signInHint`, `clientName`).
   - Add `post(_:headers:body:)` to `UsageHTTPClient`, `URLSessionHTTPClient`, and `GrokHTTPClient` (disallowed).
   - Implement `GeminiHTTPClient` (ephemeral session, redirect refusal, 256 KB cap, fixed HTTPS POST-only endpoints).
3. **Read-only credential reader (`UsageCore`)**
   - Implement `GeminiAuth`, `GeminiAuthError`, `GeminiAuthReader`, `FileGeminiAuthReader`, and `GeminiCredentials` (file + optional Keychain fallback + unsupported auth-type detection + SHA-256 account fingerprint).
4. **DTO, Mapper, Provider, Registry, Setup (`UsageCore`)**
   - Implement `GeminiUsageDTO`, `GeminiUsageMapper`, and `GeminiUsageProvider` (including optional `loadCodeAssist` project discovery with per-account in-memory cache).
   - Wire `GeminiUsageProvider` into `ProviderRegistry.makeDefault`.
   - Add `CLITool.gemini` with `LoginCheck.geminiSignIn`, Google's Antigravity CLI installer URLs, and `CLITool.geminiLoginStatus`.
5. **App & Widget UI (`Mac/App/`, `Mac/Widget/`)**
   - Wire `FileGeminiAuthReader` in `UsageViewModel`.
   - Add `.gemini` handling in `ProviderIcon`, `LimitPalette`, `ProviderStripItem`, `MenuBarLabelView`, `MenuContentView`, `DesktopPanelView`, `PreferencesView`, `SetupView`, `SetupModel`, `WhatsNew`, and `Mac/Widget/UsageWidgetView`.
6. **Tests (`Tests/UsageCoreTests/`)**
   - Add fixtures `gemini_oauth_creds.json` and `gemini_quota_response.json`.
   - Add `GeminiAuthReaderTests`, `GeminiHTTPClientTests`, `GeminiUsageDTOTests`, `GeminiUsageMapperTests`, `GeminiUsageProviderTests`, `GeminiUsageProviderContractTests`, `GeminiUsageLogTests`, and `GeminiRefresherTests`.
   - Update `Stubs`, `ProviderIDTests`, `ProviderRegistryTests`, `AnalyticsFailureTests`, `NetworkRecoveryTests`, `SetupStateTests`, and `SignInScriptTests`.
