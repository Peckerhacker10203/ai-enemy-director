using EnemyDirector.Host;

internal static class DecisionQuestionChecks
{
    // Spec 5.9.3, word for word.
    const string Composition = "Which mix should this base's next wave take? Use what its units saw at this front: turret types, walls, water and recent losses.";

    internal static void Run()
    {
        const string normal = "Choose one feasible mission or hold reserves. Difficulty hard.";
        const string comparison = normal + " Prefer exposed targets. At similar risk, prioritize power.";
        // An industry comparison as older maps draft it: two raids, one of them low-risk.
        var options = new Dictionary<string, string> {
            ["raid:7:36"] = "F1 Low-risk attack. power supply",
            ["raid:7:42"] = "F2 Risky attack. ammunition",
            ["wait"] = "Hold units at nests."
        };
        void Check(string expected, string state, IReadOnlyDictionary<string, string>? menu = null, bool tactical = false)
        {
            menu ??= options;
            if (DecisionQuestion.For(tactical, state, menu) != expected)
                throw new Exception($"Unexpected worker instructions for {string.Join(' ', menu.Keys)} under {state}");
        }
        Check(DecisionQuestion.Industry, comparison);
        Check(DecisionQuestion.Tactic, comparison, tactical: true);
        Check(DecisionQuestion.Operation, "Protect this nest from the attacker. " + comparison);
        Check(DecisionQuestion.Operation, "Strategic intent: Favor raid:7:42 if still viable. " + comparison);
        Check(DecisionQuestion.Operation, "Strategic intent: reserve 89 credits. " + comparison);
        Check(DecisionQuestion.Operation, normal);
        // A coordinated operation, any reconnaissance option or a wave beside the comparison gets
        // the operation question, never the industry one.
        const string trail = "Send a scout along rising pollution, up to 384 tiles, about 129 s; 1 recon credit";
        var operations = new Dictionary<string, string> {
            ["joint:2:24"] = "Concentrate both groups.",
            ["mass:42"] = "Concentrate both groups.",
            ["scout:7"] = "Explore the unknown.",
            ["trail:7:scent"] = trail,
            ["escort:9:lost:500"] = "Send a scout with up to 4 escorts along the lost route; 1 recon credit and escort units",
            ["relay:7:9:77:100"] = "Carry a dated field report to the neighboring nest",
            ["search:7:77:100"] = "Search old position of radar",
            ["probe:7:77:west:100"] = "Test the observed west approach to radar with one scout",
            ["survey:7:77:100"] = "Survey the supply of radar",
            ["wave:901:go:nauvis/6,0"] = "Attack the sector with 3 seen gun turrets, 12 recent losses, 34 slots now"
        };
        foreach (var (id, label) in operations)
        {
            options.Add(id, label);
            Check(DecisionQuestion.Operation, comparison);
            options.Remove(id);
        }
        // Scout breeding is no reconnaissance option: beside the comparison it keeps the industry question.
        options.Add("incubate-scout", "Breed 2 scouts for 2 recon credits in 10 s");
        Check(DecisionQuestion.Industry, comparison);
        options.Remove("incubate-scout");
        // A reconnaissance menu as the mod drafts it holds no raid, even under the comparison brief.
        var recon = new Dictionary<string, string> {
            ["trail:7:scent"] = trail,
            ["escort:9:lost:500"] = operations["escort:9:lost:500"],
            ["relay:7:9:77:100"] = operations["relay:7:9:77:100"],
            ["search:7:77:100"] = operations["search:7:77:100"],
            ["probe:7:77:west:100"] = operations["probe:7:77:west:100"],
            ["wait"] = "Hold units at nests"
        };
        Check(DecisionQuestion.Operation, normal, recon);
        Check(DecisionQuestion.Operation, comparison, recon);
        // The wave and composition questions as the mod asks them (mod/campaign/wave_decisions.lua).
        var wave = new Dictionary<string, string> {
            ["wave:901:go:nauvis/6,0"] = operations["wave:901:go:nauvis/6,0"],
            ["wave:901:outpost:62"] = "Attack the outpost with no seen turrets, no recent losses, 10 slots now",
            ["wave:901:hold"] = "Hold for the wave of this base on its way here: 66 s left"
        };
        Check(DecisionQuestion.Operation,
            "A wave of this base stands at its staging point. Choose its target from what its units saw, or hold it for a wave on its way.", wave);
        var mix = new Dictionary<string, string> {
            ["mix:3:shore"] = "Shore: water seen at the east approach",
            ["mix:3:siege-line"] = "Siege line: 1 flamethrower turret, 1 laser turret and walls seen at the east approach",
            ["mix:3:nests"] = "The nests' own mix"
        };
        Check(Composition, "The next wave of this base gets a clutch. Choose its mix from what the base's units saw at this front.", mix);
        Check(Composition, comparison, mix);
        // A tactical menu stays a tactic question even when one of its options is a mix.
        Check(DecisionQuestion.Tactic, comparison, mix, tactical: true);
        Check(DecisionQuestion.Tactic, "A wave of this base is about to attack. Choose its plan from what its units saw.",
            new Dictionary<string, string> { ["plan:901:direct"] = "Attack on the direct approach", ["plan:901:stagger"] = "Stagger the attack" },
            tactical: true);
        Check(DecisionQuestion.Tactic, "A wave of this base saw a breach in the defense. Choose its move.",
            new Dictionary<string, string> { ["breach:901:push"] = "Push through the breach", ["breach:901:hold"] = "Hold at the breach" },
            tactical: true);
        // Every Phase 1 and Phase 2 option id form passes the host's packet id filter, with unit
        // numbers, ticks and sector coordinates of 14 digits, more than a map reaches.
        const string n = "99999999999999";
        foreach (var id in new[] {
            $"trail:{n}:scent", $"escort:{n}:lost:{n}", $"relay:{n}:{n}:{n}:{n}", $"relay:{n}:{n}:alarm-{n}-{n}:{n}",
            $"lead:{n}:{n}:{n}", $"lead:{n}:{n}:{n}:via:{n}", $"search:{n}:{n}:{n}", $"probe:{n}:{n}:north:{n}",
            "incubate-scout", $"wave:{n}:go:nauvis/-{n},-{n}", $"wave:{n}:outpost:{n}", $"wave:{n}:hold",
            $"mix:{n}:siege-line", $"mix:{n}:laser-shield" })
            if (!PacketId.Valid(id)) throw new Exception($"The host drops option id {id}");
        // The low-risk label counts only on a raid option, and one raid is no comparison.
        options["raid:7:36"] = "F1 Guarded attack. power supply";
        options["wait"] = "Low-risk attack.";
        Check(DecisionQuestion.Operation, comparison);
        options.Remove("raid:7:42");
        options["raid:7:36"] = "F1 Low-risk attack. power supply";
        Check(DecisionQuestion.Operation, comparison);
        options.Remove("raid:7:36");
        Check(DecisionQuestion.Operation, comparison);
    }
}
