using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Gas.Tray;

public sealed class NativeIcon : IDisposable
{
    private IntPtr _handle;

    private NativeIcon(IntPtr handle)
    {
        _handle = handle;
        Icon = System.Drawing.Icon.FromHandle(handle);
    }

    public System.Drawing.Icon Icon { get; }

    public static NativeIcon Create(BitmapSource source)
    {
        var bgra = new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0);
        var width = bgra.PixelWidth;
        var height = bgra.PixelHeight;
        var stride = width * 4;
        var pixels = new byte[stride * height];
        bgra.CopyPixels(pixels, stride, 0);

        var color = CreateBitmap(width, height, 1, 32, pixels);
        var mask = CreateBitmap(width, height, 1, 1, new byte[((width + 15) / 16) * 2 * height]);
        try
        {
            var info = new IconInfo { IsIcon = true, MaskBitmap = mask, ColorBitmap = color };
            var handle = CreateIconIndirect(ref info);
            if (handle == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            return new NativeIcon(handle);
        }
        finally
        {
            DeleteObject(color);
            DeleteObject(mask);
        }
    }

    public void Dispose()
    {
        Icon.Dispose();
        if (_handle == IntPtr.Zero) return;
        DestroyIcon(_handle);
        _handle = IntPtr.Zero;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IconInfo
    {
        [MarshalAs(UnmanagedType.Bool)] public bool IsIcon;
        public int HotspotX;
        public int HotspotY;
        public IntPtr MaskBitmap;
        public IntPtr ColorBitmap;
    }

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateBitmap(int width, int height, uint planes, uint bitsPerPixel, byte[] bits);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr handle);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr CreateIconIndirect(ref IconInfo info);

    [DllImport("user32.dll")]
    private static extern bool DestroyIcon(IntPtr handle);
}
