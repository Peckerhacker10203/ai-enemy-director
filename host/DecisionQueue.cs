namespace EnemyDirector.Host;

// One inference per process. A burst of three fronts may pass a pending operation once.
internal sealed class DecisionQueue
{
    readonly object gate = new();
    readonly LinkedList<TaskCompletionSource> tactics = new(), operations = new();
    bool busy;
    int burst;

    public async Task EnterAsync(bool tactical, CancellationToken token)
    {
        LinkedListNode<TaskCompletionSource> waiting;
        lock (gate)
        {
            token.ThrowIfCancellationRequested();
            if (!busy) { busy = true; return; }
            var lane = tactical ? tactics : operations;
            waiting = lane.AddLast(new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously));
        }
        using var registration = token.Register(() =>
        {
            lock (gate)
            {
                if (waiting.List is not { } lane) return;
                lane.Remove(waiting);
                waiting.Value.TrySetCanceled(token);
            }
        });
        await waiting.Value.Task.ConfigureAwait(false);
    }

    public void Release()
    {
        lock (gate)
        {
            bool urgent = tactics.Count > 0 && (operations.Count == 0 || burst < 3);
            var lane = urgent ? tactics : operations;
            if (lane.First is not { } next) { busy=false; burst=0; return; }
            lane.RemoveFirst();
            burst = urgent && operations.Count > 0 ? burst + 1 : 0;
            next.Value.SetResult();
        }
    }
}
