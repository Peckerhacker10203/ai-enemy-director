using System.Text.Json;

namespace EnemyDirector.Brain;

// Only these conditional hints can enter future planning context. They never
// change the mod's action mask, resources or an existing command.
sealed record Lesson(string Id, long Tick, string Outcome, string Mission = "")
{
    internal string Describe() => $"Lesson {Id} from {(string.IsNullOrEmpty(Mission) ? "" : Mission+" ")}outcome {Outcome} at tick {Tick}. {AfterAction.Label(Id)}";
}

static class AfterAction
{
    // Reserve at most one of ChatRouter's four slots for reviews, across all
    // worlds. Busy episodes still commit their observed evidence immediately.
    internal static readonly SemaphoreSlim Slot = new(1, 1);
    internal static string Label(string id) => id switch {
        "repeat-pressure" => "Consider a similar visible objective when the cost and observed approach are comparable.",
        "preserve-reserve" => "Keep units in reserve if the same unfavorable local conditions recur.",
        "recheck-route" => "Recheck the observed route before spending on another advance.",
        "confirm-contact" => "Use the returned survey to locate the objective. Reconfirm its defenses before committing a larger force.",
        "relay-report" => "Prioritize delivery of dated observations between the same witnessed colonies.",
        "reuse-supply-route" => "Consider another delivery over the observed route while the supplier and destination remain viable.",
        "find-supply-route" => "Recheck the supply approach or request another observed supplier before sending more carriers.",
        "protect-site" => "Review local defense and remaining workers before committing another colony project.",
        "verify-objective" => "The objective survived. Recheck repairs, defenses and approach before committing a new wave.",
        "repeat-defense" => "Reuse the observed defense response if a comparable threat returns and the home garrison can sustain it.",
        _ => "Keep the observation without a planning hint."
    };

    internal static string MissionOf(Episode episode)
    {
        if (!string.IsNullOrEmpty(episode.Mission)) return episode.Mission;
        // Existing saves may retransmit reports from the original, untyped protocol.
        string first=episode.Summary.Split('.',2)[0];
        if (first.StartsWith("Colony ",StringComparison.Ordinal)) first=first[7..];
        return first is "scout" or "search" or "probe" or "lead" or "relay" or "supply" or "evacuate" or
            "settle" or "fortify" or "guard" or "raid" or "defend" ? first : "";
    }

    internal static string[] Options(Episode episode)
    {
        bool success=episode.Outcome=="success";
        string mission=MissionOf(episode);
        string primary = mission switch
        {
            "scout" or "search" or "probe" or "lead" => success ? "confirm-contact" : "recheck-route",
            "relay" => success ? "relay-report" : "recheck-route",
            "supply" or "evacuate" => success ? "reuse-supply-route" : "find-supply-route",
            "settle" or "fortify" or "guard" => "protect-site",
            "defend" => success ? "repeat-defense" : "preserve-reserve",
            "raid" or "objective" when success => "repeat-pressure",
            "raid" or "objective" when episode.Outcome=="partial" => "verify-objective",
            _ => episode.Outcome is "failure" or "aborted" ? "preserve-reserve" : "recheck-route"
        };
        var ids = new List<string> { primary };
        if (primary!="recheck-route") ids.Add("recheck-route");
        ids.Add("insufficient-evidence");
        return ids.ToArray();
    }

    internal static Task<ChatResult> Review(Profile profile, Episode episode, CancellationToken token)
    {
        string[] ids = Options(episode);
        var packet = JsonSerializer.SerializeToElement(new {
            state = $"After-action review. Choose one conditional lesson from observed evidence or insufficient-evidence. " +
                $"Tick {episode.Tick}. Mission {episode.Mission}. Outcome {episode.Outcome}. " +
                (episode.Order == null ? "" : $"Recorded order: {episode.Order.Describe()}. ") + $"Report: {episode.Summary}",
            sector = episode.Sector, options = ids.Select(id => new ActionOption(id, Label(id)))
        });
        return ChatRouter.Choose(profile, packet, "", false, token);
    }
}
