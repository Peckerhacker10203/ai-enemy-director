using System.Text.Json;

namespace EnemyDirector.Host;

// The host's answer to one model question, as mod/inference/map_session.lua reads it. medianMs is the role's
// median inference time (InferenceTimes), from which the mod sizes how many questions it keeps open.
internal static class DecisionReply
{
    internal static byte[] Choice(string world, string session, string request, string group, long generation, string role,
        long tick, long expires, string option, long median) =>
        JsonSerializer.SerializeToUtf8Bytes(new { v = 1, kind = "choice", world, session, request, group, generation, role,
            tick, expires, option, medianMs = median });
}
