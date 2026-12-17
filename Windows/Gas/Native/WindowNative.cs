using System.Runtime.InteropServices;
using System.Windows;
using Gas.Panel;

namespace Gas.Native;

internal static class WindowNative
{
    public const int WmMouseActivate = 0x0021;
    public const int MaNoActivate = 3;

    private const int GwlExStyle = -20;
    private const long WsExToolWindow = 0x00000080;
    private const long WsExNoActivate = 0x08000000;
    private const long WsExAppWindow = 0x00040000;
    private const long WsExTransparent = 0x00000020;
    private const long WsExLayered = 0x00080000;
    private const int DwmUseImmersiveDarkMode = 20;
    private const int DwmWindowCornerPreference = 33;
    private const int DwmCornerRound = 2;
    private const int DwmSystemBackdropType = 38;
    private const int DwmBackdropTransient = 3;
    private const uint MonitorInfoPrimary = 1;

    public static bool SupportsSystemBackdrop => Environment.OSVersion.Version.Build >= 22621;

    public static void MakeToolWindow(IntPtr window)
    {
        var style = GetWindowLongPtr(window, GwlExStyle).ToInt64();
        style = (style | WsExToolWindow | WsExNoActivate) & ~WsExAppWindow;
        SetWindowLongPtr(window, GwlExStyle, new IntPtr(style));
    }

    public static void MakeClickThrough(IntPtr window)
    {
        var style = GetWindowLongPtr(window, GwlExStyle).ToInt64();
        style = (style | WsExToolWindow | WsExNoActivate | WsExTransparent | WsExLayered) & ~WsExAppWindow;
        SetWindowLongPtr(window, GwlExStyle, new IntPtr(style));
    }

    public static bool IsClickThrough(IntPtr window)
    {
        var style = GetWindowLongPtr(window, GwlExStyle).ToInt64();
        const long all = WsExToolWindow | WsExNoActivate | WsExTransparent | WsExLayered;
        return (style & all) == all && (style & WsExAppWindow) == 0;
    }

    public static void UseDarkMode(IntPtr window, bool dark)
    {
        var value = dark ? 1 : 0;
        DwmSetWindowAttribute(window, DwmUseImmersiveDarkMode, ref value, sizeof(int));
    }

    public static bool ApplyGlass(IntPtr window, bool dark)
    {
        if (!SupportsSystemBackdrop) return false;
        try
        {
            var margins = new Margins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
            if (DwmExtendFrameIntoClientArea(window, ref margins) != 0) return false;
            UseDarkMode(window, dark);
            var corner = DwmCornerRound;
            DwmSetWindowAttribute(window, DwmWindowCornerPreference, ref corner, sizeof(int));
            var backdrop = DwmBackdropTransient;
            return DwmSetWindowAttribute(window, DwmSystemBackdropType, ref backdrop, sizeof(int)) == 0;
        }
        catch (DllNotFoundException)
        {
            return false;
        }
        catch (EntryPointNotFoundException)
        {
            return false;
        }
    }

    public static Rect WindowRectPx(IntPtr window)
    {
        GetWindowRect(window, out var rect);
        return new Rect(rect.Left, rect.Top, rect.Right - rect.Left, rect.Bottom - rect.Top);
    }

    public static IReadOnlyList<ScreenArea> Screens()
    {
        var screens = new List<ScreenArea>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (monitor, _, _, _) =>
        {
            var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
            if (!GetMonitorInfo(monitor, ref info)) return true;
            uint dpi = 96;
            try
            {
                if (GetDpiForMonitor(monitor, 0, out var dpiX, out _) == 0) dpi = dpiX;
            }
            catch (DllNotFoundException) { }
            var work = info.Work;
            screens.Add(new ScreenArea(
                new Rect(work.Left, work.Top, work.Right - work.Left, work.Bottom - work.Top),
                dpi / 96.0,
                (info.Flags & MonitorInfoPrimary) != 0));
            return true;
        }, IntPtr.Zero);
        return screens;
    }

    public static double ScaleAt(Point physical)
    {
        var (_, dpi) = NativeMethods.MonitorAt(physical);
        return dpi / 96.0;
    }

    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr hdc, IntPtr rect, IntPtr data);

    [StructLayout(LayoutKind.Sequential)]
    private struct Margins
    {
        public int Left;
        public int Right;
        public int Top;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo
    {
        public int Size;
        public NativeRect Monitor;
        public NativeRect Work;
        public uint Flags;
    }

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr(IntPtr window, int index);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static extern IntPtr SetWindowLongPtr(IntPtr window, int index, IntPtr value);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr window, out NativeRect rect);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc callback, IntPtr data);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

    [DllImport("dwmapi.dll")]
    private static extern int DwmExtendFrameIntoClientArea(IntPtr window, ref Margins margins);
}
