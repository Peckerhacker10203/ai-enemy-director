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
        void Check(string state, bool compare = false, bool tactical = false, IReadOnlyDictionary<string, string>? menu = null)
        {
            var expected = tactical ? DecisionQuestion.Tactic : compare ? DecisionQuestion.Industry : DecisionQuestion.Operation;
            if (DecisionQuestion.For(tactical, state, menu ?? options) != expected)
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
        // Phase 1 reconnaissance and scout breeding beside a raid comparison keep the industry question.
        const string trail = "Send a scout along rising pollution, up to 384 tiles, about 129 s; 1 recon credit";
        options.Add("trail:7:scent", trail);
        options.Add("incubate-scout", "Breed 2 scouts for 2 recon credits in 10 s");
        Check(comparison, compare: true);
        options.Remove("trail:7:scent");
        options.Remove("incubate-scout");
        // A reconnaissance menu as the mod drafts it holds no raid, even under the comparison brief.
        var recon = new Dictionary<string, string> {
            ["trail:7:scent"] = trail,
            ["escort:9:lost:500"] = "Send a scout with up to 4 escorts along the lost route; 1 recon credit and escort units",
            ["relay:7:9:77:100"] = "Carry a dated field report to the neighboring nest",
            ["search:7:77:100"] = "Search old position of radar",
            ["probe:7:77:west:100"] = "Test the observed west approach to radar with one scout",
            ["wait"] = "Hold units at nests"
        };
        Check(normal, menu: recon);
        Check(comparison, menu: recon);
        // Every Phase 1 option id form passes the host's packet id filter, with unit numbers
        // and ticks of 14 digits, more than a map reaches.
        const string n = "99999999999999";
        foreach (var id in new[] {
            $"trail:{n}:scent", $"escort:{n}:lost:{n}", $"relay:{n}:{n}:{n}:{n}", $"relay:{n}:{n}:alarm-{n}-{n}:{n}",
            $"lead:{n}:{n}:{n}", $"lead:{n}:{n}:{n}:via:{n}", $"search:{n}:{n}:{n}", $"probe:{n}:{n}:north:{n}",
            "incubate-scout" })
            if (!PacketId.Valid(id)) throw new Exception($"The host drops option id {id}");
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
