using System.Drawing;

namespace Gas.E2E;

public class J06_DragAndRestart : GasTestCase
{
    /// Above the panel there is also the holiday decoration, which stays on the screen too.
    private const int RoomAbove = 40;

    [Fact]
    public void J06_PanelDragsAndKeepsItsPlaceAfterARestart() => Journey(gas =>
    {
        gas.Launch();
        gas.WaitUntilShown(Ids.PanelProvider("openai"), Ids.Panel);
        var before = gas.SettledPanel("the panel is on the screen", Desktop.FullyOnAScreen);
        // The panel is almost as tall as a small screen, so there it can only go up a little.
        var move = new[] { new Size(200, 100), new Size(200, -100), new Size(200, -50) }.FirstOrDefault(move => Fits(before, move));
        Assert.False(move.IsEmpty, $"no room on the screen to drag the panel from {before}");

        // An icon near the middle: the panel drags from anywhere, not only from its handle.
        gas.Drag(Ids.PanelProvider("openai"), move);
        var dropped = gas.SettledPanel("the panel moves with a drag on an icon", panel => panel.Location != before.Location);
        AssertNear(before.Location + move, dropped.Location, "the panel did not follow the pointer");
        Assert.False(gas.Shown(Ids.Popup), "the drag opened the popup like a click");

        gas.Quit();
        gas.Launch(fresh: false);
        var restarted = gas.SettledPanel("the panel is back at its size after a restart",
            panel => Math.Abs(panel.Width - dropped.Width) <= 1 && Math.Abs(panel.Height - dropped.Height) <= 1);
        AssertNear(dropped.Location, restarted.Location, "the panel is not where it was before the restart");
    });

    private static bool Fits(Rectangle panel, Size move)
    {
        var target = new Rectangle(panel.Location + move, panel.Size);
        return Desktop.FullyOnAScreen(Rectangle.FromLTRB(target.Left, target.Top - RoomAbove, target.Right, target.Bottom));
    }

    private static void AssertNear(Point expected, Point actual, string otherwise) =>
        Assert.True(Math.Abs(expected.X - actual.X) <= 2 && Math.Abs(expected.Y - actual.Y) <= 2, $"{otherwise}: expected {expected}, got {actual}");
}
