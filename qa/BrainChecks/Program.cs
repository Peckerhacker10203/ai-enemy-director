using System.Text;
using System.Text.Json;
using System.Buffers.Binary;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using EnemyDirector.Host;
using EnemyDirector.Brain;

static class Checks
{
    static int assertions;
    internal static void Check(bool condition, string name)
    {
        if (!condition) throw new InvalidOperationException(name);
        assertions++;
    }

    static JsonElement Episode(string id, string checkpoint, string parent, int tick, string summary,
        string outcome = "success", string session = "s", string world = "w", string sector = "east") =>
        JsonSerializer.SerializeToElement(new { kind = "episode", world, session, id, checkpoint, parent, sector, tick, outcome, summary });

    static JsonElement Plan(string session = "s", string world = "w", string id = "p", string[]? grid = null) =>
        JsonSerializer.SerializeToElement(new { kind = "observe", role = "plan", request = id, world, session, sector = "east",
            state = "Known radar objective. End when contact is lost.",
            options = new[] { new { id = "hold", label = "Hold reserve" }, new { id = "east", label = "Investigate radar" } }, grid });

    static async Task Main()
    {
        var path = Directory.CreateTempSubdirectory("enemy-director-brain-checks-").FullName;
        try
        {
            var seen = new Episode("e","node","root","nauvis/0,0","failure",120,"Witnessed trial. Front: 3 railguns.");
            var recon = new Episode("r","node2","node","nauvis/0,0","success",130,"scout. 1 committed. Searched ground and delivered field survey");
            Check(!AfterAction.Options(recon).Contains("repeat-pressure") && AfterAction.Options(recon).Contains("confirm-contact"),
                "a returned scout only confirms a survey");
            Check(!AfterAction.Options(seen with { Outcome="partial" }).Contains("repeat-pressure"), "a damaged objective still operates");
            Check(AfterAction.Options(seen).Contains("space-approach"), "witnessed railgun line offers a spacing lesson");
            Check(!AfterAction.Options(seen with { Summary = "Seen 3 railgun. Cover MG/laser/flame/wall 0/0/0/0. Witnessed trial. Repairs seen 0." }).Contains("verify-breach"),
                "zero cover and repairs cannot teach a breach lesson");
            Check(AfterAction.Options(seen with { Summary = "Cover MG/laser/flame/wall 0/0/0/1. Witnessed trial." }).Contains("verify-breach"),
                "visible wall cover can teach a breach lesson");
            Check(AfterAction.Options(seen with { Summary = "Witnessed trial. Repairs seen 2." }).Contains("verify-breach"),
                "positive repair reports can teach a breach lesson");
            Check(!AfterAction.Options(seen with { Summary = "Inconclusive trial: railgun damage source unclear" }).Contains("space-approach"),
                "inconclusive observations cannot teach a spacing lesson");
            var survey=seen with { Mission="survey",Outcome="success",Summary="survey. 1 committed. Returned industry survey: working" };
            var outage=survey with { Tick=200,Summary="survey. 1 committed. Returned industry survey: interrupted" };
            Check(AfterAction.Options(survey).Contains("compare-supply-sites") && !AfterAction.Options(survey).Contains("confirm-contact")
                && AfterAction.Options(outage).Contains("recheck-outage")
                && !AfterAction.Options(survey with {Summary="survey. 1 committed. Returned industry survey: unknown"}).Contains("recheck-outage"),
                "a scout returning home cannot by itself establish a power outage");
            var power=SectorCard.Empty.Observe(survey).Observe(outage).Observe(outage with {Tick=205}).Describe("east");
            Check(power.Contains("machine working") && power.Contains("machine interrupted"),"preserve both observed supply effects across successful scout returns");
            Memory(path);
            using (var evidence = new BrainService(Path.Combine(path,"attribution")))
            {
                evidence.Begin("orders","s","root","off",true);
                JsonElement E(int cost) => JsonSerializer.SerializeToElement(new { kind="episode",world="orders",session="s",
                    parent="root",id="first",checkpoint="first",sector="east",tick=140,outcome="partial",mission="raid",
                    summary="Witnessed contact", order=new { intent="reserve", source="mother-brain", followed=true, credits=cost } });
                Check(evidence.Record(E(6)) && evidence.Record(E(6)) && !evidence.Record(E(5)) &&
                    evidence.History("east").Contains("reserve followed, 6 credits"), "plan, real spend and deduplication survive persistence");
            }
            FrontHistoryChecks.Run();
            Maintenance(path);
            ReadOnly(path);
            await Router(path);
            Console.WriteLine($"Brain checks passed ({assertions} assertions).");
        }
        finally { Directory.Delete(path, recursive: true); }
    }

    static void ReadOnly(string path)
    {
        string directory=Path.Combine(path,"readonly");
        Directory.CreateDirectory(directory);
        string file=Path.Combine(directory,"experience.sqlite3");
        File.Copy(Path.Combine(path,"experience.sqlite3"),file);
        File.SetAttributes(file,File.GetAttributes(file)|FileAttributes.ReadOnly);
        try
        {
            using var brain=new BrainService(directory);
            brain.Begin("w","s","n999","off",true);
            Check(!brain.Record(Episode("new","node","n999",500,"Refused write")), "read-only SQLite degrades without acknowledging writes");
            string reason="";
            using (var db=new Sqlite(file))
                try { _=db.Rows("CREATE TABLE refused(x)").ToList(); }
                catch(IOException e) { reason=LogReason.Of(e); }
            Check(reason=="HostFault: SQLite error 8", "a refused SQLite write keeps its fixed log text");
        }
        finally { File.SetAttributes(file,FileAttributes.Normal); }
    }

    static void CheckSchematic(string body)
    {
        var url=JsonDocument.Parse(body).RootElement.GetProperty("messages")[1].GetProperty("content")[1].GetProperty("image_url").GetProperty("url").GetString()!;
        byte[] png=Convert.FromBase64String(url["data:image/png;base64,".Length..]);
        Check(png.AsSpan(0,8).SequenceEqual(new byte[]{137,80,78,71,13,10,26,10}),"valid PNG signature");
        Check(BinaryPrimitives.ReadInt32BigEndian(png.AsSpan(16))==12 && BinaryPrimitives.ReadInt32BigEndian(png.AsSpan(20))==12,"PNG dimensions");
        int at=8;
        while(at+12<=png.Length)
        {
            int length=BinaryPrimitives.ReadInt32BigEndian(png.AsSpan(at));
            if(Encoding.ASCII.GetString(png,at+4,4)=="IDAT")
            {
                using var zipped=new MemoryStream(png,at+8,length,false);
                using var stream=new ZLibStream(zipped,CompressionMode.Decompress);
                byte[] rows=new byte[12*13];
                stream.ReadExactly(rows);
                Check(rows[1]==0 && rows[7]==3 && rows[6*13+1]==4 && rows[6*13+7]==5,"observed input grid survives encoding incl unknown");
                return;
            }
            at+=12+length;
        }
        throw new Exception("missing PNG raster");
    }

    static void Maintenance(string path)
    {
        using var active = new BrainService(path);
        active.Begin("w","maintenance-check","n999","off",true);
        var worlds = WorldMemory.List(path);
        var w = worlds.Single(x => x.World == "w");
        Check(w.Episodes == 1001 && w.LastTick == 499, "world totals include forks");
        Check(WorldMemory.Inspect(path,"w2").Single().Contains("New evidence"), "preview only selected world");
        bool refused=false;
        try { WorldMemory.Delete(path,w); } catch(IOException) { refused=true; }
        Check(refused, "refuse active world deletion");
        active.End();
        var removable = worlds.Single(x=>x.World=="w2");
        Check(WorldMemory.Delete(path,removable) && !WorldMemory.List(path).Any(x=>x.World=="w2")
            && WorldMemory.List(path).Single().Episodes==1001, "only selected inactive world removed");
    }

    static void Memory(string path)
    {
        using (var brain = new BrainService(path))
        {
            brain.Begin("w", "s", "root", "off", true);
            string parent = "root";
            for (int i = 0; i < 1000; i++)
            {
                string node = $"n{i}";
                var episode = Episode($"op{i}", node, parent, i / 2, i == 0 ? "Early counterexample" : $"Measured effect {i}",
                    i == 0 ? "failure" : "success");
                Check(brain.Record(episode), $"episode {i}");
                parent = node;
            }
            string history = brain.History("east");
            Check(history.Contains("999") && history.Contains("Early counterexample") && history.Length <= 1600, "bounded sector card incl rare counterexample");
            Check(brain.History("unseen") == "", "no knowledge of unseen sector");
            Check(brain.Record(Episode("op999", "n999", "n998", 499, "Measured effect 999")), "duplicate ack");
            Check(brain.Record(Episode("op15", "n15", "n14", 7, "Measured effect 15")), "old duplicate ack");
            Check(!brain.Record(Episode("op999", "n999", "n998", 499, "Changed payload")), "conflicting duplicate");
            Check(!brain.Record(Episode("op999", "changed", "n999", 500, "Duplicate operation")), "duplicate operation on ancestry");
            Check(!brain.Record(Episode("stale", "stale", "n998", 500, "Out of order")), "stale parent");
            Check(!brain.Record(Episode("time", "time", "n999", 1, "Past")), "tick reversal");
            Check(!brain.Record(Episode("x", "x", "n999", 500, "Bad session", session: "foreign")), "unconfirmed session");
        }
        var db = File.ReadAllBytes(Path.Combine(path, "experience.sqlite3"));
        Check(Encoding.ASCII.GetString(db, 0, 16) == "SQLite format 3\0", "durable real SQLite database");
        using var reopened = new BrainService(path);
        reopened.Begin("w", "fork", "n8", "off", true);
        Check(!reopened.History("east").Contains("Measured effect 999"), "no future after reload");
        Check(!reopened.Record(Episode("op15", "n15", "n14", 7, "Measured effect 15", session:"fork")), "sibling packet rejected");
        Check(reopened.Record(Episode("op9", "other9", "n8", 4, "Fork rebuild", "rebuilt", "fork")), "same-tick fork, reused operation number");
        Check(!reopened.History("east").Contains("Early counterexample"), "rebuild invalidates old defense evidence");
        reopened.Begin("w2", "s2", "n999", "off", true);
        Check(reopened.History("east") == "", "foreign checkpoint isolated");
        Check(reopened.Record(Episode("opNew", "new", "n999", 501, "New evidence", session:"s2", world:"w2")), "start after missing database");
        reopened.Begin("w", "s", "n999", "off", false);
        Check(reopened.History("east") == "", "experience off");
        string blocked = Path.Combine(path, "file-instead-of-directory");
        File.WriteAllText(blocked, "");
        using var missing = new BrainService(blocked);
        missing.Begin("w", "s", "root", "off", true);
        Check(!missing.Record(Episode("op", "n", "root", 1, "Observation")) && missing.History("east") == "", "unavailable database");
    }

    static async Task Router(string path)
    {
        await using var fixture = new ChatFixture();
        var closed = new TcpListener(IPAddress.Loopback,0);
        closed.Start();
        int missingPort=((IPEndPoint)closed.LocalEndpoint).Port;
        closed.Stop();
        var profiles = new object[] {
            new { id = "local", baseUrl = fixture.BaseUrl, model = "fixture", timeoutSeconds = 1, contextTokens = 4096, vision = true },
            new { id = "reasoning", baseUrl = fixture.BaseUrl, model = "fixture", timeoutSeconds = 28, contextTokens = 32768 },
            new { id = "small", baseUrl = fixture.BaseUrl, model = "small", timeoutSeconds = 1, contextTokens = 1024, vision = true },
            new { id = "missing", baseUrl = $"http://127.0.0.1:{missingPort}", model = "fixture", timeoutSeconds = 1 },
            new { id = "network", baseUrl = "http://model-server.invalid/v1", model = "network-model" },
            new { id = "unsupported", baseUrl = "ftp://example.invalid/v1", model = "skip" },
            new { id = "secret", baseUrl = fixture.BaseUrl + "?api_key=private", model = "skip" }
        };
        File.WriteAllText(Path.Combine(path, "profiles.json"), JsonSerializer.Serialize(profiles));
        var diagnostics = new List<string>();
        using var brain = new BrainService(path,diagnostics.Add);
        Check(brain.Profiles.Order().SequenceEqual(new[]{"local","missing","network","reasoning","small"}), "configured HTTP profiles with valid URLs");
        brain.Begin("w", "s", "n999", "unknown", true);
        Check(await brain.ChooseAsync(Plan(), default) == null && fixture.Requests == 0, "unknown profile offline");
        brain.Begin("w","s","n999","missing",false);
        Check(await brain.ProbeAsync(default)==null && brain.Status is "unavailable" or "timeout","missing endpoint");
        brain.Begin("w", "s", "n999", "local", true, true);
        fixture.Output = "{\"id\":\"ack\"}";
        Check(await brain.ProbeAsync(default) == "ack" && !fixture.Body.Contains("Early counterexample") && !fixture.Body.Contains("image_url"), "real probe uses no world evidence");
        using (var probeBody = JsonDocument.Parse(fixture.Body))
        {
            Check(probeBody.RootElement.TryGetProperty("response_format", out var format)
                && format.GetProperty("type").GetString()=="json_schema", "constrained response schema on profile probe");
            var schema = format.GetProperty("json_schema").GetProperty("schema");
            Check(!schema.GetProperty("additionalProperties").GetBoolean()
                && schema.GetProperty("required")[0].GetString()=="id"
                && schema.GetProperty("properties").GetProperty("id").GetProperty("enum").EnumerateArray()
                    .Select(v => v.GetString()).SequenceEqual(new[]{"ack"}), "schema only allows the offered IDs");
        }
        fixture.Output = "{\"id\":\"east\"}";
        var grid = new[] { "?T", "G!" };
        Check(await brain.ChooseAsync(Plan(grid:grid), default) == "east", "local HTTP choice");
        Check(fixture.LastPath == "/v1/chat/completions" && fixture.Body.Contains("Early counterexample")
            && fixture.Body.Contains("data:image/png;base64,"), "HTTP path, evidence and offered schematic");
        CheckSchematic(fixture.Body);
        int calls = fixture.Requests;
        Check(await brain.ChooseAsync(Plan(grid:grid), default) == "east" && fixture.Requests == calls, "exact duplicate plan cache");
        fixture.Output = "{\"id\":\"not-a-candidate\"}";
        Check(await brain.ChooseAsync(Plan(id:"q"), default) == null && brain.LastDetail=="choice-not-offered","reject invented action");
        fixture.Output = "{\"id\":\"east\",\"script\":\"DoOtherThing()\"}";
        Check(await brain.ChooseAsync(Plan(id:"r"), default) == null && brain.LastDetail=="response-malformed","reject extra executable content");
        fixture.Output = "{\"id\":\"east\"}";
        fixture.Error = true;
        Check(await brain.ChooseAsync(Plan(id:"t"), default) == null && brain.LastDetail=="http-404", "invalid remote model");
        fixture.Error = false;
        (int, object) Completion(string finish, string? answer, string? refusal=null) =>
            (200, new { choices=new[]{ new { finish_reason=finish, message=new { content=answer, refusal } } } });
        fixture.Override = _ => Completion("length","{\"id\":\"ack\"}");
        Check(await brain.ProbeAsync(default)==null && brain.LastDetail=="response-truncated","never accept a truncated response");
        fixture.Override = _ => Completion("stop",null,"sensitive model reply");
        Check(await brain.ProbeAsync(default)==null && brain.LastDetail=="response-refused","explicit model refusal");
        fixture.Override = _ => Completion("stop","{}");
        Check(await brain.ProbeAsync(default)==null && brain.LastDetail=="response-malformed","missing action field");
        fixture.Override = _ => Completion("stop","[]");
        Check(await brain.ProbeAsync(default)==null && brain.LastDetail=="response-malformed","non-object action");
        fixture.Override = _ => (503,new {error=new {message="sensitive backend detail"}});
        int count=fixture.Requests;
        Check(await brain.ProbeAsync(default)==null && brain.LastDetail=="http-503" && fixture.Requests==count+1,"backend 503 is not retried");
        fixture.Override = _ => (400,new {error=new {message="unsupported vision contents"}});
        Check(await brain.ProbeAsync(default)==null && brain.LastDetail=="http-400" && fixture.Requests==count+2,"unrelated 400 is not retried");
        fixture.Override = body => body.TryGetProperty("response_format", out _)
            ? (400,new {error=new {param="response_format",code="unsupported_parameter",message="sensitive server text"}})
            : Completion("stop","{\"id\":\"ack\"}");
        Check(await brain.ProbeAsync(default)=="ack" && brain.LastDetail==null && fixture.Requests==count+4,
            "one legacy fallback for a server that rejects response_format");
        Check(await brain.ProbeAsync(default)=="ack" && fixture.Requests==count+5, "remember capability for this profile");
        Check(diagnostics.Contains("brain call=probe result=http-503") && diagnostics.Contains("brain call=plan result=choice-not-offered") &&
            diagnostics.All(line=>!line.Contains("sensitive") && !line.Contains(fixture.BaseUrl)), "diagnostics contain only bounded reason codes");
        fixture.Override = null;
        fixture.Delay = TimeSpan.FromMilliseconds(120);
        int activeCall = fixture.Requests;
        var independent = brain.ChooseAsync(Plan(id:"other-front-changing"),default);
        await fixture.WaitForRequest(activeCall+1);
        Check(brain.Record(Episode("other-event","west-node","n999",800,"Survey",sector:"west")), "other front can report while planning");
        Check(await independent == "east", "unrelated front must not invalidate a valid pending plan");
        activeCall = fixture.Requests;
        var routine = brain.ChooseAsync(Plan(id:"same-front-routine"),default);
        await fixture.WaitForRequest(activeCall+1);
        Check(brain.Record(Episode("survey","survey-node","west-node",801,"scout. 1 committed. Field survey delivered")),
            "same front scout delivered its survey");
        Check(brain.Record(Episode("aborted","aborted-node","survey-node",802,"Group ownership changed","aborted")),
            "aborted operation recorded");
        Check(await routine == "east", "routine scout and aborted operation cannot starve a strategic decision");
        activeCall = fixture.Requests;
        var obsolete = brain.ChooseAsync(Plan(id:"same-front-changing"),default);
        await fixture.WaitForRequest(activeCall+1);
        Check(brain.Record(Episode("east-event","east-node","aborted-node",803,"Objective replaced","rebuilt")), "same front changed");
        Check(await obsolete == null, "new local evidence invalidates a pending plan");
        Check(diagnostics.Contains("brain call=plan result=stale-front"),"discarded front change has a bounded diagnostic");
        fixture.Delay = TimeSpan.FromSeconds(3);
        int slowStart = fixture.Requests;
        var wait = brain.ChooseAsync(Plan(id:"slow"), default);
        await fixture.WaitForRequest(slowStart + 1);
        Check(!wait.IsCompleted && await brain.ChooseAsync(Plan(id:"busy"), default) == null, "bounded planning lane");
        Check(await wait == null && brain.Status == "timeout", "timeout");
        int before = fixture.Requests;
        var stale = brain.ChooseAsync(Plan(id:"obsolete"), default);
        await fixture.WaitForRequest(before + 1);
        brain.Begin("w", "s", "n999", "small", false, true);
        Check(await stale == null, "cancel response on profile change");
        fixture.Delay = TimeSpan.Zero;
        Check(await brain.ChooseAsync(Plan(id:"small", grid:grid), default) == "east"
            && !fixture.Body.Contains("Early counterexample") && !fixture.Body.Contains("image_url") && fixture.Body.Contains("response_format"),
            "small context and experience off; format capability scoped to the selected model");
        brain.Begin("w", "s", "n999", "local", false, true);
        Check(await brain.ChooseAsync(Plan(id:"badgrid", grid:[new string('T', 17)]), default) == "east" && !fixture.Body.Contains("image_url"), "omit oversize grid");
        before = fixture.Requests;
        Check(await brain.ChooseAsync(Plan(session:"old"), default) == null && fixture.Requests == before, "obsolete session");
        brain.Begin("w","s","n999","reasoning",false);
        Check(await brain.ChooseAsync(Plan(id:"strategic-depth"),default)=="east" && fixture.Body.Contains("\"max_tokens\":1024"),
            "a long-deadline strategic request gives a reasoning model room to finish");
        fixture.Output="{\"id\":\"ack\"}";
        Check(await brain.ProbeAsync(default)=="ack" && fixture.Body.Contains("\"max_tokens\":384"),"lightweight connectivity probe on same profile");
    }
}
