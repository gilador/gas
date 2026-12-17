using System.Security.Cryptography;
using System.Text;

namespace Gas;

public sealed class SingleInstance : IDisposable
{
    public const string MutexName = @"Local\gas.ui.instance";
    public const string QuitEventName = @"Local\gas.ui.quit";

    private readonly Mutex _mutex;
    private readonly EventWaitHandle _quit;
    private RegisteredWaitHandle? _listener;

    private SingleInstance(Mutex mutex, EventWaitHandle quit)
    {
        _mutex = mutex;
        _quit = quit;
    }

    public static (string Mutex, string QuitEvent) Names(string? stateDir)
    {
        if (string.IsNullOrWhiteSpace(stateDir)) return (MutexName, QuitEventName);
        // A dev run with its own state dir must not make the installed copy quit.
        var key = Path.GetFullPath(stateDir).TrimEnd('\\', '/').ToUpperInvariant();
        var suffix = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(key)))[..16].ToLowerInvariant();
        return ($"{MutexName}.{suffix}", $"{QuitEventName}.{suffix}");
    }

    public static SingleInstance? TakeOver(TimeSpan wait, string? stateDir)
    {
        var names = Names(stateDir);
        var mutex = new Mutex(false, names.Mutex);
        var quit = new EventWaitHandle(false, EventResetMode.AutoReset, names.QuitEvent);
        var owned = TryAcquire(mutex, TimeSpan.Zero);
        if (!owned)
        {
            quit.Set();
            owned = TryAcquire(mutex, wait);
        }
        if (!owned)
        {
            quit.Dispose();
            mutex.Dispose();
            return null;
        }
        // The signal we sent to the old instance may still be set if it died before reading it.
        quit.Reset();
        return new SingleInstance(mutex, quit);
    }

    public void ListenForTakeOver(Action onTakeOver)
    {
        _listener = ThreadPool.RegisterWaitForSingleObject(_quit, (_, _) => onTakeOver(), null, Timeout.Infinite, executeOnlyOnce: true);
    }

    public void Dispose()
    {
        _listener?.Unregister(null);
        try { _mutex.ReleaseMutex(); } catch (ApplicationException) { }
        _mutex.Dispose();
        _quit.Dispose();
    }

    private static bool TryAcquire(Mutex mutex, TimeSpan wait)
    {
        try
        {
            return mutex.WaitOne(wait);
        }
        catch (AbandonedMutexException)
        {
            return true;
        }
    }
}
