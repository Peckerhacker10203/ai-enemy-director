using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;

sealed class ChatFixture : IAsyncDisposable
{
    readonly TcpListener listener = new(IPAddress.Loopback, 0);
    readonly CancellationTokenSource shutdown = new();
    readonly ConcurrentBag<Task> clients = new();
    readonly Task server;
    int requests;
    public int Requests => Volatile.Read(ref requests);
    public string BaseUrl { get; }
    public string Output = "{\"id\":\"east\"}";
    public bool Error;
    public Func<JsonElement,(int Status,object Body)>? Override { get; set; }
    public TimeSpan Delay;
    public string Body = "", LastPath = "";

    public ChatFixture()
    {
        listener.Start();
        BaseUrl = $"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/v1";
        server = Accept();
    }
    public async Task WaitForRequest(int count)
    {
        for (int i = 0; i < 200 && Requests < count; i++) await Task.Delay(10);
        if (Requests < count) throw new TimeoutException("Test server did not receive request.");
    }
    async Task Accept()
    {
        try
        {
            while (!shutdown.IsCancellationRequested)
                clients.Add(Respond(await listener.AcceptTcpClientAsync(shutdown.Token)));
        }
        catch (OperationCanceledException) { }
    }
    async Task Respond(TcpClient client)
    {
        using (client)
        try
        {
            var stream = client.GetStream();
            using var header = new MemoryStream();
            byte[] one = new byte[1];
            int ending = 0;
            while (ending != 0x0d0a0d0a)
            {
                if (header.Length > 8192 || await stream.ReadAsync(one, shutdown.Token) != 1) return;
                header.WriteByte(one[0]);
                ending = unchecked((ending << 8) + one[0]);
            }
            var lines = Encoding.ASCII.GetString(header.ToArray()).Split("\r\n");
            LastPath = lines[0].Split(' ')[1];
            int length = int.Parse(lines.Single(x=>x.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)).Split(':')[1]);
            if (length > 32768) return;
            byte[] body = new byte[length];
            await stream.ReadExactlyAsync(body, shutdown.Token);
            Body = Encoding.UTF8.GetString(body);
            var (delay, error, output) = (Delay, Error, Output);
            var custom = Override?.Invoke(JsonSerializer.Deserialize<JsonElement>(body));
            Interlocked.Increment(ref requests);
            await Task.Delay(delay, shutdown.Token);
            byte[] bytes = JsonSerializer.SerializeToUtf8Bytes(custom?.Body ?? new { choices = new[] { new { message = new { content = output } } } });
            int status = custom?.Status ?? (error ? 404 : 200);
            byte[] responseHeader = Encoding.ASCII.GetBytes($"HTTP/1.1 {status} Response\r\nContent-Type: application/json\r\nContent-Length: {bytes.Length}\r\nConnection: close\r\n\r\n");
            await stream.WriteAsync(responseHeader, shutdown.Token);
            await stream.WriteAsync(bytes, shutdown.Token);
        }
        catch (Exception ex) when (ex is OperationCanceledException or IOException or SocketException) { }
    }
    public async ValueTask DisposeAsync()
    {
        shutdown.Cancel();
        listener.Stop();
        await server;
        await Task.WhenAll(clients);
        shutdown.Dispose();
    }
}
