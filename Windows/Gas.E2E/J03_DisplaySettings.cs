namespace Gas.E2E;

public class J03_DisplaySettings : GasTestCase
{
    [Fact]
    public void J03_DisplaySettingsChangeThePopup() => Journey(gas =>
    {
        gas.Launch();
        gas.OpenPopup();
        gas.WaitUntil("Claude's session shows 28% left", () => SessionPercent(gas) == 28);
        gas.WaitUntil("Claude's session has a reset line", () => ResetWording(gas).Length > 0);
        var countdown = ResetWording(gas);

        gas.OpenSettings();
        gas.SetToggle(Ids.UsageDisplay, false);
        gas.OpenPopup();
        gas.WaitUntil("Claude's session shows 72% used with Show remaining off", () => SessionPercent(gas) == 72);
        gas.WaitUntil("Show remaining leaves the reset line as it was", () => ResetWording(gas) == countdown);

        gas.OpenSettings();
        gas.SetToggle(Ids.UsageDisplay, true);
        gas.SetToggle(Ids.ShowResetCountdown, false);
        gas.OpenPopup();
        gas.WaitUntil("Claude's session shows 28% left again", () => SessionPercent(gas) == 28);
        gas.WaitUntil("the reset line shows a time of day with Show time left off", () => ResetWording(gas) is { Length: > 0 } wording && wording != countdown);

        gas.OpenSettings();
        gas.SetToggle(Ids.ShowResetCountdown, true);
        gas.OpenPopup();
        gas.WaitUntil("the reset line counts down again", () => ResetWording(gas) == countdown);
    });

    private static int? SessionPercent(GasApp gas) => gas.Percent("claude", "session");

    /// Without its digits, because the countdown also changes by itself every minute.
    private static string ResetWording(GasApp gas) =>
        string.Concat(gas.Text(Ids.LimitReset("claude", "session")).Where(letter => !char.IsDigit(letter)));
}
