using System.Runtime.InteropServices;
using System.Windows;
using Gas.Popup;

namespace Gas.Native;

internal static class NativeMethods
{
    private const uint AbmGetTaskbarPos = 5;
    private const uint MonitorDefaultToNearest = 2;
    private const uint SwpNoSize = 0x0001;
    private const uint SwpNoZOrder = 0x0004;
    private const uint SwpNoActivate = 0x0010;

    public static Point CursorPosition()
    {
        GetCursorPos(out var point);
        return new Point(point.X, point.Y);
    }

    public static (Rect WorkArea, uint Dpi) MonitorAt(Point physical)
    {
        var monitor = MonitorFromPoint(new NativePoint { X = (int)physical.X, Y = (int)physical.Y }, MonitorDefaultToNearest);
        var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
        GetMonitorInfo(monitor, ref info);
        uint dpi = 96;
        try
        {
            if (GetDpiForMonitor(monitor, 0, out var dpiX, out _) == 0) dpi = dpiX;
        }
        catch (DllNotFoundException) { }
        var work = info.Work;
        return (new Rect(work.Left, work.Top, work.Right - work.Left, work.Bottom - work.Top), dpi);
    }

    public static (TaskbarEdge Edge, Point Center)? Taskbar()
    {
        var data = new AppBarData { Size = Marshal.SizeOf<AppBarData>() };
        if (SHAppBarMessage(AbmGetTaskbarPos, ref data) == IntPtr.Zero) return null;
        var edge = data.Edge switch
        {
            0 => TaskbarEdge.Left,
            1 => TaskbarEdge.Top,
            2 => TaskbarEdge.Right,
            _ => TaskbarEdge.Bottom,
        };
        var r = data.Rect;
        return (edge, new Point((r.Left + r.Right) / 2.0, (r.Top + r.Bottom) / 2.0));
    }

    public static void MoveWindow(IntPtr window, Point physical) =>
        SetWindowPos(window, IntPtr.Zero, (int)physical.X, (int)physical.Y, 0, 0, SwpNoSize | SwpNoZOrder | SwpNoActivate);

    public static void PlaceWindow(IntPtr window, Rect physical) =>
        SetWindowPos(window, IntPtr.Zero, (int)physical.X, (int)physical.Y, (int)physical.Width, (int)physical.Height, SwpNoZOrder | SwpNoActivate);

    public static IntPtr WindowAt(Point physical) => WindowFromPoint(new NativePoint { X = (int)physical.X, Y = (int)physical.Y });

    public static void BringToFront(IntPtr window) => SetForegroundWindow(window);

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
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

    [StructLayout(LayoutKind.Sequential)]
    private struct AppBarData
    {
        public int Size;
        public IntPtr Window;
        public uint CallbackMessage;
        public uint Edge;
        public NativeRect Rect;
        public IntPtr Param;
    }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out NativePoint point);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromPoint(NativePoint point, uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);

    [DllImport("shell32.dll")]
    private static extern IntPtr SHAppBarMessage(uint message, ref AppBarData data);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(NativePoint point);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr window);
}
