using System.ComponentModel;
using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Gas.Native;
using Gas.Theme;

namespace Gas.Panel;

public sealed class HolidayWindow : Window
{
    public HolidayWindow()
    {
        Title = "gas holiday";
        AutomationProperties.SetAutomationId(this, "panel.holiday");
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        Focusable = false;
        IsHitTestVisible = false;
        SizeToContent = SizeToContent.Manual;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Width = 1;
        Height = 1;
        Art = new HolidayView();
        Content = new Viewbox { Stretch = Stretch.Fill, Child = Art, IsHitTestVisible = false };
        SourceInitialized += (_, _) => WindowNative.MakeClickThrough(Handle);
    }

    public HolidayView Art { get; }

    public IntPtr Handle => new WindowInteropHelper(this).Handle;

    public Rect RectPx => Handle == IntPtr.Zero ? Rect.Empty : WindowNative.WindowRectPx(Handle);

    public void PlacePx(Rect rect)
    {
        var handle = new WindowInteropHelper(this).EnsureHandle();
        if (WindowNative.WindowRectPx(handle) != rect) NativeMethods.PlaceWindow(handle, rect);
    }
}

public sealed class HolidayDecoration
{
    private readonly DispatcherTimer _timer;
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private PanelWindow? _panel;
    private HolidayWindow? _window;
    private PanelModel _model = new();
    private ThemeKind _kind;
    private (SeasonalTheme, bool, ThemeKind)? _drawn;

    public HolidayDecoration(Dispatcher dispatcher)
    {
        _timer = new DispatcherTimer(TimeSpan.FromMilliseconds(HolidayLayout.FrameMilliseconds), DispatcherPriority.Background, (_, _) => Twinkle(), dispatcher);
        _timer.Stop();
        SystemParameters.StaticPropertyChanged += OnSystemChanged;
    }

    public Func<bool> AnimationsOn { get; set; } = () => SystemParameters.ClientAreaAnimation;

    public bool Animating => _timer.IsEnabled;

    public HolidayWindow? Window => _window;

    public static bool ShouldAnimate(SeasonalTheme theme, bool panelVisible, bool animationsOn) =>
        theme != SeasonalTheme.None && panelVisible && animationsOn;

    public void Update(PanelWindow? panel, PanelModel model, ThemeKind kind)
    {
        if (panel != _panel) Follow(panel);
        _model = model;
        _kind = kind;
        Sync();
    }

    public void Close()
    {
        SystemParameters.StaticPropertyChanged -= OnSystemChanged;
        Follow(null);
        _timer.Stop();
    }

    private void Follow(PanelWindow? panel)
    {
        if (_panel is { } old)
        {
            old.LocationChanged -= OnPanelMoved;
            old.SizeChanged -= OnPanelResized;
            old.IsVisibleChanged -= OnPanelShown;
            old.DpiChanged -= OnPanelDpi;
        }
        _window?.Close();
        _window = null;
        _drawn = null;
        _panel = panel;
        if (panel is null) return;
        panel.LocationChanged += OnPanelMoved;
        panel.SizeChanged += OnPanelResized;
        panel.IsVisibleChanged += OnPanelShown;
        panel.DpiChanged += OnPanelDpi;
    }

    private void OnPanelMoved(object? sender, EventArgs e) => Place();

    private void OnPanelResized(object? sender, SizeChangedEventArgs e) => Place();

    private void OnPanelShown(object? sender, DependencyPropertyChangedEventArgs e) => Sync();

    private void OnPanelDpi(object? sender, DpiChangedEventArgs e) =>
        _panel?.Dispatcher.BeginInvoke(Place, DispatcherPriority.Background);

    private void OnSystemChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(SystemParameters.ClientAreaAnimation)) _panel?.Dispatcher.BeginInvoke(Sync);
    }

    private void Sync()
    {
        var panel = _panel;
        if (panel is not { IsVisible: true } || _model.Seasonal == SeasonalTheme.None)
        {
            _timer.Stop();
            _window?.Hide();
            return;
        }
        var window = EnsureWindow(panel);
        var look = (_model.Seasonal, _model.Horizontal, _kind);
        if (_drawn != look)
        {
            window.Art.Show(_model, _kind);
            _drawn = look;
        }
        window.Art.Opacity = _model.ContentOpacity;
        Place();
        if (!window.IsVisible) window.Show();
        Place();
        if (ShouldAnimate(_model.Seasonal, panel.IsVisible, AnimationsOn()))
        {
            Twinkle();
            _timer.Start();
        }
        else
        {
            _timer.Stop();
            window.Art.Still();
        }
    }

    private HolidayWindow EnsureWindow(PanelWindow panel)
    {
        if (_window is not null) return _window;
        var window = new HolidayWindow { Owner = panel };
        window.Closed += (_, _) =>
        {
            if (_window != window) return;
            _window = null;
            _drawn = null;
            _timer.Stop();
        };
        window.DpiChanged += (_, _) => window.Dispatcher.BeginInvoke(Place, DispatcherPriority.Background);
        _window = window;
        return window;
    }

    private void Place()
    {
        if (_panel is not { } panel || _window is not { } window || panel.Handle == IntPtr.Zero) return;
        var scale = VisualTreeHelper.GetDpi(panel).DpiScaleX;
        window.PlacePx(HolidayLayout.WindowRectPx(panel.RectPx, scale, _model.Horizontal));
    }

    private void Twinkle() => _window?.Art.Twinkle(_clock.Elapsed.TotalSeconds);
}
