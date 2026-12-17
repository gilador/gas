using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Media;
using Gas.Core;
using Gas.Panel;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Tests;

public class HolidayTests
{
    private static StateMessage Healthy() => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json"))!;

    private static StateMessage Own(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Own(name))!;

    private static StateMessage EngineState(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static StateMessage WithTheme(JsonNode? theme)
    {
        var json = JsonNode.Parse(Fixtures.Read("state-healthy.json"))!.AsObject();
        json["panel"] = new JsonObject { ["seasonalTheme"] = theme };
        return (StateMessage)MessageDecoder.TryDecode(json.ToJsonString())!;
    }

    private static readonly (bool Horizontal, bool Minimized)[] FourLayouts = [(false, false), (true, false), (false, true), (true, true)];

    private static readonly (bool Horizontal, bool Extended, bool Minimized)[] AllLayouts =
    [
        (false, false, false), (true, false, false), (false, true, false), (true, true, false),
        (false, false, true), (true, false, true), (false, true, true), (true, true, true),
    ];

    [Fact]
    public void TheSeasonalThemeDecodesFromThePanelObject()
    {
        Assert.Equal("christmas", Own("state-christmas.json").Panel.SeasonalTheme);
        Assert.Equal("newYear", Own("state-newyear.json").Panel.SeasonalTheme);
        Assert.Equal(SeasonalTheme.Christmas, SeasonalThemes.Parse(Own("state-christmas.json").Panel.SeasonalTheme));
        Assert.Equal(SeasonalTheme.NewYear, SeasonalThemes.Parse(Own("state-newyear.json").Panel.SeasonalTheme));
        Assert.Equal(SeasonalTheme.Christmas, PanelModel.Build(EngineState("state-christmas.json"), ThemePalette.Dark).Seasonal);
    }

    [Fact]
    public void AMissingNullOrUnknownThemeIsNone()
    {
        Assert.Null(Healthy().Panel.SeasonalTheme);
        Assert.Null(WithTheme(null).Panel.SeasonalTheme);
        Assert.Equal(SeasonalTheme.None, SeasonalThemes.Parse(Healthy().Panel.SeasonalTheme));
        Assert.Equal(SeasonalTheme.None, SeasonalThemes.Parse(WithTheme(null).Panel.SeasonalTheme));
        Assert.Equal(SeasonalTheme.None, SeasonalThemes.Parse(WithTheme("halloween").Panel.SeasonalTheme));
        Assert.Equal(SeasonalTheme.None, SeasonalThemes.Parse(WithTheme("Christmas").Panel.SeasonalTheme));
        Assert.Equal(SeasonalTheme.None, SeasonalThemes.Parse(""));
        var odd = JsonNode.Parse(Fixtures.Read("state-healthy.json"))!.AsObject();
        odd["panel"] = new JsonObject { ["seasonalTheme"] = null, ["sparkles"] = 3 };
        Assert.IsType<StateMessage>(MessageDecoder.TryDecode(odd.ToJsonString()));
    }

    [Fact]
    public void ThePanelModelCarriesTheTheme()
    {
        Assert.Equal(SeasonalTheme.Christmas, PanelModel.Build(Own("state-christmas.json"), ThemePalette.Dark).Seasonal);
        Assert.Equal(SeasonalTheme.NewYear, PanelModel.Build(Own("state-newyear.json"), ThemePalette.Light).Seasonal);
        Assert.Equal(SeasonalTheme.None, PanelModel.Build(Healthy(), ThemePalette.Dark).Seasonal);
        Assert.Equal(SeasonalTheme.None, PanelModel.Build(null, ThemePalette.Dark).Seasonal);
    }

    [Fact]
    public void TheHolidaySettingIsOnByDefault()
    {
        Assert.Equal("holidayDecoration", SettingKeys.HolidayDecoration);
        var model = new Settings.SettingsModel(_ => { }, () => DateTimeOffset.UtcNow, (_, _) => { });
        Assert.True(model.Bool(SettingKeys.HolidayDecoration, true));
        model.Accept(Healthy());
        Assert.True(model.Has(SettingKeys.HolidayDecoration));
        Assert.True(model.Bool(SettingKeys.HolidayDecoration, false));
    }

    [Fact]
    public void TheDecorationNeverCoversTheWhatsNewDot()
    {
        var center = new Point(PanelView.DotInset + PanelView.DotSize / 2, PanelView.DotInset + PanelView.DotSize / 2);
        foreach (var theme in new[] { SeasonalTheme.Christmas, SeasonalTheme.NewYear })
        {
            foreach (var (horizontal, minimized) in FourLayouts)
            {
                var model = new PanelModel { Seasonal = theme, Horizontal = horizontal, Minimized = minimized, Dot = true };
                var hits = TrayTests.RunOnSta(() =>
                {
                    var dot = new EllipseGeometry(center, PanelView.DotSize / 2 + HolidayLayout.DotClearance, PanelView.DotSize / 2 + HolidayLayout.DotClearance);
                    return HolidayArt.Pieces(model).Count(piece => piece.Footprint.FillContainsWithDetail(dot) != IntersectionDetail.Empty);
                });
                Assert.True(hits == 0, $"{theme} horizontal={horizontal} minimized={minimized}: {hits} pieces cover the dot");
            }
        }
    }

    [Fact]
    public void TheHatSitsOnTheCornerPartlyOutsideThePanel()
    {
        foreach (var theme in new[] { SeasonalTheme.Christmas, SeasonalTheme.NewYear })
        {
            foreach (var horizontal in new[] { false, true })
            {
                var (bounds, outside, inside, fits) = TrayTests.RunOnSta(() =>
                {
                    var pieces = HolidayArt.Pieces(new PanelModel { Seasonal = theme, Horizontal = horizontal });
                    var hat = pieces.Where(piece => piece.Kind == HolidayPieceKind.Hat)
                        .Select(piece => piece.Footprint)
                        .Aggregate((a, b) => Geometry.Combine(a, b, GeometryCombineMode.Union, null));
                    var panel = new RectangleGeometry(new Rect(0, 0, 200, 200));
                    var within = Geometry.Combine(hat, panel, GeometryCombineMode.Intersect, null).GetArea();
                    var all = hat.GetArea();
                    var area = HolidayLayout.Area(horizontal);
                    var fits = pieces.All(piece => area.Contains(piece.Footprint.Bounds));
                    return (hat.Bounds, (all - within) / all, within, fits);
                });
                var scale = HolidayLayout.Scale(horizontal);
                if (theme == SeasonalTheme.Christmas)
                {
                    Assert.InRange(bounds.Width, 27.5 * scale, 30 * scale);
                    Assert.InRange(bounds.Height, 25.5 * scale, 28 * scale);
                    Assert.InRange(bounds.Left, -10.5 * scale, -7.5 * scale);
                    Assert.InRange(bounds.Right, 17.5 * scale, 20.5 * scale);
                    Assert.InRange(bounds.Top, -19.5 * scale, -16.5 * scale);
                    Assert.InRange(bounds.Bottom, 7.5 * scale, 10.5 * scale);
                }
                else
                {
                    Assert.InRange(Math.Max(bounds.Width, bounds.Height), 24 * scale, 30 * scale);
                }
                Assert.InRange(outside, 1.0 / 3, 0.95);
                Assert.True(inside > 8 * HolidayLayout.Scale(horizontal), $"{theme} horizontal={horizontal}: only {inside:0.#} dip² on the panel");
                Assert.True(fits, $"{theme} horizontal={horizontal}: a piece is outside the decoration window");
            }
        }
    }

    [Fact]
    public void TheLargestSparkleIsAboutSixDipAcross()
    {
        var sizes = TrayTests.RunOnSta(() => HolidayArt.Pieces(new PanelModel { Seasonal = SeasonalTheme.Christmas })
            .Where(piece => piece.Kind == HolidayPieceKind.Sparkle)
            .Select(piece => piece.Footprint.Bounds.Width)
            .ToList());
        Assert.Equal(3, sizes.Count);
        Assert.InRange(sizes.Max(), 7 * HolidayLayout.LayoutScale, 8.5 * HolidayLayout.LayoutScale);
    }

    [Fact]
    public void TheHatIsTheSameSizeInBothLayouts()
    {
        Assert.Equal(HolidayLayout.Area(false), HolidayLayout.Area(true));
        Assert.Equal(0.8, HolidayLayout.Scale(false));
    }

    [Fact]
    public void SparklesFadeToAFifthAndBackOutOfStep()
    {
        Assert.Equal(1, HolidayView.SparkleOpacity(0, 0), 6);
        Assert.Equal(0.2, HolidayView.SparkleOpacity(0, 1.3), 6);
        Assert.Equal(1, HolidayView.SparkleOpacity(0, 2.6), 6);
        Assert.Equal(1, HolidayView.SparkleOpacity(1, 0.9), 6);
        Assert.Equal(1, HolidayView.SparkleOpacity(2, 1.7), 6);
        Assert.NotEqual(HolidayView.SparkleOpacity(0, 0.5), HolidayView.SparkleOpacity(1, 0.5), 3);
    }

    [Fact]
    public void TheHatFollowsThePanelTransparency()
    {
        var opacity = TrayTests.RunOnSta(() =>
        {
            var view = new HolidayView();
            view.Show(new PanelModel { Seasonal = SeasonalTheme.Christmas, ContentOpacity = 0.55 }, ThemeKind.Dark);
            return view.Opacity;
        });
        Assert.Equal(0.55, opacity, 6);
    }

    [Fact]
    public void NoThemeDrawsNothing()
    {
        Assert.Empty(TrayTests.RunOnSta(() => HolidayArt.Pieces(new PanelModel())));
    }

    [Fact]
    public void TheThemeDoesNotChangeThePanelSize()
    {
        foreach (var (horizontal, extended, minimized) in AllLayouts)
        {
            var sizes = TrayTests.RunOnSta(() => new[] { SeasonalTheme.None, SeasonalTheme.Christmas, SeasonalTheme.NewYear }.Select(theme =>
            {
                var model = PanelModel.Build(Healthy(), ThemePalette.Dark) with
                {
                    Horizontal = horizontal, Extended = extended && !minimized, Minimized = minimized, Seasonal = theme, Dot = true,
                };
                var view = new PanelView();
                view.Show(model);
                view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                return view.DesiredSize;
            }).ToList());
            Assert.Equal(sizes[0], sizes[1]);
            Assert.Equal(sizes[0], sizes[2]);
        }
    }

    [Fact]
    public void SparklesTwinkleOnlyWithAThemeAVisiblePanelAndAnimationsOn()
    {
        Assert.True(HolidayDecoration.ShouldAnimate(SeasonalTheme.Christmas, panelVisible: true, animationsOn: true));
        Assert.False(HolidayDecoration.ShouldAnimate(SeasonalTheme.None, panelVisible: true, animationsOn: true));
        Assert.False(HolidayDecoration.ShouldAnimate(SeasonalTheme.NewYear, panelVisible: false, animationsOn: true));
        Assert.False(HolidayDecoration.ShouldAnimate(SeasonalTheme.NewYear, panelVisible: true, animationsOn: false));
    }

    [Fact]
    public void TheDecorationFollowsThePanelAndStopsWhenItShouldNotRun()
    {
        var result = TrayTests.RunOnSta(() =>
        {
            SetThreadDpiAwarenessContext(new IntPtr(-4));
            var panel = new PanelWindow(glass: true);
            var decoration = new HolidayDecoration(panel.Dispatcher) { AnimationsOn = () => true };
            var log = new List<(bool Animating, bool Shown)>();
            void Note() => log.Add((decoration.Animating, decoration.Window?.IsVisible == true));
            try
            {
                var model = PanelModel.Build(Own("state-christmas.json"), ThemePalette.Dark);
                panel.View.Show(model);
                panel.Show();
                panel.UpdateLayout();
                decoration.Update(panel, model, ThemeKind.Dark);
                Note();
                var placed = decoration.Window!.RectPx;
                var expected = HolidayLayout.WindowRectPx(panel.RectPx, VisualTreeHelper.GetDpi(panel).DpiScaleX, model.Horizontal);
                decoration.AnimationsOn = () => false;
                decoration.Update(panel, model, ThemeKind.Dark);
                Note();
                decoration.AnimationsOn = () => true;
                decoration.Update(panel, model with { Seasonal = SeasonalTheme.None }, ThemeKind.Dark);
                Note();
                decoration.Update(panel, model, ThemeKind.Dark);
                Note();
                panel.Hide();
                decoration.Update(panel, model, ThemeKind.Dark);
                Note();
                return (log, placed, expected);
            }
            finally
            {
                decoration.Close();
                panel.Close();
            }
        });
        Assert.Equal([(true, true), (false, true), (false, false), (true, true), (false, false)], result.log);
        Assert.Equal(result.expected, result.placed);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
}
