using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Gas.Native;
using Gas.Theme;

namespace Gas.Popup;

public sealed class QuitConfirmation : Window
{
    public const string Heading = "Quit gas?";
    public const string Message = "The tray icon and desktop panel will stop updating until you reopen the app.";

    private QuitConfirmation(ThemePalette theme)
    {
        Title = "gas";
        AutomationProperties.SetAutomationId(this, "dialog");
        SizeToContent = SizeToContent.WidthAndHeight;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Topmost = true;
        Background = theme.WindowBackground;
        FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("/Gas;component/Theme/Controls.xaml", UriKind.Relative) });
        ThemeResources.Apply(Resources, theme);

        var quit = new Button { Content = "Quit", IsDefault = true, Style = (Style)FindResource("Gas.AccentButton") };
        AutomationProperties.SetAutomationId(quit, "dialog.primary");
        quit.Click += (_, _) => DialogResult = true;
        var cancel = new Button { Content = "Cancel", IsCancel = true, Margin = new Thickness(8, 0, 0, 0), Style = (Style)FindResource("Gas.Button") };
        AutomationProperties.SetAutomationId(cancel, "dialog.secondary");
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 24, 0, 0) };
        buttons.Children.Add(quit);
        buttons.Children.Add(cancel);

        var body = new StackPanel { Margin = new Thickness(24, 20, 24, 20), Width = 340 };
        body.Children.Add(new TextBlock { Text = Heading, FontSize = 20, FontWeight = FontWeights.SemiBold, Foreground = theme.Text });
        var message = new TextBlock { Text = Message, FontSize = 14, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0), Foreground = theme.Text };
        AutomationProperties.SetAutomationId(message, "dialog.message");
        body.Children.Add(message);
        body.Children.Add(buttons);
        Content = body;
        SourceInitialized += (_, _) => WindowNative.UseDarkMode(new WindowInteropHelper(this).Handle, theme.Kind == ThemeKind.Dark);
        Loaded += (_, _) =>
        {
            NativeMethods.BringToFront(new WindowInteropHelper(this).Handle);
            quit.Focus();
        };
    }

    public static bool Ask(ThemePalette theme)
    {
        var dialog = new QuitConfirmation(theme);
        return dialog.ShowDialog() == true;
    }
}
