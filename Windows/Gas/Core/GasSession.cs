using Gas.Engine;
using Gas.Protocol;

namespace Gas.Core;

public sealed class UiHooks
{
    public Action? OpenSettings { get; set; }

    public Action? OpenSetup { get; set; }

    public Action<string>? SignIn { get; set; }

    public Action<string>? SetUp { get; set; }

    public bool HasFloatingPanel { get; set; }
}

public sealed class GasSession
{
    public static readonly TimeSpan SilentEngineLimit = TimeSpan.FromMinutes(3);

    private readonly EngineClient? _client;
    private readonly Func<DateTimeOffset> _clock;

    public GasSession(EngineClient? client, Func<DateTimeOffset> clock)
    {
        _client = client;
        _clock = clock;
        if (client is null) return;
        client.MessageReceived += OnMessage;
        client.StatusChanged += _ => Changed?.Invoke();
    }

    public UiHooks Hooks { get; } = new();

    public StateMessage? State { get; private set; }

    public DateTimeOffset? StateReceivedAt { get; private set; }

    public EngineStatus EngineStatus => _client?.Status ?? new EngineStatus(EngineStatusKind.Running);

    public HelloMessage? Hello => _client?.Hello;

    public event Action? Changed;

    public event Action<NotifyMessage>? Notified;

    public event Action<DiagnosticsMessage>? DiagnosticsReceived;

    internal event Action<EngineCommand>? Sent;

    public bool Send(EngineCommand command)
    {
        var sent = _client?.Send(command) ?? false;
        Sent?.Invoke(command);
        return sent;
    }

    public bool IsStale(DateTimeOffset now)
    {
        if (State is null) return false;
        if (EngineStatus.Kind != EngineStatusKind.Running) return true;
        return StateReceivedAt is { } received && now - received > SilentEngineLimit;
    }

    internal void Accept(StateMessage state)
    {
        State = state;
        StateReceivedAt = _clock();
        Changed?.Invoke();
    }

    private void OnMessage(EngineMessage message)
    {
        switch (message)
        {
            case StateMessage state:
                Accept(state);
                break;
            case NotifyMessage notify:
                Notified?.Invoke(notify);
                break;
            case DiagnosticsMessage diagnostics:
                DiagnosticsReceived?.Invoke(diagnostics);
                break;
        }
    }
}
