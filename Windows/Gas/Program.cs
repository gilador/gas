using System.Windows;
using Gas.Snapshot;

namespace Gas;

public sealed record CommandLine(string? SnapshotDir, string? StatePath, string? Error)
{
    public static CommandLine Parse(IReadOnlyList<string> args)
    {
        string? snapshot = null;
        string? state = null;
        for (var i = 0; i < args.Count; i++)
        {
            switch (args[i])
            {
                case "--snapshot" when i + 1 < args.Count:
                    snapshot = args[++i];
                    break;
                case "--state" when i + 1 < args.Count:
                    state = args[++i];
                    break;
                default:
                    return new CommandLine(null, null, $"Unknown argument: {args[i]}");
            }
        }
        if (state is not null && snapshot is null) return new CommandLine(null, null, "--state needs --snapshot");
        return new CommandLine(snapshot, state, null);
    }
}

public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        var options = CommandLine.Parse(args);
        if (options.Error is not null) return 64;
        CrashLog.Install();
        return options.SnapshotDir is { } snapshotDir
            ? RunSnapshot(snapshotDir, options.StatePath)
            : RunTray();
    }

    private static int RunTray()
    {
        using var instance = SingleInstance.TakeOver(TimeSpan.FromSeconds(10), Environment.GetEnvironmentVariable("GAS_STATE_DIR"));
        if (instance is null) return 1;
        var app = new App();
        app.InitializeComponent();
        CrashLog.Watch(app);
        TrayApp? tray = null;
        app.Startup += (_, _) =>
        {
            tray = new TrayApp(app);
            tray.Start();
#if DEBUG
            Core.DebugSelfTest.MaybeRun(tray);
#endif
            instance.ListenForTakeOver(() => app.Dispatcher.BeginInvoke(() => app.Shutdown()));
        };
        app.Exit += (_, _) => tray?.Dispose();
        return app.Run();
    }

    private static int RunSnapshot(string outDir, string? statePath)
    {
        var app = new App();
        app.InitializeComponent();
        CrashLog.Watch(app);
        app.Startup += async (_, _) =>
        {
            var code = await SnapshotRunner.Run(app, outDir, statePath);
            app.Shutdown(code);
        };
        return app.Run();
    }
}

public static class CrashLog
{
    public static void Install()
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Write(e.ExceptionObject as Exception);
        TaskScheduler.UnobservedTaskException += (_, e) => Write(e.Exception);
    }

    public static void Watch(Application app) =>
        app.DispatcherUnhandledException += (_, e) => Write(e.Exception);

    private static void Write(Exception? error)
    {
        if (error is null) return;
        var path = Environment.GetEnvironmentVariable("GAS_UI_LOG");
        if (string.IsNullOrWhiteSpace(path)) return;
        try
        {
            File.AppendAllText(path, $"{DateTimeOffset.UtcNow:O} {error}\n");
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
