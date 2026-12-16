using System.Windows;

namespace Gas.Popup;

public enum TaskbarEdge
{
    Left,
    Top,
    Right,
    Bottom,
}

public static class PopupPlacement
{
    public static Point Place(Point? anchor, Rect workArea, TaskbarEdge edge, Size popup)
    {
        var x = workArea.Right - popup.Width;
        var y = workArea.Bottom - popup.Height;
        if (anchor is { } point)
        {
            switch (edge)
            {
                case TaskbarEdge.Bottom:
                    x = point.X - popup.Width / 2;
                    y = workArea.Bottom - popup.Height;
                    break;
                case TaskbarEdge.Top:
                    x = point.X - popup.Width / 2;
                    y = workArea.Top;
                    break;
                case TaskbarEdge.Left:
                    x = workArea.Left;
                    y = point.Y - popup.Height / 2;
                    break;
                case TaskbarEdge.Right:
                    x = workArea.Right - popup.Width;
                    y = point.Y - popup.Height / 2;
                    break;
            }
        }
        else if (edge == TaskbarEdge.Top)
        {
            y = workArea.Top;
        }
        else if (edge == TaskbarEdge.Left)
        {
            x = workArea.Left;
        }
        x = Math.Max(workArea.Left, Math.Min(x, workArea.Right - popup.Width));
        y = Math.Max(workArea.Top, Math.Min(y, workArea.Bottom - popup.Height));
        return new Point(Math.Round(x), Math.Round(y));
    }

    public static Point Beside(Rect anchorPx, bool below, Rect workArea, Size popup, double gap)
    {
        double x;
        double y;
        if (below)
        {
            x = anchorPx.Left + anchorPx.Width / 2 - popup.Width / 2;
            y = anchorPx.Bottom + gap;
            if (y + popup.Height > workArea.Bottom) y = anchorPx.Top - gap - popup.Height;
        }
        else
        {
            x = anchorPx.Left - gap - popup.Width;
            if (x < workArea.Left) x = anchorPx.Right + gap;
            y = anchorPx.Top + anchorPx.Height / 2 - popup.Height / 2;
        }
        x = Math.Max(workArea.Left, Math.Min(x, workArea.Right - popup.Width));
        y = Math.Max(workArea.Top, Math.Min(y, workArea.Bottom - popup.Height));
        return new Point(Math.Round(x), Math.Round(y));
    }
}
