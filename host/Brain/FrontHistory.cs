using System.Text.Json;

namespace GegnerKI.Brain;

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
        var result = new List<string>(keys.Count);
        for (int index = 0; index < keys.Count; index++)
        {
            var key = keys[index];
            string history = lookup(key);
            if (history.Length == 0) continue;
            // Remove the opaque lookup key before apportioning the budget.
            string prefix = $"Observed sector {key}. ";
            if (history.StartsWith(prefix, StringComparison.Ordinal)) history = history[prefix.Length..];
            int limit = 450 / keys.Count;
            int length = Math.Min(limit, history.Length);
            if (length < history.Length && char.IsHighSurrogate(history[length - 1])) length--;
            result.Add($"F{index+1} {history[..length]}");
        }
        return string.Join("\n", result);
    }
}
