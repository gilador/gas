using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Threading;
using Gas.Core;
using Gas.Native;
using Gas.Protocol;
using Gas.Theme;

namespace Gas.Panel;

public sealed class PanelController
{
    private readonly Action<EngineCommand> _send;
    private readonly Action<Rect, bool> _openPopupBeside;
    private readonly Func<DateTimeOffset> _clock;
    private readonly DispatcherTimer _blink;
    private readonly HolidayDecoration _holiday;
    private PanelWindow? _window;
    private bool _glassFailed;
    private StateMessage? _state;
    private ThemeKind _theme;
    private Point? _topRightPx;
    private bool _pinned;

    public PanelController(Action<EngineCommand> send, Action<Rect, bool> openPopupBeside, Func<DateTimeOffset> clock, Dispatcher dispatcher)
    {
        _send = send;
        _openPopupBeside = openPopupBeside;
        _clock = clock;
        _theme = SystemTheme.Apps;
        _blink = new DispatcherTimer(TimeSpan.FromMilliseconds(100), DispatcherPriority.Render, (_, _) => OnBlink(), dispatcher);
        _blink.Stop();
        _holiday = new HolidayDecoration(dispatcher);
    }

    public bool IsVisible => _window?.IsVisible == true;

    public Rect WindowRectPx => _window?.RectPx ?? Rect.Empty;

    public PanelWindow? Window => _window;

    internal HolidayDecoration Holiday => _holiday;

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
        if (!IsVisible || _window is null) return;
        Move(PanelPlacement.Place(_window.RectPx.TopLeft, _window.LayoutSizePx, WindowNative.Screens()));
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
        var model = PanelModel.Build(_state, ThemePalette.For(_theme));
        window.View.Show(model);
        window.View.Tick(now);
        if (PanelVisibility.AlertShowing(_state?.Alerts, now)) _blink.Start();
        else _blink.Stop();
        if (!window.IsVisible)
        {
            window.Show();
            window.UpdateLayout();
            Move(PanelPlacement.Place(SavedOriginPx(), window.LayoutSizePx, WindowNative.Screens()));
        }
        _holiday.Update(window, model, _theme);
    }

    private PanelWindow EnsureWindow()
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
        window.Clicked += () => _openPopupBeside(window.RectPx, SettingValues.Bool(_state?.Settings, SettingKeys.PanelHorizontal, false));
        window.EdgeClicked += EdgeClicked;
        window.PillClicked += PillClicked;
        window.DragEnded += origin =>
        {
            RememberTopRight(origin);
            Save(origin);
        };
        window.SizeChanged += (_, _) => KeepTopRight();
        window.Closed += (_, _) =>
        {
            if (_window == window) _window = null;
        };
        window.DpiChanged += (_, _) => window.Dispatcher.BeginInvoke(KeepTopRight, DispatcherPriority.Background);
        _window = window;
        return window;
    }

    public void EdgeClicked() => _send(EdgeClickCommand(_state));

    public void PillClicked() => _send(PillClickCommand(_state));

    public static EngineCommand EdgeClickCommand(StateMessage? state) => Flip(state, SettingKeys.PanelHorizontal);

    public static EngineCommand PillClickCommand(StateMessage? state) => Flip(state, SettingKeys.PanelMinimized);

    private static EngineCommand Flip(StateMessage? state, string key) =>
        new SetSettingCommand(key, JsonValue.Create(!SettingValues.Bool(state?.Settings, key, false)));

    private void KeepTopRight()
    {
        if (_window is not { IsVisible: true } window || window.Dragging || _topRightPx is not { } topRight) return;
        var origin = PanelPlacement.KeepTopRight(topRight, window.LayoutSizePx, WindowNative.Screens());
        if (origin == window.RectPx.TopLeft) return;
        Move(origin);
        if (SavedOriginPx() is { } saved && saved != origin) Save(origin);
    }

    private void Move(Point originPx)
    {
        if (_window is null) return;
        _window.MoveTo(originPx);
        RememberTopRight(originPx);
    }

    private void RememberTopRight(Point originPx)
    {
        if (_window is null) return;
        var size = _window.LayoutSizePx;
        _topRightPx = new Point(originPx.X + size.Width, originPx.Y);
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
