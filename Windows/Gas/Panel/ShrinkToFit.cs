using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Gas.Panel;

public sealed class ShrinkToFit : Decorator
{
    public double MinScale { get; init; } = 0.7;

    public double Scale { get; private set; } = 1;

    protected override Size MeasureOverride(Size constraint)
    {
        if (Child is null) return default;
        Child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var natural = Child.DesiredSize;
        Scale = natural.Width > constraint.Width && natural.Width > 0
            ? Math.Max(MinScale, constraint.Width / natural.Width)
            : 1;
        return new Size(Math.Min(natural.Width * Scale, constraint.Width), natural.Height);
    }

    protected override Size ArrangeOverride(Size arrangeSize)
    {
        if (Child is null) return arrangeSize;
        var natural = Child.DesiredSize;
        Child.Arrange(new Rect(natural));
        var x = (arrangeSize.Width - natural.Width * Scale) / 2;
        var y = (arrangeSize.Height - natural.Height * Scale) / 2;
        Child.RenderTransform = new MatrixTransform(Scale, 0, 0, Scale, x, y);
        ClipToBounds = natural.Width * Scale > arrangeSize.Width + 0.5;
        return arrangeSize;
    }
}
