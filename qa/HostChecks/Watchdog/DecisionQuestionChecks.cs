using EnemyDirector.Host;

internal static class DecisionQuestionChecks
{
    // Spec 5.9.3, word for word.
    const string Wave = "Which target should this wave attack now, or should it wait? Prefer few turrets and few losses. Wait only when the wave is too small for the defense.";
    const string Mix = "Which mix beats the seen defense? Lasers call for laser-resistant units, flamethrowers for fire-resistant units, a line of gun turrets for tanks and artillery, water for spitters and artillery, an undefended front for a flood.";
    const string Battle = "Which order should this group take now? Return or escort the wounded home when most of the group is dead or badly hurt. Wait outside when fire burns and most of the group is fit to fight. Protect the nest when most of the group is fit to fight and no fire burns.";

    internal static void Run()
    {
        void Check(string expected, Dictionary<string, string> menu, bool tactical = false)
        {
            if (DecisionQuestion.For(tactical, menu) != expected)
                throw new Exception($"Unexpected worker instructions for {string.Join(' ', menu.Keys)}");
        }
        // The questions as the mod asks them (mod/campaign/wave_decisions.lua, mod/field/engagements.lua).
        Check(Wave, new() {
            ["wave:901:go:nauvis/6,0"] = "Attack the sector (turrets: some; losses: some; small wave): 3 seen gun turrets, 12 recent losses, 10 slots now",
            ["wave:901:outpost:62"] = "Attack the outpost (turrets: none; losses: none; small wave): no seen turrets, no recent losses, 10 slots now",
            ["wave:901:hold"] = "Hold for the wave of this base on its way here: 66 s left (long)"
        });
        var mix = new Dictionary<string, string> {
            ["mix:3:shore"] = "Shore: water seen at the east approach",
            ["mix:3:siege-line"] = "Siege line: 1 flamethrower turret, 1 laser turret and walls seen at the east approach (turrets: few; guns: none)",
            ["mix:3:nests"] = "Nests' mix: the base's own spawn by evolution"
        };
        Check(Mix, mix);
        Check(Battle, new() { ["fire_wait"] = "Wait outside the observed fire", ["defend/17"] = "Protect the threatened nest" }, tactical: true);
        // The role decides before the options do.
        Check(Battle, mix, tactical: true);
        // Every option id form passes the host's packet id filter, with unit numbers and sector
        // coordinates of 14 digits, more than a map reaches.
        const string n = "99999999999999";
        foreach (var id in new[] {
            $"wave:{n}:go:nauvis/-{n},-{n}", $"wave:{n}:outpost:{n}", $"wave:{n}:hold",
            $"mix:{n}:siege-line", $"mix:{n}:laser-shield", $"defend/{n}", "evacuate", "fire_wait", "probe_retreat", "worm_guard" })
            if (!PacketId.Valid(id)) throw new Exception($"The host drops option id {id}");
    }
}
