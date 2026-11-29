namespace EnemyDirector.Host;

// Identifiers in game packets: worlds, sessions, requests, option ids and the like.
// Released mods build their option ids for this filter, so it must not narrow.
internal static class PacketId
{
    internal const int MaxLength = 96;

    internal static bool Valid(string id) =>
        id.Length is > 0 and <= MaxLength && id.All(c => char.IsAsciiLetterOrDigit(c) || "-_.:/,".Contains(c));
}
