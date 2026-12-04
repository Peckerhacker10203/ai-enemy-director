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

// Kill-on-close also releases a resident model if Windows terminates the parent.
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

// What differs between the local models. Arguments come on top of those that every llama-server of the host gets.
// WarmAsync runs before the model counts as ready. AnswersAsync asks one trivial question, and only a model that answers
// it is kept after repeated failures.
internal sealed record ModelProfile(string Name, string File, string Sha256, string[] Arguments,
    TimeSpan StartTimeout, TimeSpan RequestTimeout, TimeSpan ProbeTimeout,
    Func<HttpClient, CancellationToken, Task> WarmAsync, Func<HttpClient, CancellationToken, Task<bool>> AnswersAsync);

// The running server of a model. A restart gives a new one.
internal sealed record ModelServer(HttpClient Http, WorkerWatchdog Watchdog);

// Keeps one local model running in a llama-server of its own, from construction until it is disposed: checks the files,
// starts the process on a random loopback port with a random key, warms it up, watches it and starts it again.
internal sealed class ModelWorker : IAsyncDisposable
{
    // llama-server.exe of b12973 only starts the libraries beside it, and it is the same file for every backend.
    private const string StarterHash = "fd2a127789a53b5e45139e0f590cff856a985c2b6abd19c2d6c5df35178309b3";
    private readonly Settings cfg;
    private readonly HostLog log;
    private readonly ModelProfile model;
    private readonly CancellationTokenSource lifetime = new();
    private readonly Task supervisor;
    private volatile ModelServer? current;
    private volatile string status = "loading";
    // Seconds until the next start. They grow only while the model does not become ready.
    private int retry = 3;

    public ModelWorker(Settings settings, HostLog log, ModelProfile model)
    {
        (cfg, this.log, this.model) = (settings, log, model);
        supervisor = Task.Run(() => SuperviseAsync(lifetime.Token));
    }

    // "ready" while the model answers, else "loading" or "error".
    public string Status => status;
    public ModelServer? Current => current;

    public async ValueTask DisposeAsync()
    {
        await lifetime.CancelAsync();
        await supervisor;
        lifetime.Dispose();
    }

    private static async Task<string> Hash(string path, CancellationToken token)
    {
        await using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 128 * 1024, true);
        return Convert.ToHexStringLower(await SHA256.HashDataAsync(stream, token));
    }
    // Setup wrote down every file it installed. A server somewhere else is one that a developer named.
    internal static async Task VerifyServerAsync(Settings cfg, CancellationToken token)
    {
        if (!string.Equals(cfg.Server, Path.Combine(cfg.Assets, "runtime", "llama-server.exe"), StringComparison.OrdinalIgnoreCase))
        {
            if (await Hash(cfg.Server, token) != StarterHash) throw new InvalidDataException("Unrecognized llama-server executable hash.");
            return;
        }
        using var receipt = JsonDocument.Parse(await File.ReadAllBytesAsync(Path.Combine(cfg.Assets, "receipt.json"), token));
        bool server = false;
        foreach (var file in receipt.RootElement.GetProperty("Files").EnumerateArray())
        {
            string name = file.GetProperty("Name").GetString()!;
            if (!name.StartsWith(@"runtime\", StringComparison.OrdinalIgnoreCase)) continue;
            var path = Path.Combine(cfg.Assets, name);
            if (!string.Equals(await Hash(path, token), file.GetProperty("Sha256").GetString(), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("A file of the model runtime is damaged. Run Start.cmd to repair it.");
            server |= string.Equals(path, cfg.Server, StringComparison.OrdinalIgnoreCase);
        }
        if (!server) throw new InvalidDataException("The receipt does not name llama-server.exe. Run Start.cmd to repair the installation.");
    }
    private async Task VerifyFilesAsync(CancellationToken token)
    {
        // Side by side, because the weights alone take longer than the runtime.
        var server = VerifyServerAsync(cfg, token);
        var weights = Hash(Path.Combine(cfg.Weights, model.File), token);
        await Task.WhenAll(server, weights);
        if (await weights != model.Sha256) throw new InvalidDataException("Model weight hash mismatch.");
    }
    private async Task SuperviseAsync(CancellationToken token)
    {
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
                log.Write($"{model.Name} error {LogReason.Of(e)}; retry in {retry}s");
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
        var alias = $"fed-{model.Name}-{Guid.NewGuid():N}";
        var key = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
        bool cpu = cfg.OnCpu;
        var start = new ProcessStartInfo(cfg.Server)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetDirectoryName(cfg.Server)!,
            RedirectStandardOutput = true, RedirectStandardError = true
        };
        // The startup check below reads its evidence of the GPU from the log of level 5.
        string[] arguments = ["--model", Path.Combine(cfg.Weights, model.File), "--alias", alias, "--host", "127.0.0.1",
            "--port", port.ToString(CultureInfo.InvariantCulture), .. model.Arguments, "-lv", "5",
            "--device", cpu ? "none" : cfg.Device, "--gpu-layers", cpu ? "0" : "99", "--api-key", key];
        foreach (var arg in arguments) start.ArgumentList.Add(arg);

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
                Timeout = model.RequestTimeout, MaxResponseContentBufferSize = 128 * 1024
            };
            http.DefaultRequestHeaders.Authorization = new("Bearer", key);
            using var startup = CancellationTokenSource.CreateLinkedTokenSource(token);
            startup.CancelAfter(model.StartTimeout);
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
            await model.WarmAsync(http, startup.Token);
            var watchdog = new WorkerWatchdog(TimeSpan.FromSeconds(5), model.ProbeTimeout);
            current = new(http, watchdog);
            status = "ready";
            retry = 3;
            log.Write($"{model.Name} ready model={model.File} sha256={model.Sha256} device={cfg.Device} gpu_offload_verified={!cpu} pid={process.Id}");
            async Task<bool> Health(CancellationToken probe)
            {
                var response = await http.GetFromJsonAsync<JsonElement>("/health", probe);
                return response.GetProperty("status").GetString() == "ok";
            }
            await watchdog.WatchAsync(process.WaitForExitAsync(token), Health, probe => model.AnswersAsync(http, probe), healthy =>
            {
                status = healthy ? "ready" : "error";
                log.Write($"{model.Name} health={status}");
            }, token);
            throw new HostFault($"Worker exited ({process.ExitCode}).");
        }
        finally
        {
            current = null;
            status = "loading";
            if (!process.HasExited)
            {
                try { process.Kill(entireProcessTree: true); }
                catch (InvalidOperationException) { }
            }
            await process.WaitForExitAsync();
            log.Write($"{model.Name} stopped");
        }
    }
}
