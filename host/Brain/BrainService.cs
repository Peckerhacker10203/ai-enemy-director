using System.Text.Json;

namespace GegnerKI.Brain;

/// Each confirmed connection owns its branch cursor and at most one strategic call.
/// Only the host's profiles.json at service construction may authorize network destinations.
public sealed class BrainService : IDisposable
{
    readonly object gate = new();
    readonly string directory;
    readonly Action<string>? diagnostic;
    readonly Dictionary<string, Profile> profiles;
    EpisodeStore? store;
    FileStream? worldLease;
    string world = "", session = "", head = "root", profile = "off";
    volatile string status = "off";
    volatile string? lastDetail;
    bool experience, images, disposed;
    CancellationTokenSource? pending;
    CancellationTokenSource? review;
    (string Packet, string Head, string Id)? cache;
    Episode? lastDisabled;
    DateTime retryStorageAt = DateTime.MinValue;

    public BrainService(string dataDirectory, Action<string>? diagnostic = null)
    {
        directory = dataDirectory;
        this.diagnostic = diagnostic;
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
        cache = null;
    }
    void CancelReview()
    {
        review?.Cancel();
        review = null;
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
            var episode = new Episode(id,node,parent,sector,outcome,tick,summary);
            if (!experience)
            {
                if (lastDisabled == episode) return true;
                if (head != parent) return false;
                head = node;
                lastDisabled = episode;
                return true;
            }
            try
            {
                var database = store ?? Storage();
                if (database == null || !database.Append(world, ref head, episode, out bool inserted)) return false;
                if (inserted) StartReview(episode);
                return true;
            }
            catch (Exception ex) when (StorageFailure(ex)) { StorageFailed(); return false; }
        }
    }

    void StartReview(Episode episode)
    {
        if (pending != null || review != null || episode.Outcome is not ("success" or "failure" or "aborted") ||
            !profiles.TryGetValue(profile, out var selected) || !AfterAction.Slot.Wait(0)) return;
        var request = new CancellationTokenSource(TimeSpan.FromSeconds(Math.Min(4, selected.TimeoutSeconds)));
        review = request;
        status = "reviewing";
        _ = Task.Run(async () =>
        {
            try
            {
                var result = await AfterAction.Review(selected, episode, request.Token).ConfigureAwait(false);
                lock (gate)
                {
                    if (request.IsCancellationRequested || !ReferenceEquals(review, request) || head != episode.Node) return;
                    diagnostic?.Invoke($"brain call=review result={result.Detail ?? result.Status}");
                    if (result.Id is null or "insufficient-evidence") return;
                    store?.Remember(world, episode.Node, new Lesson(result.Id,episode.Tick,episode.Outcome));
                    cache = null;
                }
            }
            catch (OperationCanceledException)
            {
                lock (gate)
                    if (ReferenceEquals(review, request)) diagnostic?.Invoke("brain call=review result=timeout");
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
        string history, observedHead, wire;
        bool image;
        lock (gate)
        {
            if (!Matches(packet) || !profiles.TryGetValue(profile, out var selectedProfile) || pending != null || token.IsCancellationRequested ||
                Field.Text(packet,"kind") != "observe" || Field.Text(packet,"role") != "plan" || !Field.Id(Field.Text(packet,"request"))) return null;
            selected = selectedProfile;
            wire = packet.GetRawText();
            if (wire.Length > 16384) return null;
            observedHead = head;
            if (!probe && cache is { } hit && hit.Head == head && hit.Packet == wire) return hit.Id;
            CancelReview();
            string sector = Field.Text(packet,"sector");
            history = probe ? "" : History(sector == "" ? Field.Text(packet,"group") : sector);
            image = images;
            request = CancellationTokenSource.CreateLinkedTokenSource(token);
            request.CancelAfter(TimeSpan.FromSeconds(selected.TimeoutSeconds));
            pending = request;
            status = "planning";
        }
        try
        {
            ChatResult result;
            try { result = await ChatRouter.Choose(selected, packet, history, image, request.Token).ConfigureAwait(false); }
            catch (OperationCanceledException) { result = new(null, token.IsCancellationRequested ? "idle" : "timeout"); }
            lock (gate)
            {
                if (!ReferenceEquals(pending, request)) return null;
                if (token.IsCancellationRequested || head != observedHead) { status = "idle"; return null; }
                status = request.IsCancellationRequested && result.Id != null ? "timeout" : result.Status;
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
                if (ReferenceEquals(pending, request)) pending = null;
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
