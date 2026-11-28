using System.Text.Json;
using GegnerKI.Brain;

static class FrontHistoryChecks
{
    public static void Run()
    {
        JsonElement Packet(params string[] keys) => JsonSerializer.SerializeToElement(new { fronts = keys });
        var reads = new List<string>();
        string Read(string key)
        {
            reads.Add(key);
            return key == "west" ? "" : $"Observed sector {key}. {key} evidence";
        }
        string text = FrontHistory.Read(Packet("east","west","south"), Read, "north");
        Checks.Check(text == "F1 east evidence\nF3 south evidence" && reads.SequenceEqual(new[] {"east","west","south"}),
            "missing front memory preserves numbering and the primary sector cannot supply unrelated history");
        reads.Clear();
        Checks.Check(FrontHistory.Read(Packet("east","east"), Read, "north") == "" && reads.Count==0,
            "duplicate front references yield no ambiguous history");
        Checks.Check(FrontHistory.Read(Packet("east","invalid key"), Read, "north") == "" && reads.Count==0,
            "malformed front references do not register partial reads");
        Checks.Check(FrontHistory.Read(JsonSerializer.SerializeToElement(new {}), Read, "north") == "Observed sector north. north evidence",
            "legacy single-sector requests retain their complete history");
    }
}
