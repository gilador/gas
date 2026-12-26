using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using FlaUI.Core.AutomationElements;
using FlaUI.Core.Capturing;
using FlaUI.Core.Exceptions;
using FlaUI.Core.Input;
using FlaUI.UIA3;

namespace Gas.E2E;

/// The app under test, on demo data, with its own state folder.
public sealed class GasApp : IDisposable
{
    public static readonly TimeSpan Timeout = TimeSpan.FromSeconds(10);
    public static readonly string[] Providers = ["claude", "openai", "xai", "gemini"];

    // The panel starts at the left edge: clear of the default corner, where the developer's own panel may be, and of gas's centered windows.
    // No demo number reaches 100, so no notification covers the tray and the popup.
    private const string StartSettings = """{"desktopPanelOriginX":40,"desktopPanelOriginY":200,"warningThreshold":100,"criticalThreshold":100}""";

    private static readonly TimeSpan Pause = TimeSpan.FromMilliseconds(100);
    private static readonly TimeSpan LostClick = TimeSpan.FromSeconds(3);

    private readonly UIA3Automation _automation = new();
    private Process? _process;
    private string? _stateFolder;

    public void Launch(bool fresh = true, IReadOnlyDictionary<string, string>? environment = null)
    {
        Stop();
        if (fresh || _stateFolder is null)
        {
            DeleteState();
            _stateFolder = Directory.CreateTempSubdirectory("gas-e2e-").FullName;
            Directory.CreateDirectory(Path.GetDirectoryName(SettingsFile)!);
            File.WriteAllText(SettingsFile, StartSettings);
        }
        var app = Setting("GAS_E2E_APP");
        var start = new ProcessStartInfo(app) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(app)! };
        foreach (var name in start.Environment.Keys.Where(name => name.StartsWith("GAS_", StringComparison.OrdinalIgnoreCase)).ToList()) start.Environment.Remove(name);
        start.Environment["GAS_DEBUG_DEMO"] = "1";
        start.Environment["GAS_ENGINE_PATH"] = Setting("GAS_E2E_ENGINE");
        start.Environment["GAS_STATE_DIR"] = _stateFolder;
        start.Environment["GAS_UI_LOG"] = LogFile;
        foreach (var (name, value) in environment ?? new Dictionary<string, string>()) start.Environment[name] = value;
        _process = Process.Start(start);
    }

    public string SavedSettings() => ReadShared(SettingsFile);

    /// Any window of the app, or a control in one.
    public AutomationElement? Element(string id)
    {
        if (_process is not { HasExited: false } process) return null;
        foreach (var window in _automation.GetDesktop().FindAllChildren(by => by.ByProcessId(process.Id)))
        {
            if (window.Properties.AutomationId.ValueOrDefault == id) return window;
            if (window.FindFirstDescendant(by => by.ByAutomationId(id)) is { } found) return found;
        }
        return null;
    }

    public bool Shown(string id) => Bounds(id) is { IsEmpty: false };

    public Rectangle Bounds(string id) =>
        Element(id) is { } element && !element.Properties.IsOffscreen.ValueOrDefault ? element.Properties.BoundingRectangle.ValueOrDefault : Rectangle.Empty;

    public string Text(string id) => Element(id)?.Properties.Name.ValueOrDefault ?? "";

    public Rectangle PanelRect() => Bounds(Ids.Panel);

    /// The ids under one element that start with a prefix, top to bottom.
    public string[] IdsInside(string container, string prefix) =>
        (Element(container)?.FindAllDescendants() ?? [])
            .Where(element => (element.Properties.AutomationId.ValueOrDefault ?? "").StartsWith(prefix, StringComparison.Ordinal))
            .OrderBy(element => element.Properties.BoundingRectangle.ValueOrDefault.Top)
            .Select(element => element.Properties.AutomationId.Value)
            .ToArray();

    /// The time of the last fetch the popup shows, in whole seconds.
    public DateTimeOffset? UpdatedAt() =>
        DateTimeOffset.TryParse(Element(Ids.PopupUpdated)?.Properties.ItemStatus.ValueOrDefault, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var time) ? time : null;

    public void OpenPopup()
    {
        Rectangle? clicked = null;
        var sinceClick = Stopwatch.StartNew();
        foreach (var part in _automation.GetDesktop().FindFirstChild(by => by.ByClassName("Shell_TrayWnd"))?.FindAllDescendants() ?? [])
            Console.Error.WriteLine($"TRACE bar {part.Properties.ControlType.ValueOrDefault} id={part.Properties.AutomationId.ValueOrDefault} class={part.Properties.ClassName.ValueOrDefault} name={part.Properties.Name.ValueOrDefault} {part.Properties.BoundingRectangle.ValueOrDefault}");
        WaitUntil("the popup opens from the tray icon", () =>
        {
            if (Shown(Ids.Popup)) return true;
            // An icon in the overflow flyout moves once the first click has opened the flyout.
            if (Desktop.TrayIcon(_process!) is not { } icon || (icon == clicked && sinceClick.Elapsed < LostClick)) return false;
            clicked = icon;
            sinceClick.Restart();
            Console.Error.WriteLine($"TRACE click {icon}");
            Mouse.Click(Center(icon));
            Desktop.Trace(_process!);
            return false;
        });
        WaitUntilShown(Ids.Popup);
    }

    public void OpenSetup()
    {
        Click(Ids.PopupSettings);
        WaitUntilShown(Ids.Settings);
        WaitUntil("the Setup button can be clicked", () =>
        {
            if (Hittable(Ids.SettingsSetup)) return true;
            Mouse.Position = Center(Bounds(Ids.Settings));
            Mouse.Scroll(-1);
            return false;
        });
        Click(Ids.SettingsSetup);
        WaitUntilShown(Ids.Setup);
    }

    public void Click(string id)
    {
        WaitUntil($"{id} can be clicked", () => Hittable(id));
        Mouse.Click(Center(Bounds(id)));
    }

    public void WaitUntilShown(string id) => WaitUntil($"{id} is shown", () => Shown(id));

    public void WaitUntilShown(string id, string container) =>
        WaitUntil($"{id} is shown inside {container}", () => Shown(id) && Bounds(container).Contains(Bounds(id)));

    public void WaitUntil(string what, Func<bool> condition)
    {
        var watch = Stopwatch.StartNew();
        while (true)
        {
            try
            {
                if (condition()) return;
            }
            // The app may close a window or rebuild a row between two reads.
            catch (Exception error) when (error is COMException or PropertyNotSupportedException or ElementNotAvailableException or TimeoutException) { }
            if (_process is { HasExited: true }) Assert.Fail($"gas ended with code {_process.ExitCode} before: {what}");
            if (watch.Elapsed > Timeout) Assert.Fail($"not in {Timeout.TotalSeconds:0} s: {what}");
            Thread.Sleep(Pause);
        }
    }

    public void SaveEvidence(string journey)
    {
        if (Environment.GetEnvironmentVariable("GAS_E2E_OUT") is not { Length: > 0 } folder) return;
        Directory.CreateDirectory(folder);
        using (var screen = Capture.Screen()) screen.ToFile(Path.Combine(folder, $"{journey}.png"));
        if (_stateFolder is not null && File.Exists(LogFile)) File.WriteAllText(Path.Combine(folder, $"{journey}.log"), ReadShared(LogFile));
    }

    public void Dispose()
    {
        Stop();
        DeleteState();
        _automation.Dispose();
    }

    private string SettingsFile => Path.Combine(_stateFolder!, "demo", "settings.json");

    private string LogFile => Path.Combine(_stateFolder!, "ui.log");

    private static string Setting(string name) =>
        Environment.GetEnvironmentVariable(name) is { Length: > 0 } value ? value : throw new InvalidOperationException($"{name} is not set; run scripts/windows/e2e.ps1");

    private static Point Center(Rectangle bounds) => new(bounds.Left + bounds.Width / 2, bounds.Top + bounds.Height / 2);

    private static string ReadShared(string path)
    {
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(file);
            return reader.ReadToEnd();
        }
        catch (IOException)
        {
            return "";
        }
    }

    /// Something else on the desktop, such as a notification, can lie over the control.
    private bool Hittable(string id)
    {
        if (Element(id) is not { } element || !element.Properties.IsEnabled.ValueOrDefault || Bounds(id) is not { IsEmpty: false } bounds) return false;
        var walker = _automation.TreeWalkerFactory.GetRawViewWalker();
        for (var hit = _automation.FromPoint(Center(bounds)); hit is not null; hit = walker.GetParent(hit))
        {
            if (hit.Properties.ProcessId.ValueOrDefault != _process!.Id) return false;
            if (hit.Properties.AutomationId.ValueOrDefault == id) return true;
        }
        return false;
    }

    /// Asks gas to quit the way a newer copy does, so that Explorer keeps no dead tray icon.
    private void Stop()
    {
        if (_process is not { } process) return;
        _process = null;
        using (process)
        {
            if (process.HasExited) return;
            var key = Path.GetFullPath(_stateFolder!).ToUpperInvariant();
            var suffix = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(key)))[..16].ToLowerInvariant();
            if (EventWaitHandle.TryOpenExisting($@"Local\gas.ui.quit.{suffix}", out var quit))
            {
                using (quit) quit.Set();
                if (process.WaitForExit(Timeout)) return;
            }
            process.Kill(entireProcessTree: true);
            process.WaitForExit(Timeout);
        }
    }

    private void DeleteState()
    {
        if (_stateFolder is null) return;
        try
        {
            Directory.Delete(_stateFolder, recursive: true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        _stateFolder = null;
    }
}

public abstract class GasTestCase
{
    protected static void Journey(Action<GasApp> steps, [CallerMemberName] string name = "")
    {
        using var gas = new GasApp();
        try
        {
            steps(gas);
        }
        catch
        {
            gas.SaveEvidence(name);
            throw;
        }
    }
}
