namespace Gas.E2E;

public class J12_Holiday : GasTestCase
{
    [Fact]
    public void J12_HolidayDecorationFollowsItsSetting() => Journey(gas =>
    {
        gas.Launch(environment: new Dictionary<string, string> { ["GAS_DEBUG_THEME"] = "christmas" });
        gas.WaitUntilShown(Ids.Panel);
        gas.WaitUntil("the hat sits on the panel's top left corner", () =>
        {
            var hat = gas.Bounds(Ids.PanelHoliday);
            var panel = gas.PanelRect();
            return !hat.IsEmpty && hat.IntersectsWith(panel) && hat.Top < panel.Top && Math.Abs(hat.Left + hat.Width / 2 - panel.Left) < hat.Width / 2;
        });

        gas.OpenSettings();
        gas.SetToggle(Ids.HolidayDecoration, false);
        gas.WaitUntilGone(Ids.PanelHoliday, "the decoration goes away with its setting");
        gas.WaitUntilShown(Ids.Panel);
    });
}
