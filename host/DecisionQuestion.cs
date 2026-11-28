namespace EnemyDirector.Host;

internal static class DecisionQuestion
{
    internal const string Tactic = "Which move should this group take now? Use the latest observed danger, reachable targets, and its current mission.";
    internal const string Operation = "Which funded colony operation should happen next? Compare observed approaches, likely damage, recruit costs, and reserves. Scout or hold when evidence is weak.";
    internal const string Industry = "What is the safest way to damage the most important visible industry?";

    internal static string For(bool tactical, string state, IReadOnlyDictionary<string, string> options)
    {
        if (tactical) return Tactic;
        // Older maps and special orders keep their general operation question.
        // Only the local planner emits this comparison in the ordinary mission brief.
        if (!state.StartsWith("Choose one feasible mission or hold reserves.", StringComparison.Ordinal)
            || !state.Contains(" Prefer exposed targets. At similar risk,", StringComparison.Ordinal))
            return Operation;

        int raids = 0;
        bool exposed = false;
        foreach (var (id, label) in options)
        {
            if (id.StartsWith("joint:", StringComparison.Ordinal) || id.StartsWith("mass:", StringComparison.Ordinal))
                return Operation;
            if (!id.StartsWith("raid:", StringComparison.Ordinal)) continue;
            raids++;
            exposed |= label.Contains("Low-risk attack.", StringComparison.Ordinal);
        }
        return raids >= 2 && exposed ? Industry : Operation;
    }
}
