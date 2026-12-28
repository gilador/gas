using System.Windows;
using Gas.Core;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Tests;

public class PanelTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-12-16T12:00:00Z");
    private static readonly Size PanelSize = new(66, 420);
    private static readonly ScreenArea Primary = new(new Rect(0, 0, 2560, 1392), 1.5, true);
    private static readonly ScreenArea Left = new(new Rect(-1920, 200, 1920, 1040), 1.0, false);

    private static StateMessage State(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static StateMessage WithSettings(StateMessage state, params (string Key, object? Value)[] values)
    {
        var settings = state.Settings.ToDictionary(entry => entry.Key, entry => entry.Value);
        foreach (var (key, value) in values)
        {
            settings[key] = System.Text.Json.JsonSerializer.SerializeToElement(value);
        }
        return state with { Settings = settings };
    }

    [Fact]
    public void DefaultIsNearTheTopRightOfThePrimaryWorkArea()
    {
        var origin = PanelPlacement.Place(null, PanelSize, [Left, Primary]);
        Assert.Equal(new Point(2560 - 66 - 30, 30), origin);
    }

    [Fact]
    public void ASavedPositionOnScreenIsKept()
    {
        Assert.Equal(new Point(400, 300), PanelPlacement.Place(new Point(400, 300), PanelSize, [Left, Primary]));
        Assert.Equal(new Point(-1500, 400), PanelPlacement.Place(new Point(-1500, 400), PanelSize, [Left, Primary]));
    }

    [Fact]
    public void APartlyOffScreenPositionIsPulledInside()
    {
        Assert.Equal(new Point(2560 - 66, 1392 - 420), PanelPlacement.Place(new Point(2540, 1300), PanelSize, [Primary]));
    }

    [Fact]
    public void APositionOffEveryScreenMovesToTheNearestWorkArea()
    {
        Assert.Equal(new Point(-1920, 200), PanelPlacement.Place(new Point(-3000, -500), PanelSize, [Left, Primary]));
        Assert.Equal(new Point(2560 - 66, 600), PanelPlacement.Place(new Point(4000, 600), PanelSize, [Left, Primary]));
    }

    [Fact]
    public void AResizeKeepsTheTopRightCorner()
    {
        var origin = PanelPlacement.KeepTopRight(new Point(2000, 100), new Size(400, 120), [Primary]);
        Assert.Equal(new Point(1600, 100), origin);
    }

    private static readonly Rect Hat = HolidayLayout.Area(false);

    [Fact]
    public void TheHatReachesAboveAndLeftOfThePanel()
    {
        Assert.Equal(-13.6, Hat.X, 6);
        Assert.Equal(-23.2, Hat.Y, 6);
        Assert.Equal(28.8, Hat.Right, 6);
        Assert.Equal(15.2, Hat.Bottom, 6);
        Assert.Equal(Hat, HolidayLayout.Area(true));
        Assert.Equal(new Rect(-20, -35, 64, 58), PanelPlacement.ToPx(Hat, 1.5));
    }

    [Fact]
    public void AHatAtTheTopLeftPushesThePanelInside()
    {
        var origin = PanelPlacement.Place(new Point(0, 0), PanelSize, [Primary], Hat);
        Assert.Equal(new Point(20, 35), origin);
        var hat = HolidayLayout.WindowRectPx(new Rect(origin, PanelSize), 1.5, false);
        Assert.Equal(new Point(0, 0), hat.TopLeft);
    }

    [Fact]
    public void WithoutAHatTheLimitsAreAsBefore()
    {
        Assert.Equal(new Point(0, 0), PanelPlacement.Place(new Point(0, 0), PanelSize, [Primary], null));
        Assert.Equal(new Point(0, 0), PanelPlacement.Place(new Point(-40, -40), PanelSize, [Primary]));
        Assert.Equal(new Point(2560 - 66 - 30, 30), PanelPlacement.Place(null, PanelSize, [Left, Primary], null));
    }

    [Fact]
    public void AHatOnScreenDoesNotMoveThePanel()
    {
        Assert.Equal(new Point(400, 300), PanelPlacement.Place(new Point(400, 300), PanelSize, [Left, Primary], Hat));
        Assert.Equal(new Point(2560 - 66, 1392 - 420), PanelPlacement.Place(new Point(2560 - 66, 1392 - 420), PanelSize, [Primary], Hat));
    }

    [Fact]
    public void TheHatUsesTheScaleOfTheScreenThePanelIsOn()
    {
        Assert.Equal(new Point(-1920 + 14, 200 + 23), PanelPlacement.Place(new Point(-1920, 200), PanelSize, [Left, Primary], Hat));
    }

    [Fact]
    public void AHatWiderThanANarrowPanelStaysInsideOnTheRight()
    {
        var narrow = new Size(30, 40);
        Assert.Equal(new Point(2560 - 44, 500), PanelPlacement.Place(new Point(2560 - 30, 500), narrow, [Primary], Hat));
    }

    [Fact]
    public void ADragToTheTopEdgeWithTheHatStopsWhereTheHatFits()
    {
        Assert.Equal(new Point(500, 35), PanelPlacement.Place(new Point(500, -50), PanelSize, [Primary], Hat));
    }

    [Fact]
    public void ThePanelGoesBackWhenTheHatGoesAway()
    {
        var anchor = new PanelAnchor();
        Assert.Equal(new Point(20, 35), anchor.Start(new Point(0, 0), PanelSize, [Primary], Hat));
        Assert.Equal(new Point(0, 0), anchor.OriginPx);
        Assert.Equal(new Point(0, 0), anchor.Shown(PanelSize, [Primary], null));
        Assert.Equal(new Point(20, 35), anchor.Shown(PanelSize, [Primary], Hat));
    }

    [Fact]
    public void ADragWithTheHatIsTheNewPosition()
    {
        var anchor = new PanelAnchor();
        anchor.Start(new Point(0, 0), PanelSize, [Primary], Hat);
        anchor.Dragged(new Point(100, 35), PanelSize);
        Assert.Equal(new Point(100, 35), anchor.OriginPx);
        Assert.Equal(new Point(100, 35), anchor.Shown(PanelSize, [Primary], null));
    }

    [Fact]
    public void ALayoutFlipWithTheHatKeepsTheUnpushedCorner()
    {
        var anchor = new PanelAnchor();
        anchor.Start(new Point(0, 0), PanelSize, [Primary], Hat);
        var wide = new Size(420, 66);
        Assert.False(anchor.Resized(wide, [Primary]));
        Assert.Equal(new Point(0, 0), anchor.OriginPx);
        Assert.Equal(new Point(20, 35), anchor.Shown(wide, [Primary], Hat));

        var saved = new PanelAnchor();
        saved.Start(new Point(400, 300), PanelSize, [Primary], Hat);
        Assert.True(saved.Resized(wide, [Primary]));
        Assert.Equal(new Point(46, 300), saved.OriginPx);
        Assert.True(saved.Resized(PanelSize, [Primary]));
        Assert.Equal(new Point(400, 300), saved.OriginPx);
    }

    [Fact]
    public void AScreenChangeRefitsTheUnpushedPosition()
    {
        var anchor = new PanelAnchor();
        Assert.Equal(new Point(-1906, 223), anchor.Start(new Point(-1920, 200), PanelSize, [Left, Primary], Hat));
        anchor.Rescreened(PanelSize, [Primary]);
        Assert.Equal(new Point(0, 200), anchor.OriginPx);
        Assert.Equal(new Point(20, 200), anchor.Shown(PanelSize, [Primary], Hat));
    }

    [Fact]
    public void WithoutAHatTheAnchorPlacesAsBefore()
    {
        var anchor = new PanelAnchor();
        Assert.Equal(new Point(2560 - 66 - 30, 30), anchor.Start(null, PanelSize, [Left, Primary], null));
        Assert.Equal(new Point(2560 - 66, 1392 - 420), new PanelAnchor().Start(new Point(2540, 1300), PanelSize, [Primary], null));
    }

    [Fact]
    public void AStillClickIsNotADrag()
    {
        var drag = new PanelDrag();
        drag.Begin(new Point(100, 100), new Point(50, 50), 1.5);
        Assert.Null(drag.Move(new Point(103, 101)));
        Assert.Equal(PanelPressEnd.Click, drag.End(new Point(103, 101)));
    }

    [Fact]
    public void ADragEndSavesTwoSettings()
    {
        var drag = new PanelDrag();
        drag.Begin(new Point(100, 100), new Point(50, 50), 1);
        Assert.Equal(new Point(60, 50), drag.Move(new Point(110, 100)));
        Assert.Equal(PanelPressEnd.Moved, drag.End(new Point(130, 140)));
        Assert.Equal(new Point(80, 90), drag.OriginPx);
        Assert.Equal(
        [
            """{"type":"setSetting","key":"desktopPanelOriginX","value":80}""",
            """{"type":"setSetting","key":"desktopPanelOriginY","value":90}""",
        ], PanelDrag.SaveCommands(drag.OriginPx).Select(command => command.Encode()));
    }

    [Fact]
    public void ThePanelFollowsTheSettingAndAlerts()
    {
        var healthy = State("state-healthy.json");
        Assert.True(PanelVisibility.ShouldShow(healthy, Now));
        var hidden = WithSettings(healthy, (SettingKeys.ShowDesktopPanel, false));
        Assert.False(PanelVisibility.ShouldShow(hidden, Now));
        var alerting = hidden with { Alerts = new AlertsState { Active = true, EndsAt = Now.AddSeconds(10), BlinkPeriod = 0.5, Blinks = 10 } };
        Assert.True(PanelVisibility.ShouldShow(alerting, Now));
        Assert.False(PanelVisibility.ShouldShow(alerting, Now.AddSeconds(11)));
        Assert.False(PanelVisibility.ShouldShow(hidden with { Alerts = new AlertsState { Active = false } }, Now));
        Assert.False(PanelVisibility.ShouldShow(null, Now));
    }

    [Fact]
    public void TheBadgeBlinksAsTheEngineSays()
    {
        Assert.True(PanelVisibility.BadgeOn(Now, Now, 0.5, 10));
        Assert.False(PanelVisibility.BadgeOn(Now, Now.AddSeconds(0.6), 0.5, 10));
        Assert.True(PanelVisibility.BadgeOn(Now, Now.AddSeconds(1.1), 0.5, 10));
        Assert.False(PanelVisibility.BadgeOn(Now, Now.AddSeconds(10), 0.5, 10));
        Assert.False(PanelVisibility.BadgeOn(Now, Now.AddSeconds(-1), 0.5, 10));
    }

    [Fact]
    public void BarsComeFromTheEnginePanelFields()
    {
        var state = State("state-healthy.json");
        var model = PanelModel.Build(state, ThemePalette.Dark);
        var claude = state.Providers[0];
        var item = model.Items[0];
        double Fraction(string id) => claude.Limits.Single(limit => limit.Id == id).BarFraction;
        Assert.Equal(claude.Panel.PercentText, item.PercentText);
        Assert.Equal(Fraction(claude.Panel.BackLimitId!), item.Back!.Fraction, 6);
        Assert.Equal(Fraction(claude.Panel.FrontLimitId!), item.Front!.Fraction, 6);
        Assert.Equal(Fraction(claude.WeeklyLimitId!), item.WeeklyTick!.Fraction, 6);
        Assert.Equal(Fraction(claude.ScopedLimitId!), item.Scoped!.Fraction, 6);
        Assert.Equal(claude.Panel.DoubleBarLimitIds.Select(id => claude.Limits.Single(limit => limit.Id == id).ShortPercentText),
            item.DoubleBars.Select(bar => bar.PercentText));
        Assert.Equal(["h", "w"], item.DoubleBars.Select(bar => bar.Letter));
        Assert.Null(item.StatusGlyph);
        Assert.Equal("now", model.AgeText);
        Assert.Equal(1 - 0.9 * 0.05, model.ContentOpacity, 6);
    }

    [Fact]
    public void TheBarDrawsAsWideAsItsWidestMark()
    {
        var mark = new BarMark(0.5, System.Windows.Media.Brushes.White, "");
        Assert.Equal(14, new PanelItem { WeeklyTick = mark, Scoped = mark }.BarDrawWidth);
        Assert.Equal(14, new PanelItem { WeeklyTick = mark }.BarDrawWidth);
        Assert.Equal(10, new PanelItem { Scoped = mark }.BarDrawWidth);
        Assert.Equal(8, new PanelItem().BarDrawWidth);
        Assert.Equal(14, PanelModel.Build(State("state-healthy.json"), ThemePalette.Dark).Items[1].BarDrawWidth);
    }

    [Fact]
    public void ProblemsShowStatusAndAlerts()
    {
        var model = PanelModel.Build(State("state-problems.json"), ThemePalette.Dark);
        var claude = model.Items[0];
        Assert.Equal("—", claude.PercentText);
        Assert.Single(claude.DoubleBars);
        Assert.Null(claude.DoubleBars[0].Fill);
        Assert.Null(claude.StatusGlyph);
        var openai = model.Items[1];
        Assert.Equal("critical", openai.AlertBadge);
        Assert.Same(ThemePalette.Dark.Red, openai.BadgeBrush);
        Assert.True(openai.LowFuel);
        Assert.Equal(ProviderView.StatusGlyphFor("rateLimited"), model.Items[2].StatusGlyph);
    }

    [Fact]
    public void LayoutFollowsTheSettings()
    {
        var state = WithSettings(State("state-healthy.json"), (SettingKeys.PanelHorizontal, true), (SettingKeys.PanelExtended, true), (SettingKeys.PanelTransparency, 1.0));
        var model = PanelModel.Build(state, ThemePalette.Light);
        Assert.True(model.Horizontal);
        Assert.True(model.Extended);
        Assert.Equal(0.1, model.ContentOpacity, 6);
    }

    [Fact]
    public void MinimizedIgnoresDoubleBars()
    {
        var healthy = State("state-healthy.json");
        var minimized = PanelModel.Build(WithSettings(healthy, (SettingKeys.PanelExtended, true), (SettingKeys.PanelMinimized, true)), ThemePalette.Dark);
        Assert.True(minimized.Minimized);
        Assert.False(minimized.Extended);
        var bars = PanelModel.Build(WithSettings(healthy, (SettingKeys.PanelExtended, true)), ThemePalette.Dark);
        Assert.False(bars.Minimized);
        Assert.True(bars.Extended);
    }

    [Fact]
    public void ThePanelShowsGrokAsAThirdProvider()
    {
        var state = State("state-grok.json");
        var model = PanelModel.Build(state, ThemePalette.Dark);
        Assert.Equal(3, model.Items.Count);
        Assert.Equal(state.Providers.Select(provider => provider.Panel.PercentText), model.Items.Select(item => item.PercentText));
        Assert.Equal("77%", model.Items[2].PercentText);
        Assert.Equal("77%", model.Items[2].MinimizedText);
        var minimized = PanelModel.Build(WithSettings(state, (SettingKeys.PanelMinimized, true)), ThemePalette.Dark);
        Assert.Equal(3, minimized.Items.Count);
        Assert.EndsWith("xAI: 77% left", state.Tray.Tooltip);
    }

    [Fact]
    public void ThePanelShowsGeminiWithItsMark()
    {
        var state = State("state-gemini.json");
        var model = PanelModel.Build(state, ThemePalette.Dark);
        Assert.Equal(state.Providers.Select(provider => provider.Id), model.Items.Select(item => item.Id));
        var gemini = model.Items.Single(item => item.Id == "gemini");
        var mask = Assert.IsType<System.Windows.Media.DrawingImage>(gemini.IconMask);
        Assert.Equal((24d, 24d), (mask.Width, mask.Height));
        Assert.True(mask.IsFrozen);
        Assert.Null(gemini.IconGlyph);
        Assert.Equal("✦", ProviderIcons.Glyph(gemini.Id, "Gemini"));
        Assert.Same(ThemePalette.Dark.PanelText, gemini.IconBrush);
        Assert.Equal(1, gemini.IconScale);
    }

    [Fact]
    public void TheMinimizedTextComesFromTheEngine()
    {
        var model = PanelModel.Build(State("state-problems.json"), ThemePalette.Dark);
        Assert.Equal(["—", "10m", "64%"], model.Items.Select(item => item.MinimizedText));
        Assert.Equal([false, true, false], model.Items.Select(item => item.MinimizedLowFuel));
        var healthy = PanelModel.Build(State("state-healthy.json"), ThemePalette.Dark);
        Assert.Equal(healthy.Items.Select(item => item.PercentText), healthy.Items.Select(item => item.MinimizedText));
    }

    [Fact]
    public void AnOlderEngineWithoutMinimizedFieldsFallsBackToThePercent()
    {
        var state = State("state-problems.json");
        var old = state with
        {
            Providers = state.Providers.Select(provider => provider with { Panel = provider.Panel with { MinimizedText = null, MinimizedLowFuel = true } }).ToList(),
        };
        var item = PanelModel.Build(old, ThemePalette.Dark).Items[1];
        Assert.Equal("90%", item.MinimizedText);
        Assert.False(item.MinimizedLowFuel);
    }

    private static readonly (bool Horizontal, bool Extended, bool Minimized)[] AllLayouts =
    [
        (false, false, false), (true, false, false), (false, true, false), (true, true, false),
        (false, false, true), (true, false, true), (false, true, true), (true, true, true),
    ];

    private static string Flipped(string key, bool value) =>
        $$"""{"type":"setSetting","key":"{{key}}","value":{{(!value).ToString().ToLowerInvariant()}}}""";

    [Fact]
    public void APillClickFlipsOnlyMinimized()
    {
        foreach (var (horizontal, extended, minimized) in AllLayouts)
        {
            var state = WithSettings(State("state-healthy.json"), (SettingKeys.PanelHorizontal, horizontal), (SettingKeys.PanelExtended, extended),
                (SettingKeys.PanelMinimized, minimized));
            Assert.Equal(Flipped(SettingKeys.PanelMinimized, minimized), PanelController.PillClickCommand(state).Encode());
        }
    }

    [Fact]
    public void AStripClickFlipsOnlyTheLayout()
    {
        foreach (var (horizontal, extended, minimized) in AllLayouts)
        {
            var state = WithSettings(State("state-healthy.json"), (SettingKeys.PanelHorizontal, horizontal), (SettingKeys.PanelExtended, extended),
                (SettingKeys.PanelMinimized, minimized));
            Assert.Equal(Flipped(SettingKeys.PanelHorizontal, horizontal), PanelController.EdgeClickCommand(state).Encode());
        }
    }

    [Fact]
    public void ThePillTheStripAndTheBodyAreSeparateTargets()
    {
        foreach (var (horizontal, minimized) in new[] { (false, false), (false, true), (true, false), (true, true) })
        {
            var state = WithSettings(State("state-healthy.json"), (SettingKeys.PanelHorizontal, horizontal), (SettingKeys.PanelMinimized, minimized));
            var result = TrayTests.RunOnSta(() =>
            {
                var view = new PanelView();
                view.Show(PanelModel.Build(state, ThemePalette.Dark));
                view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                view.Arrange(new Rect(view.DesiredSize));
                var size = view.DesiredSize;
                var band = PanelView.EdgeThickness / 2;
                var reach = PanelView.PillLength / 2 + PanelView.PillReach;
                Point Along(double offset) => horizontal
                    ? new Point(size.Width - band, size.Height / 2 + offset)
                    : new Point(size.Width / 2 + offset, band);
                return (Length: horizontal ? size.Height : size.Width,
                        PillCenter: view.PartAt(Along(0)), PillEnd: view.PartAt(Along(reach - 1)), PillStart: view.PartAt(Along(-reach + 1)),
                        StripAfter: view.PartAt(Along(reach + 2)), StripBefore: view.PartAt(Along(-reach - 2)),
                        Corner: view.PartAt(new Point(size.Width - 3, 3)), Body: view.PartAt(new Point(size.Width / 3, size.Height / 2)),
                        PillTip: view.Pill.ToolTip as string, StripTip: view.EdgeBand.ToolTip as string);
            });
            Assert.Equal(PanelPart.Pill, result.PillCenter);
            Assert.Equal(PanelPart.Pill, result.PillEnd);
            Assert.Equal(PanelPart.Pill, result.PillStart);
            Assert.Equal(PanelPart.Edge, result.StripAfter);
            Assert.Equal(PanelPart.Edge, result.StripBefore);
            Assert.Equal(PanelPart.Edge, result.Corner);
            Assert.Equal(PanelPart.Body, result.Body);
            Assert.Equal(minimized ? "Click to show bars" : "Click to minimize", result.PillTip);
            Assert.Equal(horizontal ? "Click for vertical layout" : "Click for horizontal layout", result.StripTip);
            if (horizontal && minimized) Assert.InRange(result.Length, 36, 44);
        }
    }
    [Fact]
    public void TheAgeIsShownOnceInEveryLayout()
    {
        foreach (var (horizontal, extended, minimized) in AllLayouts)
        {
            var state = WithSettings(State("state-healthy.json"), (SettingKeys.PanelHorizontal, horizontal), (SettingKeys.PanelExtended, extended),
                (SettingKeys.PanelMinimized, minimized));
            var ages = TrayTests.RunOnSta(() =>
            {
                var view = new PanelView();
                view.Show(PanelModel.Build(state, ThemePalette.Dark));
                view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                view.Arrange(new Rect(view.DesiredSize));
                return Descendants(view).OfType<System.Windows.Controls.TextBlock>().Count(text => text.Text == "now");
            });
            Assert.Equal(1, ages);
        }
    }

    [Fact]
    public void TheTimeLeftShrinksToFitTheMinimizedPanel()
    {
        var state = State("state-problems.json");
        var low = state with
        {
            Settings = WithSettings(state, (SettingKeys.PanelMinimized, true)).Settings,
            Providers = state.Providers.Select(provider => provider with { Panel = provider.Panel with { MinimizedText = "1h 20m", MinimizedLowFuel = true } }).ToList(),
        };
        var (width, scales) = TrayTests.RunOnSta(() =>
        {
            var view = new PanelView();
            view.Show(PanelModel.Build(low, ThemePalette.Dark));
            view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            view.Arrange(new Rect(view.DesiredSize));
            return (view.DesiredSize.Width, Descendants(view).OfType<ShrinkToFit>().Select(fit => fit.Scale).ToList());
        });
        Assert.Equal(44, width);
        Assert.Equal(3, scales.Count);
        Assert.All(scales, scale => Assert.InRange(scale, 0.7, 0.999));
    }

    private static IEnumerable<System.Windows.DependencyObject> Descendants(System.Windows.DependencyObject root)
    {
        for (var i = 0; i < System.Windows.Media.VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = System.Windows.Media.VisualTreeHelper.GetChild(root, i);
            yield return child;
            foreach (var nested in Descendants(child)) yield return nested;
        }
    }

    [Fact]
    public void ThePopupOpensBesideThePanel()
    {
        var work = new Rect(0, 0, 1920, 1040);
        Assert.Equal(new Point(1500, 40), PopupPlacement.Beside(new Rect(1820, 40, 60, 400), below: false, work, new Size(300, 400), 20));
        Assert.Equal(new Point(1620, 480), PopupPlacement.Beside(new Rect(1700, 900, 400, 100), below: true, work, new Size(300, 400), 20));
    }

    [Fact]
    public void ThePanelWindowIsAsWideAsItsContent()
    {
        foreach (var (horizontal, extended, minimized) in new[]
                 {
                     (false, false, false), (false, true, false), (true, false, false), (true, true, false),
                     (false, false, true), (true, false, true), (false, true, true),
                 })
        {
            var state = WithSettings(State("state-healthy.json"), (SettingKeys.PanelHorizontal, horizontal), (SettingKeys.PanelExtended, extended),
                (SettingKeys.PanelMinimized, minimized));
            var (window, content) = TrayTests.RunOnSta(() =>
            {
                // Match the app manifest, and leave the position to Windows as the app does on first show.
                SetThreadDpiAwarenessContext(new IntPtr(-4));
                var panel = new PanelWindow(glass: true);
                try
                {
                    panel.View.Show(PanelModel.Build(state, ThemePalette.Dark));
                    panel.Show();
                    panel.UpdateLayout();
                    return (panel.RectPx.Size, panel.ContentSizePx);
                }
                finally
                {
                    panel.Close();
                }
            });
            Assert.Equal(content, window);
        }
    }

    [Fact]
    public void APanelReleasedBeforeTheLastMoveStillLandsUnderThePointer()
    {
        var (moved, dropped) = TrayTests.RunOnSta(() =>
        {
            SetThreadDpiAwarenessContext(new IntPtr(-4));
            var panel = new PanelWindow(glass: false) { Left = -10000, Top = -10000 };
            var origin = new Point();
            panel.DragEnded += at => origin = at;
            try
            {
                panel.View.Show(PanelModel.Build(State("state-healthy.json"), ThemePalette.Dark));
                panel.Show();
                panel.UpdateLayout();
                var start = panel.RectPx.TopLeft;
                panel.Press(new Point(panel.View.ActualWidth / 2, panel.View.ActualHeight / 2), new Point(100, 100));
                panel.Release(new Point(), new Point(160, 140));
                return (panel.RectPx.TopLeft - start, origin - start);
            }
            finally
            {
                panel.Close();
            }
        });
        Assert.Equal(new Vector(60, 40), dropped);
        Assert.Equal(dropped, moved);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
}
