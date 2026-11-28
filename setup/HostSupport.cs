using System.Text.Json;
using System.Text.RegularExpressions;

namespace EnemyDirector.Setup;

public static class HostSupport
{
    private static readonly object Gate = new();
    private static readonly Regex SetupEntry = new(@"^\d{4}-\d\d-\d\dT[0-9:.]+\+00:00 (install|rollback|probe|start-host|stop-host|play|driver) (started|completed|failed|canceled)( [A-Za-z]{1,64})?$");
    private static readonly Regex Choice = new(@"^choice role=(operation|tactic|plan) latency_ms=(\d{1,8})$");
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
        foreach (string line in Lines(install.Data,"host.log"))
        {
            int split=line.IndexOf(' ');
            if (split<0 || !DateTimeOffset.TryParse(line[..split],out _)) continue;
            var message=line[(split+1)..];
            var m=Choice.Match(message);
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
            schema=1, time_utc=DateTimeOffset.UtcNow, runtime=Catalog.Build, backend, model_mode=modelMode,
            roles=states.ToDictionary(k=>k.Key,k=>new { state=k.Value,errors=errors[k.Key] }),
            decisions, brain_calls=brainCalls, setup=Lines(install.Data,"setup.log").Where(line=>SetupEntry.IsMatch(line)).TakeLast(24)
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
