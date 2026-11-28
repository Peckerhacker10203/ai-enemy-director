using EnemyDirector.Host;

internal static class DecisionQuestionChecks
{
    internal static void Run()
    {
        const string normal = "Choose one feasible mission or hold reserves. Difficulty hard.";
        const string comparison = normal + " Prefer exposed targets. At similar risk, prioritize power.";
        var options = new Dictionary<string, string> {
            ["raid:7:36"] = "F1 Low-risk attack. power supply",
            ["raid:7:42"] = "F2 Risky attack. ammunition",
            ["scout:7"] = "Explore the unknown.", ["wait"] = "Hold units at nests."
        };
        void Check(string state, bool compare = false, bool tactical = false)
        {
            var expected = tactical ? DecisionQuestion.Tactic : compare ? DecisionQuestion.Industry : DecisionQuestion.Operation;
            if (DecisionQuestion.For(tactical, state, options) != expected)
                throw new Exception($"Unexpected worker instructions for {state}");
        }
        Check(comparison, compare: true);
        Check(comparison, tactical: true);
        Check("Protect this nest from the attacker. " + comparison);
        Check("Strategic intent: Favor raid:7:42 if still viable. " + comparison);
        Check("Strategic intent: reserve 89 credits. " + comparison);
        Check(normal);
        foreach (var coordinator in new[] { "joint:2:24", "mass:42" })
        {
            options.Add(coordinator, "Concentrate both groups.");
            Check(comparison);
            options.Remove(coordinator);
        }
        options["raid:7:36"] = "F1 Guarded attack. power supply";
        options["scout:7"] = "Low-risk attack.";
        Check(comparison);
        options.Remove("raid:7:42");
        options["raid:7:36"] = "F1 Low-risk attack. power supply";
        Check(comparison);
        options.Remove("raid:7:36");
        Check(comparison);
    }
}
