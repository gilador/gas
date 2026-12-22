using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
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
    private readonly Action<TimeSpan, Action> _schedule;
    private bool _dismissed;
    private bool _armed;
    private bool _rendered;
    private bool _shown;
    private int _generation;

    public ResetConfirmation(ResetsState resets, ThemePalette theme, Action<TimeSpan, Action>? schedule = null)
    {
        _schedule = schedule ?? After;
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

        // Only a mouse click may use a reset: no IsDefault, no focus, and a TextBlock so "_" makes no access key.
        UseButton = new Button
        {
            Content = new TextBlock { Text = resets.UseText },
            IsEnabled = false,
            Focusable = false,
            IsTabStop = false,
            Style = (Style)FindResource("Gas.AccentButton"),
        };
        UseButton.Click += (_, _) =>
        {
            if (_armed && !_dismissed) Confirmed?.Invoke();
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
        ContentRendered += (_, _) => Rendered();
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

    // The second click of a double-click on the popup's button must not land on this one.
    public static TimeSpan ArmDelay => TimeSpan.FromMilliseconds(Math.Max(System.Windows.Forms.SystemInformation.DoubleClickTime, 500));

    public static ResetKeyAction KeyAction(Key key) => key switch
    {
        Key.Escape => ResetKeyAction.Cancel,
        Key.Enter or Key.Space => ResetKeyAction.Swallow,
        _ => ResetKeyAction.None,
    };

    internal void Rendered()
    {
        if (_rendered) return;
        _rendered = true;
        Arm();
    }

    public void Open()
    {
        _shown = true;
        Show();
        BringToFront();
    }

    public void BringToFront()
    {
        // The click that raises a covered dialog may be half of a double-click aimed where Use reset now is.
        if (_rendered)
        {
            _armed = false;
            UseButton.IsEnabled = false;
            Arm();
        }
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        NativeMethods.BringToFront(new WindowInteropHelper(this).Handle);
    }

    public void Dismiss()
    {
        if (_dismissed) return;
        if (_shown || IsVisible || IsLoaded) Close();
        else Finish();
    }

    private void Arm()
    {
        var generation = ++_generation;
        _schedule(ArmDelay, () =>
        {
            if (_dismissed || generation != _generation) return;
            _armed = true;
            UseButton.IsEnabled = true;
        });
    }

    private void After(TimeSpan delay, Action action)
    {
        var timer = new DispatcherTimer(DispatcherPriority.Normal, Dispatcher) { Interval = delay };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            action();
        };
        timer.Start();
    }

    private void Finish()
    {
        if (_dismissed) return;
        _dismissed = true;
        Dismissed?.Invoke();
    }
}
