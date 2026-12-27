using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Gas.Core;
using Gas.Theme;
using Path = System.Windows.Shapes.Path;

namespace Gas.Panel;

public enum SeasonalTheme
{
    None,
    Christmas,
    NewYear,
}

public static class SeasonalThemes
{
    public static SeasonalTheme Parse(string? value) => value switch
    {
        "christmas" => SeasonalTheme.Christmas,
        "newYear" => SeasonalTheme.NewYear,
        _ => SeasonalTheme.None,
    };
}

public static class HolidayLayout
{
    public const double HatScale = 1.04;
    public const double PartyHatScale = 0.92;
    public const double LayoutScale = 0.8;
    public const double Tilt = -20;
    public static readonly Point BrimCenter = new(5, 1);
    public static readonly (Point Center, double Size, double Delay)[] Sparkles =
    [
        (new Point(22, -24), 7.5, 0),
        (new Point(27, -8), 5.5, 0.9),
        (new Point(-11, 12), 6, 1.7),
    ];
    public const double TwinkleSeconds = 2.6;
    public const double DimmestOpacity = 0.2;
    public const double DotClearance = 1;
    public static readonly Rect FullArea = new(-17, -29, 53, 48);
    public const double FrameMilliseconds = 200;

    public static double Scale(bool horizontal) => LayoutScale;

    public static Rect Area(bool horizontal)
    {
        var scale = Scale(horizontal);
        return new Rect(FullArea.X * scale, FullArea.Y * scale, FullArea.Width * scale, FullArea.Height * scale);
    }

    public static Rect WindowRectPx(Rect panelPx, double dpiScale, bool horizontal)
    {
        var offset = PanelPlacement.ToPx(Area(horizontal), dpiScale);
        return new Rect(panelPx.X + offset.X, panelPx.Y + offset.Y, offset.Width, offset.Height);
    }
}

public enum HolidayPieceKind
{
    Hat,
    Sparkle,
    Confetti,
}

public sealed record HolidayPiece(HolidayPieceKind Kind, Geometry Geometry, Brush Fill, Pen? Outline, int Twinkle = -1)
{
    public Geometry Footprint => Outline is null
        ? Geometry
        : Geometry.Combine(Geometry, Geometry.GetWidenedPathGeometry(Outline), GeometryCombineMode.Union, null);
}

public static class HolidayArt
{
    private static readonly Color Gold = Color.FromRgb(0xFF, 0xC8, 0x3D);
    private static readonly Color GoldEdge = Color.FromRgb(0xB7, 0x7A, 0x0B);
    private static readonly Color Pink = Color.FromRgb(0xFF, 0x5C, 0xA8);
    private static readonly Color Teal = Color.FromRgb(0x2E, 0xD3, 0xC5);

    public static IReadOnlyList<HolidayPiece> Pieces(PanelModel model, ThemeKind kind = ThemeKind.Dark) => model.Seasonal switch
    {
        SeasonalTheme.Christmas => Santa(model.Horizontal, kind),
        SeasonalTheme.NewYear => Party(model.Horizontal),
        _ => [],
    };

    private static IReadOnlyList<HolidayPiece> Santa(bool horizontal, ThemeKind kind)
    {
        var hat = HatTransform(horizontal, 1);
        var redEdge = Pen(Color.FromRgb(0x6E, 0x0A, 0x0A), 0.55);
        var furEdge = Pen(kind == ThemeKind.Dark ? Color.FromArgb(0x55, 0, 0, 0) : Color.FromArgb(0x70, 0x60, 0x60, 0x60), 0.5);
        var body = Geometry.Parse("M -12,-2.5 C -12,-10.5 -8,-17 -1,-18.5 C 6,-20 11.3,-16 13.4,-10.3 L 10.4,-9.1 C 9.1,-11.8 7.2,-12.6 5.7,-11.8 C 7.4,-8.6 9,-5.3 11.5,-2.5 Z");
        var shade = Geometry.Parse("M -12,-2.5 C -12,-10.5 -8,-17 -1,-18.5 C -5,-14 -6.5,-8.5 -6.5,-2.5 Z");
        var glint = Geometry.Parse("M -4.8,-15.6 C -2.4,-17.4 1.4,-17.4 3.8,-15.6 C 1,-16.3 -1.9,-16.3 -4.8,-15.6 Z");
        var fur = new RectangleGeometry(new Rect(-14, -3, 28, 6), 3, 3);
        var pom = new EllipseGeometry(new Point(12.8, -8.9), 3.3, 3.3);
        var place = LayoutScale(horizontal);
        return
        [
            Piece(HolidayPieceKind.Hat, body, Vertical(Color.FromRgb(0xEE, 0x3B, 0x3B), Color.FromRgb(0xC4, 0x16, 0x1C)), redEdge, hat),
            Piece(HolidayPieceKind.Hat, shade, new SolidColorBrush(Color.FromArgb(0x48, 0x5A, 0x00, 0x00)), null, hat),
            Piece(HolidayPieceKind.Hat, glint, new SolidColorBrush(Color.FromArgb(0x80, 0xFF, 0xFF, 0xFF)), null, hat),
            Piece(HolidayPieceKind.Hat, fur, Vertical(Colors.White, Color.FromRgb(0xE2, 0xE4, 0xEA)), furEdge, hat),
            Piece(HolidayPieceKind.Hat, pom, Radial(Colors.White, Color.FromRgb(0xDD, 0xE0, 0xE8)), furEdge, hat),
            Sparkle(0, Gold, GoldEdge, place),
            Sparkle(1, Gold, GoldEdge, place),
            Sparkle(2, Gold, GoldEdge, place),
        ];
    }

    private static IReadOnlyList<HolidayPiece> Party(bool horizontal)
    {
        var hat = HatTransform(horizontal, HolidayLayout.PartyHatScale);
        var edge = Pen(Color.FromRgb(0x3A, 0x1A, 0x6E), 0.55);
        var cone = Geometry.Parse("M -10,-0.5 L -0.8,-22 C -0.4,-22.8 0.4,-22.8 0.8,-22 L 10,-0.5 Q 0,3 -10,-0.5 Z");
        var stripes = new GeometryGroup();
        foreach (var y in new[] { -8.5, -15.5 })
        {
            stripes.Children.Add(Geometry.Parse(FormattableString.Invariant($"M -12,{y + 3.2} L 12,{y - 1.8} L 12,{y - 4.6} L -12,{y + 0.4} Z")));
        }
        stripes.Children.Add(Geometry.Parse("M -12,-3.6 Q 0,-0.4 12,-3.6 L 12,6 L -12,6 Z"));
        var gold = Geometry.Combine(cone, stripes, GeometryCombineMode.Intersect, null);
        var shade = Geometry.Combine(cone, Geometry.Parse("M 2.5,-30 L 14,-30 L 14,4 L 4.5,4 Z"), GeometryCombineMode.Intersect, null);
        var pom = new EllipseGeometry(new Point(0, -23.6), 3.3, 3.3);
        var place = LayoutScale(horizontal);
        return
        [
            Piece(HolidayPieceKind.Hat, cone, Vertical(Color.FromRgb(0x9B, 0x5C, 0xF0), Color.FromRgb(0x6B, 0x2F, 0xC4)), edge, hat),
            Piece(HolidayPieceKind.Hat, gold, Vertical(Color.FromRgb(0xFF, 0xD8, 0x5C), Color.FromRgb(0xF2, 0xAE, 0x1C)), null, hat),
            Piece(HolidayPieceKind.Hat, shade, new SolidColorBrush(Color.FromArgb(0x40, 0x20, 0x00, 0x40)), null, hat),
            Piece(HolidayPieceKind.Hat, pom, Radial(Color.FromRgb(0xFF, 0x9C, 0xCB), Pink), Pen(Color.FromRgb(0xA8, 0x1E, 0x62), 0.5), hat),
            Sparkle(0, Gold, GoldEdge, place),
            Sparkle(1, Pink, Color.FromRgb(0xA8, 0x1E, 0x62), place),
            Sparkle(2, Teal, Color.FromRgb(0x0F, 0x7A, 0x72), place),
            Confetti(new Point(-13, -5), 1.1, Pink, place),
            Confetti(new Point(13, -24), 1.0, Teal, place),
            Confetti(new Point(31, -16), 1.1, Gold, place),
            Confetti(new Point(-4, 15), 1.0, Pink, place),
            Confetti(new Point(33, -1.5), 0.9, Teal, place),
        ];
    }

    private static Transform HatTransform(bool horizontal, double size)
    {
        var group = new TransformGroup();
        group.Children.Add(new ScaleTransform(HolidayLayout.HatScale * size, HolidayLayout.HatScale * size));
        group.Children.Add(new RotateTransform(HolidayLayout.Tilt));
        group.Children.Add(new TranslateTransform(HolidayLayout.BrimCenter.X, HolidayLayout.BrimCenter.Y));
        group.Children.Add(LayoutScale(horizontal));
        group.Freeze();
        return group;
    }

    private static Transform LayoutScale(bool horizontal)
    {
        var scale = HolidayLayout.Scale(horizontal);
        var transform = new ScaleTransform(scale, scale);
        transform.Freeze();
        return transform;
    }

    private static HolidayPiece Piece(HolidayPieceKind kind, Geometry local, Brush fill, Pen? outline, Transform transform, int twinkle = -1)
    {
        var geometry = local.CloneCurrentValue();
        geometry.Transform = transform;
        var flat = geometry.GetFlattenedPathGeometry(0.02, ToleranceType.Absolute);
        flat.Freeze();
        if (fill.CanFreeze) fill.Freeze();
        return new HolidayPiece(kind, flat, fill, outline, twinkle);
    }

    private static HolidayPiece Sparkle(int index, Color fill, Color edge, Transform scale)
    {
        var (center, size, _) = HolidayLayout.Sparkles[index];
        var r = size / 2;
        var w = r * 0.26;
        var star = Geometry.Parse(FormattableString.Invariant(
            $"M 0,{-r} Q {w},{-w} {r},0 Q {w},{w} 0,{r} Q {-w},{w} {-r},0 Q {-w},{-w} 0,{-r} Z"));
        var group = new TransformGroup();
        group.Children.Add(new TranslateTransform(center.X, center.Y));
        group.Children.Add(scale);
        return Piece(HolidayPieceKind.Sparkle, star, new SolidColorBrush(fill), Pen(Color.FromArgb(0xC0, edge.R, edge.G, edge.B), 0.45), group, index);
    }

    private static HolidayPiece Confetti(Point center, double radius, Color fill, Transform scale) =>
        Piece(HolidayPieceKind.Confetti, new EllipseGeometry(center, radius, radius), new SolidColorBrush(fill), null, scale);

    private static Pen Pen(Color color, double thickness)
    {
        var pen = new Pen(new SolidColorBrush(color), thickness) { LineJoin = PenLineJoin.Round };
        pen.Freeze();
        return pen;
    }

    private static Brush Vertical(Color top, Color bottom) => new LinearGradientBrush(top, bottom, 90);

    private static Brush Radial(Color center, Color edge) => new RadialGradientBrush(center, edge)
    {
        GradientOrigin = new Point(0.35, 0.3),
        Center = new Point(0.4, 0.4),
    };
}

public sealed class HolidayView : Canvas
{
    private readonly List<(Path Path, int Index)> _sparkles = new();

    public HolidayView()
    {
        IsHitTestVisible = false;
        ClipToBounds = false;
    }

    public bool HasSparkles => _sparkles.Count > 0;

    public void Show(PanelModel model, ThemeKind kind)
    {
        Children.Clear();
        _sparkles.Clear();
        var area = HolidayLayout.Area(model.Horizontal);
        Width = area.Width;
        Height = area.Height;
        Opacity = model.ContentOpacity;
        var offset = new TranslateTransform(-area.X, -area.Y);
        offset.Freeze();
        var still = new Canvas { Width = area.Width, Height = area.Height, IsHitTestVisible = false };
        Children.Add(still);
        var hat = Rect.Empty;
        foreach (var piece in HolidayArt.Pieces(model, kind))
        {
            if (piece.Kind == HolidayPieceKind.Hat) hat.Union(piece.Geometry.Bounds);
            var geometry = piece.Geometry.CloneCurrentValue();
            geometry.Transform = offset;
            var path = new Path
            {
                Data = geometry,
                Fill = piece.Fill,
                Stroke = piece.Outline?.Brush,
                StrokeThickness = piece.Outline?.Thickness ?? 0,
                StrokeLineJoin = PenLineJoin.Round,
                IsHitTestVisible = false,
            };
            if (piece.Twinkle < 0)
            {
                still.Children.Add(path);
                continue;
            }
            _sparkles.Add((path, piece.Twinkle));
            Children.Add(path);
        }
        if (hat.IsEmpty) return;
        // Shapes are not in the UI Automation tree, so this marks where the hat is.
        var mark = new AutomationGroup { Width = hat.Width, Height = hat.Height, IsHitTestVisible = false };
        AutomationProperties.SetAutomationId(mark, "panel.holiday");
        SetLeft(mark, hat.X - area.X);
        SetTop(mark, hat.Y - area.Y);
        still.Children.Add(mark);
    }

    public static double SparkleOpacity(int index, double seconds)
    {
        var phase = 2 * Math.PI * (seconds - HolidayLayout.Sparkles[index].Delay) / HolidayLayout.TwinkleSeconds;
        var level = 0.5 + 0.5 * Math.Cos(phase);
        return HolidayLayout.DimmestOpacity + (1 - HolidayLayout.DimmestOpacity) * level;
    }

    public void Twinkle(double seconds)
    {
        foreach (var (path, index) in _sparkles) path.Opacity = SparkleOpacity(index, seconds);
    }

    public void Still()
    {
        foreach (var (path, _) in _sparkles) path.Opacity = 1;
    }
}
