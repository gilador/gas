using System.Text.Json.Nodes;
using Gas.Core;
using Gas.Protocol;

namespace Gas.Settings;

public sealed record ProviderToggle(string Id, string Name, bool Enabled, bool CanDisable, string? HelpText = null);

public sealed class SettingsModel
{
    public static readonly TimeSpan EchoWait = TimeSpan.FromSeconds(2);

    private readonly Action<EngineCommand> _send;
    private readonly Func<DateTimeOffset> _clock;
    private readonly Dictionary<string, (JsonNode Value, DateTimeOffset At)> _pending = new();

    public SettingsModel(Action<EngineCommand> send, Func<DateTimeOffset> clock, Action<TimeSpan, Action> schedule)
    {
        _send = send;
        _clock = clock;
        Warning = new SliderChannel(this, SettingKeys.WarningThreshold, 15, 100, value => JsonValue.Create((int)Math.Round(value)), clock, schedule);
        Critical = new SliderChannel(this, SettingKeys.CriticalThreshold, 15, 100, value => JsonValue.Create((int)Math.Round(value)), clock, schedule);
        Transparency = new SliderChannel(this, SettingKeys.PanelTransparency, 0, 1, value => JsonValue.Create(SnapTransparency(value)), clock, schedule);
    }

    public StateMessage? State { get; private set; }

    public SliderChannel Warning { get; }

    public SliderChannel Critical { get; }

    public SliderChannel Transparency { get; }

    public void Accept(StateMessage? state)
    {
        State = state;
        _pending.Clear();
    }

    public void ExpirePending()
    {
        var now = _clock();
        foreach (var key in _pending.Where(entry => now - entry.Value.At >= EchoWait).Select(entry => entry.Key).ToList())
        {
            _pending.Remove(key);
        }
    }

    public bool Bool(string key, bool fallback) =>
        _pending.TryGetValue(key, out var pending) && pending.Value is JsonValue value && value.TryGetValue(out bool flag)
            ? flag
            : SettingValues.Bool(State?.Settings, key, fallback);

    private bool? PendingBool(string key) =>
        _pending.TryGetValue(key, out var pending) && pending.Value is JsonValue value && value.TryGetValue(out bool flag) ? flag : null;

    public double Number(string key, double fallback) =>
        _pending.TryGetValue(key, out var pending) && pending.Value is JsonValue value && value.TryGetValue(out double number)
            ? number
            : SettingValues.Number(State?.Settings, key, fallback);

    public string Text(string key, string fallback) =>
        _pending.TryGetValue(key, out var pending) && pending.Value is JsonValue value && value.TryGetValue(out string? text) && text is not null
            ? text
            : SettingValues.Text(State?.Settings, key, fallback);

    public bool Has(string key) => SettingValues.Has(State?.Settings, key);

    public bool ShowRemaining => Text(SettingKeys.UsageDisplay, "remaining") == "remaining";

    public bool DoubleBarsEnabled => !Bool(SettingKeys.PanelMinimized, false);

    public IReadOnlyList<ProviderToggle> Providers =>
        (State?.AvailableProviders ?? [])
            .Select(provider => new ProviderToggle(
                provider.Id,
                provider.Name,
                PendingBool(SettingKeys.ProviderEnabled(provider.Id)) ?? provider.Enabled,
                provider.CanDisable,
                string.IsNullOrWhiteSpace(provider.HelpText) ? null : provider.HelpText))
            .ToList();

    public void SetBool(string key, bool value) => Set(key, JsonValue.Create(value));

    public void SetShowRemaining(bool remaining) => Set(SettingKeys.UsageDisplay, JsonValue.Create(remaining ? "remaining" : "used"));

    public void SetProviderEnabled(string id, bool enabled)
    {
        _pending[SettingKeys.ProviderEnabled(id)] = (JsonValue.Create(enabled), _clock());
        _send(new SetProviderEnabledCommand(id, enabled));
    }

    public void SendUpdate(string action) => _send(new UpdateCommand(action));

    internal void Set(string key, JsonNode value)
    {
        _pending[key] = (value.DeepClone(), _clock());
        _send(new SetSettingCommand(key, value));
    }

    public static double SnapTransparency(double value) => Math.Round(Math.Clamp(value, 0, 1) * 20) / 20;
}

public sealed class SliderChannel
{
    private readonly SettingsModel _model;
    private readonly Func<double, JsonNode> _encode;
    private readonly SendCoalescer _coalescer;
    private string? _lastSent;

    internal SliderChannel(SettingsModel model, string key, double minimum, double maximum, Func<double, JsonNode> encode,
        Func<DateTimeOffset> clock, Action<TimeSpan, Action> schedule)
    {
        _model = model;
        Key = key;
        Minimum = minimum;
        Maximum = maximum;
        _encode = encode;
        _coalescer = new SendCoalescer(Send, clock, schedule);
    }

    public string Key { get; }

    public double Minimum { get; }

    public double Maximum { get; }

    public void Update(double value) => _coalescer.Update(Clamp(value));

    public void Complete(double value) => _coalescer.Complete(Clamp(value));

    private double Clamp(double value) => Math.Clamp(value, Minimum, Maximum);

    private void Send(double value, bool final)
    {
        var encoded = _encode(value);
        var text = encoded.ToJsonString();
        if (!final && text == _lastSent) return;
        _lastSent = text;
        _model.Set(Key, encoded);
    }
}
