using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Gas.Theme;
using Gas.WhatsNew;

namespace Gas.Popup;

public partial class PopupView : UserControl
{
    private bool _spinning;

    public PopupView()
    {
        InitializeComponent();
        WhatsNewSection.StarRequested += () => StarRequested?.Invoke();
        WhatsNewSection.DoneRequested += () => WhatsNewClosed?.Invoke();
        ApplyTheme(ThemePalette.Light);
    }

    public event Action? RefreshRequested;
    public event Action? SettingsRequested;
    public event Action? AboutRequested;
    public event Action? QuitRequested;
    public event Action<string>? SignInRequested;
    public event Action<string>? SetUpRequested;
    public event Action<bool>? PanelToggled;
    public event Action? WhatsNewRequested;
    public event Action? WhatsNewClosed;
    public event Action? StarRequested;
    public event Action<string>? UpdateRequested;
    public event Action? ReleasePageRequested;
    public event Action<string>? UseResetRequested;
    public event Action<string>? LinkRequested;

    public void ApplyTheme(ThemePalette theme)
    {
        Resources["Gas.OnAccent"] = theme.OnAccent;
        Resources["Gas.ControlFill"] = theme.ControlFill;
        Resources["Gas.ControlBorder"] = theme.ControlBorder;
        Resources["Gas.Background"] = theme.Background;
        Resources["Gas.Border"] = theme.Border;
        Resources["Gas.Text"] = theme.Text;
        Resources["Gas.SecondaryText"] = theme.SecondaryText;
        Resources["Gas.Divider"] = theme.Divider;
        Resources["Gas.Hover"] = theme.Hover;
        Resources["Gas.Pressed"] = theme.Pressed;
        Resources["Gas.Link"] = theme.Link;
        Resources["Gas.Track"] = theme.Track;
        Resources["Gas.Accent"] = theme.Accent;
        Resources["Gas.Warning"] = theme.OrangeText;
        Shadow.Color = theme.ShadowColor;
        Shadow.BlurRadius = theme.Kind == ThemeKind.Dark ? 16 : 12;
        Shadow.ShadowDepth = theme.Kind == ThemeKind.Dark ? 4 : 2;
        Foreground = theme.Text;
        WhatsNewSection.ApplyTheme(theme);
    }

    public void Show(PopupModel model)
    {
        DevBuildText.Visibility = model.DevBuild ? Visibility.Visible : Visibility.Collapsed;
        WhatsNewButton.Visibility = model.WhatsNewRow ? Visibility.Visible : Visibility.Collapsed;
        if (model.WhatsNew is not null && WhatsNewSection.Visibility != Visibility.Visible) WhatsNewSection.CloseEarlier();
        WhatsNewSection.Visibility = model.WhatsNew is null ? Visibility.Collapsed : Visibility.Visible;
        if (model.WhatsNew is { } whatsNew) WhatsNewSection.Show(whatsNew);
        UsagePart.Visibility = model.WhatsNew is null ? Visibility.Visible : Visibility.Collapsed;
        BannerText.Text = model.Banner ?? "";
        BannerText.Visibility = model.Banner is null ? Visibility.Collapsed : Visibility.Visible;
        var showLoading = model.Loading && model.Providers.Count == 0 && model.Banner is null;
        LoadingText.Visibility = showLoading ? Visibility.Visible : Visibility.Collapsed;
        ProviderList.ItemsSource = model.Providers;
        FooterText.Text = model.FooterText ?? "";
        FooterText.Visibility = string.IsNullOrEmpty(model.FooterText) ? Visibility.Collapsed : Visibility.Visible;
        AutomationProperties.SetItemStatus(FooterText, model.DemoFetchedAt?.UtcDateTime.ToString("O", CultureInfo.InvariantCulture) ?? "");
        RefreshButton.IsEnabled = model.RefreshEnabled;
        RefreshButton.ToolTip = model.RefreshTip;
        SettingsHolder.Visibility = model.SettingsAvailable ? Visibility.Visible : Visibility.Collapsed;
        HeartButton.Visibility = SettingsHolder.Visibility;
        SettingsDot.Visibility = model.SettingsDot ? Visibility.Visible : Visibility.Collapsed;
        PanelToggle.Visibility = model.PanelToggleAvailable ? Visibility.Visible : Visibility.Collapsed;
        PanelToggle.IsChecked = model.PanelToggleOn;
        ShowUpdate(model.Update);
    }

    private void ShowUpdate(UpdateBannerView? update)
    {
        UpdateSection.Visibility = update is null ? Visibility.Collapsed : Visibility.Visible;
        UpdateText.Text = update?.Text ?? "";
        UpdateText.FontWeight = update is { Bold: true } ? FontWeights.SemiBold : FontWeights.Normal;
        if (update is not null) UpdateText.Foreground = update.TextBrush;
        AutomationProperties.SetItemStatus(UpdateText, update?.DemoPhase ?? "");
        var spinning = update is { Busy: true };
        UpdateSpinner.Visibility = spinning ? Visibility.Visible : Visibility.Collapsed;
        if (spinning && SystemParameters.ClientAreaAnimation)
        {
            if (!_spinning) SpinnerRotation.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1)) { RepeatBehavior = RepeatBehavior.Forever });
            _spinning = true;
        }
        else if (_spinning)
        {
            SpinnerRotation.BeginAnimation(RotateTransform.AngleProperty, null);
            _spinning = false;
        }
        UpdateButtons.Children.Clear();
        UpdateButtons.Visibility = update is { Buttons.Count: > 0 } ? Visibility.Visible : Visibility.Collapsed;
        foreach (var model in update?.Buttons ?? [])
        {
            var button = new Button
            {
                Content = model.Label,
                Style = (Style)FindResource(model.Primary ? "BannerPrimaryButton" : "BannerButton"),
                Margin = model.Primary ? new Thickness(8, 0, 0, 0) : new Thickness(0, 0, 8, 0),
            };
            DockPanel.SetDock(button, model.Primary ? Dock.Right : Dock.Left);
            var id = model.Id;
            button.Click += (_, _) => OnUpdateButton(id);
            UpdateButtons.Children.Add(button);
        }
    }

    private void OnUpdateButton(string id)
    {
        if (id == Protocol.UpdateButton.OpenReleasePage) ReleasePageRequested?.Invoke();
        else if (id is Protocol.UpdateButton.Later or Protocol.UpdateButton.Install) UpdateRequested?.Invoke(id);
    }

    private void OnRefresh(object sender, RoutedEventArgs e) => RefreshRequested?.Invoke();

    private void OnSettings(object sender, RoutedEventArgs e) => SettingsRequested?.Invoke();

    private void OnHeart(object sender, RoutedEventArgs e) => AboutRequested?.Invoke();

    private void OnQuit(object sender, RoutedEventArgs e) => QuitRequested?.Invoke();

    private void OnPanelToggle(object sender, RoutedEventArgs e) => PanelToggled?.Invoke(PanelToggle.IsChecked == true);

    private void OnWhatsNew(object sender, RoutedEventArgs e) => WhatsNewRequested?.Invoke();

    private void OnNoticeAction(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: ProviderView provider }) return;
        switch (provider.NoticeAction)
        {
            case NoticeAction.SignIn: SignInRequested?.Invoke(provider.Id); break;
            case NoticeAction.TryAgain: RefreshRequested?.Invoke(); break;
            case NoticeAction.SetUp: SetUpRequested?.Invoke(provider.Id); break;
        }
    }

    private void OnSetUp(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string id }) SetUpRequested?.Invoke(id);
    }

    private void OnUseReset(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string id }) UseResetRequested?.Invoke(id);
    }

    private void OnResetCount(object sender, MouseButtonEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: ProviderView { Resets.CountClickable: true } provider }) return;
        e.Handled = true;
        UseResetRequested?.Invoke(provider.Id);
    }

    private void OnResetFallback(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string url } && ResetsView.Https(url) is { } safe) LinkRequested?.Invoke(safe);
    }
}

public static class PopupGeometry
{
    public static Geometry Pump => PumpGeometry.Unit;
}

public sealed class NullToCollapsedConverter : IValueConverter
{
    public object Convert(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        value is null || value is string { Length: 0 } ? Visibility.Collapsed : Visibility.Visible;

    public object ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        throw new NotSupportedException();
}

public sealed class TrueToCollapsedConverter : IValueConverter
{
    public object Convert(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        value is true ? Visibility.Collapsed : Visibility.Visible;

    public object ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        throw new NotSupportedException();
}
