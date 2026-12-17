using System.Globalization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Gas.Theme;

namespace Gas.Tray;

public static class TrayIconRenderer
{
    private const double MaxSqueeze = 0.78;

    private static readonly Typeface DigitFace = new(
        new FontFamily("Segoe UI Variable Display, Segoe UI"),
        FontStyles.Normal,
        FontWeights.Bold,
        FontStretches.Normal);

    public static BitmapSource Render(TrayIconKey key)
    {
        var size = key.Size;
        var visual = new DrawingVisual();
        using (var context = visual.RenderOpen())
        {
            Draw(context, key.Content, size, key.Taskbar);
        }
        var bitmap = new RenderTargetBitmap(size, size, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        bitmap.Freeze();
        return bitmap;
    }

    public static void Draw(DrawingContext context, TrayContent content, int size, ThemeKind taskbar)
    {
        var marked = content.LowFuel || content.Dot;
        var markBand = marked ? Math.Round(size * 0.34) : 0;
        var top = markBand;
        var areaHeight = size - markBand;

        var text = string.IsNullOrEmpty(content.Text) ? "–" : content.Text;
        var reference = new string('0', Math.Max(2, text.Length));
        var referenceInk = Ink(reference);
        var textInk = Ink(text);

        var scaleY = Math.Min(areaHeight * (marked ? 1.0 : 0.78) / referenceInk.Height, size / referenceInk.Width / MaxSqueeze);
        scaleY = Math.Floor(referenceInk.Height * scaleY) / referenceInk.Height;
        var scaleX = Math.Min(scaleY, size / Math.Max(textInk.Width, referenceInk.Width));

        var inkHeight = referenceInk.Height * scaleY;
        var inkTop = marked ? size - inkHeight : Math.Round(top + (areaHeight - inkHeight) / 2);
        var inkWidth = textInk.Width * scaleX;
        var inkLeft = (size - inkWidth) / 2;

        var geometry = TextGeometry(text);
        var transform = new TransformGroup();
        transform.Children.Add(new TranslateTransform(-textInk.X, -referenceInk.Y));
        transform.Children.Add(new ScaleTransform(scaleX, scaleY));
        transform.Children.Add(new TranslateTransform(inkLeft, inkTop));
        geometry.Transform = transform;
        context.DrawGeometry(DigitBrush(content.Severity, taskbar), null, geometry);

        if (content.LowFuel)
        {
            var pump = PumpGeometry.Unit.Clone();
            var scale = markBand / 10.0;
            pump.Transform = new ScaleTransform(scale, scale);
            context.DrawGeometry(taskbar == ThemeKind.Dark ? ThemePalette.Dark.Orange : ThemePalette.Light.OrangeText, null, pump);
        }
        if (content.Dot)
        {
            var radius = Math.Max(1.5, markBand * 0.36);
            var accent = taskbar == ThemeKind.Dark ? ThemePalette.Dark.Accent : ThemePalette.Light.Accent;
            context.DrawEllipse(accent, null, new Point(size - radius - 0.5, radius + 0.5), radius, radius);
        }
    }

    public static Brush DigitBrush(string severity, ThemeKind taskbar)
    {
        var palette = taskbar == ThemeKind.Dark ? ThemePalette.Dark : ThemePalette.Light;
        return severity switch
        {
            "critical" => palette.RedText,
            "warning" => palette.OrangeText,
            _ => palette.Text,
        };
    }

    private static Geometry TextGeometry(string text) =>
        new FormattedText(text, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, DigitFace, 100, Brushes.Black, 1.0)
            .BuildGeometry(new Point(0, 0)).Clone();

    private static Rect Ink(string text)
    {
        var bounds = TextGeometry(text).Bounds;
        return bounds.IsEmpty ? new Rect(0, 0, 1, 1) : bounds;
    }
}
