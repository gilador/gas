using Gas.Settings;

namespace Gas.Tests;

public class SectionHighlightTests
{
    private static readonly double[] Tops = [2, 80, 330, 640, 820, 1010];
    private const double Viewport = 600;
    private const double Extent = 1400;
    private const double End = Extent - Viewport;

    private static int Pick(double offset, int? clicked = null, bool byHand = false) =>
        SectionHighlight.Pick(Tops, offset, Viewport, Extent, clicked, byHand);

    [Fact]
    public void TheSidebarListsTheSectionsInPageOrder()
    {
        Assert.Equal(["General", "Display", "Providers", "Notifications", "Floating panel", "About"], SettingsSections.All.Select(section => section.Name));
        Assert.Equal(SettingsSections.All.Count, SettingsSections.All.Select(section => section.Glyph).Distinct().Count());
        Assert.Equal(SettingsSections.All.Count - 1, SettingsSections.About);
    }

    [Fact]
    public void AtTheTopTheFirstSectionIsHighlighted()
    {
        Assert.Equal(0, Pick(0));
    }

    [Fact]
    public void TheSectionAtTheTopOfThePageIsHighlighted()
    {
        Assert.Equal(1, Pick(200));
        Assert.Equal(2, Pick(500));
        Assert.Equal(3, Pick(700));
    }

    [Fact]
    public void ASectionStartingExactlyAtTheTopIsHighlighted()
    {
        Assert.Equal(2, Pick(330));
        Assert.Equal(1, Pick(329));
        Assert.Equal(2, Pick(329.6));
    }

    [Fact]
    public void TheEndOfThePageHighlightsAbout()
    {
        Assert.Equal(SettingsSections.About, Pick(End));
        Assert.Equal(SettingsSections.About, Pick(End - 0.4));
        Assert.Equal(3, Pick(End - 1));
    }

    [Fact]
    public void AClickedSectionStaysHighlightedRightAfterTheClick()
    {
        Assert.Equal(2, Pick(330, clicked: 2));
        Assert.Equal(0, Pick(0, clicked: 0));
    }

    [Fact]
    public void AClickedSectionThatCannotReachTheTopStaysHighlighted()
    {
        Assert.Equal(4, Pick(End, clicked: 4));
        Assert.Equal(3, Pick(End, clicked: 3));
    }

    [Fact]
    public void TheClickedSectionStaysHighlightedDuringTheAnimation()
    {
        foreach (var offset in new[] { 0.0, 120, 300, 500, 639 }) Assert.Equal(3, Pick(offset, clicked: 3));
        foreach (var offset in new[] { 700.0, 400, 100, 3 }) Assert.Equal(0, Pick(offset, clicked: 0));
    }

    [Fact]
    public void AScrollByHandAfterAClickFollowsThePageAgain()
    {
        Assert.Equal(2, Pick(500, clicked: 4, byHand: true));
        Assert.Equal(SettingsSections.About, Pick(End, clicked: 4, byHand: true));
        Assert.Equal(0, Pick(0, clicked: 5, byHand: true));
    }

    [Fact]
    public void AShortPageThatFitsHighlightsTheFirstSectionUntilAClick()
    {
        double[] tops = [2, 60, 120, 180, 240, 300];
        Assert.Equal(0, SectionHighlight.Pick(tops, 0, 700, 500, null, false));
        Assert.Equal(0, SectionHighlight.Pick(tops, 0, 700, 500, null, true));
        Assert.Equal(4, SectionHighlight.Pick(tops, 0, 700, 500, 4, false));
        Assert.Equal(0, SectionHighlight.Pick(tops, 0, 700, 500, 4, true));
    }

    [Fact]
    public void NoSectionsMeansNoHighlight()
    {
        Assert.Equal(-1, SectionHighlight.Pick([], 0, 600, 1400, null, false));
    }
}
