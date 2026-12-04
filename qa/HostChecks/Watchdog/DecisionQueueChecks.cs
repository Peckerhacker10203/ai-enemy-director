using EnemyDirector.Host;

internal static class DecisionQueueChecks
{
    static void Expect(bool ok, string what) { if (!ok) throw new Exception(what); }

    internal static async Task RunAsync()
    {
        var clock = new ManualClock(new DateTimeOffset(2026, 12, 1, 10, 0, 0, TimeSpan.Zero));
        DecisionStages Question(double windowMs = 60_000) => new(clock, clock.GetTimestamp(), TimeSpan.FromMilliseconds(windowMs));
        static Task<bool> Soon(Task<bool> turn) => turn.WaitAsync(TimeSpan.FromSeconds(1));

        // Urgent questions pass a waiting slow one, three at most, then the slow one has its turn.
        var queue = new DecisionQueue(clock);
        var first = Question();
        Expect(await queue.EnterAsync(false, first, default), "a free model takes a question at once");
        var slow = queue.EnterAsync(false, Question(), default);
        using var canceled = new CancellationTokenSource();
        var stale = queue.EnterAsync(true, Question(), canceled.Token);
        var urgent = Enumerable.Range(0, 4).Select(_ => queue.EnterAsync(true, Question(), default)).ToArray();
        canceled.Cancel();
        try { await stale; throw new Exception("Canceled urgent question stayed queued"); }
        catch (OperationCanceledException) { }
        foreach (var next in new[] { urgent[0], urgent[1], urgent[2], slow, urgent[3] })
        {
            queue.Release(first);
            Expect(await Soon(next), "a question with time left is asked");
            if (next != slow && next != urgent[3]) Expect(!slow.IsCompleted, "Waiting slow question skipped the urgent ones");
        }
        queue.Release(first);

        // The fastest of the recent inferences took 400 ms. A question with no more than that left when its turn comes
        // cannot be answered in its window. It is not asked, and the next one has its turn at once.
        queue = new DecisionQueue(clock);
        async Task Infer(double milliseconds)
        {
            var asked = Question();
            Expect(await queue.EnterAsync(true, asked, default), "a question with a long window is asked");
            asked.Started();
            clock.Advance(milliseconds);
            asked.Ended();
            queue.Release(asked);
        }
        await Infer(900);
        await Infer(400);
        await Infer(700);
        var running = Question();
        Expect(await queue.EnterAsync(false, running, default), "the model is free again");
        var late = Question(900);
        var lateTurn = queue.EnterAsync(true, late, default);
        var last = Question(901);
        var lastTurn = queue.EnterAsync(true, last, default);
        clock.Advance(500);
        queue.Release(running);
        Expect(!await Soon(lateTurn) && late.Late, "a question with 400 ms left is not asked");
        Expect(await Soon(lastTurn) && !last.Late, "a question with 401 ms left is asked");
        queue.Release(last);
        Expect(!await Soon(queue.EnterAsync(true, Question(400), default)), "a free model is not asked a question it cannot answer in time");
        Expect(await Soon(queue.EnterAsync(true, Question(401), default)), "a question that was not asked leaves the model free");
        queue.Release(running);

        // Those that are not asked give no new time. So a time counts for 30 seconds only, or one slow spell of the
        // graphics card would silence the model for every short window that follows.
        queue = new DecisionQueue(clock);
        await Infer(5_000);
        await Infer(5_000);
        var early = Question(2_000);
        Expect(await Soon(queue.EnterAsync(true, early, default)), "two slow inferences are no slow spell");
        queue.Release(early);
        await Infer(5_000);
        Expect(!await queue.EnterAsync(true, Question(2_000), default), "right after three slow inferences");
        clock.Advance(30_001);
        Expect(await Soon(queue.EnterAsync(true, Question(2_000), default)), "a slow spell is forgotten after 30 seconds");
    }
}
