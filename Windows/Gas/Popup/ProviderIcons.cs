using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Xml;
using System.Xml.Linq;

namespace Gas.Popup;

public static class ProviderIcons
{
    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, ImageSource?> Masks = new();

    public static ImageSource? Mask(string providerId) => Masks.GetOrAdd(providerId, Load);

    private static ImageSource? Load(string providerId)
    {
        var file = providerId switch
        {
            "claude" => "claude.png",
            "openai" => "openai.png",
            "gemini" => "gemini.svg",
            _ => null,
        };
        ImageSource? image = null;
        if (file is not null)
        {
            try
            {
                image = file.EndsWith(".svg", StringComparison.Ordinal) ? Vector(file) : Bitmap(file);
            }
            catch (Exception error) when (error is IOException or FormatException or NotSupportedException or InvalidOperationException or ArgumentException or XmlException)
            {
                image = null;
            }
        }
        return image;
    }

    private static ImageSource Bitmap(string file)
    {
        var bitmap = new BitmapImage();
        bitmap.BeginInit();
        bitmap.UriSource = new Uri($"pack://application:,,,/Gas;component/Assets/{file}", UriKind.Absolute);
        bitmap.CacheOption = BitmapCacheOption.OnLoad;
        bitmap.EndInit();
        bitmap.Freeze();
        return bitmap;
    }

    private static ImageSource Vector(string file)
    {
        // A relative URI loads even before anything has registered the pack scheme.
        var resource = Application.GetResourceStream(new Uri($"/Gas;component/Assets/{file}", UriKind.Relative))
            ?? throw new IOException(file);
        using var stream = resource.Stream;
        var svg = XDocument.Load(stream).Root ?? throw new FormatException(file);
        var viewBox = Rect.Parse((string?)svg.Attribute("viewBox") ?? throw new FormatException(file));
        var paths = svg.Descendants().Where(element => element.Name.LocalName == "path").ToList();
        if (paths.Count == 0) throw new FormatException(file);
        var drawing = new DrawingGroup();
        // The transparent box keeps the padding of the viewBox around the paths.
        drawing.Children.Add(new GeometryDrawing(Brushes.Transparent, null, new RectangleGeometry(viewBox)));
        foreach (var path in paths)
        {
            var rule = (string?)path.Attribute("fill-rule") == "evenodd" ? "F0 " : "F1 ";
            var data = (string?)path.Attribute("d") ?? throw new FormatException(file);
            drawing.Children.Add(new GeometryDrawing(Brushes.Black, null, Geometry.Parse(rule + data)));
        }
        var image = new DrawingImage(drawing);
        image.Freeze();
        return image;
    }

    public static string Glyph(string providerId, string name) => providerId switch
    {
        "xai" => "✕",
        "gemini" => "✦",
        _ => name.Length > 0 ? name[..1] : "?",
    };
}
