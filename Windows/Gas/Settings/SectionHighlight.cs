namespace Gas.Settings;

public sealed record SettingsSection(string Id, string Name, string Glyph);

public static class SettingsSections
{
    public static readonly IReadOnlyList<SettingsSection> All =
    [
        new("general", "General", ""),
        new("display", "Display", ""),
        new("providers", "Providers", ""),
        new("notifications", "Notifications", ""),
        new("floatingPanel", "Floating panel", ""),
        new("about", "About", ""),
    ];

    public static int About => All.Count - 1;
}

public static class SectionHighlight
{
    private const double Slack = 0.5;

    public static int Pick(IReadOnlyList<double> sectionTops, double offset, double viewport, double extent, int? clicked, bool scrolledByHand)
    {
        if (sectionTops.Count == 0) return -1;
        if (clicked is { } chosen && !scrolledByHand) return Math.Clamp(chosen, 0, sectionTops.Count - 1);
        var scrollable = extent - viewport;
        if (scrollable > Slack && offset >= scrollable - Slack) return sectionTops.Count - 1;
        var picked = 0;
        for (var index = 1; index < sectionTops.Count; index++)
        {
            if (sectionTops[index] <= offset + Slack) picked = index;
        }
        return picked;
    }
}
