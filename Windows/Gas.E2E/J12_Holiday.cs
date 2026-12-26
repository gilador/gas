namespace Gas.E2E;

public class J12_Holiday : GasTestCase
{
    [Fact]
    public void J12_HolidayDecorationFollowsItsSetting() => Journey(gas =>
    {
        gas.Launch(environment: new Dictionary<string, string> { ["GAS_DEBUG_THEME"] = "christmas" });
        gas.WaitUntilShown(Ids.Panel);
        gas.WaitUntil("the decoration sits on the panel", () => gas.Bounds(Ids.PanelHoliday).IntersectsWith(gas.PanelRect()));

        gas.OpenSettings();
        gas.SetToggle(Ids.HolidayDecoration, false);
        gas.WaitUntilGone(Ids.PanelHoliday, "the decoration goes away with its setting");
        gas.WaitUntilShown(Ids.Panel);
    });
}
