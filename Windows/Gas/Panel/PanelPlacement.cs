using System.Windows;

namespace Gas.Panel;

public readonly record struct ScreenArea(Rect WorkAreaPx, double Scale, bool Primary);

public static class PanelPlacement
{
    public const double DefaultMarginDip = 20;

    public static Point Place(Point? savedPx, Size sizePx, IReadOnlyList<ScreenArea> screens, Rect? decorationDip = null)
    {
        if (screens.Count == 0) return savedPx ?? new Point(0, 0);
        if (savedPx is not { } saved) return Default(sizePx, screens, decorationDip);
        var rect = new Rect(saved, sizePx);
        var best = screens
            .Select(screen => (Screen: screen, Overlap: Overlap(rect, screen.WorkAreaPx)))
            .Where(entry => entry.Overlap > 0)
            .OrderByDescending(entry => entry.Overlap)
            .Select(entry => (ScreenArea?)entry.Screen)
            .FirstOrDefault();
        var target = best ?? Nearest(rect, screens);
        return Fit(saved, sizePx, target.WorkAreaPx, Reach(decorationDip, target.Scale));
    }

    public static Point Default(Size sizePx, IReadOnlyList<ScreenArea> screens, Rect? decorationDip = null)
    {
        var primary = screens.FirstOrDefault(screen => screen.Primary);
        if (primary.WorkAreaPx.IsEmpty || primary.Scale == 0) primary = screens[0];
        var area = primary.WorkAreaPx;
        var margin = DefaultMarginDip * primary.Scale;
        return Fit(new Point(area.Right - sizePx.Width - margin, area.Top + margin), sizePx, area, Reach(decorationDip, primary.Scale));
    }

    public static Point KeepTopRight(Point topRightPx, Size sizePx, IReadOnlyList<ScreenArea> screens) =>
        Place(new Point(topRightPx.X - sizePx.Width, topRightPx.Y), sizePx, screens);

    public static Point Fit(Point originPx, Size sizePx, Rect areaPx, Rect? decorationPx = null)
    {
        var reach = Rect.Union(new Rect(sizePx), decorationPx ?? Rect.Empty);
        var x = Math.Max(areaPx.Left - reach.Left, Math.Min(originPx.X, areaPx.Right - reach.Right));
        var y = Math.Max(areaPx.Top - reach.Top, Math.Min(originPx.Y, areaPx.Bottom - reach.Bottom));
        return new Point(Math.Round(x), Math.Round(y));
    }

    public static Rect ToPx(Rect dip, double scale) =>
        new(Math.Round(dip.X * scale), Math.Round(dip.Y * scale), Math.Round(dip.Width * scale), Math.Round(dip.Height * scale));

    private static Rect? Reach(Rect? decorationDip, double scale) =>
        decorationDip is { } dip ? ToPx(dip, scale) : null;

    private static double Overlap(Rect a, Rect b)
    {
        var both = Rect.Intersect(a, b);
        return both.IsEmpty ? 0 : both.Width * both.Height;
    }

    private static ScreenArea Nearest(Rect rect, IReadOnlyList<ScreenArea> screens)
    {
        var center = new Point(rect.X + rect.Width / 2, rect.Y + rect.Height / 2);
        return screens.OrderBy(screen => Distance(center, screen.WorkAreaPx)).First();
    }

    private static double Distance(Point point, Rect area)
    {
        var dx = Math.Max(Math.Max(area.Left - point.X, 0), point.X - area.Right);
        var dy = Math.Max(Math.Max(area.Top - point.Y, 0), point.Y - area.Bottom);
        return dx * dx + dy * dy;
    }
}
