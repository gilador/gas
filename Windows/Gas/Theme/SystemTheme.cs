using Microsoft.Win32;

namespace Gas.Theme;

public static class SystemTheme
{
    private const string PersonalizeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";

    public static ThemeKind Apps => ReadLight("AppsUseLightTheme") ? ThemeKind.Light : ThemeKind.Dark;

    public static ThemeKind Taskbar => ReadLight("SystemUsesLightTheme") ? ThemeKind.Light : ThemeKind.Dark;

    private static bool ReadLight(string name)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(PersonalizeKey, writable: false);
            return key?.GetValue(name) is not int value || value != 0;
        }
        catch (System.Security.SecurityException)
        {
            return true;
        }
    }
}
