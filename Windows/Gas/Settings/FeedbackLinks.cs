namespace Gas.Settings;

public static class FeedbackLinks
{
    public const string Repo = "https://github.com/gilador/gas";
    public const string Homepage = "https://gas.gor84.com/";
    public const string BugTemplate = "bug_report.yml";
    public const string FeatureTemplate = "feature_request.yml";

    public static string Bug(string appVersion, string os) => Issue(BugTemplate, appVersion, os);

    public static string Feature(string appVersion, string os) => Issue(FeatureTemplate, appVersion, os);

    public static string OsText(Version version) => $"Windows {version.Major}.{version.Minor}.{version.Build}";

    private static string Issue(string template, string appVersion, string os) =>
        $"{Repo}/issues/new?template={Uri.EscapeDataString(template)}&version={Uri.EscapeDataString(appVersion)}&os={Uri.EscapeDataString(os)}";
}
