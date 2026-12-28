using System.Diagnostics;
using System.Net.NetworkInformation;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Threading;
using Gas.Core;
using Gas.Engine;
using Gas.Login;
using Gas.Native;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Settings;
using Gas.Setup;
using Gas.Theme;
using Gas.Tray;
using Gas.WhatsNew;
using Microsoft.Win32;

namespace Gas;

public sealed class TrayApp : IDisposable
{
    private readonly Application _app;
    private readonly EngineClient _engine;
    private readonly TrayIcon _tray;
    private readonly PopupWindow _popup;
    private readonly DispatcherTimer _popupClock;
    private readonly PanelController _panel;
    private readonly SettingsModel _settings;
    private readonly ILoginItemStore _loginItems;
    private readonly SetupTriggers _setupTriggers = new();
    private readonly WhatsNewTracker _whatsNew;
    private readonly ResetUse _resetUse;
    private WhatsNewWindow? _whatsNewWindow;
    private SettingsWindow? _settingsWindow;
    private SettingsPlace? _settingsPlace;
    private SetupWindow? _setupWindow;
    private ThemeKind _theme;
    private bool? _loginApplied;
    private bool _diagnosticsForSettings;
    private bool _confirmingQuit;
    private bool _disposed;

    public TrayApp(Application app) : this(app, null, null, null)
    {
    }

    internal TrayApp(Application app, Func<ResetsState, IResetPrompt>? makePrompt, Action<string>? tell, ILoginItemStore? loginItems)
    {
        _app = app;
        var dispatcher = app.Dispatcher;
        var launch = EngineLaunch.Resolve(AppContext.BaseDirectory, AppVersion.Current, Environment.GetEnvironmentVariable);
        _engine = new EngineClient(launch, action => dispatcher.BeginInvoke(action));
        Session = new GasSession(_engine, () => DateTimeOffset.UtcNow);
        Session.Hooks.OpenSettings = OpenSettings;
        Session.Hooks.OpenSetup = OpenSetup;
        Session.Hooks.SetUp = _ => OpenSetup();
        Session.Hooks.SignIn = provider => Session.Send(new SignInCommand(provider));
        Session.Hooks.HasFloatingPanel = true;
        _whatsNew = new WhatsNewTracker(Send);
        _resetUse = new ResetUse(Session.Send, makePrompt ?? (resets => new ResetConfirmation(resets, ThemePalette.For(SystemTheme.Apps))), EngineRunning);

        _theme = SystemTheme.Apps;
        _settings = new SettingsModel(Send, () => DateTimeOffset.UtcNow, (delay, action) => Schedule(dispatcher, delay, action));
        _loginItems = loginItems ?? LaunchAtLogin.CreateStore(Environment.GetEnvironmentVariable, LaunchAtLogin.IsDebugBuild, UiLog.Write);
        _popupClock = new DispatcherTimer(TimeSpan.FromSeconds(15), DispatcherPriority.Background, (_, _) => RenderPopup(), dispatcher);
        _popupClock.Stop();
        _tray = new TrayIcon(Refresh, ConfirmQuit, () => Session.Hooks.OpenSettings);
        _popup = new PopupWindow();
        _popup.View.ApplyTheme(ThemePalette.For(_theme));
        _tray.LeftClick += () => _popup.Toggle(NativeMethods.CursorPosition());
        _popup.Opened += () =>
        {
            Session.Send(new MenuOpenedCommand());
            if (ResetsSeen.ForOpening(Session.State) is { } seen) Session.Send(seen);
            RenderPopup();
            _popupClock.Start();
        };
        _popup.IsVisibleChanged += (_, _) =>
        {
            if (_popup.IsVisible) return;
            _resetUse.Disarm();
            _popupClock.Stop();
            _whatsNew.CloseSection();
        };
        WirePopup(_popup.View);
        _panel = new PanelController(Send, (rect, horizontal) => _popup.ToggleBeside(rect, below: horizontal), UseReset, EngineRunning, () => DateTimeOffset.UtcNow, dispatcher);
        _panel.Shifted += _resetUse.Disarm;
        _resetUse.NotSent += () => (tell ?? (text => _tray.ShowInfo("gas", text)))(ResetUse.NotSentText);

        Session.Changed += OnSessionChanged;
        Session.Notified += _tray.ShowNotification;
        Session.DiagnosticsReceived += OnDiagnostics;
        NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailability;
        SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
    }

    public GasSession Session { get; }

    internal PanelController Panel => _panel;

    internal PopupWindow Popup => _popup;

    internal SettingsModel Settings => _settings;

    internal SettingsWindow? SettingsWindow => _settingsWindow;

    internal SetupWindow? SetupWindow => _setupWindow;

    internal WhatsNewWindow? WhatsNewWindow => _whatsNewWindow;

    internal EngineClient Engine => _engine;

    internal ResetUse ResetUse => _resetUse;

    public void Start() => _engine.Start();

    public void Quit() => _app.Shutdown();

    public void ConfirmQuit()
    {
        if (_confirmingQuit) return;
        _confirmingQuit = true;
        try
        {
            _popup.HidePopup();
            if (QuitConfirmation.Ask(ThemePalette.For(SystemTheme.Apps))) Quit();
        }
        finally
        {
            _confirmingQuit = false;
        }
    }

    public void OpenSettings()
    {
        if (_settingsWindow is { } open)
        {
            open.BringToFront();
            return;
        }
        var window = new SettingsWindow(_settings, ThemePalette.For(SystemTheme.Apps), _settingsPlace);
        window.View.ShowSetup = Session.Hooks.OpenSetup is not null;
        window.View.SetupRequested += () => Session.Hooks.OpenSetup?.Invoke();
        window.View.CopyDiagnosticsRequested += () =>
        {
            _diagnosticsForSettings = true;
            Session.Send(new CopyDiagnosticsCommand());
        };
        window.View.LinkRequested += OpenLink;
        window.View.WhatsNewRequested += OpenWhatsNew;
        window.Closing += (_, _) => _settingsPlace = window.Place;
        window.Closed += (_, _) =>
        {
            if (_settingsWindow == window) _settingsWindow = null;
        };
        _settingsWindow = window;
        window.BringToFront();
    }

    public void OpenAbout()
    {
        OpenSettings();
        _settingsWindow?.ShowAbout(hearts: true);
    }

    public void OpenWhatsNew()
    {
        if (!_whatsNew.OpenWindow())
        {
            _whatsNewWindow?.BringToFront();
            return;
        }
        var window = new WhatsNewWindow(ThemePalette.For(SystemTheme.Apps));
        if (_settingsWindow is { IsVisible: true } owner)
        {
            window.Owner = owner;
            window.WindowStartupLocation = WindowStartupLocation.CenterOwner;
        }
        window.Render(WhatsNewContent.Build(Session.State?.WhatsNew ?? new WhatsNewState()));
        window.View.StarRequested += () => OpenLink(FeedbackLinks.Repo);
        window.Closed += (_, _) =>
        {
            _whatsNew.WindowClosed();
            if (_whatsNewWindow == window) _whatsNewWindow = null;
        };
        _whatsNewWindow = window;
        window.BringToFront();
    }

    internal void OpenWhatsNewSection()
    {
        _whatsNew.OpenSection();
        RenderPopup();
    }

    internal void CloseWhatsNewSection()
    {
        _whatsNew.CloseSection();
        RenderPopup();
    }

    public void OpenSetup()
    {
        if (_setupWindow is null)
        {
            var window = new SetupWindow(ThemePalette.For(SystemTheme.Apps));
            window.View.ButtonRequested += HandleSetupButton;
            window.Closed += (_, _) =>
            {
                if (_setupWindow != window) return;
                _setupWindow = null;
                if (SetupButtons.CancelOnClose(Session.State?.Setup)) Session.Send(new SetupCommand(null, SetupCommand.Cancel));
            };
            _setupWindow = window;
        }
        _setupWindow.Render(Session.State?.Setup);
        _setupWindow.BringToFront();
        Session.Send(new SetupInspectCommand());
    }

    internal void HandleSetupButton(SetupRow row, string buttonId)
    {
        switch (SetupButtons.For(row, buttonId))
        {
            case SetupButtonAction.Send send:
                Session.Send(send.Command);
                break;
            case SetupButtonAction.OpenPage page:
                OpenLink(page.Url);
                break;
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Session.Changed -= OnSessionChanged;
        NetworkChange.NetworkAvailabilityChanged -= OnNetworkAvailability;
        SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        _popupClock.Stop();
        _resetUse.Close();
        _engine.Stop(TimeSpan.FromSeconds(2));
        _tray.Dispose();
        _panel.Close();
        _whatsNewWindow?.Close();
        _settingsWindow?.Close();
        _setupWindow?.Close();
        _popup.Close();
    }

    private void Send(EngineCommand command) => Session.Send(command);

    private bool EngineRunning() => Session.EngineStatus.Kind == EngineStatusKind.Running;

    private void Refresh() => Send(new RefreshCommand());

    private void WirePopup(PopupView view)
    {
        view.RefreshRequested += Refresh;
        view.QuitRequested += ConfirmQuit;
        view.SettingsRequested += () =>
        {
            _popup.HidePopup();
            Session.Hooks.OpenSettings?.Invoke();
        };
        view.AboutRequested += () =>
        {
            _popup.HidePopup();
            OpenAbout();
        };
        view.SignInRequested += id =>
        {
            _popup.HidePopup();
            Session.Hooks.SignIn?.Invoke(id);
        };
        view.SetUpRequested += id =>
        {
            _popup.HidePopup();
            Session.Hooks.SetUp?.Invoke(id);
        };
        view.PanelToggled += on => Session.Send(new SetSettingCommand(SettingKeys.ShowDesktopPanel, JsonValue.Create(on)));
        view.WhatsNewRequested += OpenWhatsNewSection;
        view.WhatsNewClosed += CloseWhatsNewSection;
        view.StarRequested += () =>
        {
            _popup.HidePopup();
            OpenLink(FeedbackLinks.Repo);
        };
        view.UpdateRequested += action => Session.Send(new UpdateCommand(action));
        view.ReleasePageRequested += () =>
        {
            _popup.HidePopup();
            OpenReleasePage();
        };
        view.UseResetRequested += UseReset;
        view.LinkRequested += url =>
        {
            _popup.HidePopup();
            if (ResetsView.Https(url) is { } safe) OpenLink(safe);
        };
    }

    private void UseReset(string provider)
    {
        _popup.HidePopup();
        _resetUse.Request(Session.State, provider);
    }

    private void OpenReleasePage()
    {
        if (Session.State?.Update.ReleasePageUrl is { } url && url.StartsWith(FeedbackLinks.Repo + "/releases", StringComparison.Ordinal)) OpenLink(url);
    }

    private void OnSessionChanged()
    {
        var state = Session.State;
        if (state is not null) _tray.Update(state.Tray);
        _resetUse.Accept(state);
        if (_popup.IsVisible) RenderPopup();
        _settings.Accept(state);
        _settingsWindow?.Render();
        _panel.Update(state);
        if (state is null) return;
        ApplyLaunchAtLogin(state);
        _setupWindow?.Render(state.Setup);
        var trigger = _setupTriggers.Accept(state);
        if (trigger.OpenSetup) OpenSetup();
        if (trigger.MarkSetupShown) Session.Send(new SetSettingCommand(SettingKeys.SetupShown, JsonValue.Create(true)));
    }

    private void ApplyLaunchAtLogin(StateMessage state)
    {
        var enabled = LaunchAtLogin.Enabled(state.Settings);
        if (_loginApplied == enabled) return;
        _loginApplied = enabled;
        var exe = Environment.ProcessPath;
        if (string.IsNullOrEmpty(exe)) return;
        LaunchAtLogin.Apply(enabled, exe, _loginItems);
    }

    private void RenderPopup()
    {
        var theme = SystemTheme.Apps;
        if (theme != _theme) ApplyTheme(theme);
        var model = PopupModel.Build(Session, ThemePalette.For(theme), DateTimeOffset.UtcNow, _whatsNew.SectionOpen);
#if DEBUG
        if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("GAS_DEBUG_DEMO")))
        {
            model = model with
            {
                DemoFetchedAt = Session.State?.Providers.Max(provider => provider.FetchedAt),
                Update = model.Update is { } update ? update with { DemoPhase = Session.State?.Update.Phase } : null,
            };
        }
#endif
        _popup.View.Show(model);
    }

    private void ApplyTheme(ThemeKind theme)
    {
        _theme = theme;
        var palette = ThemePalette.For(theme);
        _popup.View.ApplyTheme(palette);
        _settingsWindow?.ApplyTheme(palette);
        _setupWindow?.ApplyTheme(palette);
        _whatsNewWindow?.ApplyTheme(palette);
        _panel.ThemeChanged();
    }

    private void OnDiagnostics(DiagnosticsMessage diagnostics)
    {
        var forSettings = _diagnosticsForSettings;
        _diagnosticsForSettings = false;
        try
        {
            Clipboard.SetText(diagnostics.Text);
        }
        catch (System.Runtime.InteropServices.ExternalException)
        {
            return;
        }
        if (forSettings && _settingsWindow is { } window) window.ShowDiagnosticsCopied();
        else _tray.ShowInfo("gas", "Diagnostics copied to the clipboard.");
    }

    private static void OpenLink(string url)
    {
        try
        {
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })?.Dispose();
        }
        catch (Exception error) when (error is System.ComponentModel.Win32Exception or InvalidOperationException)
        {
            UiLog.Write("could not open a link in the browser");
        }
    }

    private static void Schedule(Dispatcher dispatcher, TimeSpan delay, Action action)
    {
        var timer = new DispatcherTimer(DispatcherPriority.Background, dispatcher)
        {
            Interval = delay > TimeSpan.Zero ? delay : TimeSpan.FromMilliseconds(1),
        };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            action();
        };
        timer.Start();
    }

    private void OnNetworkAvailability(object? sender, NetworkAvailabilityEventArgs e) =>
        _app.Dispatcher.BeginInvoke(() => Session.Send(new NetworkChangedCommand(e.IsAvailable)));

    private void OnUserPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e) =>
        _app.Dispatcher.BeginInvoke(() =>
        {
            _tray.Redraw();
            var theme = SystemTheme.Apps;
            if (theme != _theme) ApplyTheme(theme);
            if (_popup.IsVisible) RenderPopup();
        });

    private void OnDisplaySettingsChanged(object? sender, EventArgs e) =>
        _app.Dispatcher.BeginInvoke(() =>
        {
            _tray.Redraw();
            _panel.DisplaysChanged();
        });
}

public static class AppVersion
{
    public const string DevLabel = "Dev build";

    /// Only a release build carries the stamp, so any other build shows itself as a dev build.
    public static bool IsOfficial { get; } = typeof(AppVersion).Assembly
        .GetCustomAttributes(typeof(System.Reflection.AssemblyMetadataAttribute), false)
        .OfType<System.Reflection.AssemblyMetadataAttribute>()
        .Any(data => data is { Key: "GasOfficialRelease", Value: "true" });

    public static string VersionText(string version, bool isOfficial) => isOfficial ? version : $"{version} · {DevLabel}";

    public static string Current
    {
        get
        {
            var version = typeof(AppVersion).Assembly
                .GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute), false)
                .OfType<System.Reflection.AssemblyInformationalVersionAttribute>()
                .FirstOrDefault()?.InformationalVersion ?? "dev";
            var plus = version.IndexOf('+');
            return plus >= 0 ? version[..plus] : version;
        }
    }
}
