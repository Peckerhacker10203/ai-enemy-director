namespace EnemyDirector.Host;

internal static class DecisionQuestion
{
    internal const string Tactic = "Which move should this group take now? Use the latest observed danger, reachable targets, and its current mission.";
    internal const string Operation = "Which funded colony operation should happen next? Compare observed approaches, likely damage, recruit costs, and reserves. Scout or hold when evidence is weak.";
    internal const string Industry = "What is the safest way to damage the most important visible industry?";
    internal const string Composition = "Which mix should this base's next wave take? Use what its units saw at this front: turret types, walls, water and recent losses.";

    // A menu with a coordinated operation, a wave or reconnaissance (spec 5.9.3) is an operation,
    // never an industry comparison.
    private static readonly string[] OperationPrefixes = ["joint:", "mass:", "wave:", "scout:", "trail:", "escort:", "relay:", "search:", "probe:", "survey:"];

    internal static string For(bool tactical, string state, IReadOnlyDictionary<string, string> options)
    {
        if (tactical) return Tactic;
        if (options.Keys.Any(id => id.StartsWith("mix:", StringComparison.Ordinal))) return Composition;
        // Older maps and special orders keep their general operation question.
        // Only the local planner emits this comparison in the ordinary mission brief.
        if (!state.StartsWith("Choose one feasible mission or hold reserves.", StringComparison.Ordinal)
            || !state.Contains(" Prefer exposed targets. At similar risk,", StringComparison.Ordinal))
            return Operation;

        int raids = 0;
        bool exposed = false;
        foreach (var (id, label) in options)
        {
            if (OperationPrefixes.Any(prefix => id.StartsWith(prefix, StringComparison.Ordinal))) return Operation;
            if (!id.StartsWith("raid:", StringComparison.Ordinal)) continue;
            raids++;
            exposed |= label.Contains("Low-risk attack.", StringComparison.Ordinal);
        }
        return raids >= 2 && exposed ? Industry : Operation;
    }
}
