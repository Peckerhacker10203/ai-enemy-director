using System.Diagnostics;

// QA-only listener for loopback model timings. The production host loads it
// only in the isolated replay process launched by check_models.py.
internal static class StartupHook
{
    private static readonly object Gate = new();
    private static ActivityListener? listener;

    public static void Initialize()
    {
        var file = Environment.GetEnvironmentVariable("FED_QA_HTTP_TIMINGS");
        if (string.IsNullOrEmpty(file)) return;
        listener = new ActivityListener {
            ShouldListenTo = src => src.Name == "System.Net.Http",
            Sample = (ref ActivityCreationOptions<ActivityContext> _) => ActivitySamplingResult.AllData,
            ActivityStopped = activity => {
                if (activity.GetTagItem("http.request.method") as string != "POST" ||
                    activity.GetTagItem("server.address") as string != "127.0.0.1" ||
                    activity.GetTagItem("server.port") is not int port) return;
                var start = (activity.StartTimeUtc - DateTime.UnixEpoch).Ticks;
                lock (Gate)
                    File.AppendAllText(file, FormattableString.Invariant($"{port},{start},{activity.Duration.Ticks}\n"));
            }
        };
        ActivitySource.AddActivityListener(listener);
    }
}
