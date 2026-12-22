using System.Text.Json;
using System.Text.Json.Serialization;

namespace Gas.Protocol;

public abstract record EngineMessage;

public sealed record HelloMessage : EngineMessage
{
    public int Protocol { get; init; }
    public string EngineVersion { get; init; } = "";
    public string Platform { get; init; } = "";
}

public sealed record NotifyMessage : EngineMessage
{
    public string Id { get; init; } = "";
    public string Provider { get; init; } = "";
    public string Title { get; init; } = "";
    public string Body { get; init; } = "";
    public string Level { get; init; } = "";
}

public sealed record DiagnosticsMessage : EngineMessage
{
    public string Text { get; init; } = "";
}

public sealed record StateMessage : EngineMessage
{
    public DateTimeOffset? GeneratedAt { get; init; }
    public bool Loading { get; init; }
    public IReadOnlyList<ProviderState> Providers { get; init; } = [];
    public IReadOnlyList<AvailableProvider> AvailableProviders { get; init; } = [];
    public string? FooterText { get; init; }
    public TrayState Tray { get; init; } = new();
    public IReadOnlyDictionary<string, JsonElement> Settings { get; init; } = new Dictionary<string, JsonElement>();
    public RefreshState Refresh { get; init; } = new();
    public AlertsState Alerts { get; init; } = new();
    public SetupState? Setup { get; init; }
    public FirstRunState? FirstRun { get; init; }
    public WhatsNewState WhatsNew { get; init; } = new();
    public FloatingPanelState Panel { get; init; } = new();
    public UpdateState Update { get; init; } = new();
}

public sealed record UpdateState
{
    public string Phase { get; init; } = "idle";
    public string? Version { get; init; }
    public bool Dot { get; init; }
    public UpdateBanner? Banner { get; init; }
    public string StatusText { get; init; } = "";
    public string CheckLabel { get; init; } = "";
    public bool CheckEnabled { get; init; } = true;
    public string? InstallLabel { get; init; }
    public string ReleasePageUrl { get; init; } = "";
}

public sealed record UpdateBanner
{
    public string Text { get; init; } = "";
    public string Tone { get; init; } = "normal";
    public bool Busy { get; init; }
    public IReadOnlyList<UpdateButton> Buttons { get; init; } = [];
}

public sealed record UpdateButton
{
    public const string Later = "later";
    public const string Install = "install";
    public const string OpenReleasePage = "openReleasePage";

    public string Id { get; init; } = "";
    public string Label { get; init; } = "";
    public string Style { get; init; } = "secondary";
}

public sealed record FloatingPanelState
{
    public string? SeasonalTheme { get; init; }
}

public sealed record AvailableProvider
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public bool Enabled { get; init; }
    public bool CanDisable { get; init; }
    public string? HelpText { get; init; }
}

public sealed record ProviderState
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public bool Enabled { get; init; }
    public ProviderStatus Status { get; init; } = new();
    public DateTimeOffset? FetchedAt { get; init; }
    public string AgeText { get; init; } = "";
    public string? DataFromText { get; init; }
    public string? EmptyText { get; init; }
    public IReadOnlyList<string> PlaceholderLabels { get; init; } = [];
    public DateTimeOffset? NextRefreshAt { get; init; }
    public string? NextRefreshText { get; init; }
    public IReadOnlyList<LimitState> Limits { get; init; } = [];
    public string? HeadlineLimitId { get; init; }
    public string? SessionLimitId { get; init; }
    public string? WeeklyLimitId { get; init; }
    public string? ScopedLimitId { get; init; }
    public PanelState Panel { get; init; } = new();
    public bool LowFuel { get; init; }
    public string? LowFuelText { get; init; }
    public ProviderAlert? Alert { get; init; }
    public string HelpText { get; init; } = "";
    public ResetsState? Resets { get; init; }
}

public sealed record ResetsState
{
    public string CountText { get; init; } = "";
    public string CountHelp { get; init; } = "";
    public string? RowText { get; init; }
    public bool IsNew { get; init; }
    public bool CanUse { get; init; }
    public bool Working { get; init; }
    public string? Offer { get; init; }
    public string? ResultText { get; init; }
    [JsonPropertyName("fallbackURL")]
    public string? FallbackUrl { get; init; }
    public string? FallbackText { get; init; }
    public string UseText { get; init; } = "";
    public string CheckingText { get; init; } = "";
    public string ConfirmTitle { get; init; } = "";
    public string ConfirmDetail { get; init; } = "";
    public string CancelText { get; init; } = "";
}

public sealed record ProviderStatus
{
    public string Kind { get; init; } = "ok";
    public string? Message { get; init; }
    public string Tone { get; init; } = "normal";
    public bool OffersSignIn { get; init; }
    public bool OffersSetup { get; init; }
    public DateTimeOffset? Until { get; init; }
}

public sealed record LimitState
{
    public string Id { get; init; } = "";
    public string Label { get; init; } = "";
    public double PercentUsed { get; init; }
    public int DisplayPercent { get; init; }
    public string PercentText { get; init; } = "";
    public string ShortPercentText { get; init; } = "";
    public double BarFraction { get; init; }
    public string Severity { get; init; } = "normal";
    public string Palette { get; init; } = "";
    public double? PurpleLevel { get; init; }
    public string BarLetter { get; init; } = "";
    public DateTimeOffset? ResetsAt { get; init; }
    public string? ResetText { get; init; }
    public string? ResetHint { get; init; }
    public string? ForecastText { get; init; }
    public bool LowFuel { get; init; }
    public string? LowFuelHint { get; init; }
    public string HelpText { get; init; } = "";
}

public sealed record PanelState
{
    public string PercentText { get; init; } = "";
    public string? BackLimitId { get; init; }
    public string? FrontLimitId { get; init; }
    public IReadOnlyList<string> DoubleBarLimitIds { get; init; } = [];
    public string? MinimizedText { get; init; }
    public bool MinimizedLowFuel { get; init; }
    public string? ResetsText { get; init; }
    public string? ResetsHelp { get; init; }
    public bool ResetsNew { get; init; }
}

public sealed record ProviderAlert
{
    public DateTimeOffset? StartedAt { get; init; }
    public bool Critical { get; init; }
    public bool LowFuel { get; init; }
    public string? Badge { get; init; }
}

public sealed record TrayState
{
    public string Text { get; init; } = "–";
    public string? ProviderId { get; init; }
    public string Severity { get; init; } = "normal";
    public bool LowFuel { get; init; }
    public bool Dot { get; init; }
    public string Tooltip { get; init; } = "gas";
}

public sealed record RefreshState
{
    public bool InFlight { get; init; }
    public bool ManualAllowed { get; init; }
    public DateTimeOffset? ManualAllowedAt { get; init; }
    public string? ManualWaitText { get; init; }
}

public sealed record AlertsState
{
    public bool Active { get; init; }
    public DateTimeOffset? EndsAt { get; init; }
    public double BlinkPeriod { get; init; }
    public int Blinks { get; init; }
}

public sealed record SetupState
{
    public string Title { get; init; } = "";
    public string Subtitle { get; init; } = "";
    public string DoneLabel { get; init; } = "";
    public IReadOnlyList<SetupRow> Rows { get; init; } = [];
    public bool Busy { get; init; }
    public bool NeedsAttention { get; init; }
    public int OpenRequest { get; init; }
}

public sealed record SetupRow
{
    public string Provider { get; init; } = "";
    public string Name { get; init; } = "";
    public string Kind { get; init; } = "";
    public string Title { get; init; } = "";
    public string StatusText { get; init; } = "";
    public string Tone { get; init; } = "normal";
    public bool Busy { get; init; }
    public bool NeedsAttention { get; init; }
    public IReadOnlyList<SetupButton> Buttons { get; init; } = [];
    public string? InstallPageUrl { get; init; }
}

public sealed record SetupButton
{
    public string Id { get; init; } = "";
    public string Label { get; init; } = "";
    public string Style { get; init; } = "primary";
}

public sealed record WhatsNewState
{
    public bool Unseen { get; init; }
    public string Title { get; init; } = "";
    public int Revision { get; init; }
    public IReadOnlyList<WhatsNewItem> Items { get; init; } = [];
    public IReadOnlyList<WhatsNewRelease> History { get; init; } = [];
}

public sealed record WhatsNewRelease
{
    public string Version { get; init; } = "";
    public IReadOnlyList<WhatsNewItem> Items { get; init; } = [];
}

public sealed record WhatsNewItem
{
    public string Icon { get; init; } = "";
    public string Title { get; init; } = "";
    public string Detail { get; init; } = "";
}

public sealed record FirstRunState
{
    public bool Ready { get; init; }
    public bool OpenSetup { get; init; }
}
