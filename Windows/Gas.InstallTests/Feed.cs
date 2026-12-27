using System.Diagnostics;

namespace Gas.InstallTests;

/// The stand-in for GitHub, scripts/e2e/update-feed.py. The script has already pointed GitHub's names at this machine.
internal sealed class Feed : IDisposable
{
    private readonly Process _process;
    private readonly string _log;

    public Feed(string journey, bool corrupt)
    {
        _log = Path.Combine(Run.Out, $"{journey}-feed.log");
        File.Delete(_log);
        var start = new ProcessStartInfo("python") { UseShellExecute = false };
        string[] arguments = [Run.Setting("GAS_INSTALL_FEED"), "--version", Run.NewVersion, "--installed", Run.OldVersion,
            "--files", Run.NewFiles, "--cert", Run.Setting("GAS_INSTALL_CERT"), "--log", _log];
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        if (corrupt) start.ArgumentList.Add("--corrupt");
        _process = Process.Start(start)!;
        Run.WaitUntil("the release feed starts", 20, () => Requests().Contains("READY"));
    }

    public string[] Requests()
    {
        try
        {
            using var file = new FileStream(_log, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            using var reader = new StreamReader(file);
            return reader.ReadToEnd().Split('\n');
        }
        catch (IOException)
        {
            return [];
        }
    }

    public void WaitForCheckBy(string version) =>
        Run.WaitUntil($"gas {version} asks for the latest release", 90, () => Requests().Contains($"api.github.com GET /repos/gilador/gas/releases/latest gas/{version}"));

    public void Dispose()
    {
        _process.Kill(entireProcessTree: true);
        _process.WaitForExit();
        _process.Dispose();
    }
}
