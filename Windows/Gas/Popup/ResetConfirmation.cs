using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Gas.Native;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Popup;

public enum ResetKeyAction
{
    None,
    Swallow,
    Cancel,
}

public sealed class ResetConfirmation : Window, IResetPrompt
{
    private bool _dismissed;

    public ResetConfirmation(ResetsState resets, ThemePalette theme)
    {
        Title = "gas";
        SizeToContent = SizeToContent.WidthAndHeight;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ShowInTaskbar = false;
        Topmost = true;
        Background = theme.WindowBackground;
        FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("/Gas;component/Theme/Controls.xaml", UriKind.Relative) });
        ThemeResources.Apply(Resources, theme);

        // No IsDefault anywhere: a reset can't be taken back, so Enter must not use it.
        UseButton = new Button { Content = resets.UseText, Style = (Style)FindResource("Gas.AccentButton") };
        UseButton.Click += (_, _) =>
        {
            if (!_dismissed) Confirmed?.Invoke();
        };
        CancelButton = new Button { Content = resets.CancelText, IsCancel = true, Margin = new Thickness(8, 0, 0, 0), Style = (Style)FindResource("Gas.Button") };
        CancelButton.Click += (_, _) => Close();
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 24, 0, 0) };
        buttons.Children.Add(UseButton);
        buttons.Children.Add(CancelButton);

        var body = new StackPanel { Margin = new Thickness(24, 20, 24, 20), Width = 340 };
        body.Children.Add(new TextBlock { Text = resets.ConfirmTitle, FontSize = 20, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Foreground = theme.Text });
        body.Children.Add(new TextBlock { Text = resets.ConfirmDetail, FontSize = 14, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0), Foreground = theme.Text });
        body.Children.Add(buttons);
        Content = body;
        PreviewKeyDown += (_, e) =>
        {
            switch (KeyAction(e.Key == Key.System ? e.SystemKey : e.Key))
            {
                case ResetKeyAction.Cancel:
                    e.Handled = true;
                    Close();
                    break;
                case ResetKeyAction.Swallow:
                    e.Handled = true;
                    break;
            }
        };
        Closed += (_, _) => Finish();
        SourceInitialized += (_, _) => WindowNative.UseDarkMode(new WindowInteropHelper(this).Handle, theme.Kind == ThemeKind.Dark);
        Loaded += (_, _) =>
        {
            NativeMethods.BringToFront(new WindowInteropHelper(this).Handle);
            CancelButton.Focus();
        };
    }

    public Button UseButton { get; }

    public Button CancelButton { get; }

    public event Action? Confirmed;

    public event Action? Dismissed;

    public static ResetKeyAction KeyAction(Key key) => key switch
    {
        Key.Escape => ResetKeyAction.Cancel,
        Key.Enter => ResetKeyAction.Swallow,
        _ => ResetKeyAction.None,
    };

    public void Open()
    {
        Show();
        BringToFront();
    }

    public void BringToFront()
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        NativeMethods.BringToFront(new WindowInteropHelper(this).Handle);
    }

    public void Dismiss()
    {
        if (_dismissed) return;
        if (IsLoaded) Close();
        else Finish();
    }

    private void Finish()
    {
        if (_dismissed) return;
        _dismissed = true;
        Dismissed?.Invoke();
    }
}
