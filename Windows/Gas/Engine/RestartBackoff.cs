namespace Gas.Engine;

public sealed class RestartBackoff
{
    public static readonly TimeSpan HealthyRun = TimeSpan.FromMinutes(1);

    private static readonly TimeSpan[] Steps =
    [
        TimeSpan.FromSeconds(1),
        TimeSpan.FromSeconds(2),
        TimeSpan.FromSeconds(5),
        TimeSpan.FromSeconds(15),
        TimeSpan.FromSeconds(60),
    ];

    private int _failures;

    public TimeSpan NextDelay(TimeSpan lastRunTime)
    {
        if (lastRunTime >= HealthyRun) _failures = 0;
        var delay = Steps[Math.Min(_failures, Steps.Length - 1)];
        _failures++;
        return delay;
    }

    public void Reset() => _failures = 0;
}
