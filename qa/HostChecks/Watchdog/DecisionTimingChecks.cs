using System.Text;
using EnemyDirector.Host;

internal static class DecisionTimingChecks
{
    // A clock the check moves by hand, so stage times are exact.
    sealed class ManualClock(DateTimeOffset start) : TimeProvider
    {
        long ticks;
        public void Advance(double milliseconds) => ticks += (long)Math.Round(milliseconds * TimeSpan.TicksPerMillisecond);
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => ticks;
        public override DateTimeOffset GetUtcNow() => start.AddTicks(ticks);
    }

    static void Expect<T>(T actual, T expected, string what)
    {
        if (!EqualityComparer<T>.Default.Equals(actual, expected))
            throw new Exception($"{what}: expected {expected}, got {actual}");
    }

    internal static void Run()
    {
        // medianMs: the lower middle of the role's last 32 inference times, in whole milliseconds rounded up.
        var times = new InferenceTimes();
        Expect(times.Record("operation", TimeSpan.FromMilliseconds(12.1)), 13L, "one inference, rounded up");
        Expect(times.Record("operation", TimeSpan.FromMilliseconds(40)), 13L, "the lower middle of two inferences");
        Expect(times.Record("tactic", TimeSpan.FromMilliseconds(250)), 250L, "each role keeps its own times");
        // Only the last 32 count.
        times = new InferenceTimes();
        long median = 0;
        for (int i = 0; i < 17; i++) median = times.Record("operation", TimeSpan.FromMilliseconds(900));
        for (int i = 0; i < 15; i++) median = times.Record("operation", TimeSpan.FromMilliseconds(20));
        Expect(median, 900L, "17 slow and 15 fast inferences");
        Expect(times.Record("operation", TimeSpan.FromMilliseconds(20)), 20L, "the oldest slow inference left: 16 slow, 16 fast");
        for (int i = 0; i < 16; i++) median = times.Record("tactic", TimeSpan.FromMilliseconds(5));
        for (int i = 0; i < 16; i++) median = times.Record("tactic", TimeSpan.FromMilliseconds(900));
        Expect(median, 5L, "the lower middle of 16 fast, then 16 slow inferences");

        // A reply carries its role's median, as mod/inference/map_session.lua reads it.
        var reply = DecisionReply.Choice("w-1", "s1", "r7", "wave:901", 3, "operation", 1000, 1300, "wave:901:hold", median: 16);
        Expect(Encoding.UTF8.GetString(reply),
            """{"v":1,"kind":"choice","world":"w-1","session":"s1","request":"r7","group":"wave:901","generation":3,"role":"operation","tick":1000,"expires":1300,"option":"wave:901:hold","medianMs":16}""",
            "choice reply");

        // One host.log line per question: when it was received, then each later stage in
        // milliseconds after that, "-" for a stage it did not reach. Only fixed fields.
        var clock = new ManualClock(new DateTimeOffset(2026, 12, 1, 10, 0, 0, TimeSpan.Zero));
        var stages = new DecisionStages(clock, clock.GetTimestamp());
        clock.Advance(0.04);
        stages.Queued();
        clock.Advance(0.025);
        stages.Started();
        Expect(stages.Inference, null, "an inference that has not ended");
        clock.Advance(21.815);
        stages.Ended();
        clock.Advance(0.074);
        stages.Sent();
        Expect(stages.Inference, TimeSpan.FromTicks(218_150), "the inference time");
        Expect(stages.Line("0123456789ab", "operation", "sent"),
            "decision stages session=0123456789ab role=operation result=sent received=2026-12-01T10:00:00.0000000+00:00 " +
            "queued=+0.040 inference_start=+0.065 inference_end=+21.880 sent=+21.954", "stage line");
        // The host takes a question on after it arrived: its stages count from the arrival.
        long arrival = clock.GetTimestamp();
        clock.Advance(0.5);
        var expired = new DecisionStages(clock, arrival);
        expired.Queued();
        Expect(expired.Inference, null, "a question that never reached its model");
        Expect(expired.Line("0123456789ab", "tactic", "expired"),
            "decision stages session=0123456789ab role=tactic result=expired received=2026-12-01T10:00:00.0219540+00:00 " +
            "queued=+0.500 inference_start=- inference_end=- sent=-", "stage line of a question that expired in the queue");
    }
}
