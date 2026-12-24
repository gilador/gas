using Gas.Protocol;

namespace Gas.Core;

public sealed record SetupTrigger(bool OpenSetup, bool MarkSetupShown)
{
    public static readonly SetupTrigger None = new(false, false);
}

public sealed class SetupTriggers
{
    private int? _lastOpenRequest;
    private bool _firstRunHandled;

    public SetupTrigger Accept(StateMessage state)
    {
        var open = false;
        if (state.Setup is { } setup)
        {
            if (_lastOpenRequest is { } last && setup.OpenRequest > last) open = true;
            _lastOpenRequest = setup.OpenRequest;
        }
        var mark = false;
        if (!_firstRunHandled && state.FirstRun is { Ready: true } firstRun)
        {
            _firstRunHandled = true;
            mark = true;
            if (firstRun.OpenSetup) open = true;
        }
        return open || mark ? new SetupTrigger(open, mark) : SetupTrigger.None;
    }
}

public abstract record SetupButtonAction
{
    private SetupButtonAction() { }

    public sealed record Send(EngineCommand Command) : SetupButtonAction;

    public sealed record OpenPage(string Url) : SetupButtonAction;

    public sealed record Ignore : SetupButtonAction;
}

public static class SetupButtons
{
    public const string SetUp = "setUp";
    public const string TryAgain = "tryAgain";
    public const string Use = "use";
    public const string DontUse = "dontUse";
    public const string OpenInstallPage = "openInstallPage";

    private static readonly HashSet<string> EngineActions = [SetUp, TryAgain, Use, DontUse];

    public static SetupButtonAction For(SetupRow row, string buttonId)
    {
        if (EngineActions.Contains(buttonId) && row.Provider.Length > 0) return new SetupButtonAction.Send(new SetupCommand(row.Provider, buttonId));
        if (buttonId == OpenInstallPage && InstallPages.Allowed(row.InstallPageUrl) is { } url) return new SetupButtonAction.OpenPage(url);
        return new SetupButtonAction.Ignore();
    }

    public static bool CancelOnClose(SetupState? setup) =>
        setup is not null && (setup.Busy || setup.Rows.Any(row => row.Busy));
}

public static class InstallPages
{
    // The engine's Windows install pages (CLIToolWindows.windowsInstallPage); a path prefix of "/" allows the whole host.
    public static readonly IReadOnlyList<(string Host, string PathPrefix)> AllowList =
    [
        ("code.claude.com", "/"),
        ("github.com", "/openai/codex"),
        ("x.ai", "/cli"),
        ("antigravity.google", "/download"),
    ];

    public static string? Allowed(string? text)
    {
        if (string.IsNullOrWhiteSpace(text) || text.Any(char.IsWhiteSpace) || text.Contains('\\')) return null;
        if (!Uri.TryCreate(text, UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme != Uri.UriSchemeHttps || !uri.IsDefaultPort || uri.UserInfo.Length > 0) return null;
        var host = uri.IdnHost.TrimEnd('.');
        foreach (var (allowedHost, prefix) in AllowList)
        {
            if (!string.Equals(host, allowedHost, StringComparison.OrdinalIgnoreCase)) continue;
            if (PathMatches(uri.AbsolutePath, prefix)) return uri.AbsoluteUri;
        }
        return null;
    }

    private static bool PathMatches(string path, string prefix) =>
        prefix == "/"
        || string.Equals(path, prefix, StringComparison.OrdinalIgnoreCase)
        || path.StartsWith(prefix + "/", StringComparison.OrdinalIgnoreCase);
}
