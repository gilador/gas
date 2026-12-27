using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Gas.Native;
using Gas.Theme;

namespace Gas.Settings;

public sealed class SettingsWindow : Window
{
    public const double DefaultWidth = 480 + SettingsPage.SidebarWidth;
    public const double DefaultHeight = 720;
    public const double MinimumWidth = 400 + SettingsPage.SidebarWidth;
    public const double MinimumHeight = 360;
    private static readonly TimeSpan CopiedFor = TimeSpan.FromSeconds(3);

    private readonly SettingsModel _model;
    private readonly DispatcherTimer _echo;
    private readonly DispatcherTimer _copied;
    private readonly SettingsPage _page;
    private ThemePalette _theme;

    public SettingsWindow(SettingsModel model, ThemePalette theme, SettingsPlace? place = null)
    {
        _model = model;
        _theme = theme;
        Title = "gas Settings";
        AutomationProperties.SetAutomationId(this, "settings");
        Width = DefaultWidth;
        Height = DefaultHeight;
        MinWidth = MinimumWidth;
        MinHeight = MinimumHeight;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ResizeMode = ResizeMode.CanResize;
        try
        {
            Icon = BitmapFrame.Create(new Uri("pack://application:,,,/Gas;component/Assets/gas.ico", UriKind.Absolute));
        }
        catch (Exception error) when (error is IOException or NotSupportedException or UriFormatException) { }
        _page = new SettingsPage(theme);
        Content = _page;
        _echo = new DispatcherTimer(SettingsModel.EchoWait + TimeSpan.FromMilliseconds(100), DispatcherPriority.Background, (_, _) => OnEchoWait(), Dispatcher);
        _echo.Stop();
        _copied = new DispatcherTimer(CopiedFor, DispatcherPriority.Background, (_, _) =>
        {
            _copied!.Stop();
            View.ShowDiagnosticsCopied(false);
        }, Dispatcher);
        _copied.Stop();
        View.Edited += () =>
        {
            _echo.Stop();
            _echo.Start();
        };
        View.DoneRequested += Close;
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            e.Handled = true;
            Close();
        };
        SourceInitialized += (_, _) => WindowNative.UseDarkMode(new WindowInteropHelper(this).Handle, _theme.Kind == ThemeKind.Dark);
        if (place is not null) Loaded += (_, _) => _page.Navigator.Restore(place);
        Closed += (_, _) =>
        {
            _page.Navigator.Stop();
            _echo.Stop();
            _copied.Stop();
        };
        ApplyTheme(theme);
        Render();
    }

    public SettingsView View => _page.View;

    public SettingsPage Page => _page;

    public SettingsPlace Place => _page.Navigator.Place;

    public void Render() => View.Render(_model);

    public void ApplyTheme(ThemePalette theme)
    {
        _theme = theme;
        Background = theme.WindowBackground;
        _page.ApplyTheme(theme);
        var handle = new WindowInteropHelper(this).Handle;
        if (handle != IntPtr.Zero) WindowNative.UseDarkMode(handle, theme.Kind == ThemeKind.Dark);
    }

    public void ShowAbout(bool hearts)
    {
        if (IsLoaded)
        {
            _page.ShowAbout(hearts);
            return;
        }
        RoutedEventHandler? loaded = null;
        loaded = (_, _) =>
        {
            Loaded -= loaded;
            _page.ShowAbout(hearts);
        };
        Loaded += loaded;
    }

    public void ShowDiagnosticsCopied()
    {
        View.ShowDiagnosticsCopied(true);
        _copied.Stop();
        _copied.Start();
    }

    public void BringToFront()
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Show();
        Activate();
        NativeMethods.BringToFront(new WindowInteropHelper(this).Handle);
    }

    private void OnEchoWait()
    {
        _echo.Stop();
        _model.ExpirePending();
        Render();
    }
}
