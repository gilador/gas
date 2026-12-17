using System.Windows;
using System.Windows.Media;

namespace Gas.Theme;

public static class PumpGeometry
{
    public static Geometry Unit { get; } = Build();

    private static Geometry Build()
    {
        var body = new RectangleGeometry(new Rect(1.2, 1, 5, 8.2), 0.8, 0.8);
        var window = new RectangleGeometry(new Rect(2.2, 2.1, 3, 2.4), 0.3, 0.3);
        var shell = new CombinedGeometry(GeometryCombineMode.Exclude, body, window);
        var foot = new RectangleGeometry(new Rect(0.4, 8.6, 6.6, 1.4), 0.3, 0.3);
        var hose = Geometry.Parse("M 6.2,3.6 L 8.1,4.6 L 8.1,7.9 Q 8.1,8.8 8.8,8.8 Q 9.5,8.8 9.5,7.9 L 9.5,3.2 L 8.4,1.9");
        var hoseOutline = hose.GetWidenedPathGeometry(new Pen(Brushes.Black, 1.0)
        {
            StartLineCap = PenLineCap.Round,
            EndLineCap = PenLineCap.Round,
            LineJoin = PenLineJoin.Round,
        });
        var group = new GeometryGroup { FillRule = FillRule.Nonzero };
        group.Children.Add(shell);
        group.Children.Add(foot);
        group.Children.Add(hoseOutline);
        var result = group.GetFlattenedPathGeometry();
        result.Freeze();
        return result;
    }
}
