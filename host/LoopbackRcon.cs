using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading.Channels;

namespace EnemyDirector.Host;

// Only this fixed command is sent. All argument bytes originate from the host's JSON serializer.
internal sealed class LoopbackRcon : IAsyncDisposable
{
    private readonly int port;
    private readonly string password;
    private readonly HostLog log;
    private readonly Channel<byte[]> queue = Channel.CreateBounded<byte[]>(
        new BoundedChannelOptions(64) { SingleReader = true, FullMode = BoundedChannelFullMode.Wait });
    private readonly CancellationTokenSource stopping = new();
    private readonly Task worker;
    private long lastError = long.MinValue / 2;

    internal LoopbackRcon(int port, string keyFile, HostLog log)
    {
        this.port = port;
        this.log = log;
        if (new FileInfo(keyFile).Length > 1024) throw new InvalidDataException("Invalid local RCON key file.");
        password = File.ReadAllText(keyFile).Trim();
        if (password.Length is < 1 or > 256 || password.Any(char.IsControl))
            throw new InvalidDataException("Invalid local RCON key file.");
        worker = RunAsync();
    }

    internal bool TrySend(byte[] json) => queue.Writer.TryWrite(json);

    private async Task RunAsync()
    {
        TcpClient? client = null;
        int identifier = 1;
        try
        {
            await foreach (var body in queue.Reader.ReadAllAsync(stopping.Token))
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stopping.Token);
                timeout.CancelAfter(TimeSpan.FromSeconds(2));
                var token = timeout.Token;
                try
                {
                    if (client == null)
                    {
                        client = new TcpClient(AddressFamily.InterNetwork) { NoDelay = true };
                        await client.ConnectAsync(IPAddress.Loopback, port, token);
                        var connection = client.GetStream();
                        await WriteAsync(connection, 1, 3, password, token);
                        var auth = await ReadAsync(connection, token);
                        if (auth.Type == 0 && auth.Id == 1) auth = await ReadAsync(connection, token);
                        if (auth != (1, 2)) throw new InvalidDataException("RCON authentication failed.");
                    }
                    var stream = client.GetStream();
                    identifier = identifier == int.MaxValue ? 2 : identifier + 1;
                    await WriteAsync(stream, identifier, 2, "/enemy-director-input " + Encoding.UTF8.GetString(body), token);
                    var answer = await ReadAsync(stream, token);
                    if (answer != (identifier, 0)) throw new InvalidDataException("Unexpected RCON acknowledgement.");
                }
                catch (Exception e) when (e is SocketException or IOException or OperationCanceledException or InvalidDataException)
                {
                    client?.Dispose();
                    client = null;
                    // A command may have been applied before the connection failed.
                    // Leave retries to the map's correlated, tick-limited protocol.
                    long now = Environment.TickCount64;
                    if (!stopping.IsCancellationRequested && now - lastError >= 10000)
                    {
                        lastError = now;
                        log.Write($"local game console unavailable ({e.GetType().Name})");
                    }
                }
            }
        }
        catch (OperationCanceledException) when (stopping.IsCancellationRequested) { }
        finally { client?.Dispose(); }
    }

    private static async Task WriteAsync(NetworkStream stream, int id, int type, string text, CancellationToken token)
    {
        var packet = new byte[14 + Encoding.UTF8.GetByteCount(text)];
        BinaryPrimitives.WriteInt32LittleEndian(packet, packet.Length - 4);
        BinaryPrimitives.WriteInt32LittleEndian(packet.AsSpan(4), id);
        BinaryPrimitives.WriteInt32LittleEndian(packet.AsSpan(8), type);
        Encoding.UTF8.GetBytes(text, packet.AsSpan(12));
        await stream.WriteAsync(packet, token);
    }

    private static async Task<(int Id, int Type)> ReadAsync(NetworkStream stream, CancellationToken token)
    {
        var header = new byte[4];
        await stream.ReadExactlyAsync(header, token);
        int size = BinaryPrimitives.ReadInt32LittleEndian(header);
        if (size is < 10 or > 4096) throw new InvalidDataException("Invalid RCON response size.");
        var body = new byte[size];
        await stream.ReadExactlyAsync(body, token);
        if (body[^2] != 0 || body[^1] != 0) throw new InvalidDataException("Invalid RCON response terminator.");
        return (BinaryPrimitives.ReadInt32LittleEndian(body), BinaryPrimitives.ReadInt32LittleEndian(body.AsSpan(4)));
    }

    public async ValueTask DisposeAsync()
    {
        queue.Writer.TryComplete();
        await stopping.CancelAsync();
        await worker;
        stopping.Dispose();
    }
}
