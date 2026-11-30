using System.Text.Json;
using EnemyDirector.Brain;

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
        string Long(string key) => key == "west" ? "" :
            $"Observed sector {key}. Reports 5, successes 4, setbacks 1.\nLesson {new string('x',250)}\nTick 40 [raid success] working route {new string('y',220)}\nTick 30 [raid failure] covered route {new string('z',200)}";
        string detailed = FrontHistory.Read(Packet("east","west","south"),Long,"none");
        Checks.Check(detailed.Split("covered route").Length == 3 && detailed.Split("working route").Length == 3 &&
            detailed.Length <= 470, "every populated front retains a recent result and its opposing observation");
        string GridHistory(string key) => $"Observed sector {key}. Reports 8.\nLesson recheck-power." +
            $"\nTick 12345678 [survey success] machine interrupted. {new string('p',240)}"+
            $"\nTick 12340123 [survey success] machine working. {new string('r',240)}\nTick 12340000 [raid failure] Lost contact.";
        string grid=FrontHistory.Read(Packet("east","west","south"),GridHistory,"none");
        Checks.Check(grid.Split("machine interrupted").Length==4 && grid.Split("machine working").Length==4,
            "three busy fronts each retain which supply observation contradicted the current one");
    }
}
