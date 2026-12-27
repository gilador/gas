using System.Diagnostics;

namespace Gas.InstallTests;

/// What install-tests.ps1 hands over, and the waiting every journey does.
internal static class Run
{
    public static readonly string NewVersion = Setting("GAS_INSTALL_NEW_VERSION");
    public static readonly string OldVersion = Setting("GAS_INSTALL_OLD_VERSION");
    public static readonly string NewFiles = Setting("GAS_INSTALL_NEW");
    public static readonly string OldFiles = Setting("GAS_INSTALL_OLD");
    public static readonly string Out = Setting("GAS_INSTALL_OUT");

    public static string Setup(string folder, string version) => Path.Combine(folder, SetupName(version));

    public static string SetupName(string version) => $"gas-{version}-windows-x64.exe";

    public static string Setting(string name) =>
        Environment.GetEnvironmentVariable(name) is { Length: > 0 } value ? value : throw new InvalidOperationException($"{name} is not set; run scripts/windows/install-tests.ps1");

    public static void WaitUntil(string what, int seconds, Func<bool> condition)
    {
        var watch = Stopwatch.StartNew();
        while (!condition())
        {
            if (watch.Elapsed.TotalSeconds > seconds) Assert.Fail($"not in {seconds} s: {what}");
            Thread.Sleep(250);
        }
    }
}
