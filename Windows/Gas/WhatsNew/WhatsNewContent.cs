using Gas.Protocol;

namespace Gas.WhatsNew;

public sealed record WhatsNewEntry(string Glyph, string Title, string Detail)
{
    public string AutomationId { get; init; } = "";
}

public sealed record WhatsNewReleaseEntry(string Version, IReadOnlyList<WhatsNewEntry> Items);

public sealed record WhatsNewContent(string Title, IReadOnlyList<WhatsNewEntry> Items)
{
    public IReadOnlyList<WhatsNewReleaseEntry> History { get; init; } = [];

    public static WhatsNewContent Build(WhatsNewState state)
    {
        var next = 0;
        IReadOnlyList<WhatsNewEntry> Entries(IEnumerable<WhatsNewItem> items) =>
            items.Select(item => new WhatsNewEntry(WhatsNewGlyphs.For(item.Icon), item.Title, item.Detail) { AutomationId = $"whatsnew.item.{next++}" }).ToList();
        return new(state.Title, Entries(state.Items))
        {
            History = state.History.Select(release => new WhatsNewReleaseEntry(release.Version, Entries(release.Items))).ToList(),
        };
    }
}

public static class WhatsNewGlyphs
{
    public const string Default = "";

    private static readonly Dictionary<string, string> ByIcon = new()
    {
        ["gemini"] = "\ue735",
        ["resets"] = Panel.PanelView.ResetGlyph,
        ["heart"] = Settings.HeartBurst.Glyph,
        ["sidebar"] = "",
        ["panel"] = "",
        ["login"] = "",
        ["update"] = "",
        ["fixes"] = "",
        ["holiday"] = "",
        ["holiday-christmas"] = "",
        ["holiday-newyear"] = "",
    };

    public static string For(string? icon) => icon is not null && ByIcon.TryGetValue(icon, out var glyph) ? glyph : Default;
}

public sealed class WhatsNewTracker
{
    private readonly Action<EngineCommand> _send;

    public WhatsNewTracker(Action<EngineCommand> send) => _send = send;

    public bool SectionOpen { get; private set; }

    public bool WindowOpen { get; private set; }

    public bool OpenSection()
    {
        if (SectionOpen) return false;
        SectionOpen = true;
        _send(new WhatsNewSeenCommand());
        return true;
    }

    public void CloseSection() => SectionOpen = false;

    public bool OpenWindow()
    {
        if (WindowOpen) return false;
        WindowOpen = true;
        _send(new WhatsNewSeenCommand());
        return true;
    }

    public void WindowClosed() => WindowOpen = false;
}
