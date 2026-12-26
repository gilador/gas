namespace Gas.E2E;

public class J04_Providers : GasTestCase
{
    [Fact]
    public void J04_ProvidersTurnOffExceptTheLast() => Journey(gas =>
    {
        gas.Launch();
        gas.OpenPopup();
        Check(gas, GasApp.Providers);

        gas.OpenSettings();
        gas.SetToggle(Ids.SettingsProvider("xai"), false);
        gas.OpenPopup();
        Check(gas, ["claude", "openai", "gemini"]);

        gas.OpenSettings();
        gas.SetToggle(Ids.SettingsProvider("openai"), false);
        gas.SetToggle(Ids.SettingsProvider("gemini"), false);
        var last = Ids.SettingsProvider("claude");
        gas.WaitUntil("the switch of the last provider cannot be clicked", () => gas.Shown(last) && !gas.Enabled(last));
        Assert.True(gas.IsOn(last), "the last provider is off");

        gas.SetToggle(Ids.SettingsProvider("gemini"), true);
        gas.WaitUntil("Claude can be turned off again with a second provider on", () => gas.Enabled(last));
        Assert.True(gas.IsOn(last), "Claude went off by itself");
        gas.OpenPopup();
        Check(gas, ["claude", "gemini"]);
    });

    private static void Check(GasApp gas, string[] shown)
    {
        foreach (var provider in shown)
        {
            gas.WaitUntilShown(Ids.PopupProvider(provider), Ids.Popup);
            gas.WaitUntilShown(Ids.PanelProvider(provider), Ids.Panel);
        }
        foreach (var provider in GasApp.Providers.Except(shown))
        {
            gas.WaitUntilGone(Ids.PopupProvider(provider), $"{provider} is off and leaves the popup");
            gas.WaitUntilGone(Ids.PanelProvider(provider), $"{provider} is off and leaves the panel");
        }
        Assert.True(gas.Shown(Ids.Popup), "the popup closed during the check");
    }
}
