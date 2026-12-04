using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

namespace EnemyDirector.Host;

// Kill-on-close also releases both resident models if Windows terminates the parent.
internal sealed class WorkerJob : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Limits
    {
        public long ProcessTime, JobTime;
        public uint Flags;
        public nuint MinimumWorkingSet, MaximumWorkingSet;
        public uint ActiveProcesses;
        public nuint Affinity;
        public uint Priority, Scheduling;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct ExtendedLimits
    {
        public Limits Basic;
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        public nuint ProcessMemory, JobMemory, PeakProcess, PeakJob;
    }
    [DllImport("kernel32", SetLastError = true)]
    private static extern SafeFileHandle CreateJobObject(nint attributes, nint name);
    [DllImport("kernel32", SetLastError = true)]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref ExtendedLimits info, uint size);
    [DllImport("kernel32", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, SafeProcessHandle process);
    private readonly SafeFileHandle handle;
    public WorkerJob()
    {
        handle = CreateJobObject(0, 0);
        var limits = new ExtendedLimits { Basic = new Limits { Flags = 0x2000 } };
        if (handle.IsInvalid || !SetInformationJobObject(handle, 9, ref limits, (uint)Marshal.SizeOf<ExtendedLimits>()))
        {
            var error = Marshal.GetLastWin32Error();
            handle.Dispose();
            throw new System.ComponentModel.Win32Exception(error);
        }
    }
    public void Attach(Process process)
    {
        if (!AssignProcessToJobObject(handle, process.SafeHandle))
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    }
    public void Dispose() => handle.Dispose();
}

internal sealed class DecisionWorkers : IDecisionModels
{
    private readonly CancellationTokenSource lifetime = new();
    private readonly Task[] tasks;
    private readonly Dictionary<string, Worker> workers;
    private const string VulkanServerHash = "fd2a127789a53b5e45139e0f590cff856a985c2b6abd19c2d6c5df35178309b3";
    public DecisionWorkers(Settings settings, HostLog log)
    {
        var laya = new Worker(settings, log, "tactic", "Laya-Q8_0.gguf", "ac6a51fd7a7907bc9dd61e85f7e6b989f57a635e2232a8f0345f5c51ca6cb3ea");
        workers = new()
        {
            ["tactic"] = laya,
            ["operation"] = settings.ModelMode=="compact" ? laya : new(settings, log, "operation", "d1-2B-Q4_K_M.gguf", "adca5789ad30ae6027e8e936749bb9f19673097492ab26fa1c5b69643ca50b4b"),
        };
        tasks = workers.Values.Distinct().Select(w => Task.Run(() => w.SuperviseAsync(lifetime.Token))).ToArray();
    }
    public string Status(string role) => workers[role].Status;
    public Task<string?> ChooseAsync(string role, string state, SortedDictionary<string, string> options, DecisionStages stages,
        CancellationToken token) => workers[role].ChooseAsync(role == "tactic", state, options, stages, token);
    public async ValueTask DisposeAsync()
    {
        await lifetime.CancelAsync();
        await Task.WhenAll(tasks);
        lifetime.Dispose();
    }

    private sealed class Worker(Settings cfg, HostLog log, string role, string filename, string expectedHash)
    {
        private sealed record ActiveWorker(HttpClient Http, WorkerWatchdog Watchdog);
        private volatile ActiveWorker? client;
        private volatile string status = "loading";
        public string Status => status;
        private readonly DecisionQueue queue = new();
        private static async Task<string> Hash(string path, CancellationToken token)
        {
            await using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 128 * 1024, true);
            return Convert.ToHexStringLower(await SHA256.HashDataAsync(stream, token));
        }
        private async Task VerifyFilesAsync(CancellationToken token)
        {
            var binaryHash = await Hash(cfg.Server, token);
            if (binaryHash != VulkanServerHash)
            {
                var receipt = Path.Combine(cfg.Assets, "runtime.sha256");
                var installed = Path.Combine(cfg.Assets, "runtime", "llama-server.exe");
                if (!string.Equals(cfg.Server, installed, StringComparison.OrdinalIgnoreCase) ||
                    !File.Exists(receipt) || new FileInfo(receipt).Length > 100 ||
                    !string.Equals((await File.ReadAllTextAsync(receipt, token)).Trim(), binaryHash, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Unrecognized llama-server executable hash.");
            }
            if (await Hash(Path.Combine(cfg.Weights, filename), token) != expectedHash)
                throw new InvalidDataException("Model weight hash mismatch.");
        }
        public async Task SuperviseAsync(CancellationToken token)
        {
            int retry = 3;
            while (!token.IsCancellationRequested)
            {
                try
                {
                    status = "loading";
                    await VerifyFilesAsync(token);
                    await RunProcessAsync(token);
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { break; }
                catch (Exception e)
                {
                    status = "error";
                    // Only fixed runtime text is logged: no paths, prompts or profile credentials.
                    log.Write($"{role} error {LogReason.Of(e)}; retry in {retry}s");
                }
                try { await Task.Delay(TimeSpan.FromSeconds(retry), token); }
                catch (OperationCanceledException) { break; }
                retry = Math.Min(retry * 2, 60);
            }
        }

        private async Task RunProcessAsync(CancellationToken token)
        {
            int port;
            using (var reservation = new TcpListener(IPAddress.Loopback, 0))
            {
                reservation.Start();
                port = ((IPEndPoint)reservation.LocalEndpoint).Port;
            }
            var alias = $"fed-{role}-{Guid.NewGuid():N}";
            var key = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
            bool cpu = cfg.Device.Equals("cpu", StringComparison.OrdinalIgnoreCase);
            var start = new ProcessStartInfo(cfg.Server)
            {
                UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetDirectoryName(cfg.Server)!,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            // On a GPU a second thread only costs CPU time. d1 must read a whole prompt in one micro-batch, so that is as
            // large as its context; Laya shortens a long prompt itself.
            foreach (var arg in new[] { "--model", Path.Combine(cfg.Weights, filename), "--alias", alias, "--host", "127.0.0.1",
                "--port", port.ToString(CultureInfo.InvariantCulture), "--ctx-size", "1024", "--ubatch-size", role == "operation" ? "1024" : "512",
                "--parallel", "1", "--threads", cpu ? "2" : "1", "-lv", "5",
                "--device", cpu ? "none" : cfg.Device, "--gpu-layers", cpu ? "0" : "99", "--api-key", key })
                start.ArgumentList.Add(arg);

            int deviceSeen = 0, layersSeen = 0, allocationSeen = 0;
            var deviceLine = new Regex($@"\busing device {Regex.Escape(cfg.Device)}(?:\s|$)", RegexOptions.IgnoreCase);
            var layersLine = new Regex(@"\boffloaded [1-9]\d*/\d+ layers to GPU", RegexOptions.IgnoreCase);
            var allocation = new Regex($@"\b{Regex.Escape(cfg.Device)}\s+model buffer size\s*=\s*([\d.]+) MiB", RegexOptions.IgnoreCase);
            void Output(object sender, DataReceivedEventArgs args)
            {
                if (args.Data is not string line || cpu || Volatile.Read(ref allocationSeen) + Volatile.Read(ref deviceSeen) + Volatile.Read(ref layersSeen) == 3) return;
                if (deviceLine.IsMatch(line)) Interlocked.Exchange(ref deviceSeen, 1);
                if (layersLine.IsMatch(line)) Interlocked.Exchange(ref layersSeen, 1);
                var match = allocation.Match(line);
                if (match.Success && double.TryParse(match.Groups[1].Value, CultureInfo.InvariantCulture, out double mib) && mib > 0)
                    Interlocked.Exchange(ref allocationSeen, 1);
            }
            using var job = new WorkerJob();
            using var process = new Process { StartInfo = start };
            process.OutputDataReceived += Output;
            process.ErrorDataReceived += Output;
            token.ThrowIfCancellationRequested();
            process.Start();
            try
            {
                job.Attach(process);
                process.BeginOutputReadLine();
                process.BeginErrorReadLine();
                using var http = new HttpClient(new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false })
                {
                    BaseAddress = new Uri($"http://127.0.0.1:{port}"),
                    Timeout = TimeSpan.FromSeconds(60), MaxResponseContentBufferSize = 128 * 1024
                };
                http.DefaultRequestHeaders.Authorization = new("Bearer", key);
                using var startup = CancellationTokenSource.CreateLinkedTokenSource(token);
                startup.CancelAfter(TimeSpan.FromMinutes(3));
                while (true)
                {
                    if (process.HasExited) throw new HostFault($"Worker exited during startup ({process.ExitCode}).");
                    using var probe = CancellationTokenSource.CreateLinkedTokenSource(startup.Token);
                    probe.CancelAfter(TimeSpan.FromSeconds(1));
                    try
                    {
                        var health = await http.GetFromJsonAsync<JsonElement>("/health", probe.Token);
                        if (health.GetProperty("status").GetString() == "ok")
                        {
                            var models = await http.GetFromJsonAsync<JsonElement>("/v1/models", probe.Token);
                            if (models.GetProperty("data").EnumerateArray().Any(x => x.GetProperty("id").GetString() == alias)
                                && (cpu || (Volatile.Read(ref deviceSeen) + Volatile.Read(ref layersSeen) + Volatile.Read(ref allocationSeen) == 3))) break;
                        }
                    }
                    catch (HttpRequestException) { }
                    catch (OperationCanceledException) when (!startup.IsCancellationRequested) { }
                    await Task.Delay(150, startup.Token);
                }
                await WarmAsync(http, startup.Token);
                var watchdog = new WorkerWatchdog(TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(3));
                client = new(http, watchdog);
                status = "ready";
                log.Write($"{role} ready model={filename} sha256={expectedHash} device={cfg.Device} gpu_offload_verified={!cpu} pid={process.Id}");
                async Task<bool> Health(CancellationToken probe)
                {
                    var response = await http.GetFromJsonAsync<JsonElement>("/health", probe);
                    return response.GetProperty("status").GetString() == "ok";
                }
                async Task<bool> VerifyInference(CancellationToken probe)
                {
                    var choices = new SortedDictionary<string, string>(StringComparer.Ordinal)
                    { ["hold"] = "Hold this position." };
                    return await QueryAsync(http, "Hold the current position.", choices, probe) == "hold";
                }
                await watchdog.WatchAsync(process.WaitForExitAsync(token), Health, VerifyInference, healthy =>
                {
                    status = healthy ? "ready" : "error";
                    log.Write($"{role} health={status}");
                }, token);
                throw new HostFault($"Worker exited ({process.ExitCode}).");
            }
            finally
            {
                client = null;
                status = "loading";
                if (!process.HasExited)
                {
                    try { process.Kill(entireProcessTree: true); }
                    catch (InvalidOperationException) { }
                }
                await process.WaitForExitAsync();
                log.Write($"{role} stopped");
            }
        }

        public async Task<string?> ChooseAsync(bool tactical, string state, SortedDictionary<string, string> options,
            DecisionStages stages, CancellationToken token)
        {
            var active = client;
            if (active == null) return null;
            stages.Queued();
            await queue.EnterAsync(tactical,token);
            try
            {
                if (active != client || status != "ready") return null;
                stages.Started();
                var started = Stopwatch.StartNew();
                try
                {
                    string? result = await QueryAsync(active.Http, state, options, token, tactical);
                    stages.Ended();
                    if (result == null) active.Watchdog.FailedDecision();
                    else active.Watchdog.SuccessfulDecision();
                    return result;
                }
                catch (OperationCanceledException)
                {
                    // Rapid supersession is ordinary game activity. Only sustained time in
                    // the real POST can indicate a hung inference endpoint.
                    if (started.ElapsedMilliseconds >= 700) active.Watchdog.FailedDecision();
                    throw;
                }
                catch (Exception e) when (e is HttpRequestException or IOException or JsonException or KeyNotFoundException or InvalidOperationException)
                {
                    active.Watchdog.FailedDecision();
                    throw;
                }
            }
            finally { queue.Release(); }
        }
        private static async Task<string?> QueryAsync(HttpClient http, string state,
            SortedDictionary<string, string> options, CancellationToken token, bool tactical = true)
        {
            var request = new { state, questions = new { next = new { type = "choice",
                instructions = DecisionQuestion.For(tactical, state, options),
                criteria = options } } };
            using var content = new ByteArrayContent(JsonSerializer.SerializeToUtf8Bytes(request));
            content.Headers.ContentType = new("application/json");
            using var response = await http.PostAsync("/v1/systemone", content, token);
            response.EnsureSuccessStatusCode();
            var body = await response.Content.ReadFromJsonAsync<JsonElement>(cancellationToken: token);
            var selection = body.GetProperty("answers").GetProperty("next").GetProperty("choice").GetString();
            return selection != null && options.ContainsKey(selection) ? selection : null;
        }

        private static async Task WarmAsync(HttpClient http, CancellationToken token)
        {
            // The pinned Vulkan runtime incurs its cold cost again at different input sizes.
            // Exercise common lengths before publishing readiness, outside any game's deadline.
            var candidates = new (string Id, string Label)[] { ("radar", "Attack the reachable observed radar."),
                ("hold", "Wait near the nest."), ("flank", "Use the south approach."), ("reserve", "Stay with the reserve.") };
            foreach (var (length, count) in new[] { (1, 1), (6, 2), (18, 3), (36, 4) })
            {
                string state = "The radar is reachable. " + string.Concat(Enumerable.Repeat("North is obstructed. ", length));
                var options = new SortedDictionary<string, string>(StringComparer.Ordinal);
                foreach (var c in candidates.Take(count)) options.Add(c.Id, c.Label);
                if (await QueryAsync(http, state, options, token) == null)
                    throw new InvalidDataException("Worker warmup returned an invalid System One choice.");
            }
        }
    }
}
