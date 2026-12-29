using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using Gas.Core;
using Gas.Protocol;
using Gas.Settings;

namespace Gas.Tests;

public class SettingsViewTests
{
    private static StateMessage State(params (string Key, object? Value)[] values)
    {
        var state = (StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json"))!;
        var settings = state.Settings.ToDictionary(entry => entry.Key, entry => entry.Value);
        foreach (var (key, value) in values) settings[key] = System.Text.Json.JsonSerializer.SerializeToElement(value);
        return state with { Settings = settings };
    }

    private static (SettingsView View, List<EngineCommand> Sent) Rendered(StateMessage state)
    {
        var sent = new List<EngineCommand>();
        var model = new SettingsModel(sent.Add, () => DateTimeOffset.UtcNow, (_, _) => { });
        model.Accept(state);
        var view = new SettingsView { ShowSetup = true };
        view.Render(model);
        return (view, sent);
    }

    private static IEnumerable<T> All<T>(DependencyObject root) where T : DependencyObject
    {
        foreach (var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
        {
            if (child is T match) yield return match;
            foreach (var inner in All<T>(child)) yield return inner;
        }
    }

    private static T Named<T>(SettingsView view, string name) where T : FrameworkElement =>
        All<T>(view).Single(element => AutomationProperties.GetName(element) == name || (element as ContentControl)?.Content as string == name);

    private static int SectionOf(SettingsView view, DependencyObject element)
    {
        for (var node = element; node is not null; node = LogicalTreeHelper.GetParent(node))
        {
            var index = view.Sections.ToList().IndexOf(node as FrameworkElement ?? new FrameworkElement());
            if (index >= 0) return index;
        }
        return -1;
    }

    [Fact]
    public void EverySettingTheViewBoundIsStillSent()
    {
        var keys = TrayTests.RunOnSta(() =>
        {
            var (view, sent) = Rendered(State());
            foreach (var box in All<CheckBox>(view))
            {
                box.IsChecked = box.IsChecked != true;
                box.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, box));
            }
            foreach (var slider in All<Slider>(view)) slider.Value = slider.Value == slider.Maximum ? slider.Minimum : slider.Maximum;
            return sent.Select(command => command switch
            {
                SetSettingCommand setting => setting.Key,
                SetProviderEnabledCommand provider => SettingKeys.ProviderEnabled(provider.Provider),
                _ => command.Encode(),
            }).ToHashSet();
        });
        Assert.Equal(new HashSet<string>
        {
            SettingKeys.LaunchAtLogin, SettingKeys.CheckForUpdates, SettingKeys.UsageDisplay, SettingKeys.ShowResetCountdown, SettingKeys.ShowTimeToEmpty,
            SettingKeys.ProviderEnabled("claude"), SettingKeys.ProviderEnabled("openai"), SettingKeys.ProviderEnabled("xai"), SettingKeys.ProviderEnabled("gemini"), SettingKeys.RenewClaudeToken, SettingKeys.RenewOpenAIToken,
            SettingKeys.WarningThreshold, SettingKeys.CriticalThreshold, SettingKeys.NotifyNewReset,
            SettingKeys.PanelMinimized, SettingKeys.PanelExtended, SettingKeys.PanelHorizontal, SettingKeys.PanelTransparency, SettingKeys.HolidayDecoration,
        }, keys);
    }

    [Fact]
    public void EverySettingShowsTheEngineValue()
    {
        var shown = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Rendered(State(
                (SettingKeys.LaunchAtLogin, false), (SettingKeys.CheckForUpdates, false), (SettingKeys.UsageDisplay, "used"), (SettingKeys.ShowResetCountdown, false),
                (SettingKeys.ShowTimeToEmpty, false), (SettingKeys.RenewClaudeToken, false), (SettingKeys.RenewOpenAIToken, false), (SettingKeys.PanelMinimized, true),
                (SettingKeys.PanelExtended, true), (SettingKeys.PanelHorizontal, true), (SettingKeys.WarningThreshold, 40),
                (SettingKeys.CriticalThreshold, 90), (SettingKeys.PanelTransparency, 0.25), (SettingKeys.HolidayDecoration, false),
                (SettingKeys.NotifyNewReset, false)));
            bool? Checked(string name) => Named<CheckBox>(view, name).IsChecked;
            return (
                Toggles: new[]
                {
                    Checked("Launch at login"), Checked("Check for updates automatically"), Checked("Show remaining"), Checked("Show time left until reset"), Checked("Show pace forecast"),
                    Checked("Renew Claude token automatically"), Checked("Renew OpenAI token automatically"), Checked("Minimized panel"), Checked("Double bars"), Checked("Horizontal panel"),
                    Checked("Holiday decoration"), Checked("Claude"), Checked("OpenAI"), Checked("xAI (Grok)"), Checked("Gemini"),
                    Checked("Tell me when I get a reset"),
                },
                DoubleBarsEnabled: Named<CheckBox>(view, "Double bars").IsEnabled,
                Sliders: new[] { Named<Slider>(view, "Warning %").Value, Named<Slider>(view, "Critical %").Value, Named<Slider>(view, "Transparency").Value });
        });
        Assert.Equal([false, false, false, false, false, false, false, true, true, true, false, true, true, false, false, false], shown.Toggles);
        Assert.False(shown.DoubleBarsEnabled);
        Assert.Equal([40, 90, 0.75], shown.Sliders);
    }

    [Fact]
    public void TheHolidayToggleShowsOnWhenTheEngineHasNoValueAndSendsItsKey()
    {
        var (shown, sent) = TrayTests.RunOnSta(() =>
        {
            var state = State();
            var (view, sent) = Rendered(state with { Settings = state.Settings.Where(entry => entry.Key != SettingKeys.HolidayDecoration).ToDictionary() });
            var box = Named<CheckBox>(view, "Holiday decoration");
            var shown = box.IsChecked;
            box.IsChecked = false;
            box.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, box));
            return (shown, sent.Select(command => command.Encode()).ToList());
        });
        Assert.True(shown);
        Assert.Equal(["""{"type":"setSetting","key":"holidayDecoration","value":false}"""], sent);
    }

    [Fact]
    public void TheResetNoticeListsItsProviders()
    {
        var texts = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Rendered(State());
            var row = (Grid)Named<CheckBox>(view, "Tell me when I get a reset").Parent;
            return All<TextBlock>(row).Select(text => text.Text).ToList();
        });
        Assert.Equal(["Tell me when I get a reset", "Supported providers: OpenAI"], texts);
    }

    [Fact]
    public void EveryButtonStillDoesItsJob()
    {
        var fired = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Rendered(State());
            var log = new List<string>();
            view.SetupRequested += () => log.Add("setup");
            view.CopyDiagnosticsRequested += () => log.Add("diagnostics");
            view.LinkRequested += link => log.Add(link.Split('?')[0]);
            view.DoneRequested += () => log.Add("done");
            view.WhatsNewRequested += () => log.Add("whatsNew");
            foreach (var name in new[] { "Set up providers…", "Copy diagnostics", "gilador/gas on GitHub", "Homepage", "Report a problem", "Suggest a feature", "★ Star on GitHub", "What's new", "Done" })
            {
                var button = Named<Button>(view, name);
                button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
            }
            return log;
        });
        Assert.Equal(
        [
            "setup", "diagnostics", FeedbackLinks.Repo, FeedbackLinks.Homepage, "https://github.com/gilador/gas/issues/new", "https://github.com/gilador/gas/issues/new",
            FeedbackLinks.Repo, "whatsNew", "done",
        ], fired);
    }

    [Theory]
    [InlineData("state-healthy.json", true, "Version 1.0.40", null)]
    [InlineData("state-update-check-failed.json", true, "Couldn't check: GitHub answered HTTP 403", null)]
    [InlineData("state-update-available.json", true, null, "Update available")]
    [InlineData("state-update-downloading.json", false, "Downloading…", null)]
    [InlineData("state-update-installing.json", false, "Installing…", null)]
    [InlineData("state-update-failed.json", true, "Update failed: the checksum does not match", null)]
    public void TheUpdateRowShowsTheEngineTexts(string fixture, bool checkEnabled, string? status, string? install)
    {
        var shown = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Rendered((StateMessage)MessageDecoder.TryDecode(Fixtures.Line(fixture))!);
            var check = Named<Button>(view, "Check for updates");
            var statusText = All<TextBlock>(view).Single(text => text.Name == "UpdateStatus");
            var installButton = All<Button>(view).Single(button => button.Name == "InstallButton");
            return (
                CheckEnabled: check.IsEnabled,
                Status: statusText.Visibility == Visibility.Visible ? statusText.Text : null,
                Install: installButton.Visibility == Visibility.Visible ? installButton.Content as string : null);
        });
        Assert.Equal((checkEnabled, status, install), shown);
    }

    [Fact]
    public void TheUpdateButtonsSendTheUpdateCommand()
    {
        var sent = TrayTests.RunOnSta(() =>
        {
            var (view, sent) = Rendered((StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-update-available.json"))!);
            foreach (var button in new[] { Named<Button>(view, "Check for updates"), Named<Button>(view, "Update available") })
            {
                button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
            }
            return sent.Select(command => command.Encode()).ToList();
        });
        Assert.Equal(["""{"type":"update","action":"check"}""", """{"type":"update","action":"install"}"""], sent);
    }

    [Fact]
    public void AnEngineWithoutUpdatesHidesTheCheckRow()
    {
        var visible = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Rendered(State() with { Update = new UpdateState() });
            return All<StackPanel>(view).Single(panel => panel.Name == "UpdateRow").Visibility;
        });
        Assert.Equal(Visibility.Collapsed, visible);
    }

    [Fact]
    public void TheSectionsMatchTheSidebarAndHoldTheirSettings()
    {
        var (headings, levels, placed) = TrayTests.RunOnSta(() =>
        {
            var (view, _) = Rendered(State());
            var headings = view.Sections.Select(section => All<TextBlock>(section).First()).ToList();
            int Of(string name) => SectionOf(view, Named<FrameworkElement>(view, name));
            var placed = new Dictionary<string, int>
            {
                ["Launch at login"] = Of("Launch at login"),
                ["Check for updates automatically"] = Of("Check for updates automatically"),
                ["Check for updates"] = Of("Check for updates"),
                ["Show remaining"] = Of("Show remaining"),
                ["Show time left until reset"] = Of("Show time left until reset"),
                ["Show pace forecast"] = Of("Show pace forecast"),
                ["Claude"] = Of("Claude"),
                ["xAI (Grok)"] = Of("xAI (Grok)"),
                ["Gemini"] = Of("Gemini"),
                ["Renew Claude token automatically"] = Of("Renew Claude token automatically"),
                ["Renew OpenAI token automatically"] = Of("Renew OpenAI token automatically"),
                ["Set up providers…"] = Of("Set up providers…"),
                ["Warning %"] = Of("Warning %"),
                ["Critical %"] = Of("Critical %"),
                ["Tell me when I get a reset"] = Of("Tell me when I get a reset"),
                ["Minimized panel"] = Of("Minimized panel"),
                ["Double bars"] = Of("Double bars"),
                ["Horizontal panel"] = Of("Horizontal panel"),
                ["Transparency"] = Of("Transparency"),
                ["Holiday decoration"] = Of("Holiday decoration"),
                ["gilador/gas on GitHub"] = Of("gilador/gas on GitHub"),
                ["Homepage"] = Of("Homepage"),
                ["Report a problem"] = Of("Report a problem"),
                ["Copy diagnostics"] = Of("Copy diagnostics"),
                ["What's new"] = Of("What's new"),
                ["Version"] = SectionOf(view, view.VersionText),
                ["Done"] = Of("Done"),
            };
            return (headings.Select(heading => heading.Text).ToList(), headings.Select(AutomationProperties.GetHeadingLevel).ToList(), placed);
        });
        Assert.Equal(SettingsSections.All.Select(section => section.Name), headings);
        Assert.All(levels, level => Assert.Equal(AutomationHeadingLevel.Level1, level));
        Assert.Equal(new Dictionary<string, int>
        {
            ["Launch at login"] = 0,
            ["Check for updates automatically"] = 0,
            ["Check for updates"] = 0,
            ["Show remaining"] = 1,
            ["Show time left until reset"] = 1,
            ["Show pace forecast"] = 1,
            ["Claude"] = 2,
            ["xAI (Grok)"] = 2,
            ["Gemini"] = 2,
            ["Renew Claude token automatically"] = 2,
            ["Renew OpenAI token automatically"] = 2,
            ["Set up providers…"] = 2,
            ["Warning %"] = 3,
            ["Critical %"] = 3,
            ["Tell me when I get a reset"] = 3,
            ["Minimized panel"] = 4,
            ["Double bars"] = 4,
            ["Horizontal panel"] = 4,
            ["Transparency"] = 4,
            ["Holiday decoration"] = 4,
            ["gilador/gas on GitHub"] = 5,
            ["Homepage"] = 5,
            ["Report a problem"] = 5,
            ["Copy diagnostics"] = 5,
            ["What's new"] = 5,
            ["Version"] = 5,
            ["Done"] = -1,
        }, placed);
    }
}
