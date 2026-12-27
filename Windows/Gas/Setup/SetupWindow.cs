using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using Gas.Native;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Setup;

public sealed class SetupWindow : Window
{
    public const double ContentWidth = 500;

    private readonly ThemedScrollViewer _scroll;
    private ThemePalette _theme;

    public SetupWindow(ThemePalette theme)
    {
        _theme = theme;
        Title = "gas Setup";
        AutomationProperties.SetAutomationId(this, "setup");
        Width = ContentWidth;
        MinWidth = 420;
        MinHeight = 240;
        SizeToContent = SizeToContent.Height;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ResizeMode = ResizeMode.CanResize;
        try
        {
            Icon = BitmapFrame.Create(new Uri("pack://application:,,,/Gas;component/Assets/gas.ico", UriKind.Absolute));
        }
        catch (Exception error) when (error is IOException or NotSupportedException or UriFormatException) { }
        View = new SetupView();
        _scroll = new ThemedScrollViewer(theme) { Content = View };
        Content = _scroll;
        View.DoneRequested += Close;
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            e.Handled = true;
            Close();
        };
        SourceInitialized += (_, _) =>
        {
            WindowNative.UseDarkMode(new WindowInteropHelper(this).Handle, _theme.Kind == ThemeKind.Dark);
            var work = SystemParameters.WorkArea;
            MaxHeight = Math.Max(MinHeight, work.Height - 40);
        };
        ApplyTheme(theme);
    }

    public SetupView View { get; }

    public void Render(SetupState? setup) => View.Render(setup);

    public void ApplyTheme(ThemePalette theme)
    {
        _theme = theme;
        Background = theme.WindowBackground;
        _scroll.ApplyTheme(theme);
        View.ApplyTheme(theme);
        var handle = new WindowInteropHelper(this).Handle;
        if (handle != IntPtr.Zero) WindowNative.UseDarkMode(handle, theme.Kind == ThemeKind.Dark);
    }

    public void BringToFront()
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Show();
        Activate();
        NativeMethods.BringToFront(new WindowInteropHelper(this).Handle);
    }
}
