using System.Windows.Media;
using Gas.Core;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Panel;

public sealed record PanelModel
{
    public bool Horizontal { get; init; }
    public bool Extended { get; init; }
    public bool Minimized { get; init; }
    public double ContentOpacity { get; init; } = 1;
    public IReadOnlyList<PanelItem> Items { get; init; } = [];
    public string AgeText { get; init; } = "";
    public double BlinkPeriodSeconds { get; init; } = 0.5;
    public int Blinks { get; init; } = 10;
    public bool Dot { get; init; }
    public SeasonalTheme Seasonal { get; init; }

    public static PanelModel Build(StateMessage? state, ThemePalette theme, bool engineRunning = true)
    {
        var settings = state?.Settings;
        var transparency = Math.Clamp(SettingValues.Number(settings, SettingKeys.PanelTransparency, 0.05), 0, 1);
        var minimized = SettingValues.Bool(settings, SettingKeys.PanelMinimized, false);
        return new PanelModel
        {
            Horizontal = SettingValues.Bool(settings, SettingKeys.PanelHorizontal, false),
            Extended = !minimized && SettingValues.Bool(settings, SettingKeys.PanelExtended, false),
            Minimized = minimized,
            ContentOpacity = 1 - 0.9 * transparency,
            Items = state is null ? [] : state.Providers.Select(provider => PanelItem.Build(provider, theme, engineRunning)).ToList(),
            AgeText = state?.Providers.FirstOrDefault()?.AgeText ?? "",
            BlinkPeriodSeconds = state is { Alerts.BlinkPeriod: > 0 } ? state.Alerts.BlinkPeriod : 0.5,
            Blinks = state is { Alerts.Blinks: > 0 } ? state.Alerts.Blinks : 10,
            Dot = state is { Tray.Dot: true },
            Seasonal = SeasonalThemes.Parse(state?.Panel.SeasonalTheme),
        };
    }
}

public sealed record BarLayer(double Fraction, Brush Brush);

public sealed record BarMark(double Fraction, Brush Brush, string HelpText);

public sealed record PanelBar
{
    public string PercentText { get; init; } = "—";
    public BarLayer? Fill { get; init; }
    public string Letter { get; init; } = "";
    public BarMark? Scoped { get; init; }
    public string HelpText { get; init; } = "";
}

public sealed record PanelItem
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public ImageSource? IconMask { get; init; }
    public string? IconGlyph { get; init; }
    public Brush IconBrush { get; init; } = Brushes.Transparent;
    public double IconScale { get; init; } = 1;
    public string PercentText { get; init; } = "—";
    public string MinimizedText { get; init; } = "—";
    public bool MinimizedLowFuel { get; init; }
    public BarLayer? Back { get; init; }
    public BarLayer? Front { get; init; }
    public BarMark? WeeklyTick { get; init; }
    public BarMark? Scoped { get; init; }
    public IReadOnlyList<PanelBar> DoubleBars { get; init; } = [];
    public string HelpText { get; init; } = "";
    public string? StatusGlyph { get; init; }
    public Brush StatusBrush { get; init; } = Brushes.Transparent;
    public bool LowFuel { get; init; }
    public string? AlertBadge { get; init; }
    public DateTimeOffset? AlertStartedAt { get; init; }
    public Brush BadgeBrush { get; init; } = Brushes.Transparent;
    public string? ResetsText { get; init; }
    public string? ResetsHelp { get; init; }
    public bool ResetsNew { get; init; }
    public bool ResetsClickable { get; init; }
    public Brush ResetsBrush { get; init; } = Brushes.Transparent;

    // SwiftUI hands the bar's capsules the stack's full width, which its widest mark sets.
    public double BarDrawWidth => WeeklyTick is not null ? 14 : Scoped is not null ? 10 : 8;

    public static PanelItem Build(ProviderState provider, ThemePalette theme, bool engineRunning)
    {
        LimitState? Find(string? id) => id is null ? null : provider.Limits.FirstOrDefault(limit => limit.Id == id);
        BarLayer? Front(LimitState? limit) => limit is null ? null : new BarLayer(Fraction(limit), theme.FrontLayer(limit.Severity));
        BarMark? Mark(LimitState? limit, Brush brush) => limit is null ? null : new BarMark(Fraction(limit), brush, limit.HelpText);

        var back = Find(provider.Panel.BackLimitId);
        var weekly = Find(provider.WeeklyLimitId);
        var scopedLimit = Find(provider.ScopedLimitId);
        var scoped = scopedLimit is null ? null : Mark(scopedLimit, theme.Bar(scopedLimit.Palette, scopedLimit.PurpleLevel));
        var doubleBars = provider.Panel.DoubleBarLimitIds
            .Select(id => Find(id))
            .OfType<LimitState>()
            .Select(limit => new PanelBar
            {
                PercentText = limit.ShortPercentText,
                Fill = Front(limit),
                Letter = limit.BarLetter,
                Scoped = limit.Id == provider.WeeklyLimitId ? scoped : null,
                HelpText = limit.HelpText,
            })
            .ToList();
        if (doubleBars.Count == 0) doubleBars.Add(new PanelBar());
        var resetsClickable = engineRunning && ResetUse.Offers(provider.Resets);
        var veiled = provider.Status.Kind != "ok" && provider.Limits.Count > 0;
        var badge = provider.Alert?.Badge;
        var percentText = string.IsNullOrEmpty(provider.Panel.PercentText) ? "—" : provider.Panel.PercentText;
        var minimizedText = string.IsNullOrEmpty(provider.Panel.MinimizedText) ? null : provider.Panel.MinimizedText;
        return new PanelItem
        {
            Id = provider.Id,
            Name = provider.Name,
            IconMask = ProviderIcons.Mask(provider.Id),
            IconGlyph = ProviderIcons.Mask(provider.Id) is null ? ProviderIcons.Glyph(provider.Id, provider.Name) : null,
            IconBrush = provider.Id == "claude" ? theme.ClaudeTint : theme.PanelText,
            IconScale = provider.Id == "claude" ? 1.3 : 1,
            PercentText = percentText,
            MinimizedText = minimizedText ?? percentText,
            MinimizedLowFuel = minimizedText is not null && provider.Panel.MinimizedLowFuel,
            Back = back is null ? null : new BarLayer(Fraction(back), ThemePalette.BackLayer(back.Severity)),
            Front = Front(Find(provider.Panel.FrontLimitId)),
            WeeklyTick = Mark(weekly, theme.PanelTick),
            Scoped = scoped,
            DoubleBars = doubleBars,
            HelpText = provider.HelpText,
            StatusGlyph = veiled ? ProviderView.StatusGlyphFor(provider.Status.Kind) : null,
            StatusBrush = theme.Tone(provider.Status.Tone),
            LowFuel = provider.LowFuel,
            AlertBadge = badge,
            AlertStartedAt = provider.Alert?.StartedAt,
            BadgeBrush = badge switch
            {
                "lowFuel" => theme.Orange,
                "critical" => theme.Red,
                _ => theme.Yellow,
            },
            ResetsText = string.IsNullOrEmpty(provider.Panel.ResetsText) ? null : provider.Panel.ResetsText,
            ResetsHelp = provider.Panel.ResetsHelp is { } help ? ResetsView.Help(help, resetsClickable) : null,
            ResetsNew = provider.Panel.ResetsNew,
            ResetsClickable = resetsClickable,
            ResetsBrush = theme.Green,
        };
    }

    private static double Fraction(LimitState limit) =>
        Math.Clamp(double.IsFinite(limit.BarFraction) ? limit.BarFraction : 0, 0, 1);
}

public static class PanelVisibility
{
    public static bool AlertShowing(AlertsState? alerts, DateTimeOffset now) =>
        alerts is { Active: true } && (alerts.EndsAt is not { } end || now < end);

    public static bool ShouldShow(StateMessage? state, DateTimeOffset now) =>
        state is not null
        && (SettingValues.Bool(state.Settings, SettingKeys.ShowDesktopPanel, true) || AlertShowing(state.Alerts, now));

    public static bool BadgeOn(DateTimeOffset startedAt, DateTimeOffset now, double periodSeconds, int blinks)
    {
        var elapsed = (now - startedAt).TotalSeconds;
        if (periodSeconds <= 0 || elapsed < 0 || elapsed >= blinks * periodSeconds * 2) return false;
        return (int)Math.Floor(elapsed / periodSeconds) % 2 == 0;
    }
}
