namespace Gas.E2E;

public class J01_FirstRun : GasTestCase
{
    [Fact]
    public void J01_FirstRunWithEverythingReady() => Journey(gas =>
    {
        gas.Launch();
        gas.WaitUntil("gas has decided about the first run", () => gas.SavedSettings().Contains("\"setupShown\""));
        Assert.False(gas.Shown(Ids.Setup), "Setup opened by itself");

        gas.WaitUntilShown(Ids.Panel);
        gas.WaitUntil("the panel is fully on a screen", () => Desktop.FullyOnAScreen(gas.PanelRect()));

        gas.OpenPopup();
        gas.WaitUntil("the popup has a fetch time", () => gas.UpdatedAt() is not null);
        var before = gas.UpdatedAt();
        gas.OpenSetup();
        foreach (var provider in GasApp.Providers) gas.WaitUntilShown(Ids.SetupRow(provider), Ids.Setup);
        gas.WaitUntil("Setup has one row per provider, in display order", () => gas.IdsInside(Ids.Setup, Ids.SetupRows).SequenceEqual(GasApp.Providers.Select(Ids.SetupRow)));

        gas.Launch(fresh: false);
        gas.OpenPopup();
        gas.WaitUntil("the restarted app has fetched", () => gas.UpdatedAt() > before);
        Assert.False(gas.Shown(Ids.Setup), "Setup opened by itself");
    });
}
