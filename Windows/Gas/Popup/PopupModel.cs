using System.Windows;
using System.Windows.Media;
using Gas.Core;
using Gas.Engine;
using Gas.Protocol;
using Gas.Theme;
using Gas.WhatsNew;

namespace Gas.Popup;

public sealed record PopupModel
{
    public string? Banner { get; init; }
    public bool Loading { get; init; }
    public IReadOnlyList<ProviderView> Providers { get; init; } = [];
    public string? FooterText { get; init; }
    public DateTimeOffset? DemoFetchedAt { get; init; }
    public bool RefreshEnabled { get; init; }
    public string RefreshTip { get; init; } = "Refresh now";
    public bool SettingsAvailable { get; init; }
    public bool PanelToggleAvailable { get; init; }
    public bool PanelToggleOn { get; init; }
    public bool DevBuild { get; init; } = !AppVersion.IsOfficial;
    public bool WhatsNewRow { get; init; }
    public WhatsNewContent? WhatsNew { get; init; }
    public UpdateBannerView? Update { get; init; }
    public bool SettingsDot { get; init; }
    public string ReleasePageUrl { get; init; } = "";

    public static PopupModel Build(GasSession session, ThemePalette theme, DateTimeOffset now, bool whatsNewOpen = false)
    {
        var state = session.State;
        var stale = session.IsStale(now);
        var running = session.EngineStatus.Kind == EngineStatusKind.Running;
        return Build(state, session.EngineStatus, stale, running, session.Hooks, theme, now, whatsNewOpen);
    }

    public static PopupModel Build(
        StateMessage? state,
        EngineStatus status,
        bool stale,
        bool engineRunning,
        UiHooks hooks,
        ThemePalette theme,
        DateTimeOffset now,
        bool whatsNewOpen = false)
    {
        var banner = ConnectionText.Banner(status, state is not null, stale, state?.GeneratedAt, now);
        var refresh = state?.Refresh;
        var refreshEnabled = engineRunning && refresh is { InFlight: false, ManualAllowed: true };
        var panelOn = state is not null
            && state.Settings.TryGetValue("showDesktopPanel", out var panel)
            && panel.ValueKind == System.Text.Json.JsonValueKind.True;
        return new PopupModel
        {
            Banner = banner,
            Loading = state is null || state.Loading,
            Providers = state is null
                ? []
                : state.Providers.Select((provider, index) => ProviderView.Build(provider, index == 0, theme, engineRunning, refreshEnabled)).ToList(),
            FooterText = state?.FooterText,
            RefreshEnabled = refreshEnabled,
            RefreshTip = refresh is { ManualAllowed: false, ManualWaitText: { } wait } ? wait : "Refresh now",
            SettingsAvailable = hooks.OpenSettings is not null,
            PanelToggleAvailable = hooks.HasFloatingPanel,
            PanelToggleOn = panelOn,
            WhatsNewRow = state is { WhatsNew.Unseen: true } && !whatsNewOpen,
            WhatsNew = whatsNewOpen && state is not null ? WhatsNewContent.Build(state.WhatsNew) : null,
            Update = state?.Update.Banner is { } update ? UpdateBannerView.Build(update, theme) : null,
            SettingsDot = state is { Update.Dot: true },
            ReleasePageUrl = state?.Update.ReleasePageUrl ?? "",
        };
    }
}

public sealed record UpdateBannerView
{
    public string Text { get; init; } = "";
    public bool Bold { get; init; }
    public bool Busy { get; init; }
    public string? DemoPhase { get; init; }
    public Brush TextBrush { get; init; } = Brushes.Transparent;
    public IReadOnlyList<UpdateButtonView> Buttons { get; init; } = [];

    public static UpdateBannerView Build(UpdateBanner banner, ThemePalette theme)
    {
        var warning = banner.Tone == "warning";
        return new UpdateBannerView
        {
            Text = banner.Text,
            Bold = !warning && !banner.Busy,
            Busy = banner.Busy,
            TextBrush = warning ? theme.OrangeText : theme.Text,
            Buttons = banner.Busy ? [] : banner.Buttons.Select(button => new UpdateButtonView(button.Id, button.Label, button.Style == "primary")).ToList(),
        };
    }
}

public sealed record UpdateButtonView(string Id, string Label, bool Primary);

public enum NoticeAction { None, SignIn, TryAgain, SetUp }

public sealed record ProviderView
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public bool IsFirst { get; init; }
    public ImageSource? IconMask { get; init; }
    public string? IconGlyph { get; init; }
    public Brush IconBrush { get; init; } = Brushes.Transparent;
    public double IconScale { get; init; } = 1;
    public IReadOnlyList<LimitView> Rows { get; init; } = [];
    public bool RowsDimmed { get; init; }
    public string? StatusMessage { get; init; }
    public string StatusGlyph { get; init; } = "";
    public Brush StatusBrush { get; init; } = Brushes.Transparent;
    public bool HasNotice { get; init; }
    public Brush NoticeBackground { get; init; } = Brushes.Transparent;
    public NoticeAction NoticeAction { get; init; }
    public string? NoticeButton { get; init; }
    public string NoticeButtonId => NoticeAction == NoticeAction.SetUp ? "popup.setup" : "";
    public bool NoticeButtonEnabled { get; init; }
    public bool SetupLink { get; init; }
    public string? DataFromText { get; init; }
    public string? EmptyText { get; init; }
    public ResetsView? Resets { get; init; }

    public static ProviderView Build(ProviderState provider, bool isFirst, ThemePalette theme, bool engineRunning, bool refreshEnabled)
    {
        var hasStatus = provider.Status.Kind != "ok" && !string.IsNullOrEmpty(provider.Status.Message);
        var hasLimits = provider.Limits.Count > 0;
        var action = !hasStatus ? NoticeAction.None
            : provider.Status.OffersSignIn ? NoticeAction.SignIn
            : provider.Status.Kind == "accessDenied" ? NoticeAction.TryAgain
            : provider.Status.OffersSetup ? NoticeAction.SetUp
            : NoticeAction.None;
        var rows = hasLimits
            ? provider.Limits.Select(limit => LimitView.Build(limit, theme) with { AutomationId = $"popup.provider.{provider.Id}.limit.{limit.Id}" }).ToList()
            : provider.PlaceholderLabels.Select(label => LimitView.Placeholder(label, theme)).ToList();
        return new ProviderView
        {
            Id = provider.Id,
            Name = provider.Name,
            IsFirst = isFirst,
            IconMask = ProviderIcons.Mask(provider.Id),
            IconGlyph = ProviderIcons.Mask(provider.Id) is null ? ProviderIcons.Glyph(provider.Id, provider.Name) : null,
            IconBrush = provider.Id == "claude" ? theme.ClaudeTint : theme.Text,
            IconScale = provider.Id == "claude" ? 1.3 : 1,
            Rows = rows,
            RowsDimmed = hasStatus && hasLimits,
            StatusMessage = hasStatus ? provider.Status.Message : null,
            StatusGlyph = StatusGlyphFor(provider.Status.Kind),
            StatusBrush = theme.Tone(provider.Status.Tone),
            HasNotice = hasStatus,
            NoticeBackground = Tint(provider.Status.Tone == "error" ? theme.Red : theme.Orange),
            NoticeAction = action,
            NoticeButton = action switch
            {
                NoticeAction.SignIn => "Sign in…",
                NoticeAction.TryAgain => "Try again",
                NoticeAction.SetUp => "Set up…",
                _ => null,
            },
            NoticeButtonEnabled = action != NoticeAction.TryAgain || refreshEnabled,
            SetupLink = hasStatus && provider.Status.Kind == "accessDenied" && provider.Status.OffersSetup,
            DataFromText = hasStatus && hasLimits ? provider.DataFromText : null,
            EmptyText = !hasStatus && !hasLimits ? provider.EmptyText : null,
            Resets = provider.Resets is { } resets ? ResetsView.Build(provider.Id, resets, theme, engineRunning) : null,
        };
    }

    private static Brush Tint(SolidColorBrush color)
    {
        var brush = new SolidColorBrush(color.Color) { Opacity = 0.15 };
        brush.Freeze();
        return brush;
    }

    public static string StatusGlyphFor(string kind) => kind switch
    {
        "stale" => "",
        "needsSignIn" => "",
        "accessDenied" => "",
        "rateLimited" => "",
        "error" => "",
        _ => "",
    };
}

public sealed record ResetsView
{
    public const string Glyph = Panel.PanelView.ResetGlyph;
    private const string ClickHelp = ". Click to use it.";

    public string ProviderId { get; init; } = "";
    public string? CountText { get; init; }
    public string CountHelp { get; init; } = "";
    public bool CountClickable { get; init; }
    public string? RowText { get; init; }
    public string? ButtonText { get; init; }
    public bool ButtonEnabled { get; init; }
    public string? ResultText { get; init; }
    public string? FallbackText { get; init; }
    public string? FallbackUrl { get; init; }
    public Brush Brush { get; init; } = Brushes.Transparent;

    public static ResetsView Build(string providerId, ResetsState resets, ThemePalette theme, bool engineRunning)
    {
        var fallbackUrl = Https(resets.FallbackUrl);
        var clickable = engineRunning && ResetUse.Offers(resets);
        return new ResetsView
        {
            ProviderId = providerId,
            CountText = string.IsNullOrEmpty(resets.CountText) ? null : resets.CountText,
            CountHelp = Help(resets.CountHelp, clickable),
            CountClickable = clickable,
            RowText = string.IsNullOrEmpty(resets.RowText) ? null : resets.RowText,
            ButtonText = resets.Working ? resets.CheckingText : resets.CanUse ? resets.UseText : null,
            ButtonEnabled = clickable,
            ResultText = string.IsNullOrEmpty(resets.ResultText) ? null : resets.ResultText,
            FallbackText = fallbackUrl is not null && !string.IsNullOrEmpty(resets.FallbackText) ? resets.FallbackText : null,
            FallbackUrl = fallbackUrl,
            Brush = theme.Green,
        };
    }

    public static string Help(string help, bool clickable) =>
        !clickable && help.EndsWith(ClickHelp, StringComparison.Ordinal) ? help[..^ClickHelp.Length] : help;

    public static string? Https(string? url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme == Uri.UriSchemeHttps ? uri.AbsoluteUri : null;
}

public sealed record LimitView
{
    public string AutomationId { get; init; } = "";
    public string Label { get; init; } = "";
    public string PercentText { get; init; } = "";
    public string? ForecastText { get; init; }
    public GridLength Fill { get; init; } = new(0, GridUnitType.Star);
    public GridLength Rest { get; init; } = new(1, GridUnitType.Star);
    public Brush BarBrush { get; init; } = Brushes.Transparent;
    public Brush LabelBrush { get; init; } = Brushes.Transparent;
    public string? ResetText { get; init; }
    public string? ResetHint { get; init; }
    public bool LowFuel { get; init; }
    public string? LowFuelHint { get; init; }
    public Brush LowFuelBrush { get; init; } = Brushes.Transparent;
    public string? HelpText { get; init; }

    public static LimitView Build(LimitState limit, ThemePalette theme)
    {
        var fraction = Math.Clamp(double.IsFinite(limit.BarFraction) ? limit.BarFraction : 0, 0, 1);
        return new LimitView
        {
            Label = limit.Label,
            PercentText = limit.PercentText,
            ForecastText = string.IsNullOrEmpty(limit.ForecastText) ? null : limit.ForecastText,
            Fill = new GridLength(fraction, GridUnitType.Star),
            Rest = new GridLength(1 - fraction, GridUnitType.Star),
            BarBrush = theme.Bar(limit.Palette, limit.PurpleLevel),
            LabelBrush = theme.Text,
            ResetText = limit.ResetText,
            ResetHint = string.IsNullOrEmpty(limit.ResetHint) ? null : limit.ResetHint,
            LowFuel = limit.LowFuel,
            LowFuelHint = limit.LowFuelHint,
            LowFuelBrush = theme.OrangeText,
            HelpText = limit.HelpText,
        };
    }

    public static LimitView Placeholder(string label, ThemePalette theme) => new()
    {
        Label = label,
        PercentText = "—",
        LabelBrush = theme.SecondaryText,
    };
}
