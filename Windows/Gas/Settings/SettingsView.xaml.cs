using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Shapes;
using Gas.Core;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Settings;

public partial class SettingsView : UserControl
{
    private SettingsModel? _model;
    private ThemePalette _theme = ThemePalette.Light;
    private bool _rendering;
    private bool _showSetup;
    private readonly HashSet<Slider> _dragging = new();

    public SettingsView()
    {
        InitializeComponent();
        ThemeResources.Apply(Resources, _theme);
        WireSlider(WarningSlider, value => _model?.Warning.Update(value), value => _model?.Warning.Complete(value));
        WireSlider(CriticalSlider, value => _model?.Critical.Update(value), value => _model?.Critical.Complete(value));
        WireSlider(OpacitySlider, value => _model?.Transparency.Update(1 - value), value => _model?.Transparency.Complete(1 - value));
        VersionText.Text = AppVersion.VersionText($"gas {AppVersion.Current}", AppVersion.IsOfficial);
    }

    public event Action? SetupRequested;
    public event Action? CopyDiagnosticsRequested;
    public event Action<string>? LinkRequested;
    public event Action? DoneRequested;
    public event Action? WhatsNewRequested;
    public event Action? Edited;

    public IReadOnlyList<FrameworkElement> Sections =>
        [GeneralSection, DisplaySection, ProvidersSection, NotificationsSection, FloatingPanelSection, AboutSection];

    public bool ShowSetup
    {
        get => _showSetup;
        set
        {
            _showSetup = value;
            SetupRow.Visibility = value ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    public void ApplyTheme(ThemePalette theme)
    {
        _theme = theme;
        ThemeResources.Apply(Resources, theme);
        if (_model is not null) Render(_model);
    }

    public void Render(SettingsModel model)
    {
        _model = model;
        _rendering = true;
        try
        {
            ShowRemaining.IsChecked = model.ShowRemaining;
            ShowResetCountdown.IsChecked = model.Bool(SettingKeys.ShowResetCountdown, true);
            ShowTimeToEmpty.IsChecked = model.Bool(SettingKeys.ShowTimeToEmpty, true);
            PanelMinimized.IsChecked = model.Bool(SettingKeys.PanelMinimized, false);
            PanelExtended.IsChecked = model.Bool(SettingKeys.PanelExtended, false);
            PanelExtended.IsEnabled = model.DoubleBarsEnabled;
            PanelHorizontal.IsChecked = model.Bool(SettingKeys.PanelHorizontal, false);
            HolidayDecoration.IsChecked = model.Bool(SettingKeys.HolidayDecoration, true);
            LaunchAtLogin.IsChecked = model.Bool(SettingKeys.LaunchAtLogin, Login.LaunchAtLogin.DefaultEnabled);
            CheckForUpdates.IsChecked = model.Bool(SettingKeys.CheckForUpdates, true);
            NotifyNewReset.IsChecked = model.Bool(SettingKeys.NotifyNewReset, true);
            RenderUpdate(model.State?.Update ?? new UpdateState());
            RenderProviders(model);
            SetSlider(WarningSlider, model.Number(SettingKeys.WarningThreshold, 65));
            SetSlider(CriticalSlider, model.Number(SettingKeys.CriticalThreshold, 85));
            SetSlider(OpacitySlider, 1 - model.Number(SettingKeys.PanelTransparency, 0.05));
            SetupRow.Visibility = _showSetup ? Visibility.Visible : Visibility.Collapsed;
        }
        finally
        {
            _rendering = false;
        }
        UpdateSliderLabels();
    }

    public void ShowDiagnosticsCopied(bool copied) =>
        DiagnosticsButton.Content = copied ? "Copied — paste it into a message" : "Copy diagnostics";

    private void RenderUpdate(UpdateState update)
    {
        UpdateRow.Visibility = string.IsNullOrEmpty(update.CheckLabel) ? Visibility.Collapsed : Visibility.Visible;
        CheckButton.Content = update.CheckLabel;
        CheckButton.IsEnabled = update.CheckEnabled;
        UpdateStatus.Text = update.StatusText;
        UpdateStatus.Visibility = update.InstallLabel is null ? Visibility.Visible : Visibility.Collapsed;
        InstallButton.Content = update.InstallLabel;
        InstallButton.Visibility = update.InstallLabel is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void RenderProviders(SettingsModel model)
    {
        ProviderRows.Children.Clear();
        var providers = model.Providers;
        foreach (var provider in providers)
        {
            if (ProviderRows.Children.Count > 0) ProviderRows.Children.Add(new Border { Style = (Style)FindResource("Gas.RowDivider") });
            var row = new Grid { Style = (Style)FindResource("Row") };
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var label = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            label.Children.Add(ProviderIcon(provider.Id, provider.Name));
            label.Children.Add(new TextBlock { Text = provider.Name, Style = (Style)FindResource("Gas.RowLabel"), Margin = new Thickness(8, 0, 0, 0) });
            if (provider.HelpText is { } help)
            {
                var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(label);
                text.Children.Add(new TextBlock { Text = help, Style = (Style)FindResource("Gas.RowHelp") });
                row.Children.Add(text);
            }
            else
            {
                row.Children.Add(label);
            }
            var toggle = new CheckBox
            {
                Style = (Style)FindResource("Gas.Toggle"),
                IsChecked = provider.Enabled,
                IsEnabled = provider.CanDisable || !provider.Enabled,
                Tag = provider.Id,
            };
            AutomationProperties.SetAutomationId(toggle, $"settings.provider.{provider.Id}");
            AutomationProperties.SetName(toggle, provider.Name);
            toggle.Click += OnProviderToggle;
            Grid.SetColumn(toggle, 1);
            row.Children.Add(toggle);
            ProviderRows.Children.Add(row);
        }
        var claude = providers.FirstOrDefault(provider => provider.Id == "claude");
        var renewShown = claude is not null && model.Has(SettingKeys.RenewClaudeToken);
        RenewRow.Visibility = renewShown ? Visibility.Visible : Visibility.Collapsed;
        RenewClaudeToken.IsChecked = model.Bool(SettingKeys.RenewClaudeToken, true);
        RenewClaudeToken.IsEnabled = claude?.Enabled == true;
        var openAI = providers.FirstOrDefault(provider => provider.Id == "openai");
        var renewOpenAIShown = openAI is not null && model.Has(SettingKeys.RenewOpenAIToken);
        RenewOpenAIRow.Visibility = renewOpenAIShown ? Visibility.Visible : Visibility.Collapsed;
        RenewOpenAIToken.IsChecked = model.Bool(SettingKeys.RenewOpenAIToken, true);
        RenewOpenAIToken.IsEnabled = openAI?.Enabled == true;
    }

    private FrameworkElement ProviderIcon(string id, string name)
    {
        var grid = new Grid { Width = 14, Height = 14, VerticalAlignment = VerticalAlignment.Center };
        if (ProviderIcons.Mask(id) is { } mask)
        {
            var scale = id == "claude" ? 1.3 : 1;
            grid.Children.Add(new Rectangle
            {
                Fill = id == "claude" ? _theme.ClaudeTint : _theme.Text,
                OpacityMask = new ImageBrush(mask) { Stretch = Stretch.Uniform },
                RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = new ScaleTransform(scale, scale),
            });
        }
        else
        {
            grid.Children.Add(new TextBlock
            {
                Text = ProviderIcons.Glyph(id, name),
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
        }
        return grid;
    }

    private void SetSlider(Slider slider, double value)
    {
        if (_dragging.Contains(slider)) return;
        slider.Value = value;
    }

    private void WireSlider(Slider slider, Action<double> update, Action<double> complete)
    {
        slider.ValueChanged += (_, _) =>
        {
            UpdateSliderLabels();
            if (_rendering || _model is null) return;
            update(slider.Value);
            Edited?.Invoke();
        };
        slider.AddHandler(Thumb.DragStartedEvent, new DragStartedEventHandler((_, _) => _dragging.Add(slider)));
        slider.AddHandler(Thumb.DragCompletedEvent, new DragCompletedEventHandler((_, _) =>
        {
            _dragging.Remove(slider);
            if (_model is null) return;
            complete(slider.Value);
            Edited?.Invoke();
        }));
    }

    private void UpdateSliderLabels()
    {
        WarningValue.Text = $"{(int)Math.Round(WarningSlider.Value)}";
        CriticalValue.Text = $"{(int)Math.Round(CriticalSlider.Value)}";
        TransparencyValue.Text = $"{(int)Math.Round((1 - OpacitySlider.Value) * 100)}%";
    }

    private void OnToggle(object sender, RoutedEventArgs e)
    {
        if (_model is null || sender is not CheckBox { Tag: string key } box) return;
        _model.SetBool(key, box.IsChecked == true);
        PanelExtended.IsEnabled = _model.DoubleBarsEnabled;
        Edited?.Invoke();
    }

    private void OnShowRemaining(object sender, RoutedEventArgs e)
    {
        if (_model is null) return;
        _model.SetShowRemaining(ShowRemaining.IsChecked == true);
        Edited?.Invoke();
    }

    private void OnProviderToggle(object sender, RoutedEventArgs e)
    {
        if (_model is null || sender is not CheckBox { Tag: string id } box) return;
        _model.SetProviderEnabled(id, box.IsChecked == true);
        Edited?.Invoke();
    }

    private void OnCheckForUpdates(object sender, RoutedEventArgs e) => _model?.SendUpdate(UpdateCommand.Check);

    private void OnInstallUpdate(object sender, RoutedEventArgs e) => _model?.SendUpdate(UpdateCommand.Install);

    private void OnSetup(object sender, RoutedEventArgs e) => SetupRequested?.Invoke();

    private void OnCopyDiagnostics(object sender, RoutedEventArgs e) => CopyDiagnosticsRequested?.Invoke();

    private void OnRepo(object sender, RoutedEventArgs e) => LinkRequested?.Invoke(FeedbackLinks.Repo);

    private void OnHomepage(object sender, RoutedEventArgs e) => LinkRequested?.Invoke(FeedbackLinks.Homepage);

    private void OnReportProblem(object sender, RoutedEventArgs e) =>
        LinkRequested?.Invoke(FeedbackLinks.Bug(AppVersion.Current, FeedbackLinks.OsText(Environment.OSVersion.Version)));

    private void OnSuggestFeature(object sender, RoutedEventArgs e) =>
        LinkRequested?.Invoke(FeedbackLinks.Feature(AppVersion.Current, FeedbackLinks.OsText(Environment.OSVersion.Version)));

    private void OnStar(object sender, RoutedEventArgs e) => LinkRequested?.Invoke(FeedbackLinks.Repo);

    private void OnWhatsNew(object sender, RoutedEventArgs e) => WhatsNewRequested?.Invoke();

    private void OnDone(object sender, RoutedEventArgs e) => DoneRequested?.Invoke();
}
