using System.Diagnostics;
using System.Net.Http.Json;
using System.Text.Json;

namespace EnemyDirector.Host;

// The model the bridge asks its tactic and operation questions of. DecisionModel is the real one; the bridge checks
// supply a fake with scripted times and choices.
internal interface IDecisionModel : IAsyncDisposable
{
    // "ready" once the model answers; anything else is not asked.
    string Status { get; }

    // The id of the chosen option, or null when the model gave no valid choice or could no longer give one in the
    // question's window. The implementation stamps the stages it passes (queued, started, ended).
    Task<string?> ChooseAsync(bool urgent, string state, SortedDictionary<string, string> options, DecisionStages stages,
        CancellationToken token);
}

// d1-2B answers every short question, the urgent ones of groups in the field before the slow ones of the colony.
internal sealed class DecisionModel : IDecisionModel
{
    private readonly ModelWorker worker;
    private readonly DecisionQueue queue = new(TimeProvider.System);

    public DecisionModel(Settings settings, HostLog log)
    {
        bool cpu = settings.OnCpu;
        worker = new(settings, log, new ModelProfile("d1", "d1-2B-Q4_K_M.gguf",
            "adca5789ad30ae6027e8e936749bb9f19673097492ab26fa1c5b69643ca50b4b",
            // d1 must read a whole prompt in one micro-batch, so that is as large as its context. On a GPU a second thread
            // only costs CPU time.
            ["--ctx-size", "1024", "--ubatch-size", "1024", "--parallel", "1", "--threads", cpu ? "2" : "1"],
            StartTimeout: TimeSpan.FromMinutes(3), RequestTimeout: TimeSpan.FromSeconds(60),
            // On the CPU one answer takes seconds, and a probe may have to wait for the question before it.
            ProbeTimeout: TimeSpan.FromSeconds(cpu ? 20 : 3), WarmAsync, AnswersAsync));
    }

    public string Status => worker.Status;
    public ValueTask DisposeAsync() => worker.DisposeAsync();

    public async Task<string?> ChooseAsync(bool urgent, string state, SortedDictionary<string, string> options,
        DecisionStages stages, CancellationToken token)
    {
        var active = worker.Current;
        if (active == null) return null;
        stages.Queued();
        if (!await queue.EnterAsync(urgent, stages, token)) return null;
        try
        {
            if (active != worker.Current || Status != "ready") return null;
            stages.Started();
            var started = Stopwatch.StartNew();
            try
            {
                string? result = await QueryAsync(active.Http, state, options, token, urgent);
                stages.Ended();
                if (result == null) active.Watchdog.FailedDecision();
                else active.Watchdog.SuccessfulDecision();
                return result;
            }
            catch (OperationCanceledException)
            {
                // Rapid supersession is ordinary game activity. Only sustained time in
                // the real POST can indicate a hung inference endpoint.
                if (started.ElapsedMilliseconds >= 700) active.Watchdog.FailedDecision();
                throw;
            }
            catch (Exception e) when (e is HttpRequestException or IOException or JsonException or KeyNotFoundException or InvalidOperationException)
            {
                active.Watchdog.FailedDecision();
                throw;
            }
        }
        finally { queue.Release(stages); }
    }

    private static async Task<string?> QueryAsync(HttpClient http, string state,
        SortedDictionary<string, string> options, CancellationToken token, bool tactical = true)
    {
        var request = new { state, questions = new { next = new { type = "choice",
            instructions = DecisionQuestion.For(tactical, state, options),
            criteria = options } } };
        using var content = new ByteArrayContent(JsonSerializer.SerializeToUtf8Bytes(request));
        content.Headers.ContentType = new("application/json");
        using var response = await http.PostAsync("/v1/systemone", content, token);
        response.EnsureSuccessStatusCode();
        var body = await response.Content.ReadFromJsonAsync<JsonElement>(cancellationToken: token);
        var selection = body.GetProperty("answers").GetProperty("next").GetProperty("choice").GetString();
        return selection != null && options.ContainsKey(selection) ? selection : null;
    }

    private static async Task<bool> AnswersAsync(HttpClient http, CancellationToken token)
    {
        var choices = new SortedDictionary<string, string>(StringComparer.Ordinal) { ["hold"] = "Hold this position." };
        return await QueryAsync(http, "Hold the current position.", choices, token) == "hold";
    }

    private static async Task WarmAsync(HttpClient http, CancellationToken token)
    {
        // The Vulkan runtime incurs its cold cost again at different input sizes.
        // Exercise common lengths before publishing readiness, outside any game's deadline.
        var candidates = new (string Id, string Label)[] { ("radar", "Attack the reachable observed radar."),
            ("hold", "Wait near the nest."), ("flank", "Use the south approach."), ("reserve", "Stay with the reserve.") };
        foreach (var (length, count) in new[] { (1, 1), (6, 2), (18, 3), (36, 4) })
        {
            string state = "The radar is reachable. " + string.Concat(Enumerable.Repeat("North is obstructed. ", length));
            var options = new SortedDictionary<string, string>(StringComparer.Ordinal);
            foreach (var c in candidates.Take(count)) options.Add(c.Id, c.Label);
            if (await QueryAsync(http, state, options, token) == null)
                throw new InvalidDataException("Worker warmup returned an invalid System One choice.");
        }
    }
}
