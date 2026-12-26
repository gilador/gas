namespace Gas.E2E;

public class J11_Resets : GasTestCase
{
    /// What the badge shows for two resets and for one.
    private const string Two = "1+";
    private const string One = "1";

    [Fact]
    public void J11_UseResetAsksFirstAndTheCountDrops() => Journey(gas =>
    {
        var count = Ids.Resets("openai");
        var use = Ids.UseReset("openai");
        gas.Launch(environment: new Dictionary<string, string> { ["GAS_DEBUG_RESETS"] = "2" });
        gas.OpenPopup();
        gas.WaitUntilShown(count, Ids.Popup);
        Assert.Equal(Two, gas.Text(count));

        gas.Click(use);
        gas.WaitUntilShown(Ids.Dialog);
        gas.CancelDialog();
        gas.OpenPopup();
        gas.WaitUntilShown(use, Ids.Popup);
        // The count drops only at the end of an attempt, but the button is off from its start.
        Assert.True(gas.Enabled(use), "Cancel started to use a reset");
        Assert.Equal(Two, gas.Text(count));

        gas.Click(use);
        gas.WaitUntilShown(Ids.Dialog);
        gas.Click(Ids.DialogPrimary);
        gas.WaitUntilGone(Ids.Dialog, "the dialog closes after a yes");
        gas.OpenPopup();
        gas.WaitUntil("one reset is left after a yes", () => gas.Text(count) == One);
    });
}
