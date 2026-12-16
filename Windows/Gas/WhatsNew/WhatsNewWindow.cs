using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using Gas.Native;
using Gas.Theme;

namespace Gas.WhatsNew;

public sealed class WhatsNewWindow : Window
{
    public const double ContentWidth = 320;

    private ThemePalette _theme;

    public WhatsNewWindow(ThemePalette theme)
    {
        _theme = theme;
        Title = "What's new in gas";
        SizeToContent = SizeToContent.WidthAndHeight;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        try
        {
            Icon = BitmapFrame.Create(new Uri("pack://application:,,,/Gas;component/Assets/gas.ico", UriKind.Absolute));
        }
        catch (Exception error) when (error is IOException or NotSupportedException or UriFormatException) { }
        View = new WhatsNewView { Width = ContentWidth };
        Content = View;
        View.DoneRequested += Close;
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            e.Handled = true;
            Close();
        };
        SourceInitialized += (_, _) => WindowNative.UseDarkMode(new WindowInteropHelper(this).Handle, _theme.Kind == ThemeKind.Dark);
        ApplyTheme(theme);
    }

    public WhatsNewView View { get; }

    public void Render(WhatsNewContent content) => View.Show(content);

    public void ApplyTheme(ThemePalette theme)
    {
        _theme = theme;
        Background = theme.WindowBackground;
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
