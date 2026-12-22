using System.Windows;
using System.Windows.Controls;
using Gas.Theme;

namespace Gas.WhatsNew;

public partial class WhatsNewView : UserControl
{
    public static readonly DependencyProperty ItemMarginProperty =
        DependencyProperty.Register(nameof(ItemMargin), typeof(Thickness), typeof(WhatsNewView), new PropertyMetadata(new Thickness(0, 16, 0, 0)));

    public static readonly DependencyProperty GlyphSizeProperty =
        DependencyProperty.Register(nameof(GlyphSize), typeof(double), typeof(WhatsNewView), new PropertyMetadata(20.0));

    public static readonly DependencyProperty ItemTitleSizeProperty =
        DependencyProperty.Register(nameof(ItemTitleSize), typeof(double), typeof(WhatsNewView), new PropertyMetadata(14.0));

    public static readonly DependencyProperty DetailSizeProperty =
        DependencyProperty.Register(nameof(DetailSize), typeof(double), typeof(WhatsNewView), new PropertyMetadata(13.0));

    private bool _embedded;

    public WhatsNewView()
    {
        InitializeComponent();
        ApplyTheme(ThemePalette.Light);
        Layout();
    }

    public event Action? StarRequested;
    public event Action? DoneRequested;

    public Thickness ItemMargin
    {
        get => (Thickness)GetValue(ItemMarginProperty);
        set => SetValue(ItemMarginProperty, value);
    }

    public double GlyphSize
    {
        get => (double)GetValue(GlyphSizeProperty);
        set => SetValue(GlyphSizeProperty, value);
    }

    public double ItemTitleSize
    {
        get => (double)GetValue(ItemTitleSizeProperty);
        set => SetValue(ItemTitleSizeProperty, value);
    }

    public double DetailSize
    {
        get => (double)GetValue(DetailSizeProperty);
        set => SetValue(DetailSizeProperty, value);
    }

    public bool Embedded
    {
        get => _embedded;
        set
        {
            _embedded = value;
            Layout();
        }
    }

    public void ApplyTheme(ThemePalette theme) => ThemeResources.Apply(Resources, theme);

    public bool EarlierOpen => EarlierScroll.Visibility == Visibility.Visible;

    public void Show(WhatsNewContent content)
    {
        TitleText.Text = content.Title;
        ItemList.ItemsSource = content.Items;
        EarlierList.ItemsSource = content.History;
        EarlierPart.Visibility = content.History.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    public void CloseEarlier() => ShowEarlier(false);

    private void ShowEarlier(bool open)
    {
        EarlierScroll.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        EarlierChevron.Angle = open ? 90 : 0;
        if (!open) EarlierScroll.ScrollToTop();
    }

    private void Layout()
    {
        Root.Margin = _embedded ? new Thickness(0) : new Thickness(22, 20, 22, 22);
        TitleText.FontSize = _embedded ? 14 : 20;
        TitleText.FontFamily = _embedded ? FontFamily : new System.Windows.Media.FontFamily("Segoe UI Variable Display, Segoe UI");
        ItemMargin = new Thickness(0, _embedded ? 12 : 16, 0, 0);
        GlyphSize = _embedded ? 17 : 20;
        ItemTitleSize = _embedded ? 13 : 14;
        DetailSize = _embedded ? 12 : 13;
        EarlierPart.Margin = new Thickness(0, _embedded ? 12 : 16, 0, 0);
        Buttons.Margin = new Thickness(0, _embedded ? 14 : 20, 0, 0);
        StarButton.FontSize = _embedded ? 12 : 13;
        DoneButton.FontSize = _embedded ? 13 : 14;
        DoneButton.MinWidth = _embedded ? 72 : 96;
        DoneButton.Padding = _embedded ? new Thickness(12, 3, 12, 4) : new Thickness(12, 5, 12, 6);
        DoneButton.IsDefault = !_embedded;
    }

    private void OnEarlier(object sender, RoutedEventArgs e) => ShowEarlier(!EarlierOpen);

    private void OnStar(object sender, RoutedEventArgs e) => StarRequested?.Invoke();

    private void OnDone(object sender, RoutedEventArgs e) => DoneRequested?.Invoke();
}
