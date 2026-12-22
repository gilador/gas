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
        Overlay = new Canvas { IsHitTestVisible = false, ClipToBounds = true };
        SetColumn(Scroll, 1);
        SetColumn(Overlay, 1);
        Children.Add(Sidebar);
        Children.Add(Scroll);
        Children.Add(Overlay);
        Navigator = new SectionNavigator(Scroll, View, Sidebar);
        Hearts = new HeartBurst(Overlay);
        ApplyTheme(theme);
    }

    public SettingsView View { get; }

    public SettingsSidebar Sidebar { get; }

    public ThemedScrollViewer Scroll { get; }

    public SectionNavigator Navigator { get; }

    public Canvas Overlay { get; }

    public HeartBurst Hearts { get; }

    public void ApplyTheme(ThemePalette theme)
    {
        Scroll.ApplyTheme(theme);
        View.ApplyTheme(theme);
        Sidebar.ApplyTheme(theme);
    }

    public void ShowAbout(bool hearts) => Navigator.Go(SettingsSections.About, hearts ? BurstFromStar : null);

    private void BurstFromStar()
    {
        UpdateLayout();
        var star = View.StarButton;
        Hearts.Play(star.TranslatePoint(new Point(star.ActualWidth / 2, star.ActualHeight / 2), Overlay));
    }
}
