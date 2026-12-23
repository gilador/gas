using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using Gas.Popup;
using Gas.Settings;
using Gas.Theme;

namespace Gas.Tests;

public class HeartTests
{
    private static (SettingsPage Page, List<(TimeSpan Delay, Action Action)> Scheduled) Page(bool animations = true)
    {
        var page = new SettingsPage(ThemePalette.Dark);
        var scheduled = new List<(TimeSpan, Action)>();
        page.Navigator.AnimationsOn = () => false;
        page.Hearts.AnimationsOn = () => animations;
        page.Hearts.Schedule = (delay, action) => scheduled.Add((delay, action));
        page.Measure(new Size(700, 500));
        page.Arrange(new Rect(0, 0, 700, 500));
        page.UpdateLayout();
        return (page, scheduled);
    }

    private static Point StarCenter(SettingsPage page)
    {
        var star = page.View.StarButton;
        return star.TranslatePoint(new Point(star.ActualWidth / 2, star.ActualHeight / 2), page.Overlay);
    }

    [Fact]
    public void TheHeartSitsBetweenSettingsAndQuit()
    {
        var (order, tip, name, glyph) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var order = view.Footer.Children.OfType<FrameworkElement>().Select(element => element.Name).ToList();
            return (order, view.HeartButton.ToolTip as string, AutomationProperties.GetName(view.HeartButton), view.HeartButton.Content as string);
        });
        Assert.Equal(["RefreshButton", "SettingsHolder", "HeartButton", "QuitButton", "PanelToggle"], order);
        Assert.Equal("About gas", tip);
        Assert.Equal("About gas", name);
        Assert.Equal("\uEB51", glyph);
    }

    [Fact]
    public void TheHeartAsksForAboutAndNotForSettings()
    {
        var (about, settings) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var about = 0;
            var settings = 0;
            view.AboutRequested += () => about++;
            view.SettingsRequested += () => settings++;
            view.HeartButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, view.HeartButton));
            return (about, settings);
        });
        Assert.Equal(1, about);
        Assert.Equal(0, settings);
    }

    [Fact]
    public void TheHeartFollowsTheSettingsButton()
    {
        var shown = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var result = new List<bool>();
            foreach (var available in new[] { true, false })
            {
                view.Show(new PopupModel { SettingsAvailable = available });
                result.Add(view.HeartButton.Visibility == Visibility.Visible);
            }
            return result;
        });
        Assert.Equal([true, false], shown);
    }

    [Fact]
    public void OnlyTheHeartPathBurstsHeartsFromTheStarLink()
    {
        var result = TrayTests.RunOnSta(() =>
        {
            var (page, scheduled) = Page();
            page.Navigator.Go(SettingsSections.About);
            var bySidebar = page.Overlay.Children.Count;
            page.ShowAbout(hearts: false);
            var plain = page.Overlay.Children.Count;
            var plainHighlight = page.Navigator.Highlighted;
            page.Navigator.Go(0);
            page.ShowAbout(hearts: true);
            var center = StarCenter(page);
            var hearts = page.Overlay.Children.OfType<FrameworkElement>()
                .Select(heart => new Point(Canvas.GetLeft(heart) + heart.DesiredSize.Width / 2, Canvas.GetTop(heart) + heart.DesiredSize.Height / 2))
                .ToList();
            var inView = center.Y >= 0 && center.Y <= page.Scroll.ViewportHeight;
            var sizes = page.Overlay.Children.OfType<TextBlock>().Select(heart => heart.FontSize).ToList();
            page.ShowAbout(hearts: true);
            var again = page.Overlay.Children.Count;
            return (bySidebar, plain, plainHighlight, page.Navigator.Highlighted, page.Overlay.IsHitTestVisible, center, hearts, inView, scheduled.Count, sizes, again);
        });
        Assert.Equal(14, result.hearts.Count);
        Assert.All(result.sizes, size => Assert.InRange(size, 8, 16));
        Assert.Equal(28, result.again);
        Assert.Equal(0, result.bySidebar);
        Assert.Equal(0, result.plain);
        Assert.Equal(SettingsSections.About, result.plainHighlight);
        Assert.Equal(SettingsSections.About, result.Item4);
        Assert.False(result.IsHitTestVisible);
        Assert.True(result.inView);
        Assert.NotEmpty(result.hearts);
        Assert.All(result.hearts, start =>
        {
            Assert.InRange(start.X, result.center.X - 0.5, result.center.X + 0.5);
            Assert.InRange(start.Y, result.center.Y - 0.5, result.center.Y + 0.5);
        });
        Assert.Equal(2, result.Item9);
    }

    [Fact]
    public void TheHeartsAreGoneAfterOneSecond()
    {
        var (during, after, delay) = TrayTests.RunOnSta(() =>
        {
            var (page, scheduled) = Page();
            page.ShowAbout(hearts: true);
            var during = page.Overlay.Children.Count;
            var (delay, remove) = scheduled.Single();
            remove();
            return (during, page.Overlay.Children.Count, delay);
        });
        Assert.True(during > 0);
        Assert.Equal(0, after);
        Assert.Equal(TimeSpan.FromSeconds(1), delay);
        Assert.Equal(TimeSpan.FromSeconds(1), HeartBurst.Duration);
    }

    [Fact]
    public void NoHeartsWhenWindowsAnimationsAreOff()
    {
        var (count, scheduled, highlighted) = TrayTests.RunOnSta(() =>
        {
            var (page, scheduled) = Page(animations: false);
            page.ShowAbout(hearts: true);
            return (page.Overlay.Children.Count, scheduled.Count, page.Navigator.Highlighted);
        });
        Assert.Equal(0, count);
        Assert.Equal(0, scheduled);
        Assert.Equal(SettingsSections.About, highlighted);
    }
}
