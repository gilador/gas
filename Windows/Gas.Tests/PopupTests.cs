using System.Windows;
using Gas.Core;
using Gas.Engine;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Tests;

public class PopupTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-12-16T12:00:00Z");
    private static readonly EngineStatus Running = new(EngineStatusKind.Running);

    private static StateMessage State(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static PopupModel Build(StateMessage? state, EngineStatus? status = null, bool stale = false, UiHooks? hooks = null) =>
        PopupModel.Build(state, status ?? Running, stale, (status ?? Running).Kind == EngineStatusKind.Running,
            hooks ?? new UiHooks(), ThemePalette.Dark, Now);

    [Fact]
    public void TextsComeFromTheEngineVerbatim()
    {
        var state = State("state-healthy.json");
        var model = Build(state);
        Assert.Equal(state.FooterText, model.FooterText);
        Assert.Equal(["Claude", "OpenAI"], model.Providers.Select(p => p.Name));
        for (var p = 0; p < state.Providers.Count; p++)
        {
            for (var l = 0; l < state.Providers[p].Limits.Count; l++)
            {
                var limit = state.Providers[p].Limits[l];
                var row = model.Providers[p].Rows[l];
                Assert.Equal(limit.Label, row.Label);
                Assert.Equal(limit.PercentText, row.PercentText);
                Assert.Equal(limit.ResetText, row.ResetText);
                Assert.Equal(limit.ResetHint, row.ResetHint);
                Assert.Equal(limit.ForecastText, row.ForecastText);
                Assert.Equal(limit.BarFraction, row.Fill.Value, 6);
            }
        }
    }

    [Fact]
    public void BarColorsFollowTheEnginePalette()
    {
        var model = Build(State("state-healthy.json"));
        var claude = model.Providers[0];
        Assert.Same(ThemePalette.Dark.Green, claude.Rows[0].BarBrush);
        Assert.Same(ThemePalette.Dark.Neutral, claude.Rows[1].BarBrush);
        Assert.NotSame(ThemePalette.Dark.Green, claude.Rows[2].BarBrush);
        var problems = Build(State("state-problems.json"));
        Assert.Same(ThemePalette.Dark.Orange, problems.Providers[1].Rows[0].BarBrush);
    }

    [Fact]
    public void RefreshFollowsTheEngine()
    {
        var healthy = Build(State("state-healthy.json"));
        Assert.False(healthy.RefreshEnabled);
        Assert.Equal("Try again in 60 seconds", healthy.RefreshTip);

        var busy = Build(State("state-problems.json"));
        Assert.False(busy.RefreshEnabled);

        var ready = State("state-problems.json") with { Refresh = new RefreshState { ManualAllowed = true } };
        Assert.True(Build(ready).RefreshEnabled);
        Assert.False(Build(ready, new EngineStatus(EngineStatusKind.Restarting), stale: true).RefreshEnabled);
    }

    [Fact]
    public void ProblemsShowStatusAndSignIn()
    {
        var model = Build(State("state-problems.json"));
        var claude = model.Providers[0];
        Assert.True(claude.StatusInline);
        Assert.False(claude.StatusOverlay);
        Assert.Equal("Not logged in. Run /login in Claude Code.", claude.StatusMessage);
        Assert.Equal("Data from Dec 16, 11:59 AM", claude.DataFromText);
        Assert.True(claude.OffersSignIn);
        Assert.False(claude.OffersSetup);
        Assert.Equal(["Session (5h)", "Weekly"], claude.Rows.Select(r => r.Label));
        Assert.All(claude.Rows, row => Assert.Equal("—", row.PercentText));

        var openai = model.Providers[1];
        Assert.Null(openai.StatusMessage);
        Assert.True(openai.Rows[0].LowFuel);
        Assert.Equal("Empty in 10m at this pace", openai.Rows[0].LowFuelHint);

        var xai = model.Providers[2];
        Assert.True(xai.StatusOverlay);
        Assert.True(xai.RowsDimmed);
        Assert.Equal("Rate limited — next try in 25 mins", xai.StatusMessage);
    }

    [Fact]
    public void StaleStateIsMarked()
    {
        var state = State("state-healthy.json");
        var model = PopupModel.Build(state, new EngineStatus(EngineStatusKind.Restarting), true, false, new UiHooks(), ThemePalette.Light, Now.AddMinutes(4));
        Assert.Equal("gas is not getting new numbers right now. Numbers from 4m ago.", model.Banner);
        Assert.Equal(2, model.Providers.Count);
        Assert.False(model.RefreshEnabled);
    }

    [Fact]
    public void EngineProblemsAreShown()
    {
        Assert.Contains("Reinstall gas", Build(null, new EngineStatus(EngineStatusKind.Incompatible)).Banner);
        Assert.Contains("gas-engine.exe", Build(null, new EngineStatus(EngineStatusKind.Missing)).Banner);
        var loading = Build(null, new EngineStatus(EngineStatusKind.Starting));
        Assert.True(loading.Loading);
        Assert.Null(loading.Banner);
    }

    [Fact]
    public void HooksDecideWhatIsOffered()
    {
        var state = State("state-healthy.json");
        Assert.False(Build(state).SettingsAvailable);
        Assert.False(Build(state).PanelToggleAvailable);
        var hooks = new UiHooks { OpenSettings = () => { }, HasFloatingPanel = true };
        var model = Build(state, hooks: hooks);
        Assert.True(model.SettingsAvailable);
        Assert.True(model.PanelToggleAvailable);
        Assert.True(model.PanelToggleOn);
    }

    [Fact]
    public void TheUpdateBannerComesFromTheEngine()
    {
        var idle = Build(State("state-healthy.json"));
        Assert.Null(idle.Update);
        Assert.False(idle.SettingsDot);

        var available = Build(State("state-update-available.json"));
        Assert.Equal("gas 1.0.41 is available", available.Update!.Text);
        Assert.True(available.Update.Bold);
        Assert.False(available.Update.Busy);
        Assert.Same(ThemePalette.Dark.Text, available.Update.TextBrush);
        Assert.Equal([("later", "Later", false), ("install", "Update", true)], available.Update.Buttons.Select(b => (b.Id, b.Label, b.Primary)));
        Assert.True(available.SettingsDot);
        Assert.Equal("https://github.com/gilador/gas/releases/latest", available.ReleasePageUrl);

        var failed = Build(State("state-update-failed.json"));
        Assert.False(failed.Update!.Bold);
        Assert.Same(ThemePalette.Dark.OrangeText, failed.Update.TextBrush);
        Assert.Equal(["openReleasePage", "install"], failed.Update.Buttons.Select(b => b.Id));

        foreach (var name in new[] { "state-update-downloading.json", "state-update-installing.json" })
        {
            var busy = Build(State(name));
            Assert.True(busy.Update!.Busy);
            Assert.Empty(busy.Update.Buttons);
            Assert.True(busy.SettingsDot);
        }
        Assert.Null(Build(State("state-update-check-failed.json")).Update);
    }

    [Theory]
    [InlineData("state-update-available.json", true)]
    [InlineData("state-update-installing.json", true)]
    [InlineData("state-update-check-failed.json", false)]
    public void TheTrayAndPanelDotsFollowTrayDot(string fixture, bool dot)
    {
        var state = State(fixture);
        Assert.Equal(dot, state.Tray.Dot);
        Assert.Equal(dot, Tray.TrayContent.From(state.Tray).Dot);
        Assert.Equal(dot, Panel.PanelModel.Build(state, ThemePalette.Dark).Dot);
    }

    [Fact]
    public void BannerButtonsSendOnlyTheirCommand()
    {
        var (sent, opened) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var sent = new List<string>();
            var opened = new List<string>();
            view.UpdateRequested += action => sent.Add(action);
            view.ReleasePageRequested += () => opened.Add("page");
            foreach (var name in new[] { "state-update-available.json", "state-update-failed.json" })
            {
                view.Show(Build(State(name)));
                foreach (var button in view.UpdateButtons.Children.OfType<System.Windows.Controls.Button>().ToList())
                {
                    button.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, button));
                }
            }
            return (sent, opened);
        });
        Assert.Equal(["later", "install", "install"], sent);
        Assert.Equal(["page"], opened);
    }

    [Fact]
    public void TheViewShowsTheBannerAndTheGearDot()
    {
        var shown = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var hooks = new UiHooks { OpenSettings = () => { } };
            var result = new List<(bool Banner, bool Spinner, bool Dot, int Buttons)>();
            foreach (var name in new[] { "state-healthy.json", "state-update-available.json", "state-update-downloading.json", "state-update-failed.json" })
            {
                view.Show(Build(State(name), hooks: hooks));
                result.Add((view.UpdateSection.Visibility == Visibility.Visible, view.UpdateSpinner.Visibility == Visibility.Visible,
                    view.SettingsDot.Visibility == Visibility.Visible, view.UpdateButtons.Children.Count));
            }
            return result;
        });
        Assert.Equal([(false, false, false, 0), (true, false, true, 2), (true, true, true, 0), (true, false, true, 2)], shown);
    }

    [Theory]
    [InlineData(TaskbarEdge.Bottom, 1800, 1070, 1600, 680)]
    [InlineData(TaskbarEdge.Top, 1800, 10, 1600, 40)]
    [InlineData(TaskbarEdge.Left, 10, 1000, 48, 728)]
    [InlineData(TaskbarEdge.Right, 1900, 500, 1552, 324)]
    public void PopupSitsNextToTheTray(TaskbarEdge edge, double x, double y, double expectedX, double expectedY)
    {
        var work = edge switch
        {
            TaskbarEdge.Bottom => new Rect(0, 0, 1920, 1032),
            TaskbarEdge.Top => new Rect(0, 40, 1920, 1040),
            TaskbarEdge.Left => new Rect(48, 0, 1872, 1080),
            _ => new Rect(0, 0, 1872, 1080),
        };
        var placed = PopupPlacement.Place(new Point(x, y), work, edge, new Size(320, 352));
        Assert.Equal(new Point(expectedX, expectedY), placed);
    }

    [Fact]
    public void PopupNeverLeavesTheWorkArea()
    {
        var work = new Rect(1920, 0, 1280, 984);
        var placed = PopupPlacement.Place(new Point(3300, 2000), work, TaskbarEdge.Bottom, new Size(320, 2000));
        Assert.Equal(new Point(2880, 0), placed);
        var noAnchor = PopupPlacement.Place(null, work, TaskbarEdge.Bottom, new Size(320, 400));
        Assert.Equal(new Point(2880, 584), noAnchor);
    }

    [Fact]
    public void StaleAgeReadsPlainly()
    {
        Assert.Equal("less than a minute ago", ConnectionText.Age(TimeSpan.FromSeconds(30)));
        Assert.Equal("12m ago", ConnectionText.Age(TimeSpan.FromMinutes(12.5)));
        Assert.Equal("2h 5m ago", ConnectionText.Age(TimeSpan.FromMinutes(125)));
        Assert.Equal("3d ago", ConnectionText.Age(TimeSpan.FromDays(3.2)));
    }

    [Fact]
    public void CommandLineIsParsed()
    {
        Assert.Equal(new CommandLine(null, null, null), CommandLine.Parse([]));
        Assert.Equal(new CommandLine(@"C:\out", null, null), CommandLine.Parse(["--snapshot", @"C:\out"]));
        Assert.Equal(new CommandLine(@"C:\out", "s.json", null), CommandLine.Parse(["--snapshot", @"C:\out", "--state", "s.json"]));
        Assert.NotNull(CommandLine.Parse(["--state", "s.json"]).Error);
        Assert.NotNull(CommandLine.Parse(["--bogus"]).Error);
    }
}
