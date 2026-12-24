using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Threading;
using Gas.Core;
using Gas.Native;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Panel;

public sealed class PanelController
{
    private readonly Action<EngineCommand> _send;
    private readonly Action<Rect, bool> _openPopupBeside;
    private readonly Action<string> _useReset;
    private readonly Func<bool> _engineRunning;
    private readonly Func<DateTimeOffset> _clock;
    private readonly DispatcherTimer _blink;
    private readonly HolidayDecoration _holiday;
    private readonly PanelAnchor _anchor = new();
    private PanelWindow? _window;
    private bool _glassFailed;
    private StateMessage? _state;
    private ThemeKind _theme;
    private Rect? _decoration;
    private bool _pinned;

    public PanelController(Action<EngineCommand> send, Action<Rect, bool> openPopupBeside, Action<string> useReset, Func<bool> engineRunning, Func<DateTimeOffset> clock, Dispatcher dispatcher)
    {
        _send = send;
        _openPopupBeside = openPopupBeside;
        _useReset = useReset;
        _engineRunning = engineRunning;
        _clock = clock;
        _theme = SystemTheme.Apps;
        _blink = new DispatcherTimer(TimeSpan.FromMilliseconds(100), DispatcherPriority.Render, (_, _) => OnBlink(), dispatcher);
        _blink.Stop();
        _holiday = new HolidayDecoration(dispatcher);
    }

    public event Action? Shifted;

    public bool IsVisible => _window?.IsVisible == true;

    public Rect WindowRectPx => _window?.RectPx ?? Rect.Empty;

    public PanelWindow? Window => _window;

    internal HolidayDecoration Holiday => _holiday;

    internal Rect? DecorationDip => _decoration;

    internal Point? AnchorPx => _anchor.OriginPx;

    public void Update(StateMessage? state)
    {
        if (_pinned) return;
        _state = state;
        Refresh();
    }

    internal void Pin(StateMessage? state)
    {
        _pinned = state is not null;
        if (state is null) return;
        _state = state;
        Refresh();
    }

    public void ThemeChanged()
    {
        var theme = SystemTheme.Apps;
        if (theme == _theme) return;
        _theme = theme;
        _window?.ApplyTheme(ThemePalette.For(theme));
        Refresh();
    }

    public void DisplaysChanged()
    {
        if (!IsVisible || _window is null || _window.Dragging) return;
        _anchor.Rescreened(_window.LayoutSizePx, WindowNative.Screens());
        Place();
    }

    public void Close()
    {
        _blink.Stop();
        _holiday.Close();
        _window?.Close();
        _window = null;
    }

    private void Refresh()
    {
        var now = _clock();
        if (!PanelVisibility.ShouldShow(_state, now))
        {
            _blink.Stop();
            _window?.Hide();
            _holiday.Update(_window, new PanelModel(), _theme);
            return;
        }
        var window = EnsureWindow();
        var model = PanelModel.Build(_state, ThemePalette.For(_theme), _engineRunning());
        var decoration = model.Seasonal == SeasonalTheme.None ? (Rect?)null : HolidayLayout.Area(model.Horizontal);
        var decorationChanged = decoration != _decoration;
        _decoration = decoration;
        window.View.Show(model);
        window.View.Tick(now);
        if (PanelVisibility.AlertShowing(_state?.Alerts, now)) _blink.Start();
        else _blink.Stop();
        if (!window.IsVisible)
        {
            window.Show();
            window.UpdateLayout();
            window.MoveTo(_anchor.Start(SavedOriginPx(), window.LayoutSizePx, WindowNative.Screens(), _decoration));
        }
        else if (decorationChanged)
        {
            Place();
        }
        _holiday.Update(window, model, _theme);
    }

    internal PanelWindow EnsureWindow()
    {
        if (_window is not null) return _window;
        var window = new PanelWindow(glass: !_glassFailed && WindowNative.SupportsSystemBackdrop);
        window.ApplyTheme(ThemePalette.For(_theme));
        window.BackdropFailed += () =>
        {
            _glassFailed = true;
            UiLog.Write("panel: the glass backdrop failed; using a solid fill");
            window.Dispatcher.BeginInvoke(() =>
            {
                if (_window != window) return;
                _window = null;
                window.Close();
                Refresh();
            });
        };
        window.Clicked += () => OpenPopupBeside(window);
        window.ResetsClicked += provider =>
        {
            // The data can get too old for a reset while the panel stands still, so the click looks again.
            if (_engineRunning() && AsksForReset(_state, provider)) _useReset(provider);
            else OpenPopupBeside(window);
        };
        window.EdgeClicked += EdgeClicked;
        window.PillClicked += PillClicked;
        window.Constrain = origin => _decoration is { } decoration
            ? PanelPlacement.Place(origin, window.LayoutSizePx, WindowNative.Screens(), decoration)
            : origin;
        window.DragEnded += origin =>
        {
            _anchor.Dragged(origin, window.LayoutSizePx);
            Save(origin);
        };
        window.SizeChanged += (_, _) => KeepTopRight();
        window.Shifted += () => Shifted?.Invoke();
        window.Closed += (_, _) =>
        {
            if (_window == window) _window = null;
        };
        window.DpiChanged += (_, _) => window.Dispatcher.BeginInvoke(KeepTopRight, DispatcherPriority.Background);
        _window = window;
        return window;
    }

    private void OpenPopupBeside(PanelWindow window) =>
        _openPopupBeside(window.RectPx, SettingValues.Bool(_state?.Settings, SettingKeys.PanelHorizontal, false));

    public static bool AsksForReset(StateMessage? state, string provider) => ResetUse.Offers(state, provider);

    public void EdgeClicked() => _send(EdgeClickCommand(_state));

    public void PillClicked() => _send(PillClickCommand(_state));

    public static EngineCommand EdgeClickCommand(StateMessage? state) => Flip(state, SettingKeys.PanelHorizontal);

    public static EngineCommand PillClickCommand(StateMessage? state) => Flip(state, SettingKeys.PanelMinimized);

    private static EngineCommand Flip(StateMessage? state, string key) =>
        new SetSettingCommand(key, JsonValue.Create(!SettingValues.Bool(state?.Settings, key, false)));

    private void KeepTopRight()
    {
        if (_window is not { IsVisible: true } window || window.Dragging) return;
        var moved = _anchor.Resized(window.LayoutSizePx, WindowNative.Screens());
        Place();
        if (moved && SavedOriginPx() is { } saved && _anchor.OriginPx is { } origin && saved != origin) Save(origin);
    }

    private void Place()
    {
        if (_window is not { IsVisible: true } window || window.Dragging || _anchor.OriginPx is null) return;
        var origin = _anchor.Shown(window.LayoutSizePx, WindowNative.Screens(), _decoration);
        if (origin != window.RectPx.TopLeft) window.MoveTo(origin);
    }

    private void Save(Point originPx)
    {
        foreach (var command in PanelDrag.SaveCommands(originPx)) _send(command);
    }

    private Point? SavedOriginPx()
    {
        var settings = _state?.Settings;
        return SettingValues.OptionalNumber(settings, SettingKeys.PanelOriginX) is { } x
            && SettingValues.OptionalNumber(settings, SettingKeys.PanelOriginY) is { } y
            ? new Point(x, y)
            : null;
    }

    private void OnBlink()
    {
        var now = _clock();
        if (_window is null) return;
        _window.View.Tick(now);
        if (PanelVisibility.AlertShowing(_state?.Alerts, now)) return;
        _blink.Stop();
        Refresh();
    }
}
