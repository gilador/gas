namespace Gas.Settings;

public sealed class SendCoalescer
{
    public static readonly TimeSpan Interval = TimeSpan.FromMilliseconds(100);

    private readonly Action<double, bool> _send;
    private readonly Func<DateTimeOffset> _clock;
    private readonly Action<TimeSpan, Action> _schedule;
    private DateTimeOffset _lastSentAt = DateTimeOffset.MinValue;
    private double? _waiting;
    private bool _scheduled;

    public SendCoalescer(Action<double, bool> send, Func<DateTimeOffset> clock, Action<TimeSpan, Action> schedule)
    {
        _send = send;
        _clock = clock;
        _schedule = schedule;
    }

    public void Update(double value)
    {
        var since = _clock() - _lastSentAt;
        if (since >= Interval && !_scheduled)
        {
            Send(value, final: false);
            return;
        }
        _waiting = value;
        if (_scheduled) return;
        _scheduled = true;
        _schedule(Interval - since, Flush);
    }

    public void Complete(double value)
    {
        _waiting = null;
        Send(value, final: true);
    }

    private void Flush()
    {
        _scheduled = false;
        if (_waiting is not { } value) return;
        _waiting = null;
        Send(value, final: false);
    }

    private void Send(double value, bool final)
    {
        _lastSentAt = _clock();
        _send(value, final);
    }
}
