using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Gas.Native;

namespace Gas.Popup;

public sealed class PopupWindow : Window
{
    private static readonly TimeSpan ReopenGuard = TimeSpan.FromMilliseconds(300);

    private DateTime _hiddenAt = DateTime.MinValue;
    private Point? _anchor;
    private (Rect AnchorPx, bool Below)? _beside;

    public PopupWindow()
    {
        Title = "gas";
        AutomationProperties.SetAutomationId(this, "popup");
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        Topmost = true;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.WidthAndHeight;
        WindowStartupLocation = WindowStartupLocation.Manual;
        View = new PopupView();
        Content = View;
        Deactivated += (_, _) => HidePopup();
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            e.Handled = true;
            HidePopup();
        };
        SizeChanged += (_, _) =>
        {
            if (IsVisible) Place();
        };
        DpiChanged += (_, _) =>
        {
            if (IsVisible) Place();
        };
    }

    public PopupView View { get; }

    public event Action? Opened;

    public void Toggle(Point? anchor)
    {
        if (IsVisible)
        {
            HidePopup();
            return;
        }
        if (DateTime.UtcNow - _hiddenAt < ReopenGuard) return;
        Open(anchor);
    }

    public void ToggleBeside(Rect anchorPx, bool below)
    {
        if (IsVisible)
        {
            HidePopup();
            return;
        }
        if (DateTime.UtcNow - _hiddenAt < ReopenGuard) return;
        Open(null, (anchorPx, below));
    }

    public void Open(Point? anchor) => Open(anchor, null);

    private void Open(Point? anchor, (Rect AnchorPx, bool Below)? beside)
    {
        _anchor = anchor;
        _beside = beside;
        var handle = new WindowInteropHelper(this).EnsureHandle();
        View.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var (position, scale) = Target(View.DesiredSize);
        Left = position.X / scale;
        Top = position.Y / scale;
        Show();
        Place();
        Activate();
        NativeMethods.BringToFront(handle);
        View.Focus();
        Opened?.Invoke();
    }

    public void HidePopup()
    {
        if (!IsVisible) return;
        _hiddenAt = DateTime.UtcNow;
        Hide();
    }

    private void Place()
    {
        var handle = new WindowInteropHelper(this).Handle;
        if (handle == IntPtr.Zero) return;
        var (position, _) = Target(new Size(ActualWidth, ActualHeight));
        NativeMethods.MoveWindow(handle, position);
    }

    private (Point Position, double Scale) Target(Size sizeInDips)
    {
        if (_beside is { } beside)
        {
            var center = new Point(beside.AnchorPx.Left + beside.AnchorPx.Width / 2, beside.AnchorPx.Top + beside.AnchorPx.Height / 2);
            var (area, monitorDpi) = NativeMethods.MonitorAt(center);
            var monitorScale = monitorDpi / 96.0;
            var popupSize = new Size(sizeInDips.Width * monitorScale, sizeInDips.Height * monitorScale);
            // The popup card has a transparent shadow margin, so it can sit closer than the window edge suggests.
            return (PopupPlacement.Beside(beside.AnchorPx, beside.Below, area, popupSize, -8 * monitorScale), monitorScale);
        }
        var taskbar = NativeMethods.Taskbar();
        var probe = _anchor ?? taskbar?.Center ?? NativeMethods.CursorPosition();
        var (workArea, dpi) = NativeMethods.MonitorAt(probe);
        var scale = dpi / 96.0;
        var size = new Size(sizeInDips.Width * scale, sizeInDips.Height * scale);
        var edge = taskbar?.Edge ?? TaskbarEdge.Bottom;
        return (PopupPlacement.Place(_anchor, workArea, edge, size), scale);
    }
}
