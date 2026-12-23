using System.Windows;
using System.Windows.Controls;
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
        Assert.True(claude.HasNotice);
        Assert.Equal("Not logged in. Run /login in Claude Code.", claude.StatusMessage);
        Assert.Null(claude.DataFromText);
        Assert.Equal(NoticeAction.SignIn, claude.NoticeAction);
        Assert.Equal("Sign in…", claude.NoticeButton);
        Assert.False(claude.SetupLink);
        Assert.False(claude.RowsDimmed);
        Assert.Equal(["Session (5h)", "Weekly"], claude.Rows.Select(r => r.Label));
        Assert.All(claude.Rows, row => Assert.Equal("—", row.PercentText));

        var openai = model.Providers[1];
        Assert.False(openai.HasNotice);
        Assert.Null(openai.StatusMessage);
        Assert.Equal(NoticeAction.None, openai.NoticeAction);
        Assert.True(openai.Rows[0].LowFuel);
        Assert.Equal("Empty in 10m at this pace", openai.Rows[0].LowFuelHint);

        var xai = model.Providers[2];
        Assert.True(xai.HasNotice);
        Assert.True(xai.RowsDimmed);
        Assert.Equal("Rate limited — next try in 25 mins", xai.StatusMessage);
        Assert.Equal("Data from Dec 16, 11:00 AM", xai.DataFromText);
    }

    private static ProviderView Notice(string kind, string tone, bool signIn, bool setup, bool limits, bool refresh = true, ThemePalette? theme = null)
    {
        var state = State("state-problems.json");
        var provider = limits ? state.Providers[2] : state.Providers[0];
        provider = provider with
        {
            Status = new ProviderStatus { Kind = kind, Message = "Something is wrong", Tone = tone, OffersSignIn = signIn, OffersSetup = setup },
            DataFromText = "Data from Dec 16, 11:00 AM",
        };
        return ProviderView.Build(provider, true, theme ?? ThemePalette.Dark, true, refresh);
    }

    [Theory]
    [InlineData("needsSignIn", "warning", true, true, NoticeAction.SignIn, "Sign in…", false)]
    [InlineData("stale", "warning", true, false, NoticeAction.SignIn, "Sign in…", false)]
    [InlineData("accessDenied", "error", false, true, NoticeAction.TryAgain, "Try again", true)]
    [InlineData("accessDenied", "error", false, false, NoticeAction.TryAgain, "Try again", false)]
    [InlineData("needsSignIn", "warning", false, true, NoticeAction.SetUp, "Set up…", false)]
    [InlineData("rateLimited", "warning", false, false, NoticeAction.None, null, false)]
    [InlineData("stale", "warning", false, false, NoticeAction.None, null, false)]
    [InlineData("error", "error", false, false, NoticeAction.None, null, false)]
    public void TheNoticeOffersOneButton(string kind, string tone, bool signIn, bool setup, NoticeAction action, string? text, bool link)
    {
        foreach (var limits in new[] { true, false })
        {
            var view = Notice(kind, tone, signIn, setup, limits);
            Assert.True(view.HasNotice);
            Assert.Equal(action, view.NoticeAction);
            Assert.Equal(text, view.NoticeButton);
            Assert.Equal(link, view.SetupLink);
        }
    }

    [Fact]
    public void AnOkProviderHasNoNotice()
    {
        var view = Notice("ok", "normal", false, false, true);
        Assert.False(view.HasNotice);
        Assert.Equal(NoticeAction.None, view.NoticeAction);
        Assert.False(view.SetupLink);
        Assert.False(view.RowsDimmed);
    }

    [Fact]
    public void DataFromShowsOnlyWithOldNumbers()
    {
        Assert.Equal("Data from Dec 16, 11:00 AM", Notice("stale", "warning", false, false, limits: true).DataFromText);
        Assert.Null(Notice("stale", "warning", false, false, limits: false).DataFromText);
    }

    [Fact]
    public void OnlyOldNumbersAreDimmed()
    {
        Assert.True(Notice("rateLimited", "warning", false, false, limits: true).RowsDimmed);
        Assert.False(Notice("rateLimited", "warning", false, false, limits: false).RowsDimmed);
    }

    [Fact]
    public void TryAgainIsEnabledOnlyWhenRefreshIs()
    {
        Assert.True(Notice("accessDenied", "error", false, true, true, refresh: true).NoticeButtonEnabled);
        Assert.False(Notice("accessDenied", "error", false, true, true, refresh: false).NoticeButtonEnabled);
        Assert.True(Notice("needsSignIn", "warning", true, true, false, refresh: false).NoticeButtonEnabled);

        var ready = State("state-problems.json") with { Refresh = new RefreshState { ManualAllowed = true } };
        var denied = ready.Providers[0] with { Status = new ProviderStatus { Kind = "accessDenied", Message = "No", Tone = "error" } };
        ready = ready with { Providers = [denied] };
        Assert.True(Build(ready).Providers[0].NoticeButtonEnabled);
        Assert.False(Build(ready, new EngineStatus(EngineStatusKind.Restarting), stale: true).Providers[0].NoticeButtonEnabled);
        var busy = ready with { Refresh = new RefreshState { ManualAllowed = true, InFlight = true } };
        Assert.False(Build(busy).Providers[0].NoticeButtonEnabled);
    }

    [Theory]
    [InlineData("warning", true)]
    [InlineData("error", false)]
    public void TheNoticeIsTintedWithTheBrightToneColor(string tone, bool orange)
    {
        foreach (var theme in new[] { ThemePalette.Light, ThemePalette.Dark })
        {
            var view = Notice("stale", tone, false, false, true, theme: theme);
            var brush = Assert.IsType<System.Windows.Media.SolidColorBrush>(view.NoticeBackground);
            Assert.Equal((orange ? theme.Orange : theme.Red).Color, brush.Color);
            Assert.Equal(0.15, brush.Opacity);
            Assert.Same(theme.Tone(tone), view.StatusBrush);
        }
    }

    [Fact]
    public void AnOfferAlwaysComesWithAMessage()
    {
        var provider = State("state-problems.json").Providers[0] with
        {
            Status = new ProviderStatus { Kind = "needsSignIn", Message = "", Tone = "warning", OffersSignIn = true },
        };
        Assert.False(ProviderView.Build(provider, true, ThemePalette.Dark, true, true).HasNotice);
    }

    private static (PopupView View, List<string> Log) Laid(StateMessage state, bool refresh = true)
    {
        var view = new PopupView();
        var log = new List<string>();
        view.SignInRequested += id => log.Add("signin " + id);
        view.SetUpRequested += id => log.Add("setup " + id);
        view.RefreshRequested += () => log.Add("refresh");
        var shown = state with { Refresh = new RefreshState { ManualAllowed = refresh } };
        view.Show(Build(shown));
        view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        view.Arrange(new Rect(view.DesiredSize));
        view.UpdateLayout();
        return (view, log);
    }

    private static T Find<T>(DependencyObject root, string id) where T : FrameworkElement =>
        ResetsTests.Descendants<T>(root).Single(element => System.Windows.Automation.AutomationProperties.GetAutomationId(element) == id);

    private static Rect Bounds(FrameworkElement element, FrameworkElement ancestor) =>
        element.TransformToAncestor(ancestor).TransformBounds(new Rect(element.RenderSize));

    private static StateMessage WithProvider(string kind, string tone, string message, bool signIn, bool setup, bool limits)
    {
        var state = State("state-problems.json");
        var provider = (limits ? state.Providers[2] : state.Providers[0]) with
        {
            Status = new ProviderStatus { Kind = kind, Message = message, Tone = tone, OffersSignIn = signIn, OffersSetup = setup },
        };
        return state with { Providers = [provider] };
    }

    [Fact]
    public void TheNoticeSitsAboveTheRowsAndTheButtonStaysInTheCard()
    {
        var longMessage = string.Join(" ", Enumerable.Repeat("Sign-in file access denied, check its permissions and try again later.", 8));
        var result = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Laid(WithProvider("accessDenied", "error", longMessage, false, true, limits: true));
            var notice = Find<Border>(view.Card, "StatusNotice");
            var rows = Find<ItemsControl>(view.Card, "ProviderRows");
            var message = Find<TextBlock>(notice, "StatusMessage");
            var glyph = Find<GlyphText>(notice, "StatusGlyph");
            var button = ResetsTests.Descendants<Button>(notice).Single(ResetsTests.Shown);
            var reference = new TextBlock { Text = "A", FontSize = message.FontSize, FontWeight = message.FontWeight, FontFamily = message.FontFamily, LineHeight = message.LineHeight, LineStackingStrategy = message.LineStackingStrategy };
            reference.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            var card = new Rect(view.Card.RenderSize);
            return (Notice: Bounds(notice, view.Card), Rows: Bounds(rows, view.Card), Message: Bounds(message, view.Card), Glyph: Bounds(glyph, view.Card),
                Button: Bounds(button, view.Card), Card: card, Line: reference.DesiredSize.Height, Wide: message.TextWrapping, Trim: message.TextTrimming,
                Opacity: rows.Opacity, Effect: rows.Effect, Peer: System.Windows.Automation.Peers.UIElementAutomationPeer.CreatePeerForElement(glyph),
                ButtonWidth: (button.ActualWidth, button.DesiredSize.Width - button.Margin.Left));
        });
        Assert.True(result.Notice.Bottom <= result.Rows.Top, $"{result.Notice} {result.Rows}");
        Assert.True(result.Card.Contains(result.Button), $"{result.Button} {result.Card}");
        Assert.True(result.Card.Contains(result.Notice));
        Assert.True(result.Message.Left >= result.Glyph.Right);
        Assert.True(result.Message.Right <= result.Button.Left);
        Assert.True(result.Message.Height <= result.Line * 3 + 1, $"{result.Message.Height} vs {result.Line}");
        Assert.True(result.Message.Height >= result.Line * 3 - 1);
        Assert.Equal(TextWrapping.Wrap, result.Wide);
        Assert.Equal(TextTrimming.CharacterEllipsis, result.Trim);
        Assert.Equal(0.6, result.Opacity);
        Assert.Null(result.Effect);
        Assert.Null(result.Peer);
        Assert.Equal(result.ButtonWidth.Item2, result.ButtonWidth.ActualWidth, 0.5);
        Assert.True(result.Button.Top >= result.Notice.Top && result.Button.Bottom <= result.Notice.Bottom);
        var centre = (result.Button.Top + result.Button.Bottom) / 2 - (result.Notice.Top + result.Notice.Bottom) / 2;
        Assert.True(Math.Abs(centre) < 1);
    }

    [Fact]
    public void ThePlaceholderRowsStayClearOfTheNoticeAndAreNotDimmed()
    {
        var (opacity, effect, notice, rows, data) = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Laid(WithProvider("needsSignIn", "warning", "Not logged in.", true, true, limits: false));
            var noticeBounds = Bounds(Find<Border>(view.Card, "StatusNotice"), view.Card);
            var rowsControl = Find<ItemsControl>(view.Card, "ProviderRows");
            var shown = ResetsTests.Descendants<TextBlock>(view.Card).Any(text => text.Text.StartsWith("Data from"));
            return (rowsControl.Opacity, rowsControl.Effect, noticeBounds, Bounds(rowsControl, view.Card), shown);
        });
        Assert.Equal(1, opacity);
        Assert.Null(effect);
        Assert.True(notice.Bottom <= rows.Top);
        Assert.False(data);
    }

    [Fact]
    public void OldNumbersShowDataFromInTheNotice()
    {
        var shown = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Laid(WithProvider("rateLimited", "warning", "Rate limited", false, false, limits: true));
            var notice = Find<Border>(view.Card, "StatusNotice");
            var texts = ResetsTests.Descendants<TextBlock>(notice).Where(text => text.Visibility == Visibility.Visible).Select(text => text.Text).ToList();
            var buttons = ResetsTests.Descendants<Button>(view.Card).Where(button => ResetsTests.Shown(button) && button.Content is "Sign in…" or "Try again" or "Set up…").ToList();
            return (texts, buttons.Count);
        });
        Assert.Contains("Data from Dec 16, 11:00 AM", shown.texts);
        Assert.Equal(0, shown.Count);
    }

    [Fact]
    public void TheButtonsSendTheirCommand()
    {
        var log = TrayTests.RunOnSta(() =>
        {
            var all = new List<string>();
            foreach (var (kind, tone, signIn, setup) in new[]
            {
                ("needsSignIn", "warning", true, true),
                ("accessDenied", "error", false, true),
                ("needsSignIn", "warning", false, true),
            })
            {
                var (view, log) = Laid(WithProvider(kind, tone, "Message", signIn, setup, limits: false));
                foreach (var button in ResetsTests.Descendants<Button>(view.Card)
                    .Where(button => ResetsTests.Shown(button) && button.Content is "Sign in…" or "Try again" or "Set up…").ToList())
                {
                    button.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, button));
                    all.Add($"{button.Content}: {string.Join(",", log)}");
                    log.Clear();
                }
            }
            return all;
        });
        Assert.Equal(["Sign in…: signin claude", "Try again: refresh", "Set up…: setup claude", "Set up…: setup claude"], log);
    }

    [Fact]
    public void TryAgainIsDisabledInTheViewWhenRefreshIs()
    {
        var (on, off) = TrayTests.RunOnSta(() =>
        {
            var state = WithProvider("accessDenied", "error", "No access", false, false, limits: false);
            var button = (PopupView view) => ResetsTests.Descendants<Button>(view.Card).Single(candidate => candidate.Content is "Try again");
            return (button(Laid(state, refresh: true).View).IsEnabled, button(Laid(state, refresh: false).View).IsEnabled);
        });
        Assert.True(on);
        Assert.False(off);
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
                foreach (var button in view.UpdateButtons.Children.OfType<Button>().ToList())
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
