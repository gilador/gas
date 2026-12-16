using Gas.Protocol;
using Gas.Theme;

namespace Gas.Tray;

public sealed record TrayContent(string Text, string Severity, bool LowFuel, bool Dot)
{
    public static TrayContent From(TrayState tray) => new(tray.Text, tray.Severity, tray.LowFuel, tray.Dot);
}

public sealed record TrayIconKey(TrayContent Content, int Size, ThemeKind Taskbar);

public sealed class TrayIconCache<TIcon> : IDisposable where TIcon : class, IDisposable
{
    private readonly Func<TrayIconKey, TIcon> _factory;
    private TrayIconKey? _key;

    public TrayIconCache(Func<TrayIconKey, TIcon> factory) => _factory = factory;

    public TIcon? Current { get; private set; }

    public bool Update(TrayIconKey key, out TIcon? replaced)
    {
        replaced = null;
        if (Current is not null && key == _key) return false;
        replaced = Current;
        Current = _factory(key);
        _key = key;
        return true;
    }

    public void Dispose()
    {
        Current?.Dispose();
        Current = null;
        _key = null;
    }
}

public static class TooltipText
{
    public const int NotifyIconLimit = 127;

    public static string Truncate(string? text, int limit = NotifyIconLimit)
    {
        if (string.IsNullOrEmpty(text)) return "gas";
        if (text.Length <= limit) return text;
        var cut = limit - 1;
        if (char.IsHighSurrogate(text[cut - 1])) cut--;
        return text[..cut].TrimEnd('\n', ' ') + "…";
    }
}
