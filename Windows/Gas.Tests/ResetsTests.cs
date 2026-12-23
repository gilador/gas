using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using Gas.Core;
using Gas.Engine;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Settings;
using Gas.Theme;
using Gas.Tray;
using Forms = System.Windows.Forms;

namespace Gas.Tests;

public class ResetsTests
{
    private const string Offer = "5B0C6C5E-6F0B-4B59-9E43-0C1B7C1F2D3A";
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-12-16T12:00:00Z");

    private static StateMessage State(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static StateMessage WithResets(StateMessage state, Func<ResetsState, ResetsState> change) => state with
    {
        Providers = state.Providers.Select(provider => provider.Resets is { } resets ? provider with { Resets = change(resets) } : provider).ToList(),
    };

    private static Func<EngineCommand, bool> Into(List<EngineCommand> sent) => command =>
    {
        sent.Add(command);
        return true;
    };

    private static ProviderView Codex(StateMessage state, bool engineRunning = true) =>
        PopupModel.Build(state, new EngineStatus(engineRunning ? EngineStatusKind.Running : EngineStatusKind.Restarting), !engineRunning, engineRunning, new UiHooks(), ThemePalette.Dark, Now).Providers[1];

    [Fact]
    public void TheResetsDecode()
    {
        var state = State("state-resets.json");
        Assert.Null(state.Providers[0].Resets);
        Assert.Null(state.Providers[0].Panel.ResetsText);
        var resets = state.Providers[1].Resets!;
        Assert.Equal("1", resets.CountText);
        Assert.Equal("1 reset is available. Click to use it.", resets.CountHelp);
        Assert.Equal("New: 1 reset available · use by Dec 26", resets.RowText);
        Assert.True(resets.IsNew);
        Assert.True(resets.CanUse);
        Assert.False(resets.Working);
        Assert.Equal(Offer, resets.Offer);
        Assert.Null(resets.ResultText);
        Assert.Null(resets.FallbackUrl);
        Assert.Equal("Use reset", resets.UseText);
        Assert.Equal("Checking your limits…", resets.CheckingText);
        Assert.Equal("Use a Codex reset?", resets.ConfirmTitle);
        Assert.Equal("It refills your Codex limits now. This can't be undone.", resets.ConfirmDetail);
        Assert.Equal("Cancel", resets.CancelText);
        var panel = state.Providers[1].Panel;
        Assert.Equal(("1", "1 reset is available. Click to use it.", true), (panel.ResetsText, panel.ResetsHelp, panel.ResetsNew));
        Assert.True(state.Settings[SettingKeys.NotifyNewReset].GetBoolean());
    }

    [Fact]
    public void AFailedResetDecodes()
    {
        var state = State("state-resets-failed.json");
        var resets = state.Providers[1].Resets!;
        Assert.Equal(("1+", false, false, true), (resets.CountText, resets.IsNew, resets.CanUse, resets.Working));
        Assert.Null(resets.Offer);
        Assert.Equal("Couldn't use the reset from gas.", resets.ResultText);
        Assert.Equal("https://chatgpt.com/codex/settings/usage", resets.FallbackUrl);
        Assert.Equal("Open Codex", resets.FallbackText);
        Assert.Equal(("1+", false), (state.Providers[1].Panel.ResetsText, state.Providers[1].Panel.ResetsNew));
    }

    [Fact]
    public void AnOlderEngineWithoutResetsShowsNone()
    {
        var state = State("state-healthy.json");
        Assert.All(state.Providers, provider => Assert.Null(provider.Resets));
        Assert.All(state.Providers, provider => Assert.Null(provider.Panel.ResetsText));
        Assert.All(PanelModel.Build(state, ThemePalette.Dark).Items, item => Assert.Null(item.ResetsText));
        Assert.Null(Codex(state).Resets);
        Assert.Null(ResetsSeen.ForOpening(state));
        Assert.Null(ResetsSeen.ForOpening(null));
    }

    [Fact]
    public void TheResetNotificationDecodesAndShowsAsInformation()
    {
        var notify = Assert.IsType<NotifyMessage>(MessageDecoder.TryDecode(Fixtures.Line("notify-reset.json")));
        Assert.Equal(("openai#reset", "reset", "openai"), (notify.Id, notify.Level, notify.Provider));
        Assert.Equal("You just got a reset on Codex", notify.Title);
        Assert.Equal(Forms.ToolTipIcon.Info, TrayIcon.NotificationIcon("reset"));
        Assert.Equal(Forms.ToolTipIcon.Error, TrayIcon.NotificationIcon("critical"));
        Assert.Equal(Forms.ToolTipIcon.Warning, TrayIcon.NotificationIcon("warning"));
    }

    [Fact]
    public void TheButtonFollowsCanUseAndWorking()
    {
        var state = State("state-resets.json");
        var ready = Codex(state).Resets!;
        Assert.Equal(("Use reset", true), (ready.ButtonText, ready.ButtonEnabled));
        Assert.Equal(("1", "1 reset is available. Click to use it.", "New: 1 reset available · use by Dec 26"), (ready.CountText, ready.CountHelp, ready.RowText));

        var working = Codex(WithResets(state, resets => resets with { CanUse = false, Offer = null, Working = true })).Resets!;
        Assert.Equal(("Checking your limits…", false), (working.ButtonText, working.ButtonEnabled));

        var neither = Codex(WithResets(state, resets => resets with { CanUse = false, Offer = null })).Resets!;
        Assert.Null(neither.ButtonText);
        Assert.False(neither.ButtonEnabled);
    }

    [Fact]
    public void TheResultAndTheFallbackShowOnlyForHttps()
    {
        var failed = Codex(State("state-resets-failed.json")).Resets!;
        Assert.Equal("Couldn't use the reset from gas.", failed.ResultText);
        Assert.Equal(("Open Codex", "https://chatgpt.com/codex/settings/usage"), (failed.FallbackText, failed.FallbackUrl));
        foreach (var url in new[] { "http://chatgpt.com/codex", "file:///C:/Windows/notepad.exe", "javascript:alert(1)", "chatgpt.com", "" })
        {
            var view = Codex(WithResets(State("state-resets-failed.json"), resets => resets with { FallbackUrl = url })).Resets!;
            Assert.Null(view.FallbackUrl);
            Assert.Null(view.FallbackText);
        }
    }

    [Fact]
    public void ThePopupDrawsTheCountTheRowAndTheButton()
    {
        var (count, row, button, buttonEnabled, fallback, clicked) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var log = new List<string>();
            view.UseResetRequested += id => log.Add("use " + id);
            view.LinkRequested += url => log.Add("link " + url);
            view.Show(PopupModel.Build(State("state-resets.json"), new EngineStatus(EngineStatusKind.Running), false, true, new UiHooks(), ThemePalette.Dark, Now));
            view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            view.Arrange(new Rect(view.DesiredSize));
            view.UpdateLayout();
            var texts = Descendants<TextBlock>(view).Where(Shown).Select(text => text.Text).ToList();
            var use = Descendants<Button>(view).Single(candidate => candidate.Content as string == "Use reset");
            use.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, use));
            var hasFallback = Descendants<Button>(view).Any(candidate => Shown(candidate) && candidate.Content as string == "Open Codex");
            return (texts.Contains("1"), texts.Contains("New: 1 reset available · use by Dec 26"), Shown(use), use.IsEnabled, hasFallback, log);
        });
        Assert.True(count);
        Assert.True(row);
        Assert.True(button);
        Assert.True(buttonEnabled);
        Assert.False(fallback);
        Assert.Equal(["use openai"], clicked);
    }

    [Fact]
    public void ThePopupShowsTheCheckingButtonDisabledAndTheFallbackLink()
    {
        var (checking, links) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var links = new List<string>();
            view.LinkRequested += links.Add;
            view.Show(PopupModel.Build(State("state-resets-failed.json"), new EngineStatus(EngineStatusKind.Running), false, true, new UiHooks(), ThemePalette.Dark, Now));
            view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            view.Arrange(new Rect(view.DesiredSize));
            view.UpdateLayout();
            var button = Descendants<Button>(view).Single(candidate => candidate.Content as string == "Checking your limits…");
            var link = Descendants<Button>(view).Single(candidate => candidate.Content as string == "Open Codex");
            link.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, link));
            return ((Shown(button) && Shown(link), button.IsEnabled), links);
        });
        Assert.Equal((true, false), checking);
        Assert.Equal(["https://chatgpt.com/codex/settings/usage"], links);
    }

    [Fact]
    public void ThePanelShowsTheCountAndGlowsOnlyWhileNew()
    {
        var state = State("state-resets.json");
        var items = PanelModel.Build(state, ThemePalette.Dark).Items;
        Assert.Null(items[0].ResetsText);
        Assert.Equal(("1", "1 reset is available. Click to use it.", true), (items[1].ResetsText, items[1].ResetsHelp, items[1].ResetsNew));

        var layouts = new[] { (false, false, false), (true, false, false), (false, true, false), (false, false, true), (true, false, true) };
        foreach (var (horizontal, extended, minimized) in layouts)
        {
            var (count, tip, glows) = TrayTests.RunOnSta(() =>
            {
                var view = new PanelView();
                var model = PanelModel.Build(state, ThemePalette.Dark) with { Horizontal = horizontal, Extended = extended, Minimized = minimized };
                view.Show(model);
                var badge = Assert.Single(view.ResetBadges);
                var icon = (TextBlock)((StackPanel)badge).Children[0];
                var number = (TextBlock)((StackPanel)badge).Children[1];
                return (number.Text, badge.ToolTip as string, icon.Effect is not null && icon.Text == PanelView.ResetGlyph);
            });
            Assert.Equal("1", count);
            Assert.Equal("1 reset is available. Click to use it.", tip);
            Assert.True(glows);
        }

        var quiet = TrayTests.RunOnSta(() =>
        {
            var view = new PanelView();
            view.Show(PanelModel.Build(State("state-resets-failed.json"), ThemePalette.Dark));
            var badge = Assert.Single(view.ResetBadges);
            return (((TextBlock)((StackPanel)badge).Children[1]).Text, ((StackPanel)badge).Children[0] is TextBlock { Effect: null });
        });
        Assert.Equal(("1+", true), quiet);
        Assert.Empty(TrayTests.RunOnSta(() =>
        {
            var view = new PanelView();
            view.Show(PanelModel.Build(State("state-healthy.json"), ThemePalette.Dark));
            return view.ResetBadges.ToList();
        }));
    }

    [Fact]
    public void TheCountIsClickableOnlyWhileAResetIsOnOffer()
    {
        var state = State("state-resets.json");
        Assert.True(Codex(state).Resets!.CountClickable);
        Assert.True(PanelModel.Build(state, ThemePalette.Dark).Items[1].ResetsClickable);
        var closed = new[]
        {
            State("state-resets-failed.json"),
            WithResets(state, resets => resets with { CanUse = false, Offer = null }),
            WithResets(state, resets => resets with { Offer = null }),
            WithResets(state, resets => resets with { Offer = "" }),
        };
        foreach (var other in closed)
        {
            Assert.False(Codex(other).Resets!.CountClickable);
            Assert.False(PanelModel.Build(other, ThemePalette.Dark).Items[1].ResetsClickable);
        }
        Assert.False(PanelModel.Build(state, ThemePalette.Dark).Items[0].ResetsClickable);
    }

    [Fact]
    public void AClickOnThePopupCountOpensTheConfirmationWithThatStatesOffer()
    {
        var state = State("state-resets.json");
        var (cursor, sent, prompts) = TrayTests.RunOnSta(() =>
        {
            var sent = new List<EngineCommand>();
            var prompts = new List<FakePrompt>();
            var flow = new ResetUse(Into(sent), resets =>
            {
                var prompt = new FakePrompt(resets);
                prompts.Add(prompt);
                return prompt;
            });
            var view = new PopupView();
            view.UseResetRequested += id => flow.Request(state, id);
            var count = PopupCount(view, state);
            ClickUp(count);
            var beforeConfirm = sent.ToList();
            prompts.Single().Confirm();
            return (count.Cursor, (beforeConfirm, sent), prompts.Select(prompt => (prompt.Opened, prompt.Resets.Offer)).ToList());
        });
        Assert.Equal(Cursors.Hand, cursor);
        Assert.Empty(sent.beforeConfirm);
        Assert.Equal([new UseResetCommand("openai", Offer)], sent.sent);
        Assert.Equal([(true, (string?)Offer)], prompts);
    }

    [Fact]
    public void AClickOnThePopupCountDoesNothingWhileNoResetIsOnOffer()
    {
        foreach (var state in new[] { State("state-resets-failed.json"), WithResets(State("state-resets.json"), resets => resets with { CanUse = false, Offer = null }) })
        {
            var (cursor, asked) = TrayTests.RunOnSta(() =>
            {
                var view = new PopupView();
                var asked = new List<string>();
                view.UseResetRequested += asked.Add;
                var count = PopupCount(view, state);
                ClickUp(count);
                return (count.Cursor, asked);
            });
            Assert.NotEqual(Cursors.Hand, cursor);
            Assert.Empty(asked);
        }
    }

    [Fact]
    public void AClickOnThePanelCountAsksAndNeitherFlipsNorMinimizesNorDrags()
    {
        foreach (var (horizontal, minimized) in new[] { (false, false), (true, false), (false, true), (true, true) })
        {
            var state = WithPanel(State("state-resets.json"), horizontal, minimized);
            var result = TrayTests.RunOnSta(() =>
            {
                var panel = new PanelWindow(glass: false) { Left = -10000, Top = -10000, ShowActivated = false };
                var log = new List<string>();
                panel.Clicked += () => log.Add("clicked");
                panel.EdgeClicked += () => log.Add("edge");
                panel.PillClicked += () => log.Add("pill");
                panel.DragEnded += _ => log.Add("dragged");
                panel.ResetsClicked += id => log.Add("resets " + id);
                try
                {
                    panel.View.Show(PanelModel.Build(state, ThemePalette.Dark));
                    panel.Show();
                    panel.UpdateLayout();
                    var badge = Assert.Single(panel.View.ResetBadges);
                    var at = badge.TranslatePoint(new Point(badge.ActualWidth / 2, badge.ActualHeight / 2), panel.View);
                    var start = panel.RectPx.TopLeft;
                    var part = panel.View.PartAt(at);
                    panel.Press(at, new Point(100, 100));
                    panel.Release(at, new Point(101, 100));
                    var afterClick = log.ToList();
                    panel.Press(at, new Point(100, 100));
                    panel.Release(new Point(-50, -50), new Point(160, 160));
                    return (part, afterClick, log, Moved: panel.RectPx.TopLeft != start, badge.Cursor);
                }
                finally
                {
                    panel.Close();
                }
            });
            Assert.Equal(PanelPart.Resets, result.part);
            Assert.Equal(["resets openai"], result.afterClick);
            Assert.Equal(["resets openai"], result.log);
            Assert.False(result.Moved);
            Assert.Equal(Cursors.Hand, result.Cursor);
        }
    }

    [Fact]
    public void APanelCountWithoutAnOfferIsPartOfTheBody()
    {
        var state = State("state-resets-failed.json");
        var (part, cursor) = TrayTests.RunOnSta(() =>
        {
            var view = new PanelView();
            view.Show(PanelModel.Build(state, ThemePalette.Dark));
            view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            view.Arrange(new Rect(view.DesiredSize));
            view.UpdateLayout();
            var badge = Assert.Single(view.ResetBadges);
            return (view.PartAt(badge.TranslatePoint(new Point(badge.ActualWidth / 2, badge.ActualHeight / 2), view)), badge.Cursor);
        });
        Assert.Equal(PanelPart.Body, part);
        Assert.NotEqual(Cursors.Hand, cursor);
    }

    [Fact]
    public void NothingAboutAResetIsClickableWhileTheEngineIsNotRunning()
    {
        var state = State("state-resets.json");
        var view = Codex(state, engineRunning: false).Resets!;
        Assert.Equal(("Use reset", false, false), (view.ButtonText, view.ButtonEnabled, view.CountClickable));
        Assert.Equal("1 reset is available", view.CountHelp);
        var item = PanelModel.Build(state, ThemePalette.Dark, engineRunning: false).Items[1];
        Assert.Equal((false, "1 reset is available", "1"), (item.ResetsClickable, item.ResetsHelp, item.ResetsText));

        var (countCursor, buttonEnabled, buttonCursor, asked, part, badgeCursor) = TrayTests.RunOnSta(() =>
        {
            var popup = new PopupView();
            var asked = new List<string>();
            popup.UseResetRequested += asked.Add;
            var count = PopupCount(popup, state, engineRunning: false);
            ClickUp(count);
            var use = Descendants<Button>(popup).Single(candidate => candidate.Content as string == "Use reset");
            var panel = new PanelView();
            panel.Show(PanelModel.Build(state, ThemePalette.Dark, engineRunning: false));
            panel.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            panel.Arrange(new Rect(panel.DesiredSize));
            panel.UpdateLayout();
            var badge = Assert.Single(panel.ResetBadges);
            var part = panel.PartAt(badge.TranslatePoint(new Point(badge.ActualWidth / 2, badge.ActualHeight / 2), panel));
            return (count.Cursor, use.IsEnabled, use.Cursor, asked, part, badge.Cursor);
        });
        Assert.NotEqual(Cursors.Hand, countCursor);
        Assert.False(buttonEnabled);
        Assert.NotEqual(Cursors.Hand, buttonCursor);
        Assert.Empty(asked);
        Assert.Equal(PanelPart.Body, part);
        Assert.NotEqual(Cursors.Hand, badgeCursor);
    }

    [Fact]
    public void ThePanelAsksOnlyWhileTheStateOffersThatProvidersReset()
    {
        var state = State("state-resets.json");
        Assert.True(PanelController.AsksForReset(state, "openai"));
        Assert.False(PanelController.AsksForReset(state, "claude"));
        Assert.False(PanelController.AsksForReset(null, "openai"));
        Assert.False(PanelController.AsksForReset(State("state-resets-failed.json"), "openai"));
        Assert.False(PanelController.AsksForReset(WithResets(state, resets => resets with { CanUse = false, Offer = null }), "openai"));
    }

    [Fact]
    public void ResetsSeenIsSentOncePerOpeningAlsoWhenNotNew()
    {
        Assert.Equal(new ResetsSeenCommand("openai"), ResetsSeen.ForOpening(State("state-resets.json")));
        Assert.Equal(new ResetsSeenCommand("openai"), ResetsSeen.ForOpening(State("state-resets-failed.json")));
        var state = State("state-resets.json");
        var both = state with { Providers = [state.Providers[0] with { Resets = state.Providers[1].Resets }, state.Providers[1]] };
        Assert.Equal(new ResetsSeenCommand("claude"), ResetsSeen.ForOpening(both));
    }

    [Fact]
    public void UseResetEncodesConfirmedWithTheOffer()
    {
        Assert.Equal("""{"type":"useReset","provider":"openai","confirmed":true,"offer":"abc"}""", new UseResetCommand("openai", "abc").Encode());
    }

    [Fact]
    public void OnlyAClickOnTheDialogsUseButtonSendsTheDialogTimeOffer()
    {
        var sent = new List<EngineCommand>();
        var prompts = new List<FakePrompt>();
        var flow = new ResetUse(Into(sent), resets =>
        {
            var prompt = new FakePrompt(resets);
            prompts.Add(prompt);
            return prompt;
        });
        var state = State("state-resets.json");
        Assert.True(flow.Request(state, "openai"));
        Assert.Empty(sent);
        var prompt = Assert.Single(prompts);
        Assert.True(prompt.Opened);
        Assert.Equal("Use a Codex reset?", prompt.Resets.ConfirmTitle);

        flow.Accept(state);
        Assert.False(prompt.Dismissed);
        Assert.Empty(sent);

        prompt.Confirm();
        Assert.Equal([new UseResetCommand("openai", Offer)], sent);
        Assert.True(prompt.Dismissed);
        Assert.False(flow.Asking);
        prompt.Confirm();
        Assert.Single(sent);
    }

    [Fact]
    public void TheDialogOpensOnlyWhenTheStateOffersAReset()
    {
        var prompts = 0;
        var flow = new ResetUse(_ => true, resets =>
        {
            prompts++;
            return new FakePrompt(resets);
        });
        Assert.False(flow.Request(null, "openai"));
        Assert.False(flow.Request(State("state-healthy.json"), "openai"));
        Assert.False(flow.Request(State("state-resets-failed.json"), "openai"));
        Assert.False(flow.Request(State("state-resets.json"), "claude"));
        Assert.False(flow.Request(WithResets(State("state-resets.json"), resets => resets with { Offer = null }), "openai"));
        Assert.False(flow.Request(WithResets(State("state-resets.json"), resets => resets with { Working = true }), "openai"));
        Assert.Equal(0, prompts);
        Assert.True(flow.Request(State("state-resets.json"), "openai"));
        Assert.False(flow.Request(State("state-resets.json"), "openai"));
        Assert.Equal(1, prompts);
    }

    [Theory]
    [InlineData("canUse")]
    [InlineData("offer")]
    [InlineData("gone")]
    [InlineData("working")]
    public void TheDialogClosesWithoutSendingWhenTheOfferEnds(string change)
    {
        var sent = new List<EngineCommand>();
        FakePrompt? prompt = null;
        var flow = new ResetUse(Into(sent), resets => prompt = new FakePrompt(resets));
        var state = State("state-resets.json");
        flow.Request(state, "openai");
        var next = change switch
        {
            "canUse" => WithResets(state, resets => resets with { CanUse = false, Offer = null }),
            "offer" => WithResets(state, resets => resets with { Offer = "another" }),
            "working" => WithResets(state, resets => resets with { Working = true }),
            _ => State("state-healthy.json"),
        };
        flow.Accept(next);
        Assert.True(prompt!.Dismissed);
        Assert.False(flow.Asking);
        prompt.Confirm();
        Assert.Empty(sent);
    }

    [Fact]
    public void CancellingSendsNothingAndANewOfferAsksAgain()
    {
        var sent = new List<EngineCommand>();
        var prompts = new List<FakePrompt>();
        var flow = new ResetUse(Into(sent), resets =>
        {
            var prompt = new FakePrompt(resets);
            prompts.Add(prompt);
            return prompt;
        });
        var state = State("state-resets.json");
        flow.Request(state, "openai");
        prompts[0].Cancel();
        Assert.False(flow.Asking);
        prompts[0].Confirm();
        Assert.Empty(sent);

        flow.Request(state, "openai");
        var renewed = WithResets(state, resets => resets with { Offer = "renewed" });
        flow.Request(renewed, "openai");
        Assert.True(prompts[1].Dismissed);
        prompts[1].Confirm();
        prompts[2].Confirm();
        Assert.Equal([new UseResetCommand("openai", "renewed")], sent);
    }

    [Fact]
    public void EnterDoesNotConfirmAndEscapeCancels()
    {
        Assert.Equal(ResetKeyAction.Swallow, ResetConfirmation.KeyAction(Key.Enter));
        Assert.Equal(ResetKeyAction.Swallow, ResetConfirmation.KeyAction(Key.Return));
        Assert.Equal(ResetKeyAction.Cancel, ResetConfirmation.KeyAction(Key.Escape));
        Assert.Equal(ResetKeyAction.None, ResetConfirmation.KeyAction(Key.Tab));
    }

    [Fact]
    public void TheDialogHasNoDefaultButtonAndOnlyItsUseButtonConfirms()
    {
        var (texts, useDefault, cancelDefault, cancelIsCancel, log) = TrayTests.RunOnSta(() =>
        {
            var resets = State("state-resets.json").Providers[1].Resets!;
            var log = new List<string>();
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark);
            dialog.Confirmed += () => log.Add("confirmed");
            dialog.Dismissed += () => log.Add("dismissed");
            var texts = Descendants<TextBlock>(dialog).Select(text => text.Text).Where(text => text.Length > 0).ToList();
            dialog.CancelButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, dialog.CancelButton));
            Action? arm = null;
            var second = new ResetConfirmation(resets, ThemePalette.Dark, (_, action) => arm = action);
            second.Confirmed += () => log.Add("second confirmed");
            second.Rendered();
            arm!();
            second.UseButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, second.UseButton));
            second.Dismiss();
            second.UseButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, second.UseButton));
            return (texts, dialog.UseButton.IsDefault, dialog.CancelButton.IsDefault, dialog.CancelButton.IsCancel, log);
        });
        Assert.Contains("Use a Codex reset?", texts);
        Assert.Contains("It refills your Codex limits now. This can't be undone.", texts);
        Assert.False(useDefault);
        Assert.False(cancelDefault);
        Assert.True(cancelIsCancel);
        Assert.Equal(["dismissed", "second confirmed"], log);
    }

    [Fact]
    public void TheDialogIgnoresUseClicksUntilTheDoubleClickTimeAfterRendering()
    {
        var (delays, beforeRender, beforeArm, afterArm, log) = TrayTests.RunOnSta(() =>
        {
            var resets = State("state-resets.json").Providers[1].Resets!;
            var log = new List<string>();
            var delays = new List<TimeSpan>();
            Action? arm = null;
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark, (delay, action) =>
            {
                delays.Add(delay);
                arm = action;
            });
            dialog.Confirmed += () => log.Add("confirmed");
            void Click() => dialog.UseButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, dialog.UseButton));
            var beforeRender = dialog.UseButton.IsEnabled;
            Click();
            dialog.Rendered();
            var beforeArm = dialog.UseButton.IsEnabled;
            Click();
            arm!();
            var afterArm = dialog.UseButton.IsEnabled;
            Click();
            return (delays, beforeRender, beforeArm, afterArm, log);
        });
        var expected = TimeSpan.FromMilliseconds(Math.Max(System.Windows.Forms.SystemInformation.DoubleClickTime, 500));
        Assert.Equal([expected], delays);
        Assert.Equal(expected, ResetConfirmation.ArmDelay);
        Assert.True(ResetConfirmation.ArmDelay >= TimeSpan.FromMilliseconds(500));
        Assert.False(beforeRender);
        Assert.False(beforeArm);
        Assert.True(afterArm);
        Assert.Equal(["confirmed"], log);
    }

    [Fact]
    public void ADialogDismissedWhileItIsShowingCloses()
    {
        var (visible, log) = TrayTests.RunOnSta(() =>
        {
            var resets = State("state-resets.json").Providers[1].Resets!;
            var log = new List<string>();
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark, (_, _) => { })
            {
                ShowActivated = false, Left = -10000, Top = -10000, WindowStartupLocation = WindowStartupLocation.Manual,
            };
            dialog.Dismissed += () => log.Add("dismissed");
            dialog.Confirmed += () => log.Add("confirmed");
            dialog.SourceInitialized += (_, _) => dialog.Dispatcher.BeginInvoke(dialog.Dismiss);
            dialog.Show();
            var frame = new System.Windows.Threading.DispatcherFrame();
            dialog.Dispatcher.BeginInvoke(() => frame.Continue = false, System.Windows.Threading.DispatcherPriority.Background);
            System.Windows.Threading.Dispatcher.PushFrame(frame);
            dialog.Rendered();
            dialog.UseButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, dialog.UseButton));
            return (dialog.IsVisible, log);
        });
        Assert.False(visible);
        Assert.Equal(["dismissed"], log);
    }

    [Fact]
    public void TheFallbackOpensTheParsedAddress()
    {
        var view = Codex(WithResets(State("state-resets-failed.json"), resets => resets with { FallbackUrl = "HTTPS://ChatGPT.com/codex/../settings/a b" })).Resets!;
        Assert.Equal("https://chatgpt.com/settings/a%20b", view.FallbackUrl);
        Assert.Equal("https://chatgpt.com/settings/a%20b", ResetsView.Https("HTTPS://ChatGPT.com/codex/../settings/a b"));
        Assert.Null(ResetsView.Https("http://chatgpt.com"));
        Assert.Null(ResetsView.Https(null));
        var links = TrayTests.RunOnSta(() =>
        {
            var popup = new PopupView();
            var links = new List<string>();
            popup.LinkRequested += links.Add;
            popup.Show(PopupModel.Build(WithResets(State("state-resets-failed.json"), resets => resets with { FallbackUrl = "https://chatgpt.com/a b" }),
                new EngineStatus(EngineStatusKind.Running), false, true, new UiHooks(), ThemePalette.Dark, Now));
            popup.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            popup.Arrange(new Rect(popup.DesiredSize));
            popup.UpdateLayout();
            var link = Descendants<Button>(popup).Single(candidate => candidate.Content as string == "Open Codex");
            link.Tag = "https://chatgpt.com/x y";
            link.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, link));
            return links;
        });
        Assert.Equal(["https://chatgpt.com/x%20y"], links);
    }

    [Fact]
    public void AnArmedDialogIgnoresEnterSpaceAndAccessKeysAndClosesOnEscape()
    {
        var (armed, focused, focusable, tabStop, afterKeys, escapeHandled, log) = TrayTests.RunOnSta(() =>
        {
            var resets = State("state-resets.json").Providers[1].Resets! with { UseText = "_Use reset" };
            var log = new List<string>();
            Action? arm = null;
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark, (_, action) => arm = action) { ShowActivated = false, Left = -10000, Top = -10000, WindowStartupLocation = WindowStartupLocation.Manual };
            dialog.Confirmed += () => log.Add("confirmed");
            dialog.Dismissed += () => log.Add("dismissed");
            dialog.Show();
            dialog.Rendered();
            arm!();
            var armed = dialog.UseButton.IsEnabled;
            var focused = dialog.UseButton.Focus();
            var source = PresentationSource.FromVisual(dialog)!;
            foreach (var key in new[] { Key.Enter, Key.Space })
            {
                Type(dialog.UseButton, source, key);
                Type(dialog.CancelButton, source, key);
            }
            AccessKeyManager.ProcessKey(dialog, "U", false);
            var afterKeys = (dialog.IsVisible, log.ToList());
            var escape = new KeyEventArgs(Keyboard.PrimaryDevice, source, 0, Key.Escape) { RoutedEvent = Keyboard.PreviewKeyDownEvent };
            dialog.UseButton.RaiseEvent(escape);
            return (armed, focused, dialog.UseButton.Focusable, dialog.UseButton.IsTabStop, afterKeys, escape.Handled, log);
        });
        Assert.True(armed);
        Assert.False(focused);
        Assert.False(focusable);
        Assert.False(tabStop);
        Assert.True(afterKeys.IsVisible);
        Assert.Empty(afterKeys.Item2);
        Assert.True(escapeHandled);
        Assert.Equal(["dismissed"], log);
        Assert.Equal(ResetKeyAction.Swallow, ResetConfirmation.KeyAction(Key.Space));
    }

    [Fact]
    public void RaisingAnOpenDialogDisarmsItUntilTheFullDelayPassesAgain()
    {
        var (delays, states, log) = TrayTests.RunOnSta(() =>
        {
            var resets = State("state-resets.json").Providers[1].Resets!;
            var log = new List<string>();
            var delays = new List<TimeSpan>();
            var arms = new List<Action>();
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark, (delay, action) =>
            {
                delays.Add(delay);
                arms.Add(action);
            });
            dialog.Confirmed += () => log.Add("confirmed");
            var states = new List<bool>();
            void Click()
            {
                states.Add(dialog.UseButton.IsEnabled);
                dialog.UseButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, dialog.UseButton));
            }
            dialog.Rendered();
            arms[0]();
            dialog.BringToFront();
            Click();
            arms[0]();
            Click();
            dialog.BringToFront();
            arms[1]();
            Click();
            arms[2]();
            Click();
            return (delays, states, log);
        });
        Assert.Equal([ResetConfirmation.ArmDelay, ResetConfirmation.ArmDelay, ResetConfirmation.ArmDelay], delays);
        Assert.Equal([false, false, false, true], states);
        Assert.Equal(["confirmed"], log);
    }

    [Fact]
    public void TheRealTimerArmsTheDialogOnlyAfterTheDelay()
    {
        var (early, armed, log) = TrayTests.RunOnSta(() =>
        {
            var resets = State("state-resets.json").Providers[1].Resets!;
            var log = new List<string>();
            var dialog = new ResetConfirmation(resets, ThemePalette.Dark);
            dialog.Confirmed += () => log.Add("confirmed");
            void Click() => dialog.UseButton.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, dialog.UseButton));
            var clock = System.Diagnostics.Stopwatch.StartNew();
            dialog.Rendered();
            Pump(ResetConfirmation.ArmDelay - TimeSpan.FromMilliseconds(100));
            var early = dialog.UseButton.IsEnabled;
            Click();
            while (!dialog.UseButton.IsEnabled && clock.Elapsed < ResetConfirmation.ArmDelay + TimeSpan.FromSeconds(5)) Pump(TimeSpan.FromMilliseconds(20));
            var armed = dialog.UseButton.IsEnabled;
            Click();
            return (early, armed, log);
        });
        Assert.False(early);
        Assert.True(armed);
        Assert.Equal(["confirmed"], log);
    }

    [Fact]
    public void ARequestForTheOfferAlreadyAskedRaisesThatDialog()
    {
        var prompts = new List<FakePrompt>();
        var flow = new ResetUse(_ => true, resets =>
        {
            var prompt = new FakePrompt(resets);
            prompts.Add(prompt);
            return prompt;
        });
        var state = State("state-resets.json");
        Assert.True(flow.Request(state, "openai"));
        Assert.Equal(0, prompts[0].Raised);
        Assert.False(flow.Request(state, "openai"));
        Assert.Equal(1, prompts[0].Raised);
        Assert.Single(prompts);
    }

    [Fact]
    public void NoDialogOpensWhileTheEngineIsNotRunning()
    {
        var running = false;
        var prompts = 0;
        var flow = new ResetUse(_ => true, resets =>
        {
            prompts++;
            return new FakePrompt(resets);
        }, () => running);
        Assert.False(flow.Request(State("state-resets.json"), "openai"));
        Assert.False(flow.Asking);
        Assert.Equal(0, prompts);
        running = true;
        Assert.True(flow.Request(State("state-resets.json"), "openai"));
        Assert.Equal(1, prompts);
    }

    [Fact]
    public void AnOpenDialogClosesWithoutSendingWhenTheEngineStops()
    {
        var running = true;
        var sent = new List<EngineCommand>();
        var prompts = new List<FakePrompt>();
        var flow = new ResetUse(Into(sent), resets =>
        {
            var prompt = new FakePrompt(resets);
            prompts.Add(prompt);
            return prompt;
        }, () => running);
        var state = State("state-resets.json");
        flow.Request(state, "openai");
        running = false;
        flow.Accept(state);
        Assert.True(prompts[0].Dismissed);
        Assert.False(flow.Asking);
        prompts[0].Confirm();

        running = true;
        flow.Request(state, "openai");
        running = false;
        prompts[1].Confirm();
        Assert.True(prompts[1].Dismissed);
        Assert.False(flow.Asking);
        Assert.Empty(sent);
    }

    private static void Type(UIElement target, PresentationSource source, Key key)
    {
        foreach (var (preview, bubble) in new[] { (Keyboard.PreviewKeyDownEvent, Keyboard.KeyDownEvent), (Keyboard.PreviewKeyUpEvent, Keyboard.KeyUpEvent) })
        {
            var args = new KeyEventArgs(Keyboard.PrimaryDevice, source, 0, key) { RoutedEvent = preview };
            target.RaiseEvent(args);
            if (args.Handled) continue;
            args.RoutedEvent = bubble;
            target.RaiseEvent(args);
        }
    }

    private static void Pump(TimeSpan time)
    {
        var frame = new System.Windows.Threading.DispatcherFrame();
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = time };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            frame.Continue = false;
        };
        timer.Start();
        System.Windows.Threading.Dispatcher.PushFrame(frame);
    }

    [Fact]
    public void TheNotifySettingDefaultsToOn()
    {
        var state = State("state-healthy.json");
        var without = state with { Settings = state.Settings.Where(entry => entry.Key != SettingKeys.NotifyNewReset).ToDictionary() };
        var (shown, sent) = TrayTests.RunOnSta(() =>
        {
            var sent = new List<EngineCommand>();
            var model = new SettingsModel(sent.Add, () => DateTimeOffset.UtcNow, (_, _) => { });
            model.Accept(without);
            var view = new SettingsView();
            view.Render(model);
            var box = view.NotifyNewReset;
            var shown = box.IsChecked;
            box.IsChecked = false;
            box.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, box));
            return (shown, sent.Select(command => command.Encode()).ToList());
        });
        Assert.True(shown);
        Assert.Equal(["""{"type":"setSetting","key":"notifyNewReset","value":false}"""], sent);
    }

    private static StateMessage WithPanel(StateMessage state, bool horizontal, bool minimized)
    {
        var settings = state.Settings.ToDictionary();
        settings[SettingKeys.PanelHorizontal] = System.Text.Json.JsonSerializer.SerializeToElement(horizontal);
        settings[SettingKeys.PanelMinimized] = System.Text.Json.JsonSerializer.SerializeToElement(minimized);
        return state with { Settings = settings };
    }

    private static FrameworkElement PopupCount(PopupView view, StateMessage state, bool engineRunning = true)
    {
        view.Show(PopupModel.Build(state, new EngineStatus(EngineStatusKind.Running), false, engineRunning, new UiHooks(), ThemePalette.Dark, Now));
        view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        view.Arrange(new Rect(view.DesiredSize));
        view.UpdateLayout();
        var help = ResetsView.Help(state.Providers[1].Resets!.CountHelp, engineRunning && ResetUse.Offers(state.Providers[1].Resets));
        return Descendants<StackPanel>(view).Single(candidate => Shown(candidate) && candidate.ToolTip as string == help);
    }

    private static void ClickUp(UIElement element)
    {
        element.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice, 0, MouseButton.Left) { RoutedEvent = UIElement.MouseLeftButtonUpEvent });
    }

    internal static bool Shown(DependencyObject element)
    {
        for (var node = element; node is not null; node = System.Windows.Media.VisualTreeHelper.GetParent(node))
        {
            if (node is UIElement { Visibility: not Visibility.Visible }) return false;
        }
        return true;
    }

    internal static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        var count = System.Windows.Media.VisualTreeHelper.GetChildrenCount(root);
        var children = Enumerable.Range(0, count).Select(index => System.Windows.Media.VisualTreeHelper.GetChild(root, index)).ToList();
        if (count == 0) children = LogicalTreeHelper.GetChildren(root).OfType<System.Windows.Media.Visual>().Cast<DependencyObject>().ToList();
        foreach (var child in children)
        {
            if (child is T match) yield return match;
            foreach (var inner in Descendants<T>(child)) yield return inner;
        }
    }
}

internal sealed class FakePrompt(ResetsState resets) : IResetPrompt
{
    public ResetsState Resets { get; } = resets;

    public bool Opened { get; private set; }

    public bool Dismissed { get; private set; }

    public event Action? Confirmed;

    public event Action? Dismissed_;

    event Action? IResetPrompt.Dismissed
    {
        add => Dismissed_ += value;
        remove => Dismissed_ -= value;
    }

    public void Open() => Opened = true;

    public int Raised { get; private set; }

    public void BringToFront() => Raised++;

    public int Disarmed { get; private set; }

    public void Disarm() => Disarmed++;

    public void Dismiss()
    {
        if (Dismissed) return;
        Dismissed = true;
        Dismissed_?.Invoke();
    }

    public void Confirm() => Confirmed?.Invoke();

    public void Cancel() => Dismiss();
}
