using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text.RegularExpressions;
using EnemyDirector.Shared;

namespace EnemyDirector.Host;

internal record Settings(string Assets, string Server, string Weights, string Device, string Data, int Port, int LeaseSeconds,
    int RconPort = 0, string? RconKey = null, string ModelMode = "dual")
{
    internal static Settings Parse(string[] args)
    {
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        string[] known = ["--assets", "--server", "--weights", "--device", "--data", "--port", "--lease-seconds",
            "--legacy-rcon-port", "--legacy-rcon-password-file", "--model-mode"];
        for (int i = 0; i < args.Length; i += 2)
        {
            if (!known.Contains(args[i]) || i + 1 >= args.Length || !values.TryAdd(args[i], args[i + 1]))
                throw new ArgumentException("Unknown, missing or duplicate command-line option.");
        }
        int Number(string key, int fallback, int max)
        {
            if (!values.TryGetValue(key, out var raw)) return fallback;
            if (int.TryParse(raw, NumberStyles.None, CultureInfo.InvariantCulture, out var value) && value >= 1 && value <= max)
                return value;
            throw new ArgumentException($"Invalid value for {key}.");
        }
        var assets = Path.GetFullPath(values.GetValueOrDefault("--assets", AppContext.BaseDirectory));
        var server = Path.GetFullPath(values.GetValueOrDefault("--server", Path.Combine(assets, "runtime", "llama-server.exe")));
        if (!string.Equals(Path.GetFileName(server), "llama-server.exe", StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("The worker executable must be llama-server.exe.");
        var device = values.GetValueOrDefault("--device", "Vulkan0");
        var modelMode = values.GetValueOrDefault("--model-mode","dual");
        if (modelMode is not ("dual" or "compact")) throw new ArgumentException("Choose dual or compact model mode.");
        if (!Regex.IsMatch(device, @"^[A-Za-z][A-Za-z0-9:_-]{0,31}$"))
            throw new ArgumentException("Invalid model device.");
        int rconPort = Number("--legacy-rcon-port", 0, 65535);
        values.TryGetValue("--legacy-rcon-password-file", out var keyFile);
        if ((rconPort == 0) != (keyFile == null))
            throw new ArgumentException("Set the local RCON port and password file together.");
        return new(assets, server, Path.GetFullPath(values.GetValueOrDefault("--weights", Path.Combine(assets, "weights"))),
            device, Path.GetFullPath(values.GetValueOrDefault("--data",
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GegnerKI"))),
            Number("--port", 61344, 65535), Number("--lease-seconds", 120, 3600),
            rconPort, keyFile == null ? null : Path.GetFullPath(keyFile), modelMode);
    }
}

internal sealed class HostLog
{
    private readonly string path;
    private readonly object gate = new();
    public HostLog(string data) => path = Path.Combine(data, "host.log");

    public void Write(string message)
    {
        lock (gate)
        {
            var line = $"{DateTimeOffset.UtcNow:O} {message}";
            Console.Error.WriteLine(line);
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                if (File.Exists(path) && new FileInfo(path).Length >= 512_000)
                    File.Move(path, path + ".1", true);
                File.AppendAllText(path, line + Environment.NewLine);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }
}

// An I/O failure the host raises itself with fixed text, so its message may be logged.
internal sealed class HostFault(string message) : IOException(message) { }

// host.log and the console output may be shared by players. Framework exception messages
// can carry local paths with the Windows user name, so only fixed text is logged.
internal static class LogReason
{
    public static string Of(Exception e) => e switch
    {
        HostFault or InvalidDataException or PlatformNotSupportedException => $"{e.GetType().Name}: {e.Message}",
        ArgumentException when e.GetType() == typeof(ArgumentException) => $"{e.GetType().Name}: {e.Message}",
        FileNotFoundException missing => $"{e.GetType().Name}: missing {Path.GetFileName(missing.FileName)}",
        System.ComponentModel.Win32Exception native => $"{e.GetType().Name}: native={native.NativeErrorCode}",
        _ => e.GetType().Name
    };
}

internal static class Program
{
    public static async Task<int> Main(string[] args)
    {
        if (args is ["--help"])
        {
            Console.WriteLine("Copyright (c) 2026 Enemy Director contributors");
            Console.WriteLine("EnemyDirector.Host [--assets DIR] [--server llama-server.exe] [--weights DIR] [--device Vulkan0|CPU] [--port 61344] [--data DIR] [--lease-seconds 120] [--legacy-rcon-port PORT --legacy-rcon-password-file FILE]");
            Console.WriteLine("--model-mode dual|compact selects Laya and Liquid or a single shared Laya worker.");
            Console.WriteLine("First use: --show-project-notice displays the Windows host notice. Use setup to acknowledge it or pass --accept-project-notice before the host options.");
            return 0;
        }
        if (args is ["--show-project-notice"]) { Console.Write(ProjectNotice.Text); return 0; }
        try
        {
            bool accept = args.FirstOrDefault() == "--accept-project-notice";
            var config = Settings.Parse(accept ? args[1..] : args);
            if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Windows host required.");
            if (accept) ProjectNotice.Acknowledge(config.Data);
            if (!ProjectNotice.Acknowledged(config.Data)) { Console.Error.WriteLine(ProjectNotice.Required); return 2; }
            var log = new HostLog(config.Data);
            using var stop = new CancellationTokenSource();
            using var lifetime = new HostControl(config.Data, typeof(Program).Assembly.Location, stop);
            Console.CancelKeyPress += (_, e) => { e.Cancel = true; stop.Cancel(); };
            using var socket = new UdpClient(AddressFamily.InterNetwork);
            socket.ExclusiveAddressUse = true;
            socket.Client.Bind(new IPEndPoint(IPAddress.Loopback, config.Port));
            // A closed game can leave a pending ICMP Port Unreachable on a Windows UDP socket.
            if (OperatingSystem.IsWindows())
                socket.Client.IOControl(unchecked((int)0x9800000C), BitConverter.GetBytes(false), null);
            await using var bridge = new Bridge(config, socket, log);
            log.Write($"listening loopback:{config.Port}; model processes idle");
            await bridge.RunAsync(stop.Token);
            return 0;
        }
        catch (OperationCanceledException) { return 0; }
        catch (Exception e)
        {
            Console.Error.WriteLine($"Host startup failed: {LogReason.Of(e)}");
            return 1;
        }
    }
}
