using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;

// The game's side of the loopback UDP protocol: opens a session and asks questions.
sealed class Game : IDisposable
{
    private const string World = "w1";
    private readonly UdpClient udp = new(new IPEndPoint(IPAddress.Loopback, 0));
    private readonly IPEndPoint host;
    private readonly Channel<byte[]> replies = Channel.CreateUnbounded<byte[]>();
    private readonly CancellationTokenSource stop = new();
    private string session = "";

    public Game(int hostPort)
    {
        host = new IPEndPoint(IPAddress.Loopback, hostPort);
        _ = Task.Run(async () =>
        {
            try { while (true) replies.Writer.TryWrite((await udp.ReceiveAsync(stop.Token)).Buffer); }
            catch (OperationCanceledException) { }
        });
    }

    public string Session => session;
    public string WorldId => World;

    // The hello exchange the host requires: a challenge, then the same hello with its nonce. A released 0.20 mod
    // also says where Mother Brain stands.
    public async Task OpenAsync(bool released = false)
    {
        var hello = new Dictionary<string, object?> { ["v"] = 1, ["kind"] = "hello", ["world"] = World, ["boot"] = "b1", ["tick"] = 0, ["open"] = true };
        if (released)
            foreach (var (key, value) in new (string, object)[] { ("checkpoint", "c1"), ("brain", "local"), ("experience", true), ("images", true), ("probe", true) })
                hello[key] = value;
        Send(hello);
        using var challenge = JsonDocument.Parse(await ReceiveAsync());
        Expect.Equal(challenge.RootElement.GetProperty("kind").GetString(), "challenge", "first answer to hello");
        hello["challenge"] = challenge.RootElement.GetProperty("challenge").GetString();
        Send(hello);
        using var ready = JsonDocument.Parse(await ReceiveAsync());
        Expect.Equal(ready.RootElement.GetProperty("kind").GetString(), "ready", "second answer to hello");
        Expect.Equal(string.Join(",", ready.RootElement.GetProperty("roles").EnumerateObject().Select(r => r.Name + "=" + r.Value)),
            "tactic=ready,operation=ready", "the roles the host serves");
        session = ready.RootElement.GetProperty("session").GetString()!;
    }

    // One question with two options, group:a and group:b. The fake models pick the first.
    public byte[] Question(string role, string group, string request, long tick, long expires = 0, int generation = 1)
    {
        var packet = JsonSerializer.SerializeToUtf8Bytes(new { v = 1, kind = "observe", world = World, session, request, role, group,
            generation, tick, expires = expires == 0 ? tick + 600 : expires, state = "The front is quiet.",
            options = new[] { new { id = group + ":a", label = "Take the first." }, new { id = group + ":b", label = "Take the second." } } });
        udp.Client.SendTo(packet, host);
        return packet;
    }

    public void Resend(byte[] packet) => udp.Client.SendTo(packet, host);

    private void Send(object message) => udp.Client.SendTo(JsonSerializer.SerializeToUtf8Bytes(message), host);

    public async Task<byte[]> ReceiveAsync()
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        try { return await replies.Reader.ReadAsync(limit.Token); }
        catch (OperationCanceledException) { throw new Exception("The host sent no reply within 5 seconds"); }
    }

    // True when the host sent nothing within the wait.
    public async Task<bool> SilentAsync(TimeSpan wait)
    {
        using var limit = new CancellationTokenSource(wait);
        try { await replies.Reader.WaitToReadAsync(limit.Token); return false; }
        catch (OperationCanceledException) { return true; }
    }

    public static string Text(byte[] reply) => Encoding.UTF8.GetString(reply);

    public void Dispose()
    {
        stop.Cancel();
        udp.Dispose();
        stop.Dispose();
    }
}

static class Expect
{
    public static void Equal<T>(T actual, T expected, string what)
    {
        if (!EqualityComparer<T>.Default.Equals(actual, expected))
            throw new Exception($"{what}: expected {expected}, got {actual}");
    }
}
