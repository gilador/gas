using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Gas.Native;
using Gas.Theme;

namespace Gas.Panel;

public sealed class PanelWindow : Window
{
    private readonly PanelDrag _drag = new();
    private PanelPart _pressOn;
    private bool _dark;

    public PanelWindow(bool glass)
    {
        Glass = glass;
        Title = "gas panel";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = !glass;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        Focusable = false;
        SizeToContent = SizeToContent.WidthAndHeight;
        WindowStartupLocation = WindowStartupLocation.Manual;
        View = new PanelView();
        Content = View;
        SourceInitialized += (_, _) => OnSourceInitialized();
        MouseEnter += (_, _) => View.SetPointerInside(true);
        MouseLeave += (_, _) =>
        {
            if (!_drag.Pressed) View.SetPointerInside(false);
        };
        PreviewMouseLeftButtonDown += OnPress;
        PreviewMouseMove += OnMove;
        PreviewMouseLeftButtonUp += OnRelease;
        LostMouseCapture += (_, _) => OnCaptureLost();
    }

    public PanelView View { get; }

    public bool Glass { get; private set; }

    public IntPtr Handle => new WindowInteropHelper(this).Handle;

    public bool Dragging => _drag.Pressed;

    public event Action? BackdropFailed;

    public event Action? Clicked;

    public event Action? EdgeClicked;

    public event Action? PillClicked;

    public event Action<Point>? DragEnded;

    public Func<Point, Point> Constrain { get; set; } = origin => origin;

    public void ApplyTheme(ThemePalette theme)
    {
        _dark = theme.Kind == ThemeKind.Dark;
        View.ApplyTheme(theme, Glass);
        var handle = Handle;
        if (handle != IntPtr.Zero) WindowNative.UseDarkMode(handle, _dark);
    }

    public Rect RectPx => Handle == IntPtr.Zero ? Rect.Empty : WindowNative.WindowRectPx(Handle);

    public Size LayoutSizePx
    {
        get
        {
            var dpi = VisualTreeHelper.GetDpi(this);
            return new Size(Math.Round(ActualWidth * dpi.DpiScaleX), Math.Round(ActualHeight * dpi.DpiScaleY));
        }
    }

    public Size ContentSizePx
    {
        get
        {
            var dpi = VisualTreeHelper.GetDpi(this);
            return new Size(Math.Round(View.DesiredSize.Width * dpi.DpiScaleX), Math.Round(View.DesiredSize.Height * dpi.DpiScaleY));
        }
    }

    public void MoveTo(Point originPx)
    {
        var handle = Handle;
        if (handle != IntPtr.Zero) NativeMethods.MoveWindow(handle, originPx);
    }

    private void OnSourceInitialized()
    {
        var handle = Handle;
        WindowNative.MakeToolWindow(handle);
        var source = HwndSource.FromHwnd(handle);
        source?.AddHook(WndProc);
        // WPF first sized the window to the system minimum width (SM_CXMINTRACK); the borderless style allows narrower.
        InvalidateMeasure();
        if (!Glass) return;
        if (source?.CompositionTarget is { } target)
        {
            target.BackgroundColor = Colors.Transparent;
            // Hardware rendering draws nothing over the DWM backdrop in this borderless tool window.
            target.RenderMode = RenderMode.SoftwareOnly;
        }
        if (WindowNative.ApplyGlass(handle, _dark)) return;
        Glass = false;
        BackdropFailed?.Invoke();
    }

    private static IntPtr WndProc(IntPtr window, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message != WindowNative.WmMouseActivate) return IntPtr.Zero;
        handled = true;
        return new IntPtr(WindowNative.MaNoActivate);
    }

    private void OnPress(object sender, MouseButtonEventArgs e)
    {
        var handle = Handle;
        if (handle == IntPtr.Zero) return;
        var rect = WindowNative.WindowRectPx(handle);
        var pointer = NativeMethods.CursorPosition();
        _pressOn = View.PartAt(e.GetPosition(View));
        _drag.Begin(pointer, rect.TopLeft, WindowNative.ScaleAt(pointer));
        CaptureMouse();
        e.Handled = true;
    }

    private void OnMove(object sender, MouseEventArgs e)
    {
        if (!_drag.Pressed) return;
        if (_drag.Move(NativeMethods.CursorPosition()) is { } origin) MoveTo(Constrain(origin));
    }

    private void OnRelease(object sender, MouseButtonEventArgs e)
    {
        if (!_drag.Pressed) return;
        var result = _drag.End(NativeMethods.CursorPosition());
        var origin = Constrain(_drag.OriginPx);
        ReleaseMouseCapture();
        e.Handled = true;
        Finish(result, origin);
    }

#if DEBUG
    internal void SimulateDrag(Point fromPx, Point toPx)
    {
        _pressOn = PanelPart.Body;
        _drag.Begin(fromPx, RectPx.TopLeft, VisualTreeHelper.GetDpi(this).DpiScaleX);
        if (_drag.Move(toPx) is { } origin) MoveTo(Constrain(origin));
        var result = _drag.End(toPx);
        Finish(result, Constrain(_drag.OriginPx));
    }
#endif

    private void OnCaptureLost()
    {
        if (!_drag.Pressed) return;
        var dragging = _drag.Dragging;
        var origin = Constrain(_drag.OriginPx);
        _drag.Cancel();
        if (dragging) Finish(PanelPressEnd.Moved, origin);
        View.SetPointerInside(IsMouseOver);
    }

    private void Finish(PanelPressEnd result, Point origin)
    {
        View.SetPointerInside(IsMouseOver);
        switch (result)
        {
            case PanelPressEnd.Click when _pressOn == PanelPart.Pill:
                PillClicked?.Invoke();
                break;
            case PanelPressEnd.Click when _pressOn == PanelPart.Edge:
                EdgeClicked?.Invoke();
                break;
            case PanelPressEnd.Click:
                Clicked?.Invoke();
                break;
            case PanelPressEnd.Moved:
                DragEnded?.Invoke(origin);
                break;
        }
    }
}
