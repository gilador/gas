using System.Windows;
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
    private static readonly TimeSpan CopiedFor = TimeSpan.FromSeconds(3);

    private readonly SettingsModel _model;
    private readonly DispatcherTimer _echo;
    private readonly DispatcherTimer _copied;
    private readonly ThemedScrollViewer _scroll;
    private ThemePalette _theme;

    public SettingsWindow(SettingsModel model, ThemePalette theme)
    {
        _model = model;
        _theme = theme;
        Title = "gas Settings";
        Width = 480;
        Height = 720;
        MinWidth = 400;
        MinHeight = 360;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ResizeMode = ResizeMode.CanResize;
        try
        {
            Icon = BitmapFrame.Create(new Uri("pack://application:,,,/Gas;component/Assets/gas.ico", UriKind.Absolute));
        }
        catch (Exception error) when (error is IOException or NotSupportedException or UriFormatException) { }
        View = new SettingsView();
        _scroll = new ThemedScrollViewer(theme) { Content = View };
        Content = _scroll;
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
        Closed += (_, _) =>
        {
            _echo.Stop();
            _copied.Stop();
        };
        ApplyTheme(theme);
        Render();
    }

    public SettingsView View { get; }

    public void Render() => View.Render(_model);

    public void ApplyTheme(ThemePalette theme)
    {
        _theme = theme;
        Background = theme.WindowBackground;
        _scroll.ApplyTheme(theme);
        View.ApplyTheme(theme);
        var handle = new WindowInteropHelper(this).Handle;
        if (handle != IntPtr.Zero) WindowNative.UseDarkMode(handle, theme.Kind == ThemeKind.Dark);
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
