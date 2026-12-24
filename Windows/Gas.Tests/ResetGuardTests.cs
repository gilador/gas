using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;
using Gas.Core;
using Gas.Engine;
using Gas.Login;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Tests;

public class ResetGuardTests
{
    private const uint ActivateMessage = 0x0006;
    private const uint LeftDown = 0x0201;
    private const uint LeftUp = 0x0202;
    private const int LeftButton = 0x01;

    private static StateMessage State() => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-resets.json"))!;

    private static ResetsState Resets() => State().Providers[1].Resets!;

    [Fact]
    public void AShownDialogArmsOneDelayAfterItsFirstRender()
    {
        var (before, armed, elapsed) = TrayTests.RunOnSta(() =>
        {
            var dialog = Offscreen(new ResetConfirmation(Resets(), ThemePalette.Dark));
            try
            {
                var clock = System.Diagnostics.Stopwatch.StartNew();
                dialog.Show();
                var before = dialog.UseButton.IsEnabled;
                PumpUntil(() => dialog.UseButton.IsEnabled);
                return (before, dialog.UseButton.IsEnabled, clock.Elapsed);
            }
            finally
            {
                dialog.Close();
            }
        });
        Assert.False(before);
        Assert.True(armed);
        Assert.True(elapsed >= ResetConfirmation.ArmDelay - TimeSpan.FromMilliseconds(20), $"armed after {elapsed}");
    }

    [Fact]
    public void ADisturbanceRestartsTheRealDelay()
    {
        var (early, armed, waited) = TrayTests.RunOnSta(() =>
        {
            var dialog = Offscreen(new ResetConfirmation(Resets(), ThemePalette.Dark));
            try
            {
                dialog.Show();
                PumpUntil(() => dialog.UseButton.IsEnabled);
                dialog.Disarm();
                Pump(TimeSpan.FromMilliseconds(250));
                var clock = System.Diagnostics.Stopwatch.StartNew();
                dialog.Disarm();
                var early = dialog.UseButton.IsEnabled;
                PumpUntil(() => dialog.UseButton.IsEnabled);
                return (early, dialog.UseButton.IsEnabled, clock.Elapsed);
            }
            finally
            {
                dialog.Close();
            }
        });
        Assert.False(early);
        Assert.True(armed);
        Assert.True(waited >= ResetConfirmation.ArmDelay - TimeSpan.FromMilliseconds(20), $"armed after {waited}");
    }

    [Fact]
    public void AFreshClickOnTheArmedButtonConfirmsAndDoesNotDisarm() => WithDialog(dialog =>
    {
        dialog.Arm();
        dialog.Press();
        Assert.True(dialog.Window.UseButton.IsPressed);
        Assert.True(dialog.Window.UseButton.IsEnabled);
        dialog.Release();
        Assert.Equal(1, dialog.Confirmed);
        Assert.Single(dialog.Arms);
    });

    [Fact]
    public void APressBeforeArmingDoesNotConfirmWhenReleasedAfter() => WithDialog(dialog =>
    {
        dialog.Press();
        dialog.Arm();
        dialog.Release();
        Assert.Equal(0, dialog.Confirmed);
    });

    [Fact]
    public void APressMadeBeforeArmingButHandledAfterDoesNotConfirm() => WithDialog(dialog =>
    {
        dialog.PostPress();
        Thread.Sleep(60);
        dialog.Arm();
        Assert.False(dialog.Window.UseButton.IsPressed);
        dialog.Release();
        Assert.Equal(0, dialog.Confirmed);
    });

    [Fact]
    public void TheSecondPressOfADoubleClickDoesNotConfirm() => WithDialog(dialog =>
    {
        dialog.Press();
        dialog.Release();
        dialog.Arm();
        dialog.Press();
        Assert.False(dialog.Window.UseButton.IsPressed);
        dialog.Release();
        Assert.Equal(0, dialog.Confirmed);
        AfterADoubleClick();
        dialog.Press();
        dialog.Release();
        Assert.Equal(1, dialog.Confirmed);
    });

    [Fact]
    public void APressHeldThroughADisturbanceDoesNotConfirm() => WithDialog(dialog =>
    {
        dialog.Arm();
        dialog.Press();
        dialog.Window.Disarm();
        Assert.False(dialog.Window.UseButton.IsPressed);
        dialog.Arm();
        dialog.Release();
        Assert.Equal(0, dialog.Confirmed);
    });

    [Fact]
    public void TheInvokeActionConfirmsOnlyOnceArmed() => WithDialog(dialog =>
    {
        var invoke = (IInvokeProvider)UIElementAutomationPeer.CreatePeerForElement(dialog.Window.UseButton).GetPattern(PatternInterface.Invoke);
        Assert.Throws<System.Windows.Automation.ElementNotEnabledException>(invoke.Invoke);
        dialog.Arm();
        invoke.Invoke();
        Pump();
        Assert.Equal(1, dialog.Confirmed);
    });

    [Fact]
    public void ThePressAndTheReleaseInAnotherWindowDisarm() => WithDialog(dialog =>
    {
        var other = Offscreen(new Window { Width = 200, Height = 100, Content = new Button() }, -6000);
        other.Show();
        Pump();
        foreach (var message in new[] { LeftDown, LeftUp })
        {
            dialog.Arm();
            Assert.True(dialog.Window.UseButton.IsEnabled);
            Send(other, message, new Point(50, 30));
            Assert.False(dialog.Window.UseButton.IsEnabled);
        }
        dialog.Arm();
        Assert.True(dialog.Window.UseButton.IsEnabled);
        other.Close();
    });

    [Fact]
    public void ThePressAndTheReleaseOnThePanelDisarm() => WithDialog(dialog =>
    {
        var panel = Offscreen(new PanelWindow(glass: false), -6000);
        panel.View.Show(PanelModel.Build(State(), ThemePalette.Dark));
        panel.Show();
        Pump();
        foreach (var message in new[] { LeftDown, LeftUp })
        {
            dialog.Arm();
            Assert.True(dialog.Window.UseButton.IsEnabled);
            Send(panel, message, new Point(20, 30));
            Assert.False(dialog.Window.UseButton.IsEnabled);
        }
        panel.Close();
    });

    [Fact]
    public void AClickThatBringsTheDialogForwardIsIgnored() => WithDialog(dialog =>
    {
        dialog.Activate(false);
        dialog.Arm();
        dialog.Activate(true);
        Assert.False(dialog.Window.UseButton.IsEnabled);
        dialog.Press();
        dialog.Release();
        Assert.Equal(0, dialog.Confirmed);
        AfterADoubleClick();
        dialog.Arm();
        dialog.Press();
        dialog.Release();
        Assert.Equal(1, dialog.Confirmed);
    });

    [Fact]
    public void AClosedDialogNoLongerWatchesTheMouse() => WithDialog(dialog =>
    {
        var other = Offscreen(new Window { Width = 200, Height = 100 }, -6000);
        other.Show();
        Pump();
        dialog.Arm();
        dialog.Window.Close();
        var arms = dialog.Arms.Count;
        Send(other, LeftDown, new Point(50, 30));
        dialog.Window.Disarm();
        Assert.Equal(arms, dialog.Arms.Count);
        Assert.False(dialog.Window.IsVisible);
        other.Close();
    });

    [Fact]
    public void DisarmBeforeTheFirstRenderStartsNoDelay()
    {
        var arms = TrayTests.RunOnSta(() =>
        {
            var arms = 0;
            var dialog = new ResetConfirmation(Resets(), ThemePalette.Dark, (_, _) => arms++);
            dialog.Disarm();
            var before = arms;
            dialog.Rendered();
            return (before, arms);
        });
        Assert.Equal((0, 1), arms);
    }

    [Fact]
    public void DisarmReachesTheOpenDialogOnly()
    {
        var prompts = new List<FakePrompt>();
        var flow = new ResetUse(_ => true, resets =>
        {
            var prompt = new FakePrompt(resets);
            prompts.Add(prompt);
            return prompt;
        });
        flow.Disarm();
        flow.Request(State(), "openai");
        flow.Disarm();
        flow.Disarm();
        Assert.Equal(2, prompts[0].Disarmed);
        prompts[0].Cancel();
        flow.Disarm();
        Assert.Equal(2, prompts[0].Disarmed);
    }

    [Fact]
    public void AMovedResizedOrHiddenPanelSaysSo()
    {
        var (moved, resized, hidden) = TrayTests.RunOnSta(() =>
        {
            var panel = new PanelWindow(glass: false) { Left = -10000, Top = -10000 };
            var shifts = 0;
            panel.Shifted += () => shifts++;
            panel.View.Show(PanelModel.Build(State(), ThemePalette.Dark));
            panel.Show();
            Pump();
            int Since(Action change)
            {
                var before = shifts;
                change();
                Pump();
                return shifts - before;
            }
            var moved = Since(() => panel.MoveTo(new Point(-9000, -9000)));
            var resized = Since(() => panel.View.Show(PanelModel.Build(State(), ThemePalette.Dark) with { Horizontal = true }));
            var hidden = Since(panel.Hide);
            panel.Close();
            return (moved, resized, hidden);
        });
        Assert.True(moved > 0);
        Assert.True(resized > 0);
        Assert.True(hidden > 0);
    }

    [Fact]
    public void AConfirmedResetThatIsNotSentSaysSoOnceAndIsNotSentAgain()
    {
        var client = new EngineClient(new EngineLaunch(@"C:\nowhere\gas-engine.exe", []), action => action());
        var session = new GasSession(client, () => DateTimeOffset.UtcNow);
        var tried = new List<EngineCommand>();
        session.Sent += tried.Add;
        client.HandleLine(Fixtures.Line("hello.json"));
        Assert.Equal(EngineStatusKind.Running, session.EngineStatus.Kind);
        Assert.False(session.Send(new RefreshCommand()));
        tried.Clear();

        var prompts = new List<FakePrompt>();
        var failures = 0;
        var flow = new ResetUse(session.Send, resets =>
        {
            var prompt = new FakePrompt(resets);
            prompts.Add(prompt);
            return prompt;
        }, () => session.EngineStatus.Kind == EngineStatusKind.Running);
        flow.NotSent += () => failures++;
        var state = State();
        flow.Request(state, "openai");
        prompts[0].Confirm();
        Assert.Equal(1, failures);
        Assert.True(prompts[0].Dismissed);
        Assert.False(flow.Asking);
        flow.Accept(state);
        prompts[0].Confirm();
        Assert.Equal((1, 1), (failures, tried.Count));
    }

    [Fact]
    public void AResetConfirmedAfterTheEngineStoppedSaysSo()
    {
        var running = true;
        var sent = 0;
        FakePrompt? prompt = null;
        var failures = 0;
        var flow = new ResetUse(_ => ++sent > 0, resets => prompt = new FakePrompt(resets), () => running);
        flow.NotSent += () => failures++;
        flow.Request(State(), "openai");
        running = false;
        prompt!.Confirm();
        Assert.Equal((0, 1), (sent, failures));
        Assert.True(prompt.Dismissed);
    }

    [Fact]
    public void ASentOrCancelledResetSaysNothing()
    {
        FakePrompt? prompt = null;
        var failures = 0;
        var flow = new ResetUse(_ => true, resets => prompt = new FakePrompt(resets));
        flow.NotSent += () => failures++;
        flow.Request(State(), "openai");
        prompt!.Confirm();
        flow.Request(State(), "openai");
        prompt!.Cancel();
        flow.Request(State(), "openai");
        flow.Close();
        Assert.Equal(0, failures);
    }

    [Fact]
    public void TheAppWiresTheEngineThePopupAndThePanelToTheConfirmation()
    {
        var line = Fixtures.Line("state-resets.json").Replace("\"showDesktopPanel\":true", "\"showDesktopPanel\":false");
        TrayTests.RunOnSta(() =>
        {
            var prompts = new List<FakePrompt>();
            var told = new List<string>();
            using var tray = new TrayApp(new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown }, resets =>
            {
                var prompt = new FakePrompt(resets);
                prompts.Add(prompt);
                return prompt;
            }, told.Add, new DryRunLoginItemStore(_ => { }));
            var popup = tray.Popup;
            popup.Opacity = 0;
            popup.ShowActivated = false;
            tray.Engine.HandleLine(Fixtures.Line("hello.json"));
            tray.Engine.HandleLine(line);
            popup.Show();
            popup.UpdateLayout();
            Button Use() => ResetsTests.Descendants<Button>(popup.View).Single(candidate => candidate.Content as string == "Use reset");

            tray.Engine.HandleLine(line);
            popup.UpdateLayout();
            Assert.True(Use().IsEnabled);
            Assert.True(tray.ResetUse.Request(tray.Session.State, "openai"));
            popup.Hide();
            Assert.Equal(1, prompts[0].Disarmed);

            var panel = tray.Panel.EnsureWindow();
            panel.Left = -10000;
            panel.Top = -10000;
            panel.Show();
            Pump();
            var disarmed = prompts[0].Disarmed;
            panel.MoveTo(new Point(-9000, -9000));
            Pump();
            Assert.True(prompts[0].Disarmed > disarmed);
            panel.Hide();

            prompts[0].Confirm();
            Assert.Equal(["Couldn't use the reset from gas."], told);

            Assert.True(tray.ResetUse.Request(tray.Session.State, "openai"));
            popup.Show();
            panel.Opacity = 0;
            tray.Engine.HandleLine(Fixtures.Line("state-resets.json"));
            Assert.Equal(Cursors.Hand, Assert.Single(panel.View.ResetBadges).Cursor);
            tray.Engine.HandleLine("""{"type":"hello","protocol":2,"engineVersion":"9","platform":"windows"}""");
            popup.UpdateLayout();
            Assert.True(prompts[1].Dismissed);
            Assert.False(tray.ResetUse.Asking);
            Assert.False(Use().IsEnabled);
            Assert.NotEqual(Cursors.Hand, Assert.Single(panel.View.ResetBadges).Cursor);
            Assert.False(tray.ResetUse.Request(tray.Session.State, "openai"));
            Assert.Single(told);
            return true;
        });
    }

    private static void WithDialog(Action<Dialog> test) => TrayTests.RunOnSta(() =>
    {
        var dialog = new Dialog();
        try
        {
            test(dialog);
        }
        finally
        {
            HoldLeft(false);
            dialog.Window.Close();
        }
        return true;
    });

    // WPF hit-tests the topmost window at the point, so windows of these tests must not overlap each other or those of other tests.
    private static T Offscreen<T>(T window, double at = -8000) where T : Window
    {
        window.ShowActivated = false;
        window.WindowStartupLocation = WindowStartupLocation.Manual;
        window.Left = at;
        window.Top = at;
        return window;
    }

    private static void Pump() => Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);

    private static void Pump(TimeSpan time)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        while (clock.Elapsed < time)
        {
            Pump();
            Thread.Sleep(5);
        }
    }

    private static void PumpUntil(Func<bool> done)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        while (!done() && clock.Elapsed < TimeSpan.FromSeconds(20))
        {
            Pump();
            Thread.Sleep(5);
        }
    }

    private static void AfterADoubleClick() => Thread.Sleep(System.Windows.Forms.SystemInformation.DoubleClickTime + 60);

    private static void Send(Window window, uint message, Point at)
    {
        Post(window, message, at);
        Pump();
    }

    // WPF drops a button message for a window that is not under the pointer, unless that window holds the capture.
    private static void Post(Window window, uint message, Point at)
    {
        var handle = new WindowInteropHelper(window).Handle;
        var px = window.PointToScreen(at) - window.PointToScreen(new Point(0, 0));
        HoldLeft(message == LeftDown);
        SetCapture(handle);
        PostMessage(handle, message, new IntPtr(message == LeftDown ? 1 : 0), new IntPtr(((int)px.Y << 16) | ((int)px.X & 0xFFFF)));
    }

    // WPF asks the thread's key state whether the button is still down; a posted message does not set it.
    private static void HoldLeft(bool down)
    {
        var keys = new byte[256];
        GetKeyboardState(keys);
        keys[LeftButton] = (byte)(down ? 0x80 : 0);
        SetKeyboardState(keys);
    }

    [DllImport("user32.dll")]
    private static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern IntPtr SetCapture(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool GetKeyboardState(byte[] keys);

    [DllImport("user32.dll")]
    private static extern bool SetKeyboardState(byte[] keys);

    private sealed class Dialog
    {
        public Dialog()
        {
            Window = Offscreen(new ResetConfirmation(Resets(), ThemePalette.Dark, (_, action) => Arms.Add(action)));
            Window.Confirmed += () => Confirmed++;
            Window.Show();
            PumpUntil(() => Arms.Count > 0);
            Pump();
        }

        public ResetConfirmation Window { get; }

        public List<Action> Arms { get; } = new();

        public int Confirmed { get; private set; }

        public void Arm()
        {
            Arms[^1]();
            Pump();
            Thread.Sleep(20);
        }

        public void PostPress() => Post(Window, LeftDown, OnUse());

        public void Press() => Send(Window, LeftDown, OnUse());

        public void Release() => Send(Window, LeftUp, OnUse());

        public void Activate(bool active) =>
            SendMessage(new WindowInteropHelper(Window).Handle, ActivateMessage, new IntPtr(active ? 1 : 0), IntPtr.Zero);

        private Point OnUse() => Window.UseButton.TranslatePoint(new Point(Window.UseButton.ActualWidth / 2, Window.UseButton.ActualHeight / 2), Window);
    }
}
