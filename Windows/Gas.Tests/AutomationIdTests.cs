using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using Gas.Core;
using Gas.Engine;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Settings;
using Gas.Setup;
using Gas.Theme;
using Gas.WhatsNew;

namespace Gas.Tests;

public class AutomationIdTests
{
    private static StateMessage State(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static List<(string Id, string Name)> Tree(FrameworkElement view)
    {
        view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        view.Arrange(new Rect(view.DesiredSize));
        view.UpdateLayout();
        var found = new List<(string, string)>();
        void Walk(AutomationPeer peer)
        {
            if (peer is UIElementAutomationPeer { Owner: FrameworkElement owner } && !ResetsTests.Shown(owner)) return;
            if (peer.GetAutomationId() is { Length: > 0 } id) found.Add((id, peer.GetName()));
            foreach (var child in peer.GetChildren() ?? []) Walk(child);
        }
        Walk(UIElementAutomationPeer.CreatePeerForElement(view));
        return found;
    }

    [Fact]
    public void ThePopupHasAnIdOnEveryProviderLimitAndButton()
    {
        var state = State("state-healthy.json");
        var tree = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var hooks = new UiHooks { OpenSettings = () => { } };
            view.Show(PopupModel.Build(state, new EngineStatus(EngineStatusKind.Running), false, true, hooks, ThemePalette.Dark, DateTimeOffset.UtcNow));
            return Tree(view);
        });
        var ids = tree.Select(item => item.Id).ToList();
        foreach (var provider in state.Providers)
        {
            Assert.Contains(($"popup.provider.{provider.Id}", provider.Name), tree);
            foreach (var limit in provider.Limits)
            {
                Assert.Contains(($"popup.provider.{provider.Id}.limit.{limit.Id}.value", limit.PercentText), tree);
                if (limit.ResetText is { Length: > 0 } reset) Assert.Contains(($"popup.provider.{provider.Id}.limit.{limit.Id}.reset", reset), tree);
            }
        }
        Assert.Contains(("popup.updated", state.FooterText!), tree);
        Assert.Contains(("popup.refresh", "Refresh"), tree);
        Assert.Contains(("popup.settings", "Settings"), tree);
        Assert.Contains(("popup.quit", "Quit gas"), tree);
        var popup = ids.Where(id => id.StartsWith("popup.")).ToList();
        Assert.Equal(popup.Distinct(), popup);
    }

    [Theory]
    [InlineData("needsSignIn", true)]
    [InlineData("accessDenied", true)]
    [InlineData("needsSignIn", false)]
    public void OnlyAProviderThatNeedsSetupHasASetupButton(string kind, bool setup)
    {
        var state = State("state-healthy.json");
        var provider = state.Providers[0] with { Status = new ProviderStatus { Kind = kind, Message = "x", OffersSetup = setup } };
        var ids = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            view.Show(PopupModel.Build(state with { Providers = [provider] }, new EngineStatus(EngineStatusKind.Running), false, true, new UiHooks(), ThemePalette.Dark, DateTimeOffset.UtcNow));
            return Tree(view).Select(item => item.Id).ToList();
        });
        Assert.Equal(setup ? 1 : 0, ids.Count(id => id == "popup.setup"));
    }

    [Theory]
    [InlineData(false, false, false)]
    [InlineData(true, false, false)]
    [InlineData(false, true, false)]
    [InlineData(true, true, true)]
    public void ThePanelHasAnIdOnEveryProvider(bool horizontal, bool extended, bool minimized)
    {
        var state = State("state-healthy.json");
        var tree = TrayTests.RunOnSta(() =>
        {
            var view = new PanelView();
            view.Show(PanelModel.Build(state, ThemePalette.Dark) with { Horizontal = horizontal, Extended = extended, Minimized = minimized });
            return Tree(view);
        });
        Assert.Equal(state.Providers.Select(provider => ($"panel.provider.{provider.Id}", provider.Name)),
            tree.Where(item => item.Id.StartsWith("panel.provider.")));
    }

    [Fact]
    public void SetupHasAnIdOnEveryRow()
    {
        var setup = State("state-setup.json").Setup!;
        var tree = TrayTests.RunOnSta(() =>
        {
            var view = new SetupView();
            view.Render(setup);
            return Tree(view);
        });
        Assert.Equal(setup.Rows.Select(row => ($"setup.row.{row.Provider}", row.Name)), tree.Where(item => item.Id.StartsWith("setup.row.")));
    }

    [Fact]
    public void SettingsHasAnIdOnEverySectionAndTestedControl()
    {
        var state = State("state-healthy.json");
        var (ids, sidebar) = TrayTests.RunOnSta(() =>
        {
            var model = new SettingsModel(_ => { }, () => DateTimeOffset.UtcNow, (_, _) => { });
            model.Accept(state);
            var view = new SettingsView { ShowSetup = true };
            view.Render(model);
            return (Tree(view).Select(item => item.Id).ToList(), Tree(new SettingsSidebar()).Select(item => item.Id).ToList());
        });
        string[] sections = ["general", "display", "providers", "notifications", "floatingPanel", "about"];
        Assert.Equal(sections.Select(section => $"settings.section.{section}"), ids.Where(id => id.StartsWith("settings.section.")));
        Assert.Equal(sections.Select(section => $"settings.sidebar.{section}"), sidebar.Where(id => id.StartsWith("settings.sidebar.")));
        Assert.Equal(state.AvailableProviders.Select(provider => $"settings.provider.{provider.Id}"), ids.Where(id => id.StartsWith("settings.provider.")));
        foreach (var control in new[] { "setup", "usageDisplay", "showResetCountdown", "showTimeToEmpty", "panelMinimized", "panelExtended", "panelHorizontal", "holidayDecoration" })
        {
            Assert.Single(ids, $"settings.{control}");
        }
    }

    [Fact]
    public void AResetHasAnIdOnItsCountAndButton()
    {
        var state = State("state-resets.json");
        var tree = TrayTests.RunOnSta(() => Tree(Popup(PopupOf(state))));
        var resets = state.Providers[1].Resets!;
        Assert.Contains(("popup.provider.openai.resets", resets.CountText), tree);
        Assert.Contains(("popup.provider.openai.useReset", resets.UseText), tree);
        Assert.DoesNotContain(tree, item => item.Id.StartsWith("popup.provider.claude.") && (item.Id.EndsWith(".resets") || item.Id.EndsWith(".useReset")));
    }

    [Theory]
    [InlineData("downloading")]
    [InlineData(null)]
    public void TheUpdateBannerTellsItsPhaseOnlyInADemoRun(string? phase)
    {
        var model = PopupOf(State("state-healthy.json")) with { Update = new UpdateBannerView { Text = "x", DemoPhase = phase } };
        var (ids, status) = TrayTests.RunOnSta(() =>
        {
            var view = Popup(model);
            return (Tree(view).Select(item => item.Id).ToList(), AutomationProperties.GetItemStatus(view.UpdateText));
        });
        Assert.Single(ids, "popup.update");
        Assert.Equal(phase ?? "", status);
    }

    [Fact]
    public void WhatsNewHasANumberOnEveryItemLatestFirst()
    {
        var state = State("state-healthy.json");
        var content = WhatsNewContent.Build(state.WhatsNew);
        var items = content.Items.Concat(content.History.SelectMany(release => release.Items)).ToList();
        Assert.Equal(Enumerable.Range(0, items.Count).Select(index => $"whatsnew.item.{index}"), items.Select(item => item.AutomationId));
        var tree = TrayTests.RunOnSta(() =>
        {
            var view = new WhatsNewView();
            view.Show(content);
            view.EarlierButton.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, view.EarlierButton));
            return Tree(view);
        });
        Assert.Equal(items.Select(item => (item.AutomationId, item.Title)), tree.Where(item => item.Id.StartsWith("whatsnew.item.")));
        foreach (var id in new[] { "whatsnew", "whatsnew.earlier", "whatsnew.done" }) Assert.Single(tree, item => item.Id == id);
    }

    [Theory]
    [InlineData("christmas", 1)]
    [InlineData("newYear", 1)]
    [InlineData(null, 0)]
    public void TheHolidayHatHasAnIdOnlyWithATheme(string? theme, int hats)
    {
        var model = new PanelModel { Seasonal = SeasonalThemes.Parse(theme) };
        var ids = TrayTests.RunOnSta(() =>
        {
            var view = new HolidayView();
            view.Show(model, ThemeKind.Dark);
            return Tree(new System.Windows.Controls.UserControl { Content = view }).Select(item => item.Id).ToList();
        });
        Assert.Equal(hats, ids.Count(id => id == "panel.holiday"));
    }

    [Fact]
    public void AnUnseenWhatsNewHasAnIdOnItsButton()
    {
        var state = State("state-healthy.json");
        var ids = TrayTests.RunOnSta(() => Tree(Popup(PopupOf(state))).Select(item => item.Id).ToList());
        Assert.True(state.WhatsNew.Unseen);
        Assert.Single(ids, "popup.whatsnew");
    }

    [Fact]
    public void TheResetDialogHasTheIdsOfADialog()
    {
        var resets = State("state-resets.json").Providers[1].Resets!;
        var (window, use, cancel, message) = TrayTests.RunOnSta(() =>
        {
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark);
            var text = ResetsTests.Descendants<System.Windows.Controls.TextBlock>(dialog).Single(block => AutomationProperties.GetAutomationId(block) == "dialog.message").Text;
            var ids = (AutomationProperties.GetAutomationId(dialog), AutomationProperties.GetAutomationId(dialog.UseButton), AutomationProperties.GetAutomationId(dialog.CancelButton), text);
            dialog.Dismiss();
            return ids;
        });
        Assert.Equal(("dialog", "dialog.primary", "dialog.secondary", resets.ConfirmDetail), (window, use, cancel, message));
    }

    private static PopupModel PopupOf(StateMessage state) =>
        PopupModel.Build(state, new EngineStatus(EngineStatusKind.Running), false, true, new UiHooks(), ThemePalette.Dark, DateTimeOffset.UtcNow);

    private static PopupView Popup(PopupModel model)
    {
        var view = new PopupView();
        view.Show(model);
        return view;
    }
}
