using System.Windows.Media;
using System.Windows.Media.Imaging;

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
            _ => null,
        };
        ImageSource? image = null;
        if (file is not null)
        {
            try
            {
                var bitmap = new BitmapImage();
                bitmap.BeginInit();
                bitmap.UriSource = new Uri($"pack://application:,,,/Gas;component/Assets/{file}", UriKind.Absolute);
                bitmap.CacheOption = BitmapCacheOption.OnLoad;
                bitmap.EndInit();
                bitmap.Freeze();
                image = bitmap;
            }
            catch (Exception error) when (error is IOException or UriFormatException or NotSupportedException or InvalidOperationException)
            {
                image = null;
            }
        }
        return image;
    }

    public static string Glyph(string providerId, string name) => providerId switch
    {
        "xai" => "✕",
        _ => name.Length > 0 ? name[..1] : "?",
    };
}
