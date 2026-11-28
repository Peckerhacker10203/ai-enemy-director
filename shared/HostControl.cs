using System.Diagnostics;
using System.Runtime.Versioning;
using System.Security.Cryptography;
using System.Text;

namespace EnemyDirector.Shared;

[SupportedOSPlatform("windows")]
internal sealed class HostControl : IDisposable
{
    private static readonly NamedWaitHandleOptions Scope = new() { CurrentUserOnly = true, CurrentSessionOnly = true };
    private readonly EventWaitHandle stopEvent, runningEvent;
    private readonly RegisteredWaitHandle subscription;

    private static string Key(string path) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
        Path.TrimEndingDirectorySeparator(Path.GetFullPath(path)).ToUpperInvariant())));
    private static string StopName(string data) => "FactorioEnemyDirector-Stop-" + Key(data);
    private static string RunningName(string data, string executable) => "FactorioEnemyDirector-Running-" + Key(data) + "-" + Key(executable);

    public HostControl(string data, string executable, CancellationTokenSource stop)
    {
        stopEvent = new(false, EventResetMode.ManualReset, StopName(data), Scope);
        runningEvent = new(false, EventResetMode.ManualReset, RunningName(data, executable), Scope);
        subscription = ThreadPool.RegisterWaitForSingleObject(stopEvent,
            (_, _) => { _ = stop.CancelAsync(); }, null, Timeout.InfiniteTimeSpan, executeOnlyOnce:true);
    }
    public static bool IsRunning(string data, string executable)
    {
        if (!EventWaitHandle.TryOpenExisting(RunningName(data, executable), Scope, out var current)) return false;
        current.Dispose();
        return true;
    }
    public static bool RequestStop(string data)
    {
        string name = StopName(data);
        if (!EventWaitHandle.TryOpenExisting(name, Scope, out var signal)) return false;
        using (signal) { signal.Set(); }
        // Each matching host keeps this handle until its socket, workers and memory are closed.
        var wait = Stopwatch.StartNew();
        while (wait.Elapsed < TimeSpan.FromSeconds(15))
        {
            if (!EventWaitHandle.TryOpenExisting(name, Scope, out var current)) return true;
            using (current) { if (!current.WaitOne(0)) return true; } // A fresh instance has already appeared.
            Thread.Sleep(50);
        }
        throw new TimeoutException("The model host has not finished stopping. See data/host.log for details.");
    }
    public void Dispose()
    {
        subscription.Unregister(null);
        runningEvent.Dispose();
        stopEvent.Dispose();
    }
}
