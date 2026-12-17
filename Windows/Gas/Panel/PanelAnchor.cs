using System.Windows;

namespace Gas.Panel;

public sealed class PanelAnchor
{
    private Point? _topRightPx;

    public Point? OriginPx { get; private set; }

    public Point Start(Point? savedPx, Size sizePx, IReadOnlyList<ScreenArea> screens, Rect? decorationDip)
    {
        Set(PanelPlacement.Place(savedPx, sizePx, screens), sizePx);
        return Shown(sizePx, screens, decorationDip);
    }

    public Point Shown(Size sizePx, IReadOnlyList<ScreenArea> screens, Rect? decorationDip) =>
        PanelPlacement.Place(OriginPx, sizePx, screens, decorationDip);

    public bool Resized(Size sizePx, IReadOnlyList<ScreenArea> screens)
    {
        if (_topRightPx is not { } topRight) return false;
        var origin = PanelPlacement.KeepTopRight(topRight, sizePx, screens);
        var moved = origin != OriginPx;
        Set(origin, sizePx);
        return moved;
    }

    public void Rescreened(Size sizePx, IReadOnlyList<ScreenArea> screens) =>
        Set(PanelPlacement.Place(OriginPx, sizePx, screens), sizePx);

    public void Dragged(Point originPx, Size sizePx) => Set(originPx, sizePx);

    private void Set(Point originPx, Size sizePx)
    {
        OriginPx = originPx;
        _topRightPx = new Point(originPx.X + sizePx.Width, originPx.Y);
    }
}
