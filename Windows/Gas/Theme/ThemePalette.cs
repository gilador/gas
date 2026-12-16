using System.Windows;
using System.Windows.Media;

namespace Gas.Theme;

public enum ThemeKind
{
    Light,
    Dark,
}

public sealed class ThemePalette
{
    public static readonly ThemePalette Light = new(ThemeKind.Light);
    public static readonly ThemePalette Dark = new(ThemeKind.Dark);

    private ThemePalette(ThemeKind kind)
    {
        Kind = kind;
        var dark = kind == ThemeKind.Dark;
        Background = Solid(dark ? "#2C2C2C" : "#F9F9F9");
        Border = Solid(dark ? "#45FFFFFF" : "#1F000000");
        Text = Solid(dark ? "#FFFFFF" : "#1B1B1B");
        SecondaryText = Solid(dark ? "#C8C8C8" : "#5F5F5F");
        Divider = Solid(dark ? "#1FFFFFFF" : "#14000000");
        Hover = Solid(dark ? "#14FFFFFF" : "#0A000000");
        Pressed = Solid(dark ? "#0AFFFFFF" : "#06000000");
        Link = Solid(dark ? "#60CDFF" : "#005FB8");
        Track = Solid(dark ? "#26FFFFFF" : "#1A000000");
        Overlay = Solid(dark ? "#BF2C2C2C" : "#BFF9F9F9");
        Backdrop = Solid(dark ? "#202020" : "#DCDCDC");
        Green = Solid(dark ? "#30D158" : "#34C759");
        Orange = Solid(dark ? "#FF9F0A" : "#FF9500");
        Red = Solid(dark ? "#FF453A" : "#FF3B30");
        Neutral = Solid(dark ? "#FFFFFF" : "#6E6E73");
        OrangeText = Solid(dark ? "#FF9F0A" : "#C93400");
        RedText = Solid(dark ? "#FF453A" : "#D70015");
        GreenText = Solid(dark ? "#30D158" : "#1E7E34");
        Accent = Solid(dark ? "#0A84FF" : "#007AFF");
        ClaudeTint = Solid("#D97857");
        ShadowColor = Color.FromArgb(dark ? (byte)0x8C : (byte)0x1F, 0, 0, 0);
        WindowBackground = Solid(dark ? "#202020" : "#F3F3F3");
        Card = Solid(dark ? "#2B2B2B" : "#FBFBFB");
        CardBorder = Solid(dark ? "#1A000000" : "#0F000000");
        ControlFill = Solid(dark ? "#0FFFFFFF" : "#B3FFFFFF");
        ControlFillHover = Solid(dark ? "#15FFFFFF" : "#80F9F9F9");
        ControlBorder = Solid(dark ? "#18FFFFFF" : "#29000000");
        OnAccent = Solid("#FFFFFF");
        ToggleOff = Solid(dark ? "#C8C8C8" : "#5F5F5F");
        PanelGlassTint = Solid(dark ? "#661C1C1C" : "#80F3F3F3");
        PanelSolidFill = Solid(dark ? "#E6202020" : "#EBF3F3F3");
        PanelText = Solid(dark ? "#FFFFFF" : "#1B1B1B");
        PanelSecondary = Solid(dark ? "#5DFFFFFF" : "#8C000000");
        PanelTrack = Solid(dark ? "#26FFFFFF" : "#1F000000");
        PanelDivider = Solid(dark ? "#26FFFFFF" : "#1F000000");
        PanelBorder = Solid(dark ? "#33FFFFFF" : "#1F000000");
        PanelTick = Solid(dark ? "#FFFFFF" : "#1B1B1B");
        PanelHandle = Solid(dark ? "#E6FFFFFF" : "#99000000");
        SliderRail = Solid(dark ? "#8BFFFFFF" : "#72000000");
        PanelEdgeLight = Solid(dark ? "#CCFFFFFF" : "#59000000");
        PanelStatusBox = Solid(dark ? "#99000000" : "#CCFFFFFF");
        PanelStatusVeil = Solid(dark ? "#D92A2A2A" : "#D9F7F7F7");
        Yellow = Solid(dark ? "#FFD60A" : "#FFCC00");
        StandIn = Solid(dark ? "#3A4A5C" : "#8FA7BF");
    }

    public ThemeKind Kind { get; }
    public SolidColorBrush Background { get; }
    public SolidColorBrush Border { get; }
    public SolidColorBrush Text { get; }
    public SolidColorBrush SecondaryText { get; }
    public SolidColorBrush Divider { get; }
    public SolidColorBrush Hover { get; }
    public SolidColorBrush Pressed { get; }
    public SolidColorBrush Link { get; }
    public SolidColorBrush Track { get; }
    public SolidColorBrush Overlay { get; }
    public SolidColorBrush Backdrop { get; }
    public SolidColorBrush Green { get; }
    public SolidColorBrush Orange { get; }
    public SolidColorBrush Red { get; }
    public SolidColorBrush Neutral { get; }
    public SolidColorBrush OrangeText { get; }
    public SolidColorBrush RedText { get; }
    public SolidColorBrush GreenText { get; }
    public SolidColorBrush Accent { get; }
    public SolidColorBrush ClaudeTint { get; }
    public Color ShadowColor { get; }
    public SolidColorBrush WindowBackground { get; }
    public SolidColorBrush Card { get; }
    public SolidColorBrush CardBorder { get; }
    public SolidColorBrush ControlFill { get; }
    public SolidColorBrush ControlFillHover { get; }
    public SolidColorBrush ControlBorder { get; }
    public SolidColorBrush OnAccent { get; }
    public SolidColorBrush ToggleOff { get; }
    public SolidColorBrush SliderRail { get; }
    public SolidColorBrush PanelGlassTint { get; }
    public SolidColorBrush PanelSolidFill { get; }
    public SolidColorBrush PanelText { get; }
    public SolidColorBrush PanelSecondary { get; }
    public SolidColorBrush PanelTrack { get; }
    public SolidColorBrush PanelDivider { get; }
    public SolidColorBrush PanelBorder { get; }
    public SolidColorBrush PanelTick { get; }
    public SolidColorBrush PanelHandle { get; }
    public SolidColorBrush PanelEdgeLight { get; }
    public SolidColorBrush PanelStatusBox { get; }
    public SolidColorBrush PanelStatusVeil { get; }
    public SolidColorBrush Yellow { get; }
    public SolidColorBrush StandIn { get; }

    public static ThemePalette For(ThemeKind kind) => kind == ThemeKind.Dark ? Dark : Light;

    public Brush Bar(string palette, double? purpleLevel) => palette switch
    {
        "red" => Red,
        "orange" => Orange,
        "green" => Green,
        "white" => Neutral,
        "purple" => Purple(purpleLevel ?? 0.5),
        _ => Neutral,
    };

    public Brush Severity(string severity) => severity switch
    {
        "critical" => RedText,
        "warning" => OrangeText,
        _ => Text,
    };

    public Brush Tone(string tone) => tone switch
    {
        "error" => RedText,
        "warning" => OrangeText,
        _ => Text,
    };

    public Brush FrontLayer(string severity) => severity switch
    {
        "critical" => Red,
        "warning" => Orange,
        _ => Green,
    };

    public static Brush BackLayer(string severity) => severity switch
    {
        "critical" => Rgb(0.55, 0.13, 0.13),
        "warning" => Rgb(0.62, 0.36, 0.06),
        _ => Rgb(0.13, 0.45, 0.24),
    };

    public static Brush Purple(double level)
    {
        var t = Math.Clamp(level, 0, 1);
        return Freeze(new SolidColorBrush(FromHsb(0.77, 0.3 + 0.6 * t, 0.95 - 0.4 * t)));
    }

    internal static Color FromHsb(double hue, double saturation, double brightness)
    {
        var h = hue * 6;
        var sector = (int)Math.Floor(h) % 6;
        var f = h - Math.Floor(h);
        var p = brightness * (1 - saturation);
        var q = brightness * (1 - f * saturation);
        var t = brightness * (1 - (1 - f) * saturation);
        var (r, g, b) = sector switch
        {
            0 => (brightness, t, p),
            1 => (q, brightness, p),
            2 => (p, brightness, t),
            3 => (p, q, brightness),
            4 => (t, p, brightness),
            _ => (brightness, p, q),
        };
        return Color.FromRgb(ToByte(r), ToByte(g), ToByte(b));
    }

    private static byte ToByte(double value) => (byte)Math.Round(Math.Clamp(value, 0, 1) * 255);

    private static SolidColorBrush Rgb(double r, double g, double b) =>
        Freeze(new SolidColorBrush(Color.FromRgb(ToByte(r), ToByte(g), ToByte(b))));

    private static SolidColorBrush Solid(string hex) =>
        Freeze(new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex)));

    private static T Freeze<T>(T brush) where T : Freezable
    {
        brush.Freeze();
        return brush;
    }
}
