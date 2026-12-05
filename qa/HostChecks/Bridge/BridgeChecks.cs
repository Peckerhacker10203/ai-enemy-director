using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using EnemyDirector.Host;

// Drives the real Bridge over loopback UDP with a fake model, so what the bridge does around a model needs no
// model: the reply's medianMs, the stage line of every question, the lanes and the replay of a duplicate.
internal static class BridgeChecks
{
    // One bridge with its game, fake model and log, in a folder of its own.
    private sealed class Rig : IAsyncDisposable
    {
        public readonly ManualClock Clock = new(new DateTimeOffset(2026, 12, 1, 10, 0, 0, TimeSpan.Zero));
        public readonly FakeModel Model;
        public readonly Game Game;
        private readonly string data = Directory.CreateTempSubdirectory("bridge-checks-").FullName;
        private readonly UdpClient socket = new(new IPEndPoint(IPAddress.Loopback, 0));
        private readonly Bridge bridge;
        private readonly CancellationTokenSource stop = new();
        private readonly Task running;

        public Rig()
        {
            Model = new FakeModel(Clock);
            int port = ((IPEndPoint)socket.Client.LocalEndPoint!).Port;
            var settings = new Settings(data, Path.Combine(data, "llama-server.exe"), Path.Combine(data, "weights"), "cpu", data, port, 120);
            bridge = new Bridge(settings, socket, new HostLog(data), () => Model, Clock);
            running = bridge.RunAsync(stop.Token);
            Game = new Game(port);
        }

        // Read without blocking the host's own appends, which would drop a line.
        public string[] Log()
        {
            string path = Path.Combine(data, "host.log");
            if (!File.Exists(path)) return [];
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream);
            return reader.ReadToEnd().Split(Environment.NewLine, StringSplitOptions.RemoveEmptyEntries);
        }

        // Waits until the log holds the wanted number of lines matching the pattern, then returns them.
        public async Task<string[]> LogLinesAsync(string pattern, int count)
        {
            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (true)
            {
                var found = Log().Where(l => Regex.IsMatch(l, pattern)).ToArray();
                if (found.Length >= count) return found;
                if (DateTime.UtcNow > deadline) throw new Exception($"Expected {count} log lines matching {pattern}, found {found.Length}");
                await Task.Delay(10);
            }
        }

        // Waits until the model has been asked this many questions in all.
        public async Task AskedAsync(int count)
        {
            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (Model.Calls < count)
            {
                if (DateTime.UtcNow > deadline) throw new Exception($"The model was asked {Model.Calls} questions, expected {count}");
                await Task.Delay(10);
            }
        }

        public async ValueTask DisposeAsync()
        {
            Game.Dispose();
            await stop.CancelAsync();
            try { await running; } catch (OperationCanceledException) { }
            await bridge.DisposeAsync();
            socket.Dispose();
            stop.Dispose();
            // A late log line of a question still finishing can hold host.log open while the folder goes, as it
            // does on a slow machine. The folder is scratch in the temp directory: retry briefly, then leave it.
            for (int attempt = 0; attempt < 20; attempt++)
            {
                try { Directory.Delete(data, true); return; }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { await Task.Delay(50); }
            }
        }
    }

    private static long Median(byte[] reply)
    {
        using var json = JsonDocument.Parse(reply);
        var field = json.RootElement.GetProperty("medianMs");
        if (field.ValueKind != JsonValueKind.Number || !field.TryGetInt64(out long value))
            throw new Exception($"medianMs is not an integer: {field.GetRawText()}");
        return value;
    }

    private static string Option(byte[] reply)
    {
        using var json = JsonDocument.Parse(reply);
        return json.RootElement.GetProperty("option").GetString()!;
    }

    public static async Task<int> Main()
    {
        // A bridge that stops answering must fail the check, not hang it.
        using var limit = new Timer(_ =>
        {
            Console.Error.WriteLine("Bridge checks did not finish within 2 minutes");
            Environment.Exit(1);
        }, null, TimeSpan.FromMinutes(2), Timeout.InfiniteTimeSpan);
        await Released();
        Console.WriteLine("Released mod passed: a 0.20 mod opens its session and has its questions answered, its plan question is not.");
        await Server();
        Console.WriteLine("Server files passed: every library setup installed is checked, a server elsewhere needs the known starter.");
        await Timing();
        Console.WriteLine("Bridge timing passed: every reply carries its role's median, one stage line per question, a duplicate replays its reply.");
        await Lanes();
        Console.WriteLine("Bridge lanes passed: 16 unanswered questions fill the operation lane, a 17th is refused, a replacement is not, an answered one frees its slot.");
        await Bound();
        Console.WriteLine("Bridge bound passed: a lane keeps at most twice its limit of answered questions for replay.");
        await Window();
        Console.WriteLine("Bridge window passed: host.log keeps as many decisions as it kept before a decision wrote its stage line.");
        return 0;
    }

    // A server can still run the 0.20 mod when its host is updated.
    private static async Task Released()
    {
        await using var rig = new Rig();
        await rig.Game.OpenAsync(released: true);
        rig.Game.Question("plan", "front", "r1", 10);
        Expect.Equal(await rig.Game.SilentAsync(TimeSpan.FromMilliseconds(200)), true, "a plan question stays without an answer");
        rig.Game.Question("operation", "front", "r2", 11);
        Expect.Equal(Option(await rig.Game.ReceiveAsync()), "front:a", "the answer to a question of the 0.20 mod");
    }

    // llama-server.exe is a starter of 10 KB. The libraries beside it do the work, so a damaged one must not start.
    private static async Task Server()
    {
        string root = Directory.CreateTempSubdirectory("server-checks-").FullName;
        try
        {
            string[] names = [@"runtime\llama-server.exe", @"runtime\llama-server-impl.dll", @"weights\other.gguf"];
            foreach (string name in names)
            {
                Directory.CreateDirectory(Path.GetDirectoryName(Path.Combine(root, name))!);
                File.WriteAllText(Path.Combine(root, name), name);
            }
            string receipt = Path.Combine(root, "receipt.json");
            void Record(params string[] files) => File.WriteAllText(receipt, JsonSerializer.Serialize(new { Key = "k", Files = files.Select(name => new
                { Name = name, Sha256 = Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(Path.Combine(root, name)))), Bytes = 1L }) }));
            async Task<bool> Starts(string folder)
            {
                try { await ModelWorker.VerifyServerAsync(new Settings(root, Path.Combine(root, folder, "llama-server.exe"), root, "cpu", root, 1, 1), default); return true; }
                catch (Exception e) when (e is InvalidDataException or IOException) { return false; }
            }
            Record(names);
            Expect.Equal(await Starts("runtime"), true, "an installed runtime starts");
            File.WriteAllText(Path.Combine(root, names[2]), "weights have their own check");
            Expect.Equal(await Starts("runtime"), true, "the server check reads only the runtime");
            File.WriteAllText(Path.Combine(root, names[1]), "damaged");
            Expect.Equal(await Starts("runtime"), false, "a damaged library starts");
            File.Delete(Path.Combine(root, names[1]));
            Expect.Equal(await Starts("runtime"), false, "a runtime without one of its libraries starts");
            Record(names[2]);
            Expect.Equal(await Starts("runtime"), false, "a receipt that does not name the server lets it start");
            File.Delete(receipt);
            Expect.Equal(await Starts("runtime"), false, "a runtime without a receipt starts");
            Directory.CreateDirectory(Path.Combine(root, "elsewhere"));
            File.WriteAllText(Path.Combine(root, "elsewhere", "llama-server.exe"), "unknown");
            Expect.Equal(await Starts("elsewhere"), false, "an unknown server starts");
        }
        finally { Directory.Delete(root, true); }
    }

    private static async Task Timing()
    {
        await using var rig = new Rig();
        await rig.Game.OpenAsync();
        string world = rig.Game.WorldId, session = rig.Game.Session;

        // (a) The reply's medianMs is the role's median of the fake's inference times: the lower middle, whole
        // milliseconds rounded up, each role on its own.
        (string Role, string Group, double Millis, long Median)[] asked =
        [
            ("operation", "g1", 10, 10), ("operation", "g2", 30, 10), ("operation", "g3", 30, 30), ("tactic", "g4", 7.2, 8),
        ];
        var replies = new List<byte[]>();
        var packets = new List<byte[]>();
        long tick = 100;
        foreach (var (role, group, millis, median) in asked)
        {
            rig.Model.Millis = millis;
            packets.Add(rig.Game.Question(role, group, "r-" + group, tick, tick + 600));
            replies.Add(await rig.Game.ReceiveAsync());
            Expect.Equal(Median(replies[^1]), median, $"medianMs of {role} {group}");
            Expect.Equal(Option(replies[^1]), group + ":a", $"option of {group}");
            Expect.Equal(Game.Text(replies[^1]),
                Game.Text(DecisionReply.Choice(world, session, "r-" + group, group, 1, role, tick, tick + 600, group + ":a", median)),
                $"wire form of the {group} reply");
            tick++;
        }

        // (d) A duplicate of an answered question replays the stored reply, byte for byte, without asking again.
        int before = rig.Model.Calls;
        rig.Game.Resend(packets[0]);
        Expect.Equal(Game.Text(await rig.Game.ReceiveAsync()), Game.Text(replies[0]), "replayed reply");
        Expect.Equal(rig.Model.Calls, before, "model questions after a duplicate");

        // (b) One stage line per question taken, in the fixed format: each stage in milliseconds after the
        // question was received, "-" for a stage it did not reach.
        string time = @"\d{4}-\d\d-\d\dT[\d:.]+\+00:00";
        string diagnostic = @"[0-9a-f]{12}";
        // Lines are written as each question finishes, so order them by when the question was received.
        var lines = (await rig.LogLinesAsync(" decision stages ", 4)).OrderBy(l => Regex.Match(l, "received=(\\S+)").Groups[1].Value, StringComparer.Ordinal).ToArray();
        Expect.Equal(lines.Length, 4, "stage lines for four questions");
        long elapsed = 0;
        for (int i = 0; i < asked.Length; i++)
        {
            string received = new DateTimeOffset(2026, 12, 1, 10, 0, 0, TimeSpan.Zero).AddTicks(elapsed * TimeSpan.TicksPerMillisecond / 1000).ToString("O");
            string took = ((long)Math.Round(asked[i].Millis * 1000) / 1000.0).ToString("0.000", System.Globalization.CultureInfo.InvariantCulture);
            Expect.Equal(Regex.IsMatch(lines[i], $"^{time} decision stages session={diagnostic} role={asked[i].Role} result=sent " +
                $"received={Regex.Escape(received)} queued=\\+0\\.000 inference_start=\\+0\\.000 " +
                $"inference_end=\\+{Regex.Escape(took)} sent=\\+{Regex.Escape(took)}$"), true, $"stage line {i}: {lines[i]}");
            elapsed += (long)Math.Round(asked[i].Millis * 1000);
        }

        // A question that expires before its model answers has no inference end and no reply.
        rig.Model.Hold = new TaskCompletionSource().Task;
        rig.Game.Question("operation", "g5", "r-g5", tick, tick + 2);
        lines = await rig.LogLinesAsync(" decision stages .* result=expired ", 1);
        Expect.Equal(Regex.IsMatch(lines[0], $"^{time} decision stages session={diagnostic} role=operation result=expired received=\\S+ " +
            @"queued=\+0\.000 inference_start=\+0\.000 inference_end=- sent=-$"), true, $"expired stage line: {lines[0]}");
        Expect.Equal(await rig.Game.SilentAsync(TimeSpan.FromMilliseconds(200)), true, "reply to an expired question");
        Expect.Equal((await rig.LogLinesAsync(" decision stages ", 5)).Length, 5, "stage lines after the expired question");

        // A question the queue drops because its window is too short for an answer counts as expired as well.
        rig.Model.Late = true;
        rig.Game.Question("tactic", "g6", "r-g6", tick, tick + 600);
        lines = await rig.LogLinesAsync(" decision stages .* role=tactic result=expired ", 1);
        Expect.Equal(Regex.IsMatch(lines[0], @"queued=\+0\.000 inference_start=- inference_end=- sent=-$"), true,
            $"stage line of a late question: {lines[0]}");
    }

    private static int Refusals(Rig rig, string role) =>
        rig.Log().Count(l => Regex.IsMatch(l, $" decision metric .* role={role} result=capacity "));

    private static string Request(byte[] reply)
    {
        using var json = JsonDocument.Parse(reply);
        return json.RootElement.GetProperty("request").GetString()!;
    }

    private static async Task Lanes()
    {
        // The operation lane holds 16 questions (Bridge.laneLimit). While 16 are unanswered, a 17th is refused
        // and gets no reply, but a new question of a group that is already open takes that group's place.
        await using var rig = new Rig();
        await rig.Game.OpenAsync();
        var release = new TaskCompletionSource();
        rig.Model.Hold = release.Task;
        long tick = 100;
        for (int i = 1; i <= 16; i++) rig.Game.Question("operation", $"g{i}", $"r{i}", tick++);
        // A question the bridge replaces before its task has started never reaches a model, so the replacement
        // below counts as the 17th only once all 16 are with the model.
        await rig.AskedAsync(16);
        rig.Game.Question("operation", "g17", "r17", tick++);
        await rig.LogLinesAsync(" decision metric .* role=operation result=capacity ", 1);
        rig.Game.Question("operation", "g1", "r1b", tick++, generation: 2);
        await rig.AskedAsync(17);
        release.SetResult();
        var answered = new List<string>();
        for (int i = 1; i <= 16; i++) answered.Add(Request(await rig.Game.ReceiveAsync()));
        Expect.Equal(string.Join(",", answered.Order(StringComparer.Ordinal)),
            string.Join(",", Enumerable.Range(2, 15).Select(i => $"r{i}").Append("r1b").Order(StringComparer.Ordinal)),
            "the 16 open questions that were answered");
        Expect.Equal(Refusals(rig, "operation"), 1, "refusals of the 17th question and the replacing one");
        Expect.Equal(await rig.Game.SilentAsync(TimeSpan.FromMilliseconds(200)), true, "reply to the refused question");

        // The mod frees a question's slot once it is answered, so the host counts only unanswered questions:
        // with the 16 above answered, a 17th within the same window is taken and answered.
        rig.Model.Hold = null;
        rig.Game.Question("operation", "g17", "r17b", tick++);
        Expect.Equal(Request(await rig.Game.ReceiveAsync()), "r17b", "reply to the 17th question after 16 answered ones");
        Expect.Equal(Refusals(rig, "operation"), 1, "refusals after the 17th question was answered");
    }

    private static async Task Window()
    {
        // The support report reads host.log and its one previous file, so the decisions it covers are what those
        // two files hold. Measured live (Task 25), a decision weighed 195 bytes before it wrote a stage line and 407
        // after, so 512,000 bytes held 2,600 decisions at the very least and must now hold as many.
        const int before = 2_600, live = 407;
        string[] lines;
        await using (var rig = new Rig())
        {
            await rig.Game.OpenAsync();
            rig.Game.Question("operation", "g1", "r1", 100);
            await rig.Game.ReceiveAsync();
            foreach (string pattern in new[] { " decision metric ", " choice role=", " decision stages " })
                await rig.LogLinesAsync(pattern, 1);
            lines = rig.Log().Where(l => Regex.IsMatch(l, " (decision metric |choice role=|decision stages )")).ToArray();
        }
        Expect.Equal(lines.Length, 3, "the lines of one decision");
        // The fake's numbers are shorter than a live decision's, so its last line is padded to the live weight.
        long fake = lines.Sum(l => l.Length + (long)Environment.NewLine.Length);
        string[] messages = lines.Select(l => l[(l.IndexOf(' ') + 1)..]).ToArray();
        messages[^1] += new string('x', (int)Math.Max(0, live - fake));

        string data = Directory.CreateTempSubdirectory("host-log-window-").FullName;
        var stderr = Console.Error;
        Console.SetError(TextWriter.Null);
        try
        {
            var log = new HostLog(data);
            long worst = long.MaxValue;
            // Enough decisions to pass several rotations, so every position in one is seen.
            for (int decision = 1; decision <= 3 * before + 2 * before; decision++)
            {
                foreach (string message in messages) log.Write(message);
                long kept = new[] { "host.log", "host.log.1" }.Select(f => Path.Combine(data, f)).Where(File.Exists)
                    .Sum(f => new FileInfo(f).Length) / live;
                if (decision >= before) worst = Math.Min(worst, kept);
            }
            Expect.Equal(worst >= before, true, $"decisions host.log keeps at the least: {worst}, wanted {before}");
        }
        finally
        {
            Console.SetError(stderr);
            Directory.Delete(data, true);
        }
    }

    private static async Task Bound()
    {
        // An answered question stays only to replay a duplicate, so a lane keeps at most twice its limit of
        // questions: beyond 32, the oldest answered one is dropped, never one still waiting for its model.
        await using var rig = new Rig();
        await rig.Game.OpenAsync();
        var release = new TaskCompletionSource();
        rig.Model.Hold = release.Task;
        rig.Game.Question("operation", "g0", "r0", 99);
        await rig.AskedAsync(1);
        rig.Model.Hold = null;
        // Each role keeps its own: answered tactic questions do not count against the operation lane.
        for (int i = 1; i <= 10; i++)
        {
            rig.Game.Question("tactic", $"t{i}", $"rt{i}", 100 + i);
            Expect.Equal(Request(await rig.Game.ReceiveAsync()), $"rt{i}", $"reply to tactic question {i}");
        }
        var packets = new List<byte[]>();
        for (int i = 1; i <= 40; i++)
        {
            packets.Add(rig.Game.Question("operation", $"g{i}", $"r{i}", 100 + i));
            Expect.Equal(Request(await rig.Game.ReceiveAsync()), $"r{i}", $"reply to question {i}");
        }
        Expect.Equal(Refusals(rig, "operation"), 0, "refusals of 40 questions answered one by one");
        // A new question of a group that is already kept takes its place and drops nothing.
        rig.Game.Question("operation", "g40", "r40b", 141, generation: 2);
        Expect.Equal(Request(await rig.Game.ReceiveAsync()), "r40b", "reply to the new question of group g40");
        int asked = rig.Model.Calls;
        foreach (int kept in new[] { 10, 39 })
        {
            rig.Game.Resend(packets[kept - 1]);
            Expect.Equal(Request(await rig.Game.ReceiveAsync()), $"r{kept}", $"replay of question {kept}");
            Expect.Equal(rig.Model.Calls, asked, $"model questions after the duplicate of question {kept}");
        }
        rig.Game.Resend(packets[8]);
        Expect.Equal(Request(await rig.Game.ReceiveAsync()), "r9", "reply to the dropped question 9");
        Expect.Equal(rig.Model.Calls, asked + 1, "model questions after the duplicate of the dropped question 9");
        release.SetResult();
        Expect.Equal(Request(await rig.Game.ReceiveAsync()), "r0", "reply to the question that waited through all of it");
    }
}
