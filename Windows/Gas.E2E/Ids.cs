namespace Gas.E2E;

public static class Ids
{
    public const string Popup = "popup";
    public const string PopupUpdated = "popup.updated";
    public const string PopupRefresh = "popup.refresh";
    public const string PopupSettings = "popup.settings";
    public const string PopupSetup = "popup.setup";
    public const string PopupQuit = "popup.quit";
    public const string PopupWhatsNew = "popup.whatsnew";
    public const string PopupUpdate = "popup.update";
    public const string PopupDevBuild = "popup.devbuild";
    public const string Panel = "panel";
    public const string PanelHoliday = "panel.holiday";
    public const string Settings = "settings";
    public const string RenewOpenAIToken = "settings.renewOpenAIToken";
    public const string UsageDisplay = "settings.usageDisplay";
    public const string ShowResetCountdown = "settings.showResetCountdown";
    public const string PanelMinimized = "settings.panelMinimized";
    public const string PanelExtended = "settings.panelExtended";
    public const string PanelHorizontal = "settings.panelHorizontal";
    public const string HolidayDecoration = "settings.holidayDecoration";
    public const string Dialog = "dialog";
    public const string DialogPrimary = "dialog.primary";
    public const string DialogSecondary = "dialog.secondary";
    public const string WhatsNew = "whatsnew";
    public const string WhatsNewItems = "whatsnew.item.";
    public const string WhatsNewEarlier = "whatsnew.earlier";
    public const string WhatsNewDone = "whatsnew.done";
    public const string SettingsSetup = "settings.setup";
    public const string Setup = "setup";
    public const string SetupRows = "setup.row.";

    public static string PopupProvider(string provider) => $"popup.provider.{provider}";
    public static string LimitValue(string provider, string limit) => $"{PopupProvider(provider)}.limit.{limit}.value";
    public static string LimitReset(string provider, string limit) => $"{PopupProvider(provider)}.limit.{limit}.reset";
    public static string Resets(string provider) => $"{PopupProvider(provider)}.resets";
    public static string UseReset(string provider) => $"{PopupProvider(provider)}.useReset";
    public static string SettingsProvider(string provider) => $"settings.provider.{provider}";
    public static string SettingsSidebar(string section) => $"settings.sidebar.{section}";
    public static string SettingsSection(string section) => $"settings.section.{section}";
    public static string WhatsNewItem(int index) => $"{WhatsNewItems}{index}";
    public static string PanelProvider(string provider) => $"panel.provider.{provider}";
    public static string SetupRow(string provider) => SetupRows + provider;

    /// The section that holds a control.
    public static string SectionOf(string control) => control switch
    {
        PanelMinimized or PanelExtended or PanelHorizontal or HolidayDecoration => "floatingPanel",
        UsageDisplay or ShowResetCountdown => "display",
        _ => "providers",
    };
}
