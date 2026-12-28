using System.Text.Json;

namespace Gas.Core;

public static class SettingValues
{
    public static bool Bool(IReadOnlyDictionary<string, JsonElement>? settings, string key, bool fallback) =>
        settings is not null && settings.TryGetValue(key, out var value) && value.ValueKind is JsonValueKind.True or JsonValueKind.False
            ? value.GetBoolean()
            : fallback;

    public static double Number(IReadOnlyDictionary<string, JsonElement>? settings, string key, double fallback) =>
        OptionalNumber(settings, key) ?? fallback;

    public static double? OptionalNumber(IReadOnlyDictionary<string, JsonElement>? settings, string key) =>
        settings is not null && settings.TryGetValue(key, out var value) && value.ValueKind == JsonValueKind.Number && value.TryGetDouble(out var number)
            ? number
            : null;

    public static string Text(IReadOnlyDictionary<string, JsonElement>? settings, string key, string fallback) =>
        settings is not null && settings.TryGetValue(key, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString() ?? fallback
            : fallback;

    public static bool Has(IReadOnlyDictionary<string, JsonElement>? settings, string key) =>
        settings is not null && settings.ContainsKey(key);
}

public static class SettingKeys
{
    public const string WarningThreshold = "warningThreshold";
    public const string CriticalThreshold = "criticalThreshold";
    public const string UsageDisplay = "usageDisplay";
    public const string ShowResetCountdown = "showResetCountdown";
    public const string ShowTimeToEmpty = "showTimeToEmpty";
    public const string ShowDesktopPanel = "showDesktopPanel";
    public const string PanelExtended = "panelExtended";
    public const string PanelMinimized = "panelMinimized";
    public const string PanelHorizontal = "panelHorizontal";
    public const string PanelTransparency = "panelTransparency";
    public const string HolidayDecoration = "holidayDecoration";
    public const string PanelOriginX = "desktopPanelOriginX";
    public const string PanelOriginY = "desktopPanelOriginY";
    public const string RenewClaudeToken = "renewClaudeToken";
    public const string RenewOpenAIToken = "renewOpenAIToken";
    public const string LaunchAtLogin = "launchAtLogin";
    public const string CheckForUpdates = "checkForUpdates";
    public const string SetupShown = "setupShown";
    public const string NotifyNewReset = "notifyNewReset";

    public static string ProviderEnabled(string id) => $"providerEnabled.{id}";
}
