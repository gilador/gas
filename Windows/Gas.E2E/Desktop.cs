using System.Diagnostics;
using System.Drawing;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;

[assembly: CollectionBehavior(DisableTestParallelization = true)]

namespace Gas.E2E;

/// What UI Automation does not tell: where Explorer draws a tray icon, and the work area of each screen.
internal static class Desktop
{
    [ModuleInitializer]
    internal static void UsePhysicalPixels() => SetProcessDpiAwarenessContext(-4);

    /// While the icon is in the closed overflow flyout this is the arrow that opens the flyout.
    public static Rectangle? TrayIcon(Process process)
    {
        Rectangle? found = null;
        EnumWindows((window, _) =>
        {
            GetWindowThreadProcessId(window, out var owner);
            if (owner != process.Id || !ClassName(window).StartsWith("WindowsForms", StringComparison.Ordinal)) return true;
            var icon = new IconId { Size = (uint)Marshal.SizeOf<IconId>(), Window = window, Id = 1 };
            // S_FALSE is a success too: the icon is hidden, and the rectangle is the arrow's.
            if (Shell_NotifyIconGetRect(ref icon, out var rect) < 0) return true;
            found = rect.ToRectangle();
            return false;
        }, 0);
        return found is { IsEmpty: false } ? found : null;
    }

    public static bool FullyOnAScreen(Rectangle bounds)
    {
        var fits = false;
        EnumDisplayMonitors(0, 0, (monitor, _, ref _, _) =>
        {
            var info = new MonitorInfo { Size = (uint)Marshal.SizeOf<MonitorInfo>() };
            if (GetMonitorInfo(monitor, ref info)) fits |= info.Work.ToRectangle().Contains(bounds);
            return true;
        }, 0);
        return !bounds.IsEmpty && fits;
    }

    private static string ClassName(nint window)
    {
        var name = new StringBuilder(256);
        GetClassName(window, name, name.Capacity);
        return name.ToString();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect
    {
        public int Left, Top, Right, Bottom;

        public readonly Rectangle ToRectangle() => Rectangle.FromLTRB(Left, Top, Right, Bottom);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IconId
    {
        public uint Size;
        public nint Window;
        public uint Id;
        public Guid Guid;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo
    {
        public uint Size;
        public Rect Monitor;
        public Rect Work;
        public uint Flags;
    }

    private delegate bool WindowVisitor(nint window, nint state);

    private delegate bool MonitorVisitor(nint monitor, nint context, ref Rect bounds, nint state);

    [DllImport("shell32.dll")]
    private static extern int Shell_NotifyIconGetRect(ref IconId icon, out Rect rect);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(WindowVisitor visitor, nint state);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(nint window, out int process);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(nint window, StringBuilder name, int length);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(nint context, nint clip, MonitorVisitor visitor, nint state);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(nint monitor, ref MonitorInfo info);

    [DllImport("user32.dll")]
    private static extern bool SetProcessDpiAwarenessContext(nint context);
}
