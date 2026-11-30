using System.Text.Json;

namespace EnemyDirector.Brain;

// F1..F3 label the same local observations in the candidate descriptions.
// Sector strings already include the compatibility profile and observed layout.
static class FrontHistory
{
    public static string Read(JsonElement packet, Func<string, string> lookup, string fallback)
    {
        if (!packet.TryGetProperty("fronts", out var fronts) || fronts.ValueKind != JsonValueKind.Array)
            return lookup(fallback);
        if (fronts.GetArrayLength() is < 1 or > 3) return "";
        var keys = new List<string>(3);
        foreach (var item in fronts.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String || item.GetString() is not string key ||
                !Field.Id(key, sector:true) || keys.Contains(key, StringComparer.Ordinal))
                return "";
            keys.Add(key);
        }
        var data = new List<(int Index, string History)>(keys.Count);
        for (int index = 0; index < keys.Count; index++)
        {
            var key = keys[index];
            string history = lookup(key);
            if (history.Length == 0) continue;
            // Remove the opaque lookup key before apportioning the budget.
            string prefix = $"Observed sector {key}. ";
            if (history.StartsWith(prefix, StringComparison.Ordinal)) history = history[prefix.Length..];
            data.Add((index,history));
        }
        // Short or empty fronts donate their unused space to the others.
        int available=450;
        var result=new SortedDictionary<int,string>();
        int remaining=data.Count;
        foreach (var (index,history) in data.OrderBy(row=>row.History.Length))
        {
            int limit=available/remaining--;
            string entry=Balanced(history,limit);
            result.Add(index,$"F{index+1} {entry}");
            available-=entry.Length;
        }
        return string.Join("\n", result.Values);
    }

    static string Balanced(string history,int limit)
    {
        if (history.Length<=limit) return history;
        var lines=history.Split('\n');
        var evidence=lines.Where(line=>line.StartsWith("Tick ",StringComparison.Ordinal)).ToArray();
        if (evidence.Length==0) return Prefix(history,limit);
        static bool Success(string line) => line.Split(']',2)[0].EndsWith("success",StringComparison.Ordinal);
        string? contrary=evidence.Skip(1).FirstOrDefault(line=>Success(line)!=Success(evidence[0]));
        var facts=new List<string>{evidence[0]};
        if (contrary!=null) facts.Add(contrary);
        if (evidence[0].Contains("[survey success] machine ",StringComparison.Ordinal))
        {
            string other=evidence[0].Contains("] machine working.",StringComparison.Ordinal)?"interrupted":"working";
            string? counterexample=evidence.Skip(1).FirstOrDefault(line=>line.Contains($"[survey success] machine {other}.",StringComparison.Ordinal));
            if (counterexample!=null && counterexample!=contrary) facts.Add(counterexample);
        }
        string? lesson=lines.FirstOrDefault(line=>line.StartsWith("Lesson ",StringComparison.Ordinal));
        if (lesson!=null) facts.Add(lesson);
        int budget=limit-(facts.Count-1);
        int share=budget/facts.Count;
        return string.Join(" ",facts.Select(f=>Prefix(f
            .Replace("[survey success] machine working.","machine working.",StringComparison.Ordinal)
            .Replace("[survey success] machine interrupted.","machine interrupted.",StringComparison.Ordinal),share)));
    }
    static string Prefix(string text,int limit)
    {
        int length=Math.Min(text.Length,limit);
        if (length>0 && length<text.Length && char.IsHighSurrogate(text[length-1])) length--;
        return text[..length];
    }
}
