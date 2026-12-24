using System.Text.Json.Nodes;
using System.Windows;
using Gas.Core;
using Gas.Protocol;

namespace Gas.Panel;

public enum PanelPressEnd
{
    None,
    Click,
    Moved,
}

public enum PanelPart
{
    Body,
    Edge,
    Pill,
    Resets,
}

public sealed class PanelDrag
{
    public const double ThresholdDip = 3;

    private Point _pressPx;
    private Point _originPx;
    private double _thresholdPx;

    public bool Pressed { get; private set; }

    public bool Dragging { get; private set; }

    public Point OriginPx { get; private set; }

    public void Begin(Point pointerPx, Point originPx, double scale)
    {
        Pressed = true;
        Dragging = false;
        _pressPx = pointerPx;
        _originPx = originPx;
        OriginPx = originPx;
        _thresholdPx = ThresholdDip * Math.Max(scale, 0.1);
    }

    public Point? Move(Point pointerPx)
    {
        if (!Pressed) return null;
        var dx = pointerPx.X - _pressPx.X;
        var dy = pointerPx.Y - _pressPx.Y;
        if (!Dragging && Math.Sqrt(dx * dx + dy * dy) < _thresholdPx) return null;
        Dragging = true;
        OriginPx = new Point(Math.Round(_originPx.X + dx), Math.Round(_originPx.Y + dy));
        return OriginPx;
    }

    public PanelPressEnd End(Point pointerPx)
    {
        if (!Pressed) return PanelPressEnd.None;
        Move(pointerPx);
        var result = Dragging ? PanelPressEnd.Moved : PanelPressEnd.Click;
        Pressed = false;
        Dragging = false;
        return result;
    }

    public void Cancel()
    {
        Pressed = false;
        Dragging = false;
    }

    public static IReadOnlyList<EngineCommand> SaveCommands(Point originPx) =>
    [
        new SetSettingCommand(SettingKeys.PanelOriginX, JsonValue.Create((int)Math.Round(originPx.X))),
        new SetSettingCommand(SettingKeys.PanelOriginY, JsonValue.Create((int)Math.Round(originPx.Y))),
    ];
}
