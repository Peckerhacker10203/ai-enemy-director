using EnemyDirector.Host;

internal static class DecisionQuestionChecks
{
    // Spec 5.9.3, word for word.
    const string Wave = "Which target should this wave attack now, or should it wait? Prefer few turrets and few losses. Wait only when the wave is too small for the defense.";
    const string Battle = "Which order should this group take now? Return or escort the wounded home when most of the group is dead or badly hurt. Wait outside when fire burns and most of the group is fit to fight. Protect the nest when most of the group is fit to fight and no fire burns.";

    internal static void Run()
    {
        if (DecisionQuestion.For(tactical: false) != Wave || DecisionQuestion.For(tactical: true) != Battle)
            throw new Exception("Unexpected worker instructions");
        // Every option id form passes the host's packet id filter, with unit numbers and sector
        // coordinates of 14 digits, more than a map reaches.
        const string n = "99999999999999";
        foreach (var id in new[] {
            $"wave:{n}:go:nauvis/-{n},-{n}", $"wave:{n}:outpost:{n}", $"wave:{n}:hold",
            $"defend/{n}", "evacuate", "fire_wait", "probe_retreat", "worm_guard" })
            if (!PacketId.Valid(id)) throw new Exception($"The host drops option id {id}");
    }
}
