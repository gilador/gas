using System.Windows;
using System.Windows.Controls;

namespace Gas.Theme;

public sealed class ThemedScrollViewer : ScrollViewer
{
    public ThemedScrollViewer(ThemePalette theme)
    {
        Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("/Gas;component/Theme/Controls.xaml", UriKind.Relative) });
        Style = (Style)Resources["Gas.ScrollViewer"];
        ApplyTheme(theme);
    }

    public void ApplyTheme(ThemePalette theme) => ThemeResources.Apply(Resources, theme);
}
