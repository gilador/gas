using System.Windows;
using System.Windows.Controls;
using Gas.Theme;

namespace Gas.Settings;

public sealed class SettingsPage : Grid
{
    public const double SidebarWidth = 200;

    public SettingsPage(ThemePalette theme)
    {
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(SidebarWidth) });
        ColumnDefinitions.Add(new ColumnDefinition());
        View = new SettingsView();
        Sidebar = new SettingsSidebar();
        Scroll = new ThemedScrollViewer(theme) { Content = View };
        SetColumn(Scroll, 1);
        Children.Add(Sidebar);
        Children.Add(Scroll);
        Navigator = new SectionNavigator(Scroll, View, Sidebar);
        ApplyTheme(theme);
    }

    public SettingsView View { get; }

    public SettingsSidebar Sidebar { get; }

    public ThemedScrollViewer Scroll { get; }

    public SectionNavigator Navigator { get; }

    public void ApplyTheme(ThemePalette theme)
    {
        Scroll.ApplyTheme(theme);
        View.ApplyTheme(theme);
        Sidebar.ApplyTheme(theme);
    }
}
