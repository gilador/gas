namespace Gas.E2E;

public static class Ids
{
    public const string Popup = "popup";
    public const string PopupUpdated = "popup.updated";
    public const string PopupRefresh = "popup.refresh";
    public const string PopupSettings = "popup.settings";
    public const string PopupSetup = "popup.setup";
    public const string PopupQuit = "popup.quit";
    public const string Panel = "panel";
    public const string Settings = "settings";
    public const string SettingsSetup = "settings.setup";
    public const string Setup = "setup";
    public const string SetupRows = "setup.row.";

    public static string PopupProvider(string provider) => $"popup.provider.{provider}";
    public static string LimitValue(string provider, string limit) => $"{PopupProvider(provider)}.limit.{limit}.value";
    public static string LimitReset(string provider, string limit) => $"{PopupProvider(provider)}.limit.{limit}.reset";
    public static string PanelProvider(string provider) => $"panel.provider.{provider}";
    public static string SetupRow(string provider) => SetupRows + provider;
}
