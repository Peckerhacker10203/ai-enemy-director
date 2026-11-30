using System.Text.Json;

namespace EnemyDirector.Brain;

/// Each confirmed connection owns its branch cursor and at most one strategic call.
/// Only the host's profiles.json at service construction may authorize network destinations.
public sealed class BrainService : IDisposable
{
    readonly object gate = new();
    readonly string directory;
    readonly Action<string>? diagnostic;
    readonly Func<long> milliseconds;
    readonly Dictionary<string, Profile> profiles;
    EpisodeStore? store;
    FileStream? worldLease;
    string world = "", session = "", head = "root", profile = "off";
    volatile string status = "off";
    volatile string? lastDetail;
    bool experience, images, disposed;
    CancellationTokenSource? pending;
    HashSet<string>? pendingFronts;
    bool relevantChange;
    CancellationTokenSource? review;
    long reviewAfter;
    int reviewFailures;
    (string Packet, string Head, string Id)? cache;
    Episode? lastDisabled;
    DateTime retryStorageAt = DateTime.MinValue;

    public BrainService(string dataDirectory, Action<string>? diagnostic = null, Func<long>? milliseconds = null)
    {
        directory = dataDirectory;
        this.diagnostic = diagnostic;
        this.milliseconds = milliseconds ?? (() => Environment.TickCount64);
        profiles = Profile.Load(directory);
    }
    public string[] Profiles => profiles.Keys.Order(StringComparer.Ordinal).ToArray();
    public string Status => status;
    public string? LastDetail => lastDetail;

    public void Begin(string world, string session, string checkpoint, string profile, bool experience, bool images = false)
    {
        lock (gate)
        {
            ObjectDisposedException.ThrowIf(disposed, this);
            if (checkpoint == "") checkpoint = "root";
            if (!Field.Id(world) || !Field.Id(session) || !Field.Id(checkpoint)) { End(); return; }
            if (profile == "") profile = "off";
            bool reconnect = this.world != world || this.session != session;
            if (!reconnect && this.profile == profile && this.experience == experience && this.images == images) return;
            CancelPlan();
            if (this.profile!=profile) { reviewAfter=0; reviewFailures=0; }
            if (reconnect || !experience) ReleaseLease();
            if (reconnect) { head = checkpoint; lastDisabled = null; }
            this.world = world;
            this.session = session;
            this.profile = profile;
            this.experience = experience;
            this.images = images;
            status = profile == "off" ? "off" : profiles.ContainsKey(profile) ? "idle" : "unknown-profile";
            lastDetail = null;
            if (experience) Storage();
        }
    }
    public void End()
    {
        lock (gate)
        {
            CancelPlan();
            ReleaseLease();
            world = session = "";
            lastDisabled = null;
            experience = images = false;
            profile = status = "off";
            lastDetail = null;
        }
    }
    void CancelPlan()
    {
        CancelReview();
        pending?.Cancel();
        pending = null;
        pendingFronts = null;
        cache = null;
    }
    void CancelReview()
    {
        review?.Cancel();
        review = null;
    }
    void DeferReview(int seconds)
    {
        reviewAfter=Math.Max(reviewAfter,milliseconds()+seconds*1000L);
    }
    static bool TemporarilyUnavailable(ChatResult result) => result.Status is "timeout" or "busy" ||
        result.Detail is "http-408" or "http-429" or "http-500" or "http-502" or "http-503" or "http-504" or "network-error";
    void ReviewFailed()
    {
        int seconds=15 << Math.Min(reviewFailures,3);
        reviewFailures=Math.Min(reviewFailures+1,3);
        DeferReview(seconds);
        diagnostic?.Invoke($"brain review deferred_seconds={seconds}");
    }
    static bool StorageFailure(Exception ex) => ex is IOException or UnauthorizedAccessException or DllNotFoundException or EntryPointNotFoundException or JsonException;
    void ReleaseLease()
    {
        worldLease?.Dispose();
        worldLease = null;
    }
    void StorageFailed()
    {
        store?.Dispose();
        store = null;
        ReleaseLease();
        retryStorageAt = DateTime.UtcNow.AddSeconds(1);
        status = "memory-unavailable";
    }
    EpisodeStore? Storage()
    {
        if (DateTime.UtcNow < retryStorageAt) return null;
        try
        {
            worldLease ??= WorldMemory.Lease(directory, world, exclusive:false);
            store ??= new(directory);
            store.Anchor(world, head);
            return store;
        }
        catch (Exception ex) when (StorageFailure(ex)) { StorageFailed(); return null; }
    }

    public bool Record(JsonElement packet)
    {
        lock (gate)
        {
            if (!Matches(packet) || Field.Text(packet,"kind") != "episode") return false;
            string parent = Field.Text(packet,"parent");
            if (!packet.TryGetProperty("parent", out var parentField) || parentField.ValueKind != JsonValueKind.String) return false;
            if (parent == "") parent = "root";
            string id = Field.Text(packet,"id"), node = Field.Text(packet,"checkpoint"), sector = Field.Text(packet,"sector");
            string outcome = Field.Text(packet,"outcome"), summary = Field.Text(packet,"summary");
            if (!Field.Id(id) || !Field.Id(node) || node == "root" || !Field.Id(parent) || parent == node || !Field.Id(sector, true) ||
                !Field.Id(outcome) || !Field.Line(summary, 384) || !packet.TryGetProperty("tick", out var t) ||
                t.ValueKind != JsonValueKind.Number || !t.TryGetInt64(out long tick) || tick < 0) return false;
            string mission = Field.Text(packet,"mission");
            if (packet.TryGetProperty("mission",out _) && (!Field.Id(mission) || mission.Length>32)) return false;
            OrderEvidence? evidence = null;
            if (packet.TryGetProperty("order",out var order))
            {
                if (order.ValueKind != JsonValueKind.Object) return false;
                string intent=Field.Text(order,"intent"), source=Field.Text(order,"source");
                if (!Field.Id(intent) || intent.Length>48 || !Field.Id(source) || source.Length>32) return false;
                bool? followed=null;
                if (order.TryGetProperty("followed",out var applied))
                {
                    if (applied.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) return false;
                    followed=applied.GetBoolean();
                }
                int? credits=null;
                if (order.TryGetProperty("credits",out var cost))
                {
                    if (cost.ValueKind!=JsonValueKind.Number || !cost.TryGetInt32(out int value) || value is < 0 or > 720) return false;
                    credits=value;
                }
                evidence=new(intent,source,followed,credits);
            }
            var episode = new Episode(id,node,parent,sector,outcome,tick,summary,mission,evidence);
            if (!experience)
            {
                if (lastDisabled == episode) return true;
                if (head != parent) return false;
                head = node;
                NoteFront(episode);
                lastDisabled = episode;
                return true;
            }
            try
            {
                var database = store ?? Storage();
                string priorHead = head;
                if (database == null || !database.Append(world, ref head, episode, out bool inserted)) return false;
                if (priorHead != head) NoteFront(episode);
                if (inserted) StartReview(episode);
                return true;
            }
            catch (Exception ex) when (StorageFailure(ex)) { StorageFailed(); return false; }
        }
    }

    void StartReview(Episode episode)
    {
        if (pending != null || review != null || milliseconds()<reviewAfter || episode.Outcome is not ("success" or "failure" or "aborted" or "partial") ||
            !profiles.TryGetValue(profile, out var selected) || !AfterAction.Slot.Wait(0)) return;
        var request = new CancellationTokenSource(TimeSpan.FromSeconds(selected.TimeoutSeconds));
        review = request;
        status = "reviewing";
        _ = Task.Run(async () =>
        {
            try
            {
                var result = await AfterAction.Review(selected, episode, request.Token).ConfigureAwait(false);
                lock (gate)
                {
                    if (!ReferenceEquals(review, request)) { diagnostic?.Invoke("brain call=review result=canceled"); return; }
                    if (request.IsCancellationRequested)
                    { diagnostic?.Invoke("brain call=review result=timeout"); ReviewFailed(); return; }
                    if (TemporarilyUnavailable(result))
                    { diagnostic?.Invoke($"brain call=review result={result.Detail ?? result.Status}"); ReviewFailed(); return; }
                    if (result.Id!=null) reviewFailures=0;
                    if (store?.SectorHead(world, head, episode.Sector) != episode.Node)
                    { diagnostic?.Invoke("brain call=review result=stale-front"); return; }
                    diagnostic?.Invoke($"brain call=review result={result.Detail ?? result.Status}");
                    if (result.Id is null or "insufficient-evidence") return;
                    store?.Remember(world, episode.Node, new Lesson(result.Id,episode.Tick,episode.Outcome,AfterAction.MissionOf(episode)));
                    cache = null;
                }
            }
            catch (OperationCanceledException)
            {
                lock (gate)
                {
                    bool expired=ReferenceEquals(review,request);
                    diagnostic?.Invoke(expired ? "brain call=review result=timeout" : "brain call=review result=canceled");
                    if (expired) ReviewFailed();
                }
            }
            catch (Exception e) when (StorageFailure(e))
            {
                // The original episode already committed. A failed annotation is optional.
            }
            finally
            {
                lock (gate)
                {
                    if (ReferenceEquals(review, request))
                    {
                        review = null;
                        if (status == "reviewing") status = "idle";
                    }
                    request.Dispose();
                }
                AfterAction.Slot.Release();
            }
        });
    }

    public string History(string sector)
    {
        lock (gate)
        {
            if (!experience || session.Length == 0 || !Field.Id(sector, true)) return "";
            try { return (store ?? Storage())?.History(world, head, sector) ?? ""; }
            catch (Exception ex) when (StorageFailure(ex)) { StorageFailed(); return ""; }
        }
    }

    bool Matches(JsonElement packet) => session.Length != 0 && Field.Text(packet,"world") == world && Field.Text(packet,"session") == session;

    // The suffix identifies a defense layout. Even a changed layout is relevant to its front.
    static string Location(string sector) => sector.Split(':',2)[0];
    void NoteFront(Episode episode)
    {
        if (pendingFronts == null || relevantChange || episode.Outcome=="aborted") return;
        string location=Location(episode.Sector);
        foreach (string observed in pendingFronts)
        {
            if (Location(observed)!=location) continue;
            // A scout return, delivery or failed raid is evidence for the next plan.
            // Reject a live plan only if its observed layout, goal, colony or threat changed.
            bool changedLayout=observed.Contains(':') && episode.Sector.Contains(':') && observed!=episode.Sector;
            bool changedObjective=episode.Outcome=="success" &&
                AfterAction.MissionOf(episode) is "raid" or "objective" or "defend" or "fortify" or "settle";
            if (changedLayout || changedObjective || episode.Outcome=="rebuilt") relevantChange=true;
        }
    }

    public Task<string?> ChooseAsync(JsonElement packet, CancellationToken token) => ChooseCore(packet,token,probe:false);
    public Task<string?> ProbeAsync(CancellationToken token)
    {
        lock (gate)
        {
            var packet = JsonSerializer.SerializeToElement(new { world,session,kind="observe",role="plan",request="probe",
                state="Profile connectivity test. Select the offered ID.",options=new[]{new { id="ack",label="Confirm profile connectivity" } } });
            return ChooseCore(packet,token,probe:true);
        }
    }
    async Task<string?> ChooseCore(JsonElement packet, CancellationToken token, bool probe)
    {
        CancellationTokenSource request;
        Profile selected;
        string history, wire;
        bool image;
        lock (gate)
        {
            if (!Matches(packet) || !profiles.TryGetValue(profile, out var selectedProfile) || pending != null || token.IsCancellationRequested ||
                Field.Text(packet,"kind") != "observe" || Field.Text(packet,"role") != "plan" || !Field.Id(Field.Text(packet,"request"))) return null;
            selected = selectedProfile;
            wire = packet.GetRawText();
            if (wire.Length > 16384) return null;
            if (!probe && cache is { } hit && hit.Head == head && hit.Packet == wire) return hit.Id;
            if (review!=null) DeferReview(15);
            CancelReview();
            string sector = Field.Text(packet,"sector");
            var affected=new HashSet<string>(StringComparer.Ordinal);
            string ReadHistory(string key) { affected.Add(key); return History(key); }
            string fallback=sector=="" ? Field.Text(packet,"group") : sector;
            affected.Add(fallback);
            history = probe ? "" : FrontHistory.Read(packet,ReadHistory,fallback);
            pendingFronts=probe ? null : affected;
            relevantChange=false;
            image = images;
            request = CancellationTokenSource.CreateLinkedTokenSource(token);
            request.CancelAfter(TimeSpan.FromSeconds(selected.TimeoutSeconds));
            pending = request;
            status = "planning";
        }
        try
        {
            ChatResult result;
            try { result = await ChatRouter.Choose(selected, packet, history, image, request.Token, strategic:!probe).ConfigureAwait(false); }
            catch (OperationCanceledException) { result = new(null, token.IsCancellationRequested ? "idle" : "timeout"); }
            lock (gate)
            {
                string call=probe ? "probe" : "plan";
                if (!ReferenceEquals(pending, request)) { diagnostic?.Invoke($"brain call={call} result=canceled"); return null; }
                if (token.IsCancellationRequested || relevantChange)
                {
                    status = "idle";
                    lastDetail = token.IsCancellationRequested ? "canceled" : "stale-front";
                    diagnostic?.Invoke($"brain call={call} result={lastDetail}");
                    return null;
                }
                status = request.IsCancellationRequested && result.Id != null ? "timeout" : result.Status;
                if (TemporarilyUnavailable(result)) DeferReview(15);
                lastDetail = status == "ready" ? null : result.Detail ?? status;
                diagnostic?.Invoke($"brain call={(probe ? "probe" : "plan")} result={lastDetail ?? status}");
                if (request.IsCancellationRequested || result.Id == null) return null;
                if (!probe) cache = (wire, head, result.Id);
                return result.Id;
            }
        }
        finally
        {
            lock (gate)
            {
                if (ReferenceEquals(pending, request)) { pending = null; pendingFronts = null; }
                request.Dispose();
            }
        }
    }
    public void Dispose()
    {
        lock (gate)
        {
            End();
            store?.Dispose();
            store = null;
            disposed = true;
        }
    }
}
