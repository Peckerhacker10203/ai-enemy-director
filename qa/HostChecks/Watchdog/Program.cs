using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using EnemyDirector.Host;

DecisionQuestionChecks.Run();
Console.WriteLine("Decision questions passed for local industry, strategic orders, alarms, squad tactics, reconnaissance, wave and composition menus.");
DecisionTimingChecks.Run();
Console.WriteLine("Decision timing passed: median of the last 32 inference times per role, the reply's medianMs, one stage line per question.");

var cadence = TimeSpan.FromMilliseconds(20);
var deadline = TimeSpan.FromMilliseconds(70);
using var testLimit = new CancellationTokenSource(TimeSpan.FromSeconds(4));
var alive = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
using var fake = new TcpListener(IPAddress.Loopback, 0);
fake.Start();
// A worker can retain its PID and accept TCP while its HTTP processing is wedged.
using var http = new HttpClient(new HttpClientHandler { UseProxy = false });
var url = $"http://127.0.0.1:{((IPEndPoint)fake.LocalEndpoint).Port}/health";
int probes = 0;
var status = new List<bool>();
var failed = new WorkerWatchdog(cadence, deadline);
async Task<bool> NoResponse(CancellationToken token)
{
    Interlocked.Increment(ref probes);
    using var response = await http.GetAsync(url, token);
    return response.IsSuccessStatusCode;
}
var clock = Stopwatch.StartNew();
try
{
    await failed.WatchAsync(alive.Task, NoResponse, _ => Task.FromResult(true), status.Add, testLimit.Token);
    throw new Exception("Live but unresponsive worker was retained");
}
catch (IOException e)
{
    // host.log keeps the host's own fixed text, never a framework message.
    if (LogReason.Of(e) != "HostFault: Worker stopped responding to bounded health checks.")
        throw new Exception($"Watchdog fault lost its fixed log text: {LogReason.Of(e)}");
}
if (!status.Contains(false) || probes != 3 || clock.Elapsed > TimeSpan.FromSeconds(2))
    throw new Exception($"Worker outage was not bounded. Probes={probes}, elapsed={clock.Elapsed}.");

// An inference-only outage must also be detected when /health itself stays green.
var inference = new WorkerWatchdog(cadence, deadline);
inference.FailedDecision();
inference.FailedDecision();
probes = 0;
try
{
    await inference.WatchAsync(alive.Task, _ => Task.FromResult(true), NoResponse, _ => {}, testLimit.Token);
    throw new Exception("Unresponsive decision endpoint remained ready");
}
catch (IOException) { }
if (probes != 3) throw new Exception("Unexpected number of functional probes");

// Recover from a transient HTTP fault without recycling a healthy worker.
var transient = new WorkerWatchdog(cadence, deadline);
int checks = 0;
status.Clear();
await transient.WatchAsync(alive.Task, _ => Task.FromResult(++checks > 2), _ => Task.FromResult(true), healthy =>
{
    status.Add(healthy);
    if (healthy && checks > 2) alive.TrySetResult();
}, testLimit.Token);
if (!status.SequenceEqual([false, true])) throw new Exception("Expected fault and recovery");
Console.WriteLine("Watchdog passed: hung loopback HTTP, hung inference, bounded retries, fixed fault text, transient recovery.");

var queue = new DecisionQueue();
await queue.EnterAsync(false, default);
var operation = queue.EnterAsync(false, default);
using var canceled = new CancellationTokenSource();
var stale = queue.EnterAsync(true, canceled.Token);
var tactics = Enumerable.Range(0,4).Select(_=>queue.EnterAsync(true, default)).ToArray();
canceled.Cancel();
try { await stale; throw new Exception("Canceled tactical work stayed queued"); }
catch (OperationCanceledException) { }
foreach(var next in new[]{tactics[0], tactics[1], tactics[2], operation, tactics[3]})
{
    queue.Release();
    await next.WaitAsync(TimeSpan.FromSeconds(1));
    if (next!=operation && next!=tactics[3] && operation.IsCompleted)
        throw new Exception("Waiting operation skipped tactical priority");
}
queue.Release();
Console.WriteLine("Shared inference queue passed: bounded tactical priority, FIFO and cancellation.");
