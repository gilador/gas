using System.Drawing;

namespace Gas.E2E;

public class J05_PanelModes : GasTestCase
{
    [Fact]
    public void J05_PanelModesChangeThePanelAndKeepItOnScreen() => Journey(gas =>
    {
        gas.Launch();
        var upright = Panel(gas, "the panel is a tall strip", panel => panel.Height > panel.Width);
        gas.OpenSettings();

        gas.SetToggle(Ids.PanelExtended, true);
        Panel(gas, "Double bars makes the panel wider", panel => panel.Width > upright.Width + 1);
        gas.SetToggle(Ids.PanelExtended, false);
        Panel(gas, "the panel is as before without Double bars", panel => SameSize(panel, upright));

        gas.SetToggle(Ids.PanelMinimized, true);
        Panel(gas, "Minimized panel makes the panel shorter", panel => panel.Height < upright.Height - 1);
        gas.WaitUntil("Double bars cannot be clicked while the panel is minimized", () => gas.Shown(Ids.PanelExtended) && !gas.Enabled(Ids.PanelExtended));
        gas.SetToggle(Ids.PanelMinimized, false);
        Panel(gas, "the panel is as before without Minimized panel", panel => SameSize(panel, upright));

        gas.SetToggle(Ids.PanelHorizontal, true);
        var horizontal = Panel(gas, "Horizontal panel makes the panel wider than tall", panel => panel.Width > panel.Height);

        gas.SetToggle(Ids.PanelExtended, true);
        // The two bars lie on top of each other here, so the panel grows in height.
        Panel(gas, "Double bars makes the horizontal panel taller", panel => panel.Height > horizontal.Height + 1 && panel.Width > panel.Height);
        gas.SetToggle(Ids.PanelExtended, false);
        Panel(gas, "the horizontal panel is as before without Double bars", panel => SameSize(panel, horizontal));

        gas.SetToggle(Ids.PanelMinimized, true);
        Panel(gas, "Minimized panel makes the horizontal panel narrower", panel => panel.Width < horizontal.Width - 1 && panel.Width > panel.Height);
    });

    private static Rectangle Panel(GasApp gas, string what, Func<Rectangle, bool> condition)
    {
        var panel = gas.SettledPanel(what, condition);
        Assert.True(Desktop.FullyOnAScreen(panel), $"{what}, but part of it is off the screen: {panel}");
        return panel;
    }

    private static bool SameSize(Rectangle one, Rectangle other) =>
        Math.Abs(one.Width - other.Width) <= 1 && Math.Abs(one.Height - other.Height) <= 1;
}
