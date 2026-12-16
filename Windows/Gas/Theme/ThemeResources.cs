using System.Windows;

namespace Gas.Theme;

public static class ThemeResources
{
    public static void Apply(ResourceDictionary resources, ThemePalette theme)
    {
        resources["Gas.Background"] = theme.WindowBackground;
        resources["Gas.Card"] = theme.Card;
        resources["Gas.CardBorder"] = theme.CardBorder;
        resources["Gas.Text"] = theme.Text;
        resources["Gas.SecondaryText"] = theme.SecondaryText;
        resources["Gas.Divider"] = theme.Divider;
        resources["Gas.Hover"] = theme.Hover;
        resources["Gas.Pressed"] = theme.Pressed;
        resources["Gas.Link"] = theme.Link;
        resources["Gas.Track"] = theme.Track;
        resources["Gas.Accent"] = theme.Accent;
        resources["Gas.OnAccent"] = theme.OnAccent;
        resources["Gas.ControlFill"] = theme.ControlFill;
        resources["Gas.ControlFillHover"] = theme.ControlFillHover;
        resources["Gas.ControlBorder"] = theme.ControlBorder;
        resources["Gas.ToggleOff"] = theme.ToggleOff;
        resources["Gas.SliderRail"] = theme.SliderRail;
        resources["Gas.ScrollThumb"] = theme.SecondaryText;
        resources["Gas.Warning"] = theme.OrangeText;
    }
}
