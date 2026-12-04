using EnemyDirector.Host;

// Stands in for the resident model: every question takes the time the check sets, on a clock the check
// moves by hand, or waits until the check releases it. It answers with the first option.
sealed class FakeModel(ManualClock clock) : IDecisionModel
{
    private int calls;
    public int Calls => Volatile.Read(ref calls);
    // How long the next questions take, in milliseconds on the manual clock.
    public double Millis;
    // While set, a question stays unanswered until this task completes or the bridge cancels it.
    public volatile Task? Hold;
    // While set, a question finds no time left for its answer, as the queue decides it.
    public volatile bool Late;

    public string Status => "ready";

    public async Task<string?> ChooseAsync(bool urgent, string state, SortedDictionary<string, string> options,
        DecisionStages stages, CancellationToken token)
    {
        Interlocked.Increment(ref calls);
        double millis = Millis;
        stages.Queued();
        if (Late)
        {
            stages.Late = true;
            return null;
        }
        stages.Started();
        if (Hold is { } hold) await hold.WaitAsync(token);
        clock.Advance(millis);
        stages.Ended();
        return options.Keys.First();
    }

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;
}

// A clock the check moves by hand, so stage times and the reply's medianMs are exact.
sealed class ManualClock(DateTimeOffset start) : TimeProvider
{
    private long ticks;
    public void Advance(double milliseconds) =>
        Interlocked.Add(ref ticks, (long)Math.Round(milliseconds * TimeSpan.TicksPerMillisecond));
    public override long TimestampFrequency => TimeSpan.TicksPerSecond;
    public override long GetTimestamp() => Volatile.Read(ref ticks);
    public override DateTimeOffset GetUtcNow() => start.AddTicks(Volatile.Read(ref ticks));
}
