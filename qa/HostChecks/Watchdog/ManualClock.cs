// A clock the check moves by hand, so times are exact.
sealed class ManualClock(DateTimeOffset start) : TimeProvider
{
    long ticks;
    public void Advance(double milliseconds) => ticks += (long)Math.Round(milliseconds * TimeSpan.TicksPerMillisecond);
    public override long TimestampFrequency => TimeSpan.TicksPerSecond;
    public override long GetTimestamp() => ticks;
    public override DateTimeOffset GetUtcNow() => start.AddTicks(ticks);
}
