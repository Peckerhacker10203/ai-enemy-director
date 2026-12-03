using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using EnemyDirector.Brain;

namespace EnemyDirector.Host;

// The models are supplied, so checks can drive the bridge with a fake; clock times each question's stages.
internal sealed class Bridge(Settings config, UdpClient socket, HostLog log, Func<IDecisionModels> loadModels, TimeProvider clock) : IAsyncDisposable
{
    private sealed class Session
    {
        public required string World, Boot, Profile;
        public required bool Experience, Images, ConsoleReply;
        public required IPEndPoint Peer;
        public int SourcePort;
        public readonly string Id = Guid.NewGuid().ToString("N");
        public readonly string DiagnosticId = Guid.NewGuid().ToString("N")[..12];
        public long Seen = Environment.TickCount64, Tick;
        public bool Confirmed;
        public readonly CancellationTokenSource End = new();
        public required Task<BrainService?> Brain;
        public readonly Dictionary<(string Role, string Group), Pending> Latest = [];
        public readonly HashSet<string> Writing = [];
        public readonly Dictionary<string, int> Jobs = new() { ["tactic"] = 0, ["operation"] = 0, ["plan"] = 0 };
        public long LastProbe = long.MinValue / 2;
        public bool Probing;
        public readonly InferenceTimes Times = new();
    }
    private sealed record Pending(string Request, int Generation, long Tick, long Expires, string Payload, CancellationTokenSource Cancel)
    {
        public byte[]? Reply;
    }
    private readonly Dictionary<int, Session> sessions = [];
    private readonly Dictionary<string, Session> tokens = [];
    private readonly HashSet<Task> closing = [];
    private sealed record Challenge(string Nonce, string? Owner, string Signature, long Issued)
    {
        public string? Established;
    }
    private readonly Dictionary<(int Port, string World, string Boot), Challenge> challenges = [];
    private readonly object gate = new();
    private readonly LoopbackRcon? console = config.RconKey is null ? null : new(config.RconPort, config.RconKey, log);
    private IDecisionModels? workers;
    private Task unloading = Task.CompletedTask;
    private readonly CancellationTokenSource shutdown = new();
    private bool slotMarked;

    public async Task RunAsync(CancellationToken stopping)
    {
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(stopping, shutdown.Token);
        var token = linked.Token;
        var sweep = SweepAsync(token);
        try
        {
            while (!token.IsCancellationRequested)
            {
                var received = await socket.ReceiveAsync(token);
                long arrived = clock.GetTimestamp();
                if (!IPAddress.IsLoopback(received.RemoteEndPoint.Address) || received.Buffer.Length is < 2 or > 1200) continue;
                try
                {
                    using var json = JsonDocument.Parse(received.Buffer, new JsonDocumentOptions { MaxDepth = 8 });
                    var p = json.RootElement;
                    if (p.ValueKind != JsonValueKind.Object || Num(p, "v") != 1 || Id(p, "world") is not string world) continue;
                    lock (gate)
                    {
                        var source = received.RemoteEndPoint;
                        var kind = Id(p, "kind");
                        if (kind == "hello") Hello(p, world, source);
                        else if (Id(p, "session") is string sessionId && tokens.TryGetValue(sessionId, out var s) &&
                            s.World == world && s.Peer.Address.Equals(source.Address) && source.Port == s.SourcePort)
                        {
                            // Factorio may send from a distinct socket from its configured receive port.
                            switch (kind)
                            {
                                case "observe": Observe(s, p, arrived); break;
                                case "episode": Episode(s, p); break;
                                case "bye": Retire(s); break;
                            }
                        }
                    }
                }
                catch (JsonException) { }
                catch (InvalidOperationException) { } // Invalid UTF-8 or an unpaired escaped surrogate.
            }
        }
        finally
        {
            await linked.CancelAsync();
            await sweep;
        }
    }
    private async Task SweepAsync(CancellationToken token)
    {
        using var clock = new PeriodicTimer(TimeSpan.FromMilliseconds(250));
        try
        {
            while (await clock.WaitForNextTickAsync(token))
            {
                lock (gate)
                {
                    long now = Environment.TickCount64;
                    foreach (var key in challenges.Where(i => now - i.Value.Issued > 15000).Select(i => i.Key).ToArray()) challenges.Remove(key);
                    foreach (var s in sessions.Values.Where(s => now - s.Seen >= config.LeaseSeconds * 1000L).ToArray()) Retire(s);
                    if (sessions.Count == 0) Unload();
                }
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
    }
    private static long Num(JsonElement p, string key) =>
        p.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt64(out var result) ? result : -1;
    private static string? Text(JsonElement p, string key, int max) =>
        p.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String && v.GetString() is string text &&
        text.Length > 0 && text.Length <= max && !text.Any(c => char.IsControl(c) && c != '\n' && c != '\t') ? text : null;
    private static string? Id(JsonElement p, string key)
    {
        var id = Text(p, key, PacketId.MaxLength);
        return id != null && PacketId.Valid(id) ? id : null;
    }
    private static bool Flag(JsonElement p, string key) => p.TryGetProperty(key, out var f) && f.ValueKind == JsonValueKind.True;

    private void Hello(JsonElement p, string world, IPEndPoint source)
    {
        if (Id(p, "boot") is not string boot || Num(p, "tick") is not (>= 0 and <= 9007199254740991)) return;
        if (Id(p, "checkpoint") is not string checkpoint || Id(p, "brain") is not string profile ||
            !p.TryGetProperty("experience", out var experienceField) || experienceField.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
            return;
        long port = p.TryGetProperty("replyPort", out _) ? Num(p, "replyPort") : source.Port;
        if (port is < 1 or > 65535 || port == config.Port) return;
        bool consoleReply = p.TryGetProperty("replyTransport", out var transport);
        if (consoleReply && (transport.ValueKind != JsonValueKind.String || transport.GetString() != "rcon" || console == null)) return;
        var peer = new IPEndPoint(source.Address, (int)port);
        bool experience = Flag(p, "experience"), images = Flag(p, "images"), open = Flag(p, "open");
        sessions.TryGetValue(peer.Port, out var s);
        bool expired = s != null && Environment.TickCount64 - s.Seen >= config.LeaseSeconds * 1000L;
        if (expired && s != null) { Retire(s); s = null; }
        string? previous = Id(p, "session");
        bool settingsChanged = s != null && (profile != s.Profile || experience != s.Experience || images != s.Images || consoleReply != s.ConsoleReply);
        var key = (peer.Port, world, boot);
        challenges.TryGetValue(key, out var offer);
        bool retryRenewal = s != null && !s.Confirmed && offer?.Established == s.Id && offer.Owner == previous;
        bool renew = open || s == null || retryRenewal || (s != null && settingsChanged && previous == s.Id);
        bool differentMap = s != null && (s.Boot != boot || (world != "new" && s.World != world));
        string? proof = Id(p, "challenge");
        Challenge? verified = null;
        if (renew || proof != null)
        {
            // A delayed OPEN, even from the same save at exactly the same tick, is only
            // a request for a nonce. The currently opening Lua runtime must echo it.
            string signature = $"{source.Port}|{profile}|{experience}|{images}|{checkpoint}|{previous}|{open}|{consoleReply}";
            challenges.TryGetValue(key, out var c);
            if (proof != null)
            {
                if (c == null || Environment.TickCount64 - c.Issued > 15000 || proof != c.Nonce || signature != c.Signature) return;
                if (c.Established != null)
                {
                    if (s?.Id == c.Established) ReplyStatus(s, world, proof);
                    return;
                }
                if (c.Owner != s?.Id) return;
                verified = c;
            }
            else
            {
                bool awaitingConfirmation = c?.Established != null && c.Established == s?.Id && s?.Confirmed == false;
                if (c == null || (!awaitingConfirmation && (c.Established != null || c.Owner != s?.Id)) || c.Signature != signature ||
                    Environment.TickCount64 - c.Issued > 15000)
                {
                    if (c == null && challenges.Count >= 64) return;
                    challenges[key] = c = new(Guid.NewGuid().ToString("N"), s?.Id, signature, Environment.TickCount64);
                }
                Send(peer, consoleReply, new { v = 1, kind = "challenge", world, boot, challenge = c.Nonce,
                    expiredSession = open ? null : previous });
                return;
            }
        }
        else if (s != null && previous != null && previous != s.Id)
        {
            if (differentMap) return;
            // A retry after a host restart may carry yesterday's token. Re-announce the new
            // session but never let a delayed heartbeat revert a newer profile or tick.
            ReplyStatus(s, world);
            return;
        }
        else if (differentMap || settingsChanged || previous == null) return;
        bool fresh = s == null || verified != null;
        if (fresh)
        {
            if (s == null && sessions.Count >= 8) return;
            string assigned = world == "new" ? $"w-{Guid.NewGuid():N}" : world;
            if (s != null) Retire(s);
            s = new Session { World = assigned, Boot = boot, Peer = peer, Profile = profile, ConsoleReply = consoleReply,
                SourcePort = source.Port, Experience = experience, Images = images, Brain = Task.FromResult<BrainService?>(null) };
            var session = s;
            session.Brain = Task.Run<BrainService?>(() =>
            {
                BrainService? brain = null;
                try
                {
                    brain = new BrainService(config.Data, log.Write);
                    brain.Begin(assigned, session.Id, checkpoint, profile, experience, images);
                    return brain;
                }
                catch (Exception e) { brain?.Dispose(); log.Write($"brain unavailable {LogReason.Of(e)}"); return null; }
            });
            sessions[peer.Port] = s;
            tokens[s.Id] = s;
            if (verified != null) verified.Established = s.Id;
            log.Write($"active map opened, instances={sessions.Count}");
        }
        var active = s!;
        if (verified == null && previous == active.Id) active.Confirmed = true;
        active.SourcePort = source.Port;
        active.Seen = Environment.TickCount64;
        active.Tick = Math.Max(active.Tick, Num(p, "tick"));
        if (workers == null && unloading.IsCompleted) workers = loadModels();
        if (Flag(p, "probe") && !active.Probing && active.Seen - active.LastProbe >= 5000)
        {
            active.Probing = true;
            active.LastProbe = active.Seen;
            var token = active.End.Token;
            _ = Task.Run(async () =>
            {
                try { if ((await active.Brain) is { } brain) await brain.ProbeAsync(token); }
                catch (OperationCanceledException) { }
                catch (Exception e) { log.Write($"profile probe unavailable {LogReason.Of(e)}"); }
                finally { lock (gate) { active.Probing = false; } }
            });
        }
        ReplyStatus(active, world, proof);
    }
    private void ReplyStatus(Session active, string world, string? challenge = null)
    {
        string tactic = workers?.Status("tactic") ?? "loading", operation = workers?.Status("operation") ?? "loading";
        var brainService = active.Brain.IsCompletedSuccessfully ? active.Brain.Result : null;
        var brainStatus = brainService?.Status ?? (active.Brain.IsCompleted ? "unavailable" : "loading");
        bool ready = tactic == "ready" || operation == "ready";
        string status = tactic == "ready" && operation == "ready" ? "ready" :
            tactic == "error" || operation == "error" || ready ? "degraded" : "loading";
        if (status == "ready" && !slotMarked &&
            config.Server.Equals(Path.Combine(config.Assets, "runtime", "llama-server.exe"), StringComparison.OrdinalIgnoreCase) &&
            config.Weights.Equals(Path.Combine(config.Assets, "weights"), StringComparison.OrdinalIgnoreCase))
        {
            slotMarked = true;
            _ = Task.Run(MarkInstalledSlot);
        }
        Send(active.Peer, active.ConsoleReply, new { v = 1, kind = ready ? "ready" : "loading", world, worldId = active.World, boot = active.Boot, session = active.Id,
            status, challenge, modelMode = config.ModelMode, roles = new { tactic, operation, brain = brainStatus }, brainStatus, brainDetail = brainService?.LastDetail,
            profiles = (brainService?.Profiles ?? []).Where(x => x.Length <= 48).Take(8).ToArray() });
    }
    private void MarkInstalledSlot()
    {
        try
        {
            string canonical = Path.TrimEndingDirectorySeparator(Path.GetFullPath(config.Assets)).ToUpperInvariant();
            string name = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical)));
            string dir = Path.Combine(config.Data, "validated-slots");
            Directory.CreateDirectory(dir);
            string tmp = Path.Combine(dir, $"{name}-{Guid.NewGuid():N}.tmp");
            File.WriteAllText(tmp, "v1");
            File.Move(tmp, Path.Combine(dir, name + ".ok"), true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        { log.Write($"slot validation marker unavailable {LogReason.Of(e)}"); }
    }
    private readonly string metricBackend = config.Device.ToLowerInvariant() switch
    {
        var d when d.StartsWith("cuda", StringComparison.Ordinal) => "cuda",
        var d when d.StartsWith("vulkan", StringComparison.Ordinal) => "vulkan",
        var d when d.StartsWith("rocm", StringComparison.Ordinal) || d.StartsWith("hip", StringComparison.Ordinal) => "rocm",
        "none" or "cpu" => "cpu",
        _ => "unknown"
    };
    private void Metric(Session s, string role, string result, long ms) =>
        log.Write($"decision metric session={s.DiagnosticId} mode={config.ModelMode} backend={metricBackend} role={role} result={result} ms={ms}");
    private void Observe(Session s, JsonElement p, long arrived)
    {
        if (Id(p, "request") is not string request || Id(p, "role") is not ("operation" or "tactic" or "plan") ||
            Id(p, "group") is not string group || Text(p, "state", 650) is not string state) return;
        string role = Id(p, "role")!;
        long tick = Num(p, "tick"), expires = Num(p, "expires"), gen = Num(p, "generation");
        if (tick < 0 || tick > 9007199254740991L || expires <= tick || expires - tick > 36000 || expires <= s.Tick ||
            gen is < 0 or > int.MaxValue || !p.TryGetProperty("options", out var candidates) ||
            candidates.ValueKind != JsonValueKind.Array || candidates.GetArrayLength() is < 1 or > 8) return;
        var options = new SortedDictionary<string, string>(StringComparer.Ordinal);
        foreach (var opt in candidates.EnumerateArray())
        {
            if (opt.ValueKind != JsonValueKind.Object || Id(opt, "id") is not string id || Text(opt, "label", 240) is not string label ||
                !options.TryAdd(id, label)) return;
        }
        s.Seen = Environment.TickCount64;
        s.Confirmed = true;
        s.Tick = Math.Max(tick, s.Tick);
        var key = (role, group);
        if (s.Latest.TryGetValue(key, out var old))
        {
            if (old.Request == request)
            {
                if (old.Reply != null && old.Payload == p.GetRawText() && old.Expires > s.Tick && !old.Cancel.IsCancellationRequested)
                    Send(s.Peer, s.ConsoleReply, old.Reply);
                return;
            }
            if (gen < old.Generation || (gen == old.Generation && tick <= old.Tick)) return;
        }
        foreach (var item in s.Latest.Where(i => i.Value.Expires <= s.Tick).ToArray())
        {
            Cancel(item.Value);
            s.Latest.Remove(item.Key);
        }
        int laneLimit = role switch { "tactic" => 32, "operation" => 16, _ => 2 };
        // The mod frees a question's slot once the host answers it, so only questions still waiting for their model
        // fill the lane. A new question of an open group takes that group's place.
        int open = s.Latest.Count(e => e.Key.Role == role && e.Key != key && e.Value.Reply == null);
        if (s.Jobs[role] >= 2 * laneLimit || open >= laneLimit)
        {
            Metric(s, role, "capacity", 0);
            return;
        }
        if (role != "plan" && workers?.Status(role) != "ready")
        {
            Metric(s, role, "not-ready", 0);
            return;
        }
        // An answered question stays only to replay a duplicate, so a lane keeps at most twice its limit of
        // questions. Fewer than laneLimit are open here, so a full lane holds an answered one to drop.
        if (!s.Latest.ContainsKey(key) && s.Latest.Count(e => e.Key.Role == role) >= 2 * laneLimit)
        {
            var oldest = s.Latest.Where(e => e.Key.Role == role && e.Value.Reply != null).MinBy(e => e.Value.Expires);
            Cancel(oldest.Value);
            s.Latest.Remove(oldest.Key);
        }
        if (s.Latest.Remove(key, out old)) Cancel(old);
        var cts = CancellationTokenSource.CreateLinkedTokenSource(s.End.Token);
        cts.CancelAfter(TimeSpan.FromMilliseconds(Math.Clamp((expires - tick) * (1000.0 / 60), 25, role == "plan" ? 30_000 : 12_000)));
        var job = new Pending(request, (int)gen, tick, expires, p.GetRawText(), cts);
        s.Latest[key] = job;
        s.Jobs[role]++;
        var resident = workers;
        string sector = Id(p, "sector") ?? group;
        var packet = role == "plan" || (role == "operation" && s.Experience) ? p.Clone() : default;
        var token = cts.Token;
        var timer = Stopwatch.StartNew();
        var stages = new DecisionStages(clock, arrived);
        _ = Task.Run(async () =>
        {
            string outcome = "invalid";
            try
            {
                token.ThrowIfCancellationRequested();
                string? choice;
                if (role == "plan")
                {
                    stages.Queued();
                    var b = await s.Brain.WaitAsync(token);
                    if (b == null) choice = null;
                    else
                    {
                        stages.Started();
                        choice = await b.ChooseAsync(packet, token);
                        stages.Ended();
                    }
                }
                else
                {
                    if (role == "operation" && s.Experience && s.Brain.IsCompletedSuccessfully && s.Brain.Result is { } b)
                    {
                        var history = FrontHistory.Read(packet,b.History,sector);
                        if (history.Length > 0) state += "\nPrevious observations: " + history[..Math.Min(480, history.Length)];
                    }
                    choice = await resident!.ChooseAsync(role, state, options, stages, token);
                }
                lock (gate)
                {
                    // Every inference that ended counts toward the role's median, whether or not its reply goes.
                    if (stages.Inference is not { } inference) return;
                    long median = s.Times.Record(role, inference);
                    if (choice == null || !options.ContainsKey(choice) || token.IsCancellationRequested || expires <= s.Tick ||
                        !s.Latest.TryGetValue(key, out var current) || !ReferenceEquals(job, current)) return;
                    job.Reply = DecisionReply.Choice(s.World, s.Id, request, group, gen, role, tick, expires, choice, median);
                    Send(s.Peer, s.ConsoleReply, job.Reply);
                    stages.Sent();
                    outcome = "sent";
                }
                log.Write($"choice role={role} latency_ms={timer.ElapsedMilliseconds}");
            }
            catch (OperationCanceledException) { }
            catch (Exception e)
            {
                outcome = "unavailable";
                log.Write($"decision unavailable role={role} {LogReason.Of(e)}");
            }
            finally
            {
                lock (gate)
                {
                    s.Jobs[role]--;
                    if (outcome != "sent")
                    {
                        if (s.End.IsCancellationRequested) outcome = "closed";
                        else if (s.Latest.TryGetValue(key, out var newer) && !ReferenceEquals(newer, job)) outcome = "superseded";
                        else if (expires <= s.Tick || token.IsCancellationRequested) outcome = "expired";
                    }
                }
                Metric(s, role, outcome, timer.ElapsedMilliseconds);
                log.Write(stages.Line(s.DiagnosticId, role, outcome));
            }
        });
    }
    private void Episode(Session s, JsonElement p)
    {
        if (Id(p, "id") is not string id || Id(p, "checkpoint") is not string checkpoint ||
            Id(p, "parent") == null || Id(p, "sector") == null || Text(p, "outcome", 48) == null ||
            Text(p, "summary", 650) == null || Num(p, "tick") < 0 || s.Writing.Count >= 8 || !s.Writing.Add(id)) return;
        s.Seen = Environment.TickCount64;
        s.Confirmed = true;
        var packet = p.Clone();
        _ = Task.Run(async () =>
        {
            try
            {
                var b = await s.Brain;
                if (!s.End.IsCancellationRequested && b?.Record(packet) == true)
                    lock (gate)
                        if (tokens.ContainsKey(s.Id)) Send(s.Peer, s.ConsoleReply, new { v = 1, kind = "ack", world = s.World, session = s.Id, id, checkpoint });
            }
            catch (Exception e) { log.Write($"episode unavailable {LogReason.Of(e)}"); }
            finally { lock (gate) { s.Writing.Remove(id); } }
        });
    }
    private void Send(IPEndPoint peer, bool consoleReply, object data) => Send(peer, consoleReply, JsonSerializer.SerializeToUtf8Bytes(data));
    private void Send(IPEndPoint peer, bool consoleReply, byte[] bytes)
    {
        if (bytes.Length > 1200) return;
        if (consoleReply) console?.TrySend(bytes);
        else _ = SendAsync(peer, bytes);
    }
    private async Task SendAsync(IPEndPoint peer, byte[] bytes)
    {
        try { await socket.Client.SendToAsync(bytes, SocketFlags.None, peer, shutdown.Token); }
        catch (Exception e) when (e is SocketException or OperationCanceledException or ObjectDisposedException) { }
    }
    private static void Cancel(Pending p)
    {
        _ = CancelAsync(p.Cancel);
    }
    private static async Task CancelAsync(CancellationTokenSource source)
    {
        try { await source.CancelAsync(); }
        finally { source.Dispose(); }
    }
    private void Retire(Session s)
    {
        sessions.Remove(s.Peer.Port);
        tokens.Remove(s.Id);
        var cancelled = s.End.CancelAsync();
        foreach (var p in s.Latest.Values) Cancel(p);
        s.Latest.Clear();
        var cleanup = Task.Run(async () =>
        {
            await cancelled;
            try { (await s.Brain)?.Dispose(); }
            catch (Exception e) { log.Write($"close session {LogReason.Of(e)}"); }
            s.End.Dispose();
        });
        closing.RemoveWhere(t => t.IsCompleted);
        closing.Add(cleanup);
    }
    private void Unload()
    {
        if (workers == null) return;
        var previous = workers;
        workers = null;
        unloading = Task.Run(async () => await previous.DisposeAsync());
        log.Write("no active maps; unloading model processes");
    }
    public async ValueTask DisposeAsync()
    {
        await shutdown.CancelAsync();
        Task[] sessionsClosed;
        lock (gate)
        {
            foreach (var s in sessions.Values.ToArray()) Retire(s);
            Unload();
            sessionsClosed = closing.ToArray();
        }
        await Task.WhenAll(sessionsClosed.Append(unloading));
        if (console != null) await console.DisposeAsync();
        shutdown.Dispose();
    }
}
