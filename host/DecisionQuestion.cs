namespace EnemyDirector.Host;

// The question of each kind the mod asks (spec 5.9.3), with its rule of thumb. The mod's
// labels and reports name what these rules compare.
internal static class DecisionQuestion
{
    internal const string Wave = "Which target should this wave attack now, or should it wait? Prefer few turrets and few losses. Wait only when the wave is too small for the defense.";
    internal const string Mix = "Which mix beats the seen defense? Lasers call for laser-resistant units, flamethrowers for fire-resistant units, a line of gun turrets for tanks and artillery, water for spitters and artillery, an undefended front for a flood.";
    internal const string Battle = "Which order should this group take now? Return or escort the wounded home when most of the group is dead or badly hurt. Wait outside when fire burns and most of the group is fit to fight. Protect the nest when most of the group is fit to fight and no fire burns.";

    // A tactic question is always about a defending group; an operation question is about the
    // next clutch of a base when it offers mixes, else about a wave.
    internal static string For(bool tactical, IReadOnlyDictionary<string, string> options) =>
        tactical ? Battle : options.Keys.Any(id => id.StartsWith("mix:", StringComparison.Ordinal)) ? Mix : Wave;
}
