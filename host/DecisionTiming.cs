using System.Globalization;

namespace EnemyDirector.Host;

// The stages of one model question in the host (spec 5.8 latency): received from the game, queued for its
// model, inference started and ended, reply sent. host.log keeps one line per question to show where its
// time goes. The window is how long the game waits for the answer, counted from the arrival.
internal sealed class DecisionStages(TimeProvider clock, long received, TimeSpan window)
{
    private readonly DateTimeOffset receivedUtc = clock.GetUtcNow() - clock.GetElapsedTime(received);
    private long? queued, started, ended, sent;

    public void Queued() => queued = clock.GetTimestamp();
    public void Started() => started = clock.GetTimestamp();
    public void Ended() => ended = clock.GetTimestamp();
    public void Sent() => sent = clock.GetTimestamp();

    public TimeSpan Left => window - clock.GetElapsedTime(received);
    // The queue did not ask it, because no answer could have come within the window.
    public bool Late { get; set; }

    // How long the model took, once an inference it started has ended.
    public TimeSpan? Inference => started is long start && ended is long end ? clock.GetElapsedTime(start, end) : null;

    // Fixed fields only: the received time in UTC, each later stage in milliseconds after it, "-" for a stage
    // the question did not reach.
    public string Line(string session, string role, string result) => string.Create(CultureInfo.InvariantCulture,
        $"decision stages session={session} role={role} result={result} received={receivedUtc:O} queued={After(queued)} " +
        $"inference_start={After(started)} inference_end={After(ended)} sent={After(sent)}");

    private string After(long? stage) => stage is long at
        ? string.Create(CultureInfo.InvariantCulture, $"+{clock.GetElapsedTime(received, at).TotalMilliseconds:0.000}")
        : "-";
}

// Each role's last 32 inference times in whole milliseconds, rounded up. Every reply carries its role's
// median (medianMs), from which the mod sizes how many questions it keeps open (spec 5.8). Not thread-safe:
// the bridge records under its lock.
internal sealed class InferenceTimes
{
    private const int Window = 32;
    private readonly Dictionary<string, Queue<long>> roles = [];

    // Records an inference of the role and returns the role's median: the lower middle of its last 32 times.
    public long Record(string role, TimeSpan inference)
    {
        if (!roles.TryGetValue(role, out var recent)) roles.Add(role, recent = new Queue<long>(Window));
        if (recent.Count == Window) recent.Dequeue();
        recent.Enqueue((long)Math.Ceiling(inference.TotalMilliseconds));
        var sorted = recent.Order().ToArray();
        return sorted[(sorted.Length - 1) / 2];
    }
}
