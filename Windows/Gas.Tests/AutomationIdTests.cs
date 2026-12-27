using System.Windows;
using System.Windows.Automation.Peers;
using Gas.Core;
using Gas.Engine;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Settings;
using Gas.Setup;
using Gas.Theme;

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
    public void SettingsHasAnIdOnTheSetupButton()
    {
        var ids = TrayTests.RunOnSta(() =>
        {
            var view = new SettingsView { ShowSetup = true };
            return Tree(view).Select(item => item.Id).ToList();
        });
        Assert.Contains("settings.setup", ids);
    }
}
