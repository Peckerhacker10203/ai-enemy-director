using System.Text.Json;

namespace EnemyDirector.Host;

internal sealed class WorkerWatchdog(TimeSpan interval, TimeSpan probeTimeout)
{
    private int failedDecisions;
    public void FailedDecision() => Interlocked.Increment(ref failedDecisions);
    public void SuccessfulDecision() => Interlocked.Exchange(ref failedDecisions, 0);

    // Ordinary requests never wait for a probe. A functional check is needed only when
    // repeated inference failures suggest /health might still answer for a wedged backend.
    public async Task WatchAsync(Task exited, Func<CancellationToken, Task<bool>> health,
        Func<CancellationToken, Task<bool>> infer, Action<bool> report, CancellationToken stop)
    {
        int missed = 0;
        bool available = true;
        while (await Task.WhenAny(exited, Task.Delay(interval, stop)) != exited)
        {
            stop.ThrowIfCancellationRequested();
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(stop);
            budget.CancelAfter(probeTimeout);
            bool good;
            try
            {
                good = await health(budget.Token);
                if (good && Volatile.Read(ref failedDecisions) >= 2)
                {
                    good = await infer(budget.Token);
                    if (good) SuccessfulDecision();
                }
            }
            catch (OperationCanceledException) when (!stop.IsCancellationRequested) { good = false; }
            catch (Exception e) when (e is HttpRequestException or IOException or JsonException or
                KeyNotFoundException or InvalidOperationException) { good = false; }
            if (good)
            {
                missed = 0;
                if (!available) { available = true; report(true); }
            }
            else
            {
                missed++;
                if (missed == 2) { available = false; report(false); }
                if (missed >= 3) throw new IOException("Worker stopped responding to bounded health checks.");
            }
        }
        await exited;
    }
}
