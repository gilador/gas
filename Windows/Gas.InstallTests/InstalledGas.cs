using System.Diagnostics;
using System.Drawing;
using System.Management;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using FlaUI.Core.AutomationElements;
using FlaUI.Core.Capturing;
using FlaUI.Core.Definitions;
using FlaUI.Core.Exceptions;
using FlaUI.Core.Input;
using FlaUI.UIA3;
using Gas.E2E;
using Microsoft.Win32;

namespace Gas.InstallTests;

/// The gas that is installed on this machine, driven as a user would. Every journey starts and ends without one.
internal sealed class InstalledGas : IDisposable
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\{2dc0d203-1378-4f77-94c4-b82e443744e0}_is1";

    // None of these is the default, so a lost settings file shows.
    private const string Settings = """{"panelExtended":true,"usageDisplay":"used","desktopPanelOriginX":120,"desktopPanelOriginY":240,"setupShown":true}""";

    private static readonly string LocalData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    private static readonly string Folder = Path.Combine(LocalData, "Programs", "gas");
    private static readonly string Data = Path.Combine(LocalData, "gas");
    private static readonly string Shortcut = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "gas.lnk");

    private readonly UIA3Automation _automation = new();
    private readonly string _journey;

    public InstalledGas(string journey)
    {
        _journey = journey;
        Clean();
    }

    public static string Exe => Path.Combine(Folder, "Gas.exe");

    public static string Updates => Path.Combine(Data, "updates");

    public static string? StartsAtLogin => Registry.CurrentUser.OpenSubKey(RunKey)?.GetValue("gas") as string;

    public static bool HasShortcut => File.Exists(Shortcut);

    public static bool HasFolder => Directory.Exists(Folder);

    public static string Version() => FileVersionInfo.GetVersionInfo(Exe) is var info ? $"{info.FileMajorPart}.{info.FileMinorPart}.{info.FileBuildPart}" : "";

    public void Install(string setup)
    {
        var log = Path.Combine(Run.Out, $"{_journey}-{Path.GetFileNameWithoutExtension(setup)}.log");
        using var process = Process.Start(new ProcessStartInfo(setup, ["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", $"/LOG={log}"]) { UseShellExecute = false })!;
        // The installer only: gas is a child of it and does not end.
        Assert.True(process.WaitForExit(120_000), "the installer did not finish in 120 s");
        Assert.Equal(0, process.ExitCode);
    }

    public static void Uninstall()
    {
        if (Registry.CurrentUser.OpenSubKey(UninstallKey)?.GetValue("UninstallString") is not string command) return;
        using var process = Process.Start(new ProcessStartInfo(command.Trim('"'), ["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"]) { UseShellExecute = false })!;
        Run.WaitUntil("gas is uninstalled", 60, () => Registry.CurrentUser.OpenSubKey(UninstallKey) is null && !HasFolder);
    }

    /// The previous release with settings of its own, running.
    public int InstallOldWithSettings()
    {
        Install(Run.Setup(Run.OldFiles, Run.OldVersion));
        CheckRunning(Run.OldVersion);
        Quit();
        File.WriteAllText(SettingsFile, Settings);
        Process.Start(new ProcessStartInfo("explorer.exe", [Exe]) { UseShellExecute = false })!.Dispose();
        return CheckRunning(Run.OldVersion);
    }

    /// One gas with one engine, of this version, from the install folder.
    public int CheckRunning(string version)
    {
        Run.WaitUntil("gas and its engine run", 30, () => Pids("Gas").Length > 0 && Pids("gas-engine").Length > 0);
        // A second copy would show up within moments of the first.
        Thread.Sleep(3000);
        var gas = Assert.Single(Pids("Gas"));
        Assert.Single(Pids("gas-engine"));
        Assert.Equal(version, Version());
        using var process = Process.GetProcessById(gas);
        Assert.Equal(Exe, process.MainModule!.FileName, ignoreCase: true);
        return gas;
    }

    public static int[] Pids(string name)
    {
        var all = Process.GetProcessesByName(name);
        try
        {
            return all.Select(process => process.Id).ToArray();
        }
        finally
        {
            foreach (var process in all) process.Dispose();
        }
    }

    public static string ParentOf(int pid)
    {
        using var search = new ManagementObjectSearcher($"SELECT ParentProcessId FROM Win32_Process WHERE ProcessId = {pid}");
        var parent = search.Get().Cast<ManagementBaseObject>().Select(found => (int)(uint)found["ParentProcessId"]).Single();
        try
        {
            using var process = Process.GetProcessById(parent);
            return process.ProcessName;
        }
        catch (ArgumentException)
        {
            return "(ended)";
        }
    }

    public static void CheckSettings()
    {
        var expected = JsonNode.Parse(Settings)!.AsObject();
        var saved = JsonNode.Parse(File.ReadAllText(SettingsFile))!.AsObject();
        foreach (var (key, value) in expected) Assert.True(JsonNode.DeepEquals(value, saved[key]), $"the setting {key} is {saved[key]?.ToJsonString() ?? "gone"}, not {value!.ToJsonString()}");
    }

    public void OpenPopup()
    {
        Rectangle? clicked = null;
        var sinceClick = Stopwatch.StartNew();
        Run.WaitUntil("the popup opens from the tray icon", 20, () => Reading(() =>
        {
            if (Popup() is not null) return true;
            using var process = Process.GetProcessById(Assert.Single(Pids("Gas")));
            // An icon in the overflow flyout moves once the first click has opened the flyout.
            if (Desktop.TrayIcon(process) is not { } icon || (icon == clicked && sinceClick.Elapsed.TotalSeconds < 3)) return false;
            clicked = icon;
            sinceClick.Restart();
            Mouse.Click(Center(icon));
            return false;
        }));
    }

    public void WaitForText(string text, int seconds = 10) => Run.WaitUntil($"the popup says '{text}'", seconds, () => Reading(() => Texts().Any(found => found.Contains(text))));

    public string[] Texts() => (Popup()?.FindAllDescendants() ?? []).Select(element => element.Properties.Name.ValueOrDefault ?? "").Where(name => name.Length > 0).ToArray();

    /// By its text: the releases before the control ids have nothing else.
    public void ClickButton(string text)
    {
        Run.WaitUntil($"the button {text} can be clicked", 10, () => Reading(() =>
        {
            var button = Popup()?.FindFirstDescendant(by => by.ByControlType(ControlType.Button).And(by.ByName(text)));
            if (button is null || button.Properties.BoundingRectangle.ValueOrDefault is not { IsEmpty: false } bounds) return false;
            Mouse.Click(Center(bounds));
            return true;
        }));
    }

    public void SaveEvidence()
    {
        using (var screen = Capture.Screen()) screen.ToFile(Path.Combine(Run.Out, $"{_journey}.png"));
        File.WriteAllLines(Path.Combine(Run.Out, $"{_journey}-popup.txt"), Texts());
    }

    public void Dispose()
    {
        _automation.Dispose();
        Clean();
    }

    private static string SettingsFile => Path.Combine(Data, "settings.json");

    private static Point Center(Rectangle bounds) => new(bounds.Left + bounds.Width / 2, bounds.Top + bounds.Height / 2);

    private static void Quit()
    {
        using (var quit = EventWaitHandle.OpenExisting(@"Local\gas.ui.quit")) quit.Set();
        Run.WaitUntil("gas quits", 10, () => Pids("Gas").Length == 0 && Pids("gas-engine").Length == 0);
    }

    private static void Clean()
    {
        Uninstall();
        if (Directory.Exists(Data)) Directory.Delete(Data, recursive: true);
    }

    private static bool Reading(Func<bool> read)
    {
        try
        {
            return read();
        }
        // gas may close a window or rebuild a row between two reads.
        catch (Exception error) when (error is COMException or PropertyNotSupportedException or ElementNotAvailableException or TimeoutException)
        {
            return false;
        }
    }

    private AutomationElement? Popup() =>
        Pids("Gas") is [var gas]
            ? _automation.GetDesktop().FindAllChildren(by => by.ByProcessId(gas)).FirstOrDefault(window => window.Properties.Name.ValueOrDefault == "gas" && !window.Properties.IsOffscreen.ValueOrDefault)
            : null;
}
