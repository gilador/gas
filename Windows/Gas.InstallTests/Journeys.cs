using System.Diagnostics;
using System.Runtime.CompilerServices;

namespace Gas.InstallTests;

/// The I rows of docs/e2e-journeys.md.
public sealed class Journeys
{
    [Fact]
    public void I01_FreshInstall() => Journey((gas, _) =>
    {
        gas.Install(Run.Setup(Run.NewFiles, Run.NewVersion));
        gas.CheckRunning(Run.NewVersion);
        Assert.True(InstalledGas.HasShortcut, "no gas in the Start menu");
        Run.WaitUntil("gas is set to start at login", 10, () => InstalledGas.StartsAtLogin == $"\"{InstalledGas.Exe}\"");
        gas.OpenPopup();
        gas.WaitForText("Claude");
    });

    [Fact]
    public void I02_InstallOverARunningGas() => Journey((gas, _) =>
    {
        var before = gas.InstallOldWithSettings();
        gas.Install(Run.Setup(Run.NewFiles, Run.NewVersion));
        CheckReplaced(gas, before);
    });

    [Fact]
    public void I03_UpdateFromInsideGas() => Journey((gas, feed) =>
    {
        var before = gas.InstallOldWithSettings();
        ClickUpdate(gas, feed);
        Run.WaitUntil($"gas {Run.NewVersion} runs", 120, () => InstalledGas.Pids("Gas") is [var now] && now != before);
        CheckReplaced(gas, before);
        Assert.Contains(feed.Requests(), line => line.StartsWith($"release-assets.githubusercontent.com GET /{Run.SetupName(Run.NewVersion)} ", StringComparison.Ordinal));
        feed.WaitForPageCheckBy(Run.NewVersion);
        gas.OpenPopup();
        gas.WaitForText("Claude");
        Assert.DoesNotContain(gas.Texts(), text => text.Contains("is available"));
    });

    [Fact]
    public void I04_BadDownload() => Journey(corrupt: true, steps: (gas, feed) =>
    {
        var before = gas.InstallOldWithSettings();
        ClickUpdate(gas, feed);
        gas.WaitForText("Update failed: the checksum does not match", 60);
        Assert.Empty(InstalledGas.Pids(Path.GetFileNameWithoutExtension(Run.SetupName(Run.NewVersion))));
        Assert.Empty(Directory.Exists(InstalledGas.Updates) ? Directory.GetFiles(InstalledGas.Updates) : []);
        Assert.Equal(before, gas.CheckRunning(Run.OldVersion));
    });

    [Fact]
    public void I05_Uninstall() => Journey((gas, _) =>
    {
        gas.InstallOldWithSettings();
        gas.Install(Run.Setup(Run.NewFiles, Run.NewVersion));
        gas.CheckRunning(Run.NewVersion);
        InstalledGas.Uninstall();
        Assert.False(InstalledGas.HasFolder, "the app folder is still there");
        Assert.False(InstalledGas.HasShortcut, "gas is still in the Start menu");
        Assert.Null(InstalledGas.StartsAtLogin);
        Assert.Empty(InstalledGas.Pids("Gas"));
        Assert.Empty(InstalledGas.Pids("gas-engine"));
        InstalledGas.CheckSettings();
    });

    private static void ClickUpdate(InstalledGas gas, Feed feed)
    {
        feed.WaitForCheckBy(Run.OldVersion);
        gas.OpenPopup();
        gas.WaitForText($"gas {Run.NewVersion} is available");
        gas.ClickButton("Update");
    }

    private static void CheckReplaced(InstalledGas gas, int before)
    {
        var now = gas.CheckRunning(Run.NewVersion);
        Assert.NotEqual(before, now);
        // ADR 0029: started by the installer itself, gas cannot follow the links of the Codex installer.
        Assert.Equal("explorer", InstalledGas.ParentOf(now));
        InstalledGas.CheckSettings();
    }

    private static void Journey(Action<InstalledGas, Feed> steps, bool corrupt = false, [CallerMemberName] string name = "")
    {
        using var feed = new Feed(name, corrupt);
        using var gas = new InstalledGas(name);
        try
        {
            steps(gas, feed);
        }
        catch
        {
            try { gas.SaveEvidence(); } catch (Exception error) { Debug.WriteLine(error); }
            throw;
        }
    }
}
