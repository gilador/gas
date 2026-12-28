namespace Gas.E2E;

public class J02_Popup : GasTestCase
{
    private static readonly (string Provider, string Limit, int Used)[] PercentUsed =
    [
        ("claude", "session", 72), ("claude", "weekly_all", 41),
        ("openai", "session", 91), ("openai", "weekly_all", 88),
        ("xai", "monthly", 23),
        ("gemini", "session", 18), ("gemini", "weekly_all", 52),
    ];

    [Fact]
    public void J02_PopupShowsUsageAndRefreshes() => Journey(gas =>
    {
        gas.Launch();
        gas.OpenPopup();
        gas.WaitUntilShown(Ids.PopupDevBuild, Ids.Popup);

        foreach (var provider in GasApp.Providers) gas.WaitUntilShown(Ids.PopupProvider(provider), Ids.Popup);
        // Each new state builds the rows again, and until then a row has no place and no text.
        gas.WaitUntil("the providers are in display order", () =>
        {
            var tops = GasApp.Providers.Select(provider => gas.Bounds(Ids.PopupProvider(provider))).TakeWhile(row => !row.IsEmpty).Select(row => row.Top).ToList();
            return tops.Count == GasApp.Providers.Length && tops.Zip(tops.Skip(1)).All(pair => pair.First < pair.Second);
        });

        foreach (var (provider, limit, used) in PercentUsed)
        {
            var value = Ids.LimitValue(provider, limit);
            gas.WaitUntilShown(value, Ids.Popup);
            // A fresh install shows what is left.
            gas.WaitUntil($"{value} is {100 - used}", () => gas.Percent(provider, limit) == 100 - used);

            var reset = Ids.LimitReset(provider, limit);
            gas.WaitUntilShown(reset, Ids.Popup);
            gas.WaitUntil($"{reset} has a text", () => gas.Text(reset).Length > 0);
        }

        gas.WaitUntilShown(Ids.PopupUpdated, Ids.Popup);
        gas.WaitUntil("the popup has a fetch time", () => gas.UpdatedAt() is not null);
        var before = gas.UpdatedAt()!.Value;
        // The time has whole seconds, so a refresh in the same second would not show.
        gas.WaitUntil("the next second has started", () => DateTimeOffset.UtcNow >= before.AddSeconds(1));
        gas.Click(Ids.PopupRefresh);
        gas.WaitUntil("Refresh changes the update time", () => gas.UpdatedAt() > before);
    });
}
