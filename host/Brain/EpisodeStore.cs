using System.Globalization;
using System.Text.Json;

namespace EnemyDirector.Brain;

sealed record OrderEvidence(string Intent, string Source, bool? Followed, int? Credits)
{
    public string Describe()
    {
        string decision = Followed switch { true => " followed", false => " declined", _ => "" };
        return $"{Source} {Intent}{decision}" + (Credits is int cost ? $", {cost} credits" : ", cost unreported");
    }
}
sealed record Episode(string Id, string Node, string Parent, string Sector, string Outcome, long Tick, string Summary, string Mission = "",
    OrderEvidence? Order = null)
{
    public string StoredOrder => Order == null ? "" : JsonSerializer.Serialize(Order);
    public bool Same(string[] row) => row[0] == Parent && row[1] == Id && row[2] == Sector &&
        row[3] == Outcome && row[4] == Tick.ToString(CultureInfo.InvariantCulture) && row[5] == Summary && row[6] == Mission &&
        row[7] == StoredOrder;
}

sealed record Evidence(long Tick, string Outcome, string Summary, string Mission = "", OrderEvidence? Order = null);
sealed record SectorCard(int Samples, int Successes, int Setbacks, Evidence[] Recent, Evidence? LastSuccess, Evidence? LastSetback,
    Lesson? Lesson = null,Evidence? LastWorking = null,Evidence? LastInterrupted = null)
{
    public static SectorCard Empty => new(0, 0, 0, [], null, null);
    public SectorCard Observe(Episode e)
    {
        var previous = e.Outcome == "rebuilt" ? Empty : this;
        var now = new Evidence(e.Tick, e.Outcome, e.Summary, e.Mission, e.Order);
        bool success = e.Outcome == "success";
        bool setback = e.Outcome is "failure" or "aborted";
        string? supply=AfterAction.SupplyResult(e.Mission,e.Outcome,e.Summary);
        return new(previous.Samples + 1, previous.Successes + (success ? 1 : 0), previous.Setbacks + (setback ? 1 : 0),
            previous.Recent.Prepend(now).Take(2).ToArray(), success ? now : previous.LastSuccess, setback ? now : previous.LastSetback,
            previous.Lesson,supply=="working"?now:previous.LastWorking,supply=="interrupted"?now:previous.LastInterrupted);
    }
    public string Describe(string sector)
    {
        var result = new List<string> { $"Observed sector {sector}. Reports {Samples}, successes {Successes}, setbacks {Setbacks}." };
        if (Lesson != null && (!string.IsNullOrEmpty(Lesson.Mission) || Lesson.Id!="repeat-pressure")) result.Add(Lesson.Describe());
        var contrary = Recent[0].Outcome == "success" ? LastSetback : LastSuccess;
        foreach (var evidence in Recent.Append(contrary).Append(LastWorking).Append(LastInterrupted).OfType<Evidence>().Distinct())
        {
            string? supply=AfterAction.SupplyResult(evidence.Mission,evidence.Outcome,evidence.Summary);
            result.Add($"Tick {evidence.Tick} [{(string.IsNullOrEmpty(evidence.Mission) ? "" : evidence.Mission+" ")}{evidence.Outcome}] " +
                (supply==null?"":$"machine {supply}. ") +
                (evidence.Order == null ? "" : evidence.Order.Describe()+". ") + evidence.Summary);
        }
        return string.Join("\n", result);
    }
}

sealed record SectorRef(string Sector, string Node);

sealed class EpisodeStore : IDisposable
{
    const int RetainedSectors = 32;
    readonly Sqlite db;
    public EpisodeStore(string directory)
    {
        Directory.CreateDirectory(directory);
        db = new(Path.Combine(directory, "experience.sqlite3"));
        try
        {
            db.One("PRAGMA journal_mode=WAL");
            db.One("""
                CREATE TABLE IF NOT EXISTS episodes (
                    world TEXT NOT NULL, node TEXT NOT NULL, parent TEXT, id TEXT,
                    sector TEXT, outcome TEXT, tick INTEGER NOT NULL, summary TEXT,
                    sector_refs TEXT NOT NULL, card TEXT, PRIMARY KEY(world,node)) WITHOUT ROWID
                """);
            db.One("CREATE INDEX IF NOT EXISTS episode_ids ON episodes(world,id)");
            db.One("BEGIN IMMEDIATE");
            try
            {
                if (db.One("SELECT 1 FROM pragma_table_info('episodes') WHERE name='mission'")==null)
                    db.One("ALTER TABLE episodes ADD COLUMN mission TEXT NOT NULL DEFAULT ''");
                if (db.One("SELECT 1 FROM pragma_table_info('episodes') WHERE name='order_evidence'")==null)
                    db.One("ALTER TABLE episodes ADD COLUMN order_evidence TEXT NOT NULL DEFAULT ''");
                db.One("COMMIT");
            }
            catch { db.One("ROLLBACK"); throw; }
        }
        catch { db.Dispose(); throw; }
    }

    // A missing saved checkpoint starts an opaque branch. Reserving it as an
    // immutable anchor prevents a subsequently arriving packet from grafting history.
    public void Anchor(string world, string node) =>
        db.One("INSERT OR IGNORE INTO episodes(world,node,tick,sector_refs) VALUES(?,?,-1,'[]')", world, node);

    static SectorRef[] References(string json) => JsonSerializer.Deserialize<SectorRef[]>(json) ?? [];
    SectorCard? ReadCard(string world, string? node)
    {
        if (node == null) return null;
        string[]? row = db.One("SELECT card FROM episodes WHERE world=? AND node=?", world, node);
        return row == null ? null : JsonSerializer.Deserialize<SectorCard>(row[0]);
    }
    public string? SectorHead(string world, string node, string sector)
    {
        string[]? row = db.One("SELECT sector_refs FROM episodes WHERE world=? AND node=?", world, node);
        return row == null ? null : References(row[0]).FirstOrDefault(r => r.Sector == sector)?.Node;
    }
    public string History(string world, string node, string sector) =>
        ReadCard(world, SectorHead(world, node, sector))?.Describe(sector) ?? "";

    // Insertion and all collision checks share a write transaction across host instances.
    public bool Append(string world, ref string head, Episode e, out bool inserted)
    {
        inserted = false;
        db.One("BEGIN IMMEDIATE");
        try
        {
            var prior = db.One("SELECT parent,id,sector,outcome,tick,summary,mission,order_evidence FROM episodes WHERE world=? AND node=?", world, e.Node);
            bool advance = e.Parent == head;
            bool valid;
            if (prior != null)
                valid = e.Same(prior) && (advance || IsAncestor(world, head, "node", e.Node));
            else
                valid = advance && AddNew(world, head, e);
            db.One("COMMIT");
            inserted = valid && prior == null;
            if (valid && advance) head = e.Node;
            return valid;
        }
        catch { db.One("ROLLBACK"); throw; }
    }

    // A review adds one bounded annotation to its exact source checkpoint.
    // Child cards contain their own snapshots; siblings never read each other's cards.
    public void Remember(string world, string node, Lesson lesson)
    {
        var row = db.One("SELECT card FROM episodes WHERE world=? AND node=?", world, node);
        if (row == null) return;
        var card = JsonSerializer.Deserialize<SectorCard>(row[0]);
        if (card == null) return;
        db.One("UPDATE episodes SET card=? WHERE world=? AND node=? AND card=?",
            JsonSerializer.Serialize(card with { Lesson = lesson }), world, node, row[0]);
    }

    // Only needed on id collisions / delayed acks. Normal writes and every
    // planning query use indexed point lookups independent of branch length.
    bool IsAncestor(string world, string head, string key, string value)
    {
        string predicate = key == "node" ? "node=?" : "id=?";
        return db.One($"""
            WITH RECURSIVE lineage(node,parent,id) AS (
                SELECT node,parent,id FROM episodes WHERE world=? AND node=?
                UNION ALL
                SELECT e.node,e.parent,e.id FROM episodes e JOIN lineage a ON e.node=a.parent WHERE e.world=?
            ) SELECT 1 FROM lineage WHERE {predicate} LIMIT 1
            """, world, head, world, value) != null;
    }
    bool AddNew(string world, string head, Episode e)
    {
        var parent = db.One("SELECT tick,sector_refs FROM episodes WHERE world=? AND node=?", world, head);
        if (parent == null || e.Tick < long.Parse(parent[0], CultureInfo.InvariantCulture)) return false;
        if (db.One("SELECT 1 FROM episodes WHERE world=? AND id=? LIMIT 1", world, e.Id) != null && IsAncestor(world, head, "id", e.Id)) return false;
        var refs = References(parent[1]);
        var old = refs.FirstOrDefault(r => r.Sector == e.Sector);
        var card = (ReadCard(world, old?.Node) ?? SectorCard.Empty).Observe(e);
        var next = refs.Where(r => r.Sector != e.Sector).Prepend(new SectorRef(e.Sector, e.Node)).Take(RetainedSectors);
        db.One("INSERT INTO episodes(world,node,parent,id,sector,outcome,tick,summary,sector_refs,card,mission,order_evidence) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
            world, e.Node, e.Parent, e.Id, e.Sector, e.Outcome, e.Tick.ToString(CultureInfo.InvariantCulture), e.Summary,
            JsonSerializer.Serialize(next), JsonSerializer.Serialize(card), e.Mission,e.StoredOrder);
        return true;
    }
    public void Dispose() => db.Dispose();
}
