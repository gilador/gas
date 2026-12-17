using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using Gas.Protocol;

namespace Gas.Engine;

public enum EngineStatusKind
{
    Starting,
    Running,
    Restarting,
    Incompatible,
    Missing,
    Stopped,
}

public sealed record EngineStatus(EngineStatusKind Kind, string? Detail = null);

public sealed class EngineClient : IDisposable
{
    public const int SupportedProtocol = 1;

    private static readonly UTF8Encoding Utf8 = new(encoderShouldEmitUTF8Identifier: false);

    private readonly EngineLaunch _launch;
    private readonly Action<Action> _post;
    private readonly RestartBackoff _backoff = new();
    private readonly object _writeLock = new();

    private Process? _process;
    private StreamWriter? _stdin;
    private JobObject? _job;
    private CancellationTokenSource? _restartWait;
    private int _generation;
    private DateTime _startedAt;
    private bool _stopping;
    private bool _helloAccepted;

    public EngineClient(EngineLaunch launch, Action<Action> post)
    {
        _launch = launch;
        _post = post;
    }

    public EngineStatus Status { get; private set; } = new(EngineStatusKind.Starting);

    public HelloMessage? Hello { get; private set; }

    public event Action<EngineMessage>? MessageReceived;

    public event Action<EngineStatus>? StatusChanged;

    public void Start()
    {
        _stopping = false;
        Launch();
    }

    public bool Send(EngineCommand command)
    {
        if (!_helloAccepted) return false;
        return Write(command);
    }

    public void Stop(TimeSpan wait)
    {
        _stopping = true;
        _generation++;
        _restartWait?.Cancel();
        var process = _process;
        if (process is not null)
        {
            Write(new QuitCommand());
            try { _stdin?.Close(); } catch (IOException) { } catch (ObjectDisposedException) { }
            try
            {
                if (!process.WaitForExit(wait)) process.Kill();
            }
            catch (InvalidOperationException) { }
            catch (Win32Exception) { }
            ReleaseProcess();
        }
        _job?.Dispose();
        _job = null;
        SetStatus(new EngineStatus(EngineStatusKind.Stopped));
    }

    public void Dispose() => Stop(TimeSpan.FromSeconds(2));

    internal void HandleLine(string? line)
    {
        var message = MessageDecoder.TryDecode(line);
        if (message is null) return;
        if (message is HelloMessage hello)
        {
            Hello = hello;
            if (hello.Protocol != SupportedProtocol)
            {
                _helloAccepted = false;
                SetStatus(new EngineStatus(EngineStatusKind.Incompatible, $"protocol {hello.Protocol}"));
                StopProcessOnly();
                return;
            }
            _helloAccepted = true;
            SetStatus(new EngineStatus(EngineStatusKind.Running));
        }
        else if (!_helloAccepted)
        {
            return;
        }
        MessageReceived?.Invoke(message);
    }

    private void Launch()
    {
        if (_stopping) return;
        if (!File.Exists(_launch.ExecutablePath))
        {
            SetStatus(new EngineStatus(EngineStatusKind.Missing, _launch.ExecutablePath));
            return;
        }
        var info = new ProcessStartInfo(_launch.ExecutablePath)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            StandardInputEncoding = Utf8,
            StandardOutputEncoding = Utf8,
            WorkingDirectory = Path.GetDirectoryName(_launch.ExecutablePath) ?? "",
        };
        foreach (var argument in _launch.Arguments) info.ArgumentList.Add(argument);

        Process process;
        try
        {
            process = Process.Start(info) ?? throw new InvalidOperationException();
        }
        catch (Exception error) when (error is Win32Exception or InvalidOperationException or IOException)
        {
            ScheduleRestart(TimeSpan.Zero);
            return;
        }
        try
        {
            _job ??= new JobObject();
            _job.Add(process);
        }
        catch (Win32Exception) { }

        var generation = ++_generation;
        _process = process;
        _stdin = process.StandardInput;
        _startedAt = DateTime.UtcNow;
        _helloAccepted = false;
        SetStatus(new EngineStatus(EngineStatusKind.Starting));
        var reader = process.StandardOutput;
        _ = Task.Run(() => ReadLoop(reader, generation));
    }

    private async Task ReadLoop(StreamReader reader, int generation)
    {
        try
        {
            while (await reader.ReadLineAsync().ConfigureAwait(false) is { } line)
            {
                _post(() =>
                {
                    if (generation == _generation) HandleLine(line);
                });
            }
        }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
        _post(() => OnEnded(generation));
    }

    private void OnEnded(int generation)
    {
        if (generation != _generation) return;
        var ranFor = DateTime.UtcNow - _startedAt;
        ReleaseProcess();
        if (_stopping || Status.Kind == EngineStatusKind.Incompatible) return;
        ScheduleRestart(ranFor);
    }

    private void ScheduleRestart(TimeSpan ranFor)
    {
        var delay = _backoff.NextDelay(ranFor);
        SetStatus(new EngineStatus(EngineStatusKind.Restarting));
        _restartWait?.Cancel();
        var wait = new CancellationTokenSource();
        _restartWait = wait;
        Task.Delay(delay, wait.Token).ContinueWith(task =>
        {
            if (task.IsCanceled) return;
            _post(() =>
            {
                if (!wait.IsCancellationRequested) Launch();
            });
        }, TaskScheduler.Default);
    }

    private void StopProcessOnly()
    {
        var process = _process;
        if (process is null) return;
        Write(new QuitCommand());
        try { _stdin?.Close(); } catch (IOException) { } catch (ObjectDisposedException) { }
        try
        {
            if (!process.WaitForExit(TimeSpan.FromSeconds(1))) process.Kill();
        }
        catch (InvalidOperationException) { }
        catch (Win32Exception) { }
    }

    private bool Write(EngineCommand command)
    {
        var writer = _stdin;
        if (writer is null) return false;
        try
        {
            lock (_writeLock)
            {
                writer.Write(command.Encode());
                writer.Write('\n');
                writer.Flush();
            }
            return true;
        }
        catch (IOException) { return false; }
        catch (ObjectDisposedException) { return false; }
    }

    private void ReleaseProcess()
    {
        var process = _process;
        _process = null;
        _stdin = null;
        _helloAccepted = false;
        if (process is null) return;
        try
        {
            if (!process.HasExited) process.Kill();
        }
        catch (InvalidOperationException) { }
        catch (Win32Exception) { }
        process.Dispose();
    }

    private void SetStatus(EngineStatus status)
    {
        if (Status == status) return;
        Status = status;
        StatusChanged?.Invoke(status);
    }
}
