using Microsoft.Win32;

namespace Gas.Login;

public interface ILoginItemStore
{
    string? Read();

    void Write(string command);

    void Remove();
}

public enum LoginItemChange
{
    None,
    Write,
    Remove,
}

public static class LaunchAtLogin
{
    public const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public const string ValueName = "gas";

    public static string CommandFor(string exePath) => $"\"{exePath}\"";

    public const bool DefaultEnabled = true;

    public static bool Enabled(IReadOnlyDictionary<string, System.Text.Json.JsonElement>? settings) =>
        Gas.Core.SettingValues.Bool(settings, Gas.Core.SettingKeys.LaunchAtLogin, DefaultEnabled);

    public static LoginItemChange Decide(bool enabled, string? current, string expected)
    {
        if (enabled) return string.Equals(current, expected, StringComparison.OrdinalIgnoreCase) ? LoginItemChange.None : LoginItemChange.Write;
        return current is null ? LoginItemChange.None : LoginItemChange.Remove;
    }

    public static LoginItemChange Apply(bool enabled, string exePath, ILoginItemStore store)
    {
        var expected = CommandFor(exePath);
        var change = Decide(enabled, store.Read(), expected);
        switch (change)
        {
            case LoginItemChange.Write:
                store.Write(expected);
                break;
            case LoginItemChange.Remove:
                store.Remove();
                break;
        }
        return change;
    }

    public static bool UsesRealRegistry(Func<string, string?> environment, bool debugBuild) =>
        !debugBuild
        && string.IsNullOrWhiteSpace(environment("GAS_STATE_DIR"))
        && string.IsNullOrWhiteSpace(environment("GAS_DEBUG_DEMO"));

    public static ILoginItemStore CreateStore(Func<string, string?> environment, bool debugBuild, Action<string> log) =>
        UsesRealRegistry(environment, debugBuild) ? new RegistryLoginItemStore() : new DryRunLoginItemStore(log);

    public static bool IsDebugBuild
    {
        get
        {
#if DEBUG
            return true;
#else
            return false;
#endif
        }
    }
}

public sealed class RegistryLoginItemStore : ILoginItemStore
{
    public string? Read()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(LaunchAtLogin.RunKey, writable: false);
            return key?.GetValue(LaunchAtLogin.ValueName) as string;
        }
        catch (Exception error) when (error is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
            return null;
        }
    }

    public void Write(string command)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(LaunchAtLogin.RunKey, writable: true);
            key.SetValue(LaunchAtLogin.ValueName, command, RegistryValueKind.String);
        }
        catch (Exception error) when (error is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
        }
    }

    public void Remove()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(LaunchAtLogin.RunKey, writable: true);
            key?.DeleteValue(LaunchAtLogin.ValueName, throwOnMissingValue: false);
        }
        catch (Exception error) when (error is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
        }
    }
}

public sealed class DryRunLoginItemStore : ILoginItemStore
{
    private readonly Action<string> _log;
    private string? _value;

    public DryRunLoginItemStore(Action<string> log)
    {
        _log = log;
    }

    public string? Read() => _value;

    public void Write(string command)
    {
        _value = command;
        _log($"launch at login (dry run): would set HKCU\\{LaunchAtLogin.RunKey}\\{LaunchAtLogin.ValueName} = {command}");
    }

    public void Remove()
    {
        _value = null;
        _log($"launch at login (dry run): would remove HKCU\\{LaunchAtLogin.RunKey}\\{LaunchAtLogin.ValueName}");
    }
}
