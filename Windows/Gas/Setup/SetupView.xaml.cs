using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using Gas.Core;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Setup;

public partial class SetupView : UserControl
{
    private const string LinkStyle = "link";
    private const string CheckGlyph = "";

    private ThemePalette _theme = ThemePalette.Light;
    private SetupState? _setup;

    public SetupView()
    {
        InitializeComponent();
        ThemeResources.Apply(Resources, _theme);
    }

    public event Action<SetupRow, string>? ButtonRequested;
    public event Action? DoneRequested;

    public void ApplyTheme(ThemePalette theme)
    {
        _theme = theme;
        ThemeResources.Apply(Resources, theme);
        Render(_setup);
    }

    public void Render(SetupState? setup)
    {
        _setup = setup;
        TitleText.Text = setup?.Title ?? "";
        SubtitleText.Text = setup?.Subtitle ?? "";
        SubtitleText.Visibility = string.IsNullOrEmpty(SubtitleText.Text) ? Visibility.Collapsed : Visibility.Visible;
        DoneButton.Content = string.IsNullOrEmpty(setup?.DoneLabel) ? "Done" : setup.DoneLabel;
        Rows.Children.Clear();
        foreach (var row in setup?.Rows ?? [])
        {
            if (Rows.Children.Count > 0) Rows.Children.Add(new Border { Style = (Style)FindResource("Gas.RowDivider") });
            Rows.Children.Add(BuildRow(row));
        }
    }

    private FrameworkElement BuildRow(SetupRow row)
    {
        var grid = new Grid { Margin = new Thickness(16, 14, 16, 14), MinHeight = 28 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(34) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = ProviderIcon(row.Provider, row.Name);
        icon.VerticalAlignment = VerticalAlignment.Top;
        icon.HorizontalAlignment = HorizontalAlignment.Left;
        icon.Margin = new Thickness(0, -1, 0, 0);
        grid.Children.Add(icon);

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Top };
        text.Children.Add(TitleLine(row));
        if (row.Tone != "ready" && !string.IsNullOrEmpty(row.StatusText))
        {
            text.Children.Add(new TextBlock
            {
                Text = row.StatusText,
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = ToneBrush(row.Tone),
                Margin = new Thickness(0, 4, 0, 0),
            });
        }
        foreach (var button in row.Buttons.Where(button => button.Style == LinkStyle))
        {
            var link = new Button
            {
                Content = button.Label,
                Style = (Style)FindResource("Gas.LinkButton"),
                FontSize = 12,
                Margin = new Thickness(0, 4, 0, 0),
            };
            Wire(link, row, button);
            text.Children.Add(link);
        }
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var actions = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(16, 0, 0, 0) };
        if (row.Busy) actions.Children.Add(Spinner());
        foreach (var button in row.Buttons.Where(button => button.Style != LinkStyle))
        {
            var primary = new Button
            {
                Content = button.Label,
                Style = (Style)FindResource("Gas.Button"),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                Margin = new Thickness(0, actions.Children.Count > 0 ? 8 : 0, 0, 0),
            };
            Wire(primary, row, button);
            actions.Children.Add(primary);
        }
        Grid.SetColumn(actions, 2);
        grid.Children.Add(actions);
        var group = new AutomationGroup { Child = grid };
        AutomationProperties.SetAutomationId(group, $"setup.row.{row.Provider}");
        AutomationProperties.SetName(group, row.Name);
        return group;
    }

    private FrameworkElement TitleLine(SetupRow row)
    {
        var title = new TextBlock
        {
            Text = row.Title.Length > 0 ? row.Title : row.Name,
            FontSize = 14,
            FontWeight = FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
            Foreground = ToneBrush(row.Tone),
            VerticalAlignment = VerticalAlignment.Center,
        };
        if (row.Tone != "ready") return title;
        var line = new StackPanel { Orientation = Orientation.Horizontal };
        line.Children.Add(new TextBlock
        {
            Text = CheckGlyph,
            FontFamily = (FontFamily)FindResource("Gas.IconFont"),
            FontSize = 14,
            Foreground = _theme.GreenText,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 1, 6, 0),
        });
        line.Children.Add(title);
        return line;
    }

    private Brush ToneBrush(string tone) => tone switch
    {
        "ready" => _theme.GreenText,
        "muted" => _theme.SecondaryText,
        _ => _theme.Text,
    };

    private void Wire(Button button, SetupRow row, SetupButton model)
    {
        AutomationProperties.SetName(button, $"{row.Name}: {model.Label}");
        button.Click += (_, _) => ButtonRequested?.Invoke(row, model.Id);
    }

    private FrameworkElement Spinner()
    {
        var rotation = new RotateTransform();
        var arc = new System.Windows.Shapes.Path
        {
            Width = 20,
            Height = 20,
            Stroke = _theme.Accent,
            StrokeThickness = 2.5,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            Data = Geometry.Parse("M 10,2 A 8,8 0 1 1 2,10"),
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = rotation,
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        var track = new Ellipse { Width = 20, Height = 20, Stroke = _theme.Track, StrokeThickness = 2.5 };
        var spinner = new Grid { Width = 20, Height = 20, Margin = new Thickness(0, 0, 4, 0), HorizontalAlignment = HorizontalAlignment.Right };
        spinner.Children.Add(track);
        spinner.Children.Add(arc);
        AutomationProperties.SetName(spinner, "Working");
        if (!SystemParameters.ClientAreaAnimation) return spinner;
        rotation.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1)) { RepeatBehavior = RepeatBehavior.Forever });
        return spinner;
    }

    private FrameworkElement ProviderIcon(string id, string name)
    {
        var grid = new Grid { Width = 22, Height = 22 };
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
                FontSize = 16,
                FontWeight = FontWeights.SemiBold,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
        }
        return grid;
    }

    private void OnDone(object sender, RoutedEventArgs e) => DoneRequested?.Invoke();
}
