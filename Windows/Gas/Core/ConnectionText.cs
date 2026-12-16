using Gas.Engine;

namespace Gas.Core;

public static class ConnectionText
{
    public static string? Banner(EngineStatus status, bool hasState, bool stale, DateTimeOffset? generatedAt, DateTimeOffset now)
    {
        switch (status.Kind)
        {
            case EngineStatusKind.Missing:
                return "gas-engine.exe was not found next to Gas.exe. Reinstall gas.";
            case EngineStatusKind.Incompatible:
                return "This gas engine does not match this version of gas. Reinstall gas.";
        }
        if (!hasState || !stale) return null;
        var age = generatedAt is { } at ? $" Numbers from {Age(now - at)}." : "";
        return $"gas is not getting new numbers right now.{age}";
    }

    public static string Age(TimeSpan elapsed)
    {
        if (elapsed < TimeSpan.FromMinutes(1)) return "less than a minute ago";
        if (elapsed < TimeSpan.FromHours(1)) return $"{(int)elapsed.TotalMinutes}m ago";
        if (elapsed < TimeSpan.FromDays(1)) return $"{(int)elapsed.TotalHours}h {elapsed.Minutes}m ago";
        return $"{(int)elapsed.TotalDays}d ago";
    }
}
