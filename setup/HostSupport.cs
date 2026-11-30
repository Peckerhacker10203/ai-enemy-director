using System.Text.Json;
using System.Text.RegularExpressions;

namespace EnemyDirector.Setup;

public static class HostSupport
{
    private static readonly object Gate = new();
    private static readonly Regex SetupEntry = new(@"^\d{4}-\d\d-\d\dT[0-9:.]+\+00:00 (install|rollback|probe|start-host|stop-host|play|driver|credential-migration) (started|completed|failed|canceled)( [A-Za-z]{1,64})?$");
    private static readonly Regex Choice = new(@"^choice role=(operation|tactic|plan) latency_ms=(\d{1,8})$");
    private static readonly Regex Metric = new(@"^decision metric session=([a-f0-9]{1,12}) mode=(dual|compact) backend=(cpu|cuda|vulkan|rocm|unknown) role=(operation|tactic|plan) result=(sent|capacity|not-ready|closed|superseded|expired|invalid|unavailable) ms=([0-9]{1,8})\z");
    private sealed class RoleSample
    {
        public readonly Dictionary<string,int> Outcomes = [];
        private readonly List<int> sent = [];
        public void Add(string outcome, int milliseconds)
        {
            Outcomes[outcome] = Outcomes.GetValueOrDefault(outcome) + 1;
            if (outcome == "sent") sent.Add(milliseconds);
        }
        public object Summary()
        {
            sent.Sort();
            int? Percentile(double p) => sent.Count == 0 ? null : sent[(int)Math.Ceiling(p*sent.Count)-1];
            return new { observations=Outcomes.Values.Sum(), outcomes=Outcomes,
                p50_sent_ms=Percentile(.50), p95_sent_ms=Percentile(.95), p99_sent_ms=Percentile(.99) };
        }
    }
    private static readonly Regex Worker = new(@"^(operation|tactic) (?:health=)?(ready|stopped|error)\b");
    private static readonly Regex Failure = new(@"^decision unavailable role=(operation|tactic|plan)\b");
    private static readonly Regex BrainCall = new(@"^brain call=(plan|probe|review) result=(ready|http-[1-5][0-9]{2}|response-malformed|response-too-large|choice-not-offered|response-truncated|response-refused|network-error|credentials-unavailable|timeout|invalid-request|busy|canceled|stale-front)\z");

    public static void Record(string data, string operation, string result, Exception? failure = null)
    {
        var entry = $"{DateTimeOffset.UtcNow:O} {operation} {result}" + (failure == null ? "" : " " + failure.GetType().Name);
        if (!SetupEntry.IsMatch(entry)) return;
        try
        {
            lock (Gate)
            {
                Directory.CreateDirectory(data);
                var path = Path.Combine(data,"setup.log");
                if (File.Exists(path) && new FileInfo(path).Length >= 64_000) File.Move(path,path+".1",true);
                File.AppendAllText(path,entry+Environment.NewLine);
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    public static string Export(Installation install)
    {
        var delays = new Dictionary<string,List<int>> { ["operation"]=[], ["tactic"]=[], ["plan"]=[] };
        var errors = delays.Keys.ToDictionary(k=>k,_=>0);
        var states = delays.Keys.ToDictionary(k=>k,_=>"unknown");
        var brainCalls = new Dictionary<string,Dictionary<string,int>>();
        var sessions = new Dictionary<(string Id,string Mode,string Backend),Dictionary<string,RoleSample>>();
        var order = new Queue<(string Id,string Mode,string Backend)>();
        foreach (string line in Lines(install.Data,"host.log"))
        {
            int split=line.IndexOf(' ');
            if (split<0 || !DateTimeOffset.TryParse(line[..split],out _)) continue;
            var message=line[(split+1)..];
            var m=Metric.Match(message);
            if (m.Success)
            {
                var key=(m.Groups[1].Value,m.Groups[2].Value,m.Groups[3].Value);
                if (!sessions.TryGetValue(key,out var roles))
                {
                    if (order.Count == 16) sessions.Remove(order.Dequeue());
                    order.Enqueue(key);
                    sessions.Add(key,roles=[]);
                }
                string role=m.Groups[4].Value;
                if (!roles.TryGetValue(role,out var sample)) roles.Add(role,sample=new RoleSample());
                sample.Add(m.Groups[5].Value,int.Parse(m.Groups[6].Value));
                continue;
            }
            m=Choice.Match(message);
            if (m.Success)
            {
                delays[m.Groups[1].Value].Add(int.Parse(m.Groups[2].Value));
                continue;
            }
            m=Worker.Match(message);
            if (m.Success)
            {
                string role=m.Groups[1].Value;
                states[role]=m.Groups[2].Value;
                if(states[role]=="error") errors[role]++;
                continue;
            }
            m=Failure.Match(message);
            if (m.Success) errors[m.Groups[1].Value]++;
            m=BrainCall.Match(message);
            if (m.Success)
            {
                string kind=m.Groups[1].Value, result=m.Groups[2].Value;
                if (!brainCalls.TryGetValue(kind,out var counts)) brainCalls.Add(kind,counts=[]);
                counts[result]=counts.GetValueOrDefault(result)+1;
                if (kind!="review")
                {
                    states["plan"]=result;
                    if (result is not ("ready" or "canceled" or "stale-front")) errors["plan"]++;
                }
            }
        }
        var decisions = delays.ToDictionary(k=>k.Key,k=>
        {
            k.Value.Sort();
            int? Percentile(double p) => k.Value.Count==0 ? null : k.Value[(int)Math.Ceiling(p*k.Value.Count)-1];
            return new { count=k.Value.Count,p50_ms=Percentile(.50),p95_ms=Percentile(.95) };
        });
        string backend="unknown", modelMode="unknown";
        try
        {
            var current=install.Read()?.Current;
            if (current!=null && Catalog.Engines.Contains(current.Backend)) backend=current.Backend;
            if (current?.ModelMode is "dual" or "compact") modelMode=current.ModelMode;
            if (modelMode=="compact") states["operation"]=states["tactic"];
        }
        catch(Exception e) when(e is IOException or UnauthorizedAccessException or JsonException) { }
        return JsonSerializer.Serialize(new
        {
            schema=2, time_utc=DateTimeOffset.UtcNow, runtime=Catalog.Build, backend, model_mode=modelMode,
            roles=states.ToDictionary(k=>k.Key,k=>new { state=k.Value,errors=errors[k.Key] }),
            decisions, decision_sessions=order.Select(k=>new { model_mode=k.Mode, backend=k.Backend,
                roles=sessions[k].ToDictionary(r=>r.Key,r=>r.Value.Summary()) }), brain_calls=brainCalls, setup=Lines(install.Data,"setup.log").Where(line=>SetupEntry.IsMatch(line)).TakeLast(24)
        },new JsonSerializerOptions { WriteIndented=true });
    }

    private static IEnumerable<string> Lines(string directory,string name)
    {
        foreach(var part in new[]{name+".1",name})
        {
            var path=Path.Combine(directory,part);
            if (!File.Exists(path)) continue;
            using var file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete);
            using var reader=new StreamReader(file);
            while(reader.ReadLine() is string line) yield return line;
        }
    }
}
