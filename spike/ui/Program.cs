using System.Diagnostics;
using FlaUI.Core.AutomationElements;
using FlaUI.Core.Capturing;
using FlaUI.Core.Definitions;
using FlaUI.UIA3;

var outDir = args[0];
using var uia = new UIA3Automation();
var desktop = uia.GetDesktop();
var gas = Process.GetProcessesByName("Gas").Single();
void Shot(string name) { try { Capture.Screen().ToFile(Path.Combine(outDir, name + ".png")); } catch (Exception e) { Console.WriteLine($"screenshot {name}: {e.Message}"); } }
string Safe(Func<string> f) { try { return f(); } catch (Exception e) { return "<" + e.GetType().Name + ">"; } }
void Dump(string title, AutomationElement root)
{
    Console.WriteLine($"-- {title}");
    foreach (var e in root.FindAllDescendants())
        Console.WriteLine($"   {Safe(() => e.ControlType.ToString())} id='{Safe(() => e.AutomationId)}' name='{Safe(() => e.Name)}' class='{Safe(() => e.ClassName)}' {Safe(() => e.BoundingRectangle.ToString())} off={Safe(() => e.IsOffscreen.ToString())}");
}
AutomationElement[] GasWindows() => desktop.FindAllChildren(c => c.ByProcessId(gas.Id));
AutomationElement InGas(Func<AutomationElement, bool> match) =>
    GasWindows().SelectMany(w => w.FindAllDescendants()).FirstOrDefault(e => { try { return match(e); } catch { return false; } });
AutomationElement Tray(string cls) => desktop.FindFirstChild(c => c.ByClassName(cls));
AutomationElement Icon(string cls) => Tray(cls)?.FindAllDescendants(c => c.ByControlType(ControlType.Button)).FirstOrDefault(b => Safe(() => b.Name).StartsWith("gas", StringComparison.OrdinalIgnoreCase) || Safe(() => b.Name).Contains("Claude"));

Shot("1-start");
if (Tray("Shell_TrayWnd") is { } bar) Dump("taskbar", bar); else Console.WriteLine("NO TASKBAR");
foreach (var w in GasWindows()) Dump($"gas window '{Safe(() => w.Name)}' {w.BoundingRectangle}", w);

var icon = Icon("Shell_TrayWnd");
if (icon is null)
{
    Console.WriteLine("icon not in the taskbar, opening the overflow");
    var chevron = Tray("Shell_TrayWnd")?.FindAllDescendants(c => c.ByControlType(ControlType.Button)).FirstOrDefault(b => Safe(() => b.Name).Contains("Chevron") || Safe(() => b.Name).Contains("hidden icons"));
    chevron?.Click();
    Thread.Sleep(1000);
    Shot("2-overflow");
    foreach (var cls in new[] { "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland" })
    {
        if (Tray(cls) is { } o) Dump(cls, o);
        icon ??= Icon(cls);
    }
}
if (icon is null) { Console.WriteLine("RESULT tray-icon: not found"); return 1; }
Console.WriteLine($"RESULT tray-icon: '{icon.Name}'");

var found = false;
var limit = Stopwatch.StartNew();
while (limit.Elapsed < TimeSpan.FromSeconds(100))
{
    if (InGas(e => e.Name.Contains("9.9.9 is available")) is { } text) { Console.WriteLine($"RESULT banner: '{text.Name}'"); found = true; break; }
    if (InGas(e => e.ControlType == ControlType.Button && e.Name == "Refresh") is null) { try { icon.Click(); } catch (Exception e) { Console.WriteLine("click: " + e.Message); } }
    Thread.Sleep(3000);
}
Shot("3-popup");
foreach (var w in GasWindows()) Dump($"gas window '{Safe(() => w.Name)}' {w.BoundingRectangle}", w);
if (!found) { Console.WriteLine("RESULT banner: not seen"); return 1; }
var update = InGas(e => e.ControlType == ControlType.Button && e.Name == "Update");
Console.WriteLine($"RESULT update-button: {(update is null ? "not found" : "found")}");
if (update is null) return 1;
update.Click();
for (var i = 0; i < 40; i++)
{
    if (InGas(e => e.Name.StartsWith("Update failed")) is { } failed) { Console.WriteLine($"RESULT after-click: '{failed.Name}'"); Shot("4-after"); return 0; }
    Thread.Sleep(500);
}
Console.WriteLine("RESULT after-click: no failure text");
Shot("4-after");
return 1;
