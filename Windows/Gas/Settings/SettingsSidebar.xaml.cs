using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Gas.Theme;

namespace Gas.Settings;

public partial class SettingsSidebar : UserControl
{
    private bool _syncing;

    public SettingsSidebar()
    {
        InitializeComponent();
        ThemeResources.Apply(Resources, ThemePalette.Light);
        foreach (var section in SettingsSections.All)
        {
            var content = new StackPanel { Orientation = Orientation.Horizontal };
            content.Children.Add(new TextBlock
            {
                Text = section.Glyph,
                FontFamily = (FontFamily)FindResource("Gas.IconFont"),
                FontSize = 16,
                VerticalAlignment = VerticalAlignment.Center,
            });
            content.Children.Add(new TextBlock { Text = section.Name, Margin = new Thickness(12, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center });
            var item = new ListBoxItem { Content = content };
            AutomationProperties.SetAutomationId(item, $"settings.sidebar.{section.Id}");
            AutomationProperties.SetName(item, section.Name);
            item.PreviewMouseLeftButtonDown += OnItemPressed;
            Items.Items.Add(item);
        }
        Items.SelectionChanged += OnSelectionChanged;
    }

    public event Action<int>? Activated;

    public int Highlighted
    {
        get => Items.SelectedIndex;
        set
        {
            if (Items.SelectedIndex == value) return;
            _syncing = true;
            try
            {
                Items.SelectedIndex = value;
            }
            finally
            {
                _syncing = false;
            }
            // Arrow keys move from the focused item, so focus follows the highlight while the list has it.
            if (Items.IsKeyboardFocusWithin && Items.ItemContainerGenerator.ContainerFromIndex(value) is ListBoxItem item) item.Focus();
        }
    }

    public void ApplyTheme(ThemePalette theme) => ThemeResources.Apply(Resources, theme);

    private void OnSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing || Items.SelectedIndex < 0) return;
        Activated?.Invoke(Items.SelectedIndex);
    }

    private void OnItemPressed(object sender, MouseButtonEventArgs e)
    {
        if (sender is ListBoxItem { IsSelected: true } item) Activated?.Invoke(Items.ItemContainerGenerator.IndexFromContainer(item));
    }
}
