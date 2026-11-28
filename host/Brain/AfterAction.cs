using System.Text.Json;
using System.Text.RegularExpressions;

namespace GegnerKI.Brain;

// Only these conditional hints can enter future planning context. They never
// change the mod's action mask, resources or an existing command.
sealed record Lesson(string Id, long Tick, string Outcome)
{
    internal string Describe() => $"Lesson {Id} from observed {Outcome} at tick {Tick}. {AfterAction.Label(Id)}";
}

static class AfterAction
{
    // Reserve at most one of ChatRouter's four slots for reviews, across all
    // worlds. Busy episodes still commit their observed evidence immediately.
    internal static readonly SemaphoreSlim Slot = new(1, 1);
    internal static string Label(string id) => id switch {
        "repeat-pressure" => "Consider a similar visible objective when the cost and observed approach are comparable.",
        "preserve-reserve" => "Keep units in reserve if the same unfavorable local conditions recur.",
        "space-approach" => "Compare two observed approaches and stagger groups if the same line or splash coverage remains.",
        "verify-breach" => "Check the observed opening before advancing the reserved group.",
        "recheck-route" => "Recheck the observed route before spending on another advance.",
        _ => "Keep the observation without a planning hint."
    };

    internal static string[] Options(Episode episode)
    {
        var ids = new List<string> { episode.Outcome == "success" ? "repeat-pressure" : "preserve-reserve", "recheck-route" };
        string note = episode.Summary;
        if (note.Contains("Witnessed trial", StringComparison.Ordinal))
        {
            if (note.Contains("railgun", StringComparison.OrdinalIgnoreCase) || note.Contains("plasma", StringComparison.OrdinalIgnoreCase))
                ids.Add("space-approach");
            if (Regex.IsMatch(note, @"Cover MG/laser/flame/wall \d+/\d+/\d+/[1-9]\d*\b|\bRepairs seen [1-9]\d*\b|\b[1-9]\d* repair\b", RegexOptions.CultureInvariant))
                ids.Add("verify-breach");
        }
        ids.Add("insufficient-evidence");
        return ids.ToArray();
    }

    internal static Task<ChatResult> Review(Profile profile, Episode episode, CancellationToken token)
    {
        string[] ids = Options(episode);
        var packet = JsonSerializer.SerializeToElement(new {
            state = $"After-action review. Choose one conditional lesson from observed evidence or insufficient-evidence. " +
                $"Tick {episode.Tick}. Outcome {episode.Outcome}. Report: {episode.Summary}",
            sector = episode.Sector, options = ids.Select(id => new ActionOption(id, Label(id)))
        });
        return ChatRouter.Choose(profile, packet, "", false, token);
    }
}
