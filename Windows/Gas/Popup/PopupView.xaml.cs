using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using Gas.Theme;
using Gas.WhatsNew;

namespace Gas.Popup;

public partial class PopupView : UserControl
{
    public PopupView()
    {
        InitializeComponent();
        WhatsNewSection.StarRequested += () => StarRequested?.Invoke();
        WhatsNewSection.DoneRequested += () => WhatsNewClosed?.Invoke();
        ApplyTheme(ThemePalette.Light);
    }

    public event Action? RefreshRequested;
    public event Action? SettingsRequested;
    public event Action? QuitRequested;
    public event Action<string>? SignInRequested;
    public event Action<string>? SetUpRequested;
    public event Action<bool>? PanelToggled;
    public event Action? WhatsNewRequested;
    public event Action? WhatsNewClosed;
    public event Action? StarRequested;

    public void ApplyTheme(ThemePalette theme)
    {
        Resources["Gas.Background"] = theme.Background;
        Resources["Gas.Border"] = theme.Border;
        Resources["Gas.Text"] = theme.Text;
        Resources["Gas.SecondaryText"] = theme.SecondaryText;
        Resources["Gas.Divider"] = theme.Divider;
        Resources["Gas.Hover"] = theme.Hover;
        Resources["Gas.Pressed"] = theme.Pressed;
        Resources["Gas.Link"] = theme.Link;
        Resources["Gas.Track"] = theme.Track;
        Resources["Gas.Overlay"] = theme.Overlay;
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
        WhatsNewButton.Visibility = model.WhatsNewRow ? Visibility.Visible : Visibility.Collapsed;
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
        RefreshButton.IsEnabled = model.RefreshEnabled;
        RefreshButton.ToolTip = model.RefreshTip;
        SettingsButton.Visibility = model.SettingsAvailable ? Visibility.Visible : Visibility.Collapsed;
        PanelToggle.Visibility = model.PanelToggleAvailable ? Visibility.Visible : Visibility.Collapsed;
        PanelToggle.IsChecked = model.PanelToggleOn;
    }

    private void OnRefresh(object sender, RoutedEventArgs e) => RefreshRequested?.Invoke();

    private void OnSettings(object sender, RoutedEventArgs e) => SettingsRequested?.Invoke();

    private void OnQuit(object sender, RoutedEventArgs e) => QuitRequested?.Invoke();

    private void OnPanelToggle(object sender, RoutedEventArgs e) => PanelToggled?.Invoke(PanelToggle.IsChecked == true);

    private void OnWhatsNew(object sender, RoutedEventArgs e) => WhatsNewRequested?.Invoke();

    private void OnSignIn(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string id }) SignInRequested?.Invoke(id);
    }

    private void OnSetUp(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string id }) SetUpRequested?.Invoke(id);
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
