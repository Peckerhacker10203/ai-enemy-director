namespace EnemyDirector.Host;

// The resident models the bridge asks its operation and tactic questions of. DecisionWorkers is the real one;
// the bridge checks supply a fake with scripted times and choices.
internal interface IDecisionModels : IAsyncDisposable
{
    // "ready" once the role's model answers; anything else is not asked.
    string Status(string role);

    // The id of the chosen option, or null when the model gave no valid choice. The implementation stamps the
    // stages it passes (queued, started, ended).
    Task<string?> ChooseAsync(string role, string state, SortedDictionary<string, string> options, DecisionStages stages,
        CancellationToken token);
}
