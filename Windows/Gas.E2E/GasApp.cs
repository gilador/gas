using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using FlaUI.Core.AutomationElements;
using FlaUI.Core.Capturing;
using FlaUI.Core.Definitions;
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
    private static readonly TimeSpan Settled = TimeSpan.FromMilliseconds(300);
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

    public bool Running => _process is { HasExited: false };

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

    public bool Enabled(string id) => Element(id)?.Properties.IsEnabled.ValueOrDefault == true;

    public bool Selected(string id) => Element(id)?.Patterns.SelectionItem.PatternOrDefault?.IsSelected.ValueOrDefault == true;

    public bool? IsOn(string id) => Element(id)?.Patterns.Toggle.PatternOrDefault?.ToggleState.ValueOrDefault is { } state ? state == ToggleState.On : null;

    /// What a demo run tells tests about an element and shows to nobody.
    public string DemoStatus(string id) => Element(id)?.Properties.ItemStatus.ValueOrDefault ?? "";

    public string Text(string id) => Element(id)?.Properties.Name.ValueOrDefault ?? "";

    /// The number the popup shows for a limit.
    public int? Percent(string provider, string limit) =>
        int.TryParse(string.Concat(Text(Ids.LimitValue(provider, limit)).TakeWhile(char.IsAsciiDigit)), out var percent) ? percent : null;

    public Rectangle PanelRect() => Bounds(Ids.Panel);

    /// The panel once it meets the condition and nothing moves it any more.
    public Rectangle SettledPanel(string what, Func<Rectangle, bool> condition)
    {
        var last = Rectangle.Empty;
        var still = Stopwatch.StartNew();
        WaitUntil(what, () =>
        {
            var now = PanelRect();
            if (now != last)
            {
                last = now;
                still.Restart();
            }
            return !now.IsEmpty && condition(now) && still.Elapsed >= Settled;
        });
        return last;
    }

    /// The ids under one element that start with a prefix, top to bottom.
    public string[] IdsInside(string container, string prefix) =>
        (Element(container)?.FindAllDescendants() ?? [])
            .Where(element => (element.Properties.AutomationId.ValueOrDefault ?? "").StartsWith(prefix, StringComparison.Ordinal))
            .Where(element => !element.Properties.IsOffscreen.ValueOrDefault)
            .OrderBy(element => element.Properties.BoundingRectangle.ValueOrDefault.Top)
            .Select(element => element.Properties.AutomationId.Value)
            .ToArray();

    /// The time of the last fetch the popup shows, in whole seconds.
    public DateTimeOffset? UpdatedAt() =>
        DateTimeOffset.TryParse(DemoStatus(Ids.PopupUpdated), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var time) ? time : null;

    public void OpenPopup()
    {
        Rectangle? clicked = null;
        var sinceClick = Stopwatch.StartNew();
        WaitUntil("the popup opens from the tray icon", () =>
        {
            if (Shown(Ids.Popup)) return true;
            // An icon in the overflow flyout moves once the first click has opened the flyout.
            if (Desktop.TrayIcon(_process!) is not { } icon || (icon == clicked && sinceClick.Elapsed < LostClick)) return false;
            clicked = icon;
            sinceClick.Restart();
            Mouse.Click(Center(icon));
            return false;
        });
        WaitUntilShown(Ids.Popup);
    }

    public void OpenSettings()
    {
        OpenPopup();
        Click(Ids.PopupSettings);
        WaitUntilShown(Ids.Settings);
    }

    public void OpenSetup()
    {
        OpenSettings();
        BringIntoSettings(Ids.SettingsSetup);
        Click(Ids.SettingsSetup);
        WaitUntilShown(Ids.Setup);
    }

    /// Settings has to be open.
    public void SetToggle(string id, bool on)
    {
        BringIntoSettings(id);
        WaitUntil($"{id} has a state", () => IsOn(id) is not null);
        if (IsOn(id) == on) return;
        Click(id);
        WaitUntil($"{id} is {(on ? "on" : "off")} after a click", () => IsOn(id) == on);
    }

    /// Quits as a user does, and tells how long gas took after the yes.
    public TimeSpan Quit()
    {
        OpenPopup();
        Click(Ids.PopupQuit);
        WaitUntilShown(Ids.Dialog);
        Click(Ids.DialogPrimary);
        var watch = Stopwatch.StartNew();
        Assert.True(_process!.WaitForExit(Timeout), $"not in {Timeout.TotalSeconds:0} s: gas quits after a yes");
        return watch.Elapsed;
    }

    public void CancelDialog()
    {
        Click(Ids.DialogSecondary);
        WaitUntilGone(Ids.Dialog, "the dialog closes after Cancel");
    }

    public void Click(string id)
    {
        var target = Rectangle.Empty;
        WaitUntil($"{id} can be clicked", () =>
        {
            if (!Hittable(id)) return false;
            target = Bounds(id);
            return !target.IsEmpty;
        });
        Mouse.Click(Center(target));
    }

    /// Presses in the middle of an element and lets go at a distance from there.
    public void Drag(string id, Size move)
    {
        var target = Rectangle.Empty;
        WaitUntil($"{id} can be dragged", () =>
        {
            if (!Hittable(id)) return false;
            target = Bounds(id);
            return !target.IsEmpty;
        });
        Mouse.Position = Center(target);
        Mouse.Down(MouseButton.Left);
        try
        {
            Mouse.MoveTo(Center(target) + move);
        }
        finally
        {
            Mouse.Up(MouseButton.Left);
        }
    }

    public void WaitUntilShown(string id) => WaitUntil($"{id} is shown", () => Shown(id));

    public void WaitUntilShown(string id, string container) =>
        WaitUntil($"{id} is shown inside {container}", () => Shown(id) && Bounds(container).Contains(Bounds(id)));

    /// Gone for a moment is not enough: a row is also away while the popup builds it again.
    public void WaitUntilGone(string id, string what)
    {
        var gone = Stopwatch.StartNew();
        WaitUntil(what, () =>
        {
            if (Shown(id)) gone.Restart();
            return gone.Elapsed >= Settled;
        });
    }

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

    /// Goes there through the sidebar, as a user does.
    private void BringIntoSettings(string id)
    {
        if (!Hittable(id)) Click(Ids.SettingsSidebar(Ids.SectionOf(id)));
        var last = Rectangle.Empty;
        WaitUntil($"{id} is in view in Settings and the page stands still", () =>
        {
            var before = last;
            last = Bounds(id);
            return last == before && Hittable(id);
        });
    }

    /// Something else on the desktop, such as a notification, can lie over the control.
    public bool Hittable(string id)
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
