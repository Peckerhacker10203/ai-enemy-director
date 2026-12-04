using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using EnemyDirector.Setup;

static void Check(bool ok, string why)
{
    if (!ok) throw new Exception(why);
}

var data = Enumerable.Range(0, 2200).Select(i => (byte)i).ToArray();
var hash = Convert.ToHexStringLower(SHA256.HashData(data));
var asset = new Asset("fixture.bin", "https://example.invalid/fixture", hash, data.Length);
var scratch = Path.Combine(Path.GetTempPath(), "fed-setup-check-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(scratch);
try
{
    foreach (var test in new[] { "resume", "changed", "wrong-range", "partial-complete", "damaged-full", "fresh" })
    {
        var path = Path.Combine(scratch, test);
        Directory.CreateDirectory(path);
        var part = Path.Combine(path, hash + ".part");
        if (test != "fresh")
        {
            var existing = test is "partial-complete" or "damaged-full" ? data.ToArray() : data[..500];
            if (test == "damaged-full") existing[0] ^= 1;
            File.WriteAllBytes(part, existing);
            File.WriteAllText(part + ".etag", "\"old\"");
        }
        var calls = 0;
        using var client = new HttpClient(new Responder(req =>
        {
            calls++;
            var from = req.Headers.Range?.Ranges.Single().From;
            if (test == "resume" || (test == "wrong-range" && calls == 1))
            {
                Check(from == 500 && req.Headers.IfRange?.EntityTag?.Tag == "\"old\"", "lost validators");
                var response = new HttpResponseMessage(HttpStatusCode.PartialContent) { Content = new ByteArrayContent(data[500..]) };
                response.Headers.ETag = new EntityTagHeaderValue("\"old\"");
                response.Content.Headers.ContentRange = new ContentRangeHeaderValue(test == "wrong-range" ? 501 : 500, data.Length-1, data.Length);
                return response;
            }
            var full = new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(data) };
            full.Headers.ETag = new EntityTagHeaderValue("\"new\"");
            return full;
        }));
        var cache = new ArtifactCache(path, client);
        var verified = await cache.EnsureAsync(asset, null, false, null, default);
        Check(File.ReadAllBytes(verified).SequenceEqual(data), test + " corrupted data");
        Check(calls == (test == "partial-complete" ? 0 : test == "wrong-range" ? 2 : 1), test + " unexpected transfers");
        var previous = calls;
        await cache.EnsureAsync(asset, null, true, null, default);
        Check(calls == previous, test + " offline cache miss");
    }
    var nvidia = new Adapter("RTX", 0x10de, 1, 16000);
    var amd = new Adapter("Radeon", 0x1002, 1, 8000);
    foreach (string engine in Catalog.Engines.Where(e => e != "auto"))
        Check(Catalog.Files(engine).Where(a => a.Name.EndsWith(".gguf")).Select(a => (a.Name,a.Size)).SequenceEqual([("d1-2B-Q4_K_M.gguf",1099629888L)]),
            engine + " runs d1 and no other model");
    Check(Catalog.Engines.SequenceEqual(["auto","cpu","vulkan","cuda-13.5","cuda-12.4"]), "the backends setup offers");
    try { Catalog.Select("rocm-10.0", [], null); throw new Exception("the retired ROCm backend is still offered"); }
    catch (ArgumentException e) when (e.Message.Contains("vulkan")) { }
    Check(Catalog.Select("auto", [nvidia], new Version(13,5)) == "cuda-13.5", "CUDA preference");
    Check(Catalog.Select("auto", [nvidia], new Version(13,4)) == "cuda-13.5", "a driver of an earlier CUDA 13 release runs the 13.5 build");
    Check(Catalog.Select("auto", [nvidia], new Version(13,1)) == "cuda-13.5", "the first driver branch without Pascal cards runs the 13.5 build");
    Check(Catalog.Select("auto", [nvidia], new Version(13,0)) == "cuda-12.4", "the last driver branch for Pascal cards keeps the 12.4 build");
    Check(Catalog.Select("auto", [nvidia], new Version(12,6)) == "cuda-12.4", "older driver");
    Check(Catalog.Select("auto", [nvidia], new Version(12,3)) == "vulkan", "driver below both CUDA builds");
    Check(Catalog.Select("auto", [amd], null) == "vulkan", "AMD Vulkan fallback");
    Check(Catalog.Advice("vulkan", [amd]) == null && Catalog.Advice("vulkan", [amd with { DedicatedMiB = 4000 }]) == null, "a card with 4,000 MiB runs d1");
    Check(Catalog.Advice("vulkan", [amd with { DedicatedMiB = 3999 }, amd with { DedicatedMiB = 512 }]) is { } small &&
        small.Contains("3,999 MiB") && small.Contains("CPU") && small.Contains("mod also works alone"), "a smaller card gets the choice between the CPU and the mod alone");
    Check(Catalog.Advice("cpu", [nvidia]) is { } slow && slow.Contains("CPU") && slow.Contains("mod also works alone"), "d1 on the CPU is announced as slow");
    Check(Hardware.StartFault("cpu", unchecked((int)0xC0000135)) is IOException and not BackendUnavailable &&
        Hardware.StartFault("cpu", unchecked((int)0xC0000139))!.Message.Contains("Visual C++"), "a missing Visual C++ runtime is named and no other backend is tried");
    // A folder stands in for the system directory of a Windows with and without the Visual C++ runtime.
    var windows = Directory.CreateDirectory(Path.Combine(scratch, "system32")).FullName;
    string[] cpp = ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"];
    Check(Hardware.CppRuntimeFault(windows) is { } absent && cpp.All(absent.Message.Contains) && absent.Message.Contains("https://aka.ms/vc14/vc_redist.x64.exe") &&
        absent.Message.Contains("mod alone works without it"), "a Windows without the Visual C++ runtime gets its name, its address and the way without it");
    foreach (string name in cpp[..2]) File.WriteAllText(Path.Combine(windows, name), "");
    Check(Hardware.CppRuntimeFault(windows) is { } partial && partial.Message.Contains("vcruntime140_1.dll") && !partial.Message.Contains("msvcp140.dll"), "an incomplete Visual C++ runtime");
    File.WriteAllText(Path.Combine(windows, cpp[2]), "");
    Check(Hardware.CppRuntimeFault(windows) == null, "a complete Visual C++ runtime");
    Check(Hardware.StartFault("cpu", unchecked((int)0xC0000106)) is IOException and not BackendUnavailable, "a path that is too long is named and no other backend is tried");
    Check(Hardware.StartFault("cpu", 1) is BackendUnavailable && Hardware.StartFault("cpu", 0) == null, "other faults try the next backend");
    Check(DisplayDrivers.Matches("Display", @"PCI\VEN_10DE&DEV_0001&SUBSYS_12345678", nvidia), "exact PCI match");
    Check(!DisplayDrivers.Matches("Display", @"PCI\VEN_10DE&DEV_00010", nvidia), "accepted longer PCI id");
    Check(!DisplayDrivers.Matches("Media", @"PCI\VEN_10DE&DEV_0001", nvidia), "accepted other device class");
    try { await Hardware.VerifyRuntimeAsync(Path.Combine(scratch,"missing.exe"),"vulkan",[amd],default); throw new Exception("unusable runtime accepted"); }
    catch (BackendUnavailable) { }
    var install = new Installation(scratch);
    Directory.CreateDirectory(install.Data);
    File.WriteAllLines(Path.Combine(install.Data,"host.log"), [
        "2026-01-01T00:00:00Z choice role=tactic latency_ms=19",
        "2026-01-01T00:00:01Z choice role=tactic latency_ms=27",
        "2026-01-01T00:00:02Z tactic error IOException: C:/Users/private/example.gguf; retry in 5s",
        "2026-01-01T00:00:03Z brain call=review result=http-503",
        "2026-01-01T00:00:03Z brain call=probe result=response-refused",
        "2026-01-01T00:00:03Z brain call=probe result=private",
        "2026-01-01T00:00:03Z arbitrary secret https://example.invalid/bearer-key"]);
    HostSupport.Record(install.Data,"install","started");
    HostSupport.Record(install.Data,"install","failed",new IOException("access-token-value"));
    HostSupport.Record(install.Data,"credential-migration","failed",new IOException("private-target-value"));
    HostSupport.Record(install.Data,"credential-migration","completed");
    var migrationLog=File.ReadAllLines(Path.Combine(install.Data,"setup.log")).TakeLast(2).Select(line=>line[(line.IndexOf(' ')+1)..]).ToArray();
    Check(migrationLog.SequenceEqual(["credential-migration failed IOException","credential-migration completed"]),
        "credential migration logs only its fixed outcome");
    var report=HostSupport.Export(install);
    var reportRoot=System.Text.Json.JsonDocument.Parse(report).RootElement;
    Check(reportRoot.GetProperty("decisions").GetProperty("tactic").GetProperty("p95_ms").GetInt32()==27,"support statistics");
    Check(reportRoot.GetProperty("roles").GetProperty("tactic").GetProperty("errors").GetInt32()==1,"support missing worker error");
    Check(reportRoot.GetProperty("brain_calls").GetProperty("review").GetProperty("http-503").GetInt32()==1 &&
        reportRoot.GetProperty("roles").GetProperty("plan").GetProperty("state").GetString()=="response-refused","support classifies sanitized model errors");
    Check(!report.Contains("private") && !report.Contains("bearer-key") && !report.Contains("access-token"),"sensitive diagnostic details");
    File.WriteAllText(Path.Combine(install.Root,"active.json"),System.Text.Json.JsonSerializer.Serialize(
        new InstallationState(new Slot("bundles/fixture","cpu","cpu"),null)));
    void Keep(string? choice) => File.WriteAllText(Path.Combine(install.Root,"active.json"),System.Text.Json.JsonSerializer.Serialize(
        install.Read()! with { Choice=choice }));
    // What the window shows first is what it installs.
    string? Shown()
    {
        string? shown=null;
        Exception? fault=null;
        var window=new Thread(() =>
        {
            try
            {
                var type=typeof(Installation).Assembly.GetType("EnemyDirector.Setup.SetupForm",true)!;
                using var form=(System.Windows.Forms.Form)Activator.CreateInstance(type,install)!;
                type.GetMethod("Detect",System.Reflection.BindingFlags.NonPublic|System.Reflection.BindingFlags.Instance)!.Invoke(form,null);
                shown=(string?)((System.Windows.Forms.ComboBox)type.GetField("backend",System.Reflection.BindingFlags.NonPublic|System.Reflection.BindingFlags.Instance)!.GetValue(form)!).SelectedItem;
            }
            catch (Exception e) { fault=e; }
        });
        window.SetApartmentState(ApartmentState.STA); window.Start(); window.Join();
        return fault==null ? shown : throw fault;
    }
    Check(install.Choice(null)=="auto" && Shown()=="auto","without a choice setup decides");
    Keep("cpu");
    Check(install.Choice(null)=="cpu" && install.Choice("auto")=="auto" && Shown()=="cpu","a kept backend is the one setup and its window start with");
    Keep("rocm-10.0");
    Check(install.Choice(null)=="auto" && Shown()=="auto","a retired backend is no choice");
    File.AppendAllText(Path.Combine(install.Data,"host.log"),"2026-01-01T00:00:04Z d1 error HostFault: Worker exited (1).; retry in 3s\n2026-01-01T00:00:05Z d1 ready model=d1-2B-Q4_K_M.gguf\n");
    var sharedRoles=System.Text.Json.JsonDocument.Parse(HostSupport.Export(install)).RootElement.GetProperty("roles");
    Check(sharedRoles.GetProperty("tactic").GetProperty("state").GetString()=="ready" &&
        sharedRoles.GetProperty("operation").GetProperty("state").GetString()=="ready" &&
        sharedRoles.GetProperty("operation").GetProperty("errors").GetInt32()==1,"both roles report the state of d1");
    File.AppendAllLines(Path.Combine(install.Data,"host.log"), [
        "2026-01-01T00:01:00Z decision metric session=1 mode=dual backend=cuda role=tactic result=sent ms=2000",
        "2026-01-01T00:01:01Z decision metric session=2 backend=vulkan role=tactic result=sent ms=18",
        "2026-01-01T00:01:02Z decision metric session=2 backend=vulkan role=tactic result=expired ms=325",
        "2026-01-01T00:01:03Z decision metric session=2 backend=vulkan role=tactic result=capacity ms=0"]);
    var scopes=System.Text.Json.JsonDocument.Parse(HostSupport.Export(install)).RootElement.GetProperty("decision_sessions");
    Check(scopes.GetArrayLength()==2,"independent host sessions, also of a host before this release");
    var tactic=scopes[1].GetProperty("roles").GetProperty("tactic");
    Check(tactic.GetProperty("p95_sent_ms").GetInt32()==18 && tactic.GetProperty("observations").GetInt32()==3 &&
        tactic.GetProperty("outcomes").GetProperty("expired").GetInt32()==1,"late/capacity denominator and scoped timing");
    Check(Catalog.Select("auto", [], null) == "cpu", "CPU fallback");
    Check(Catalog.Select("cpu", [nvidia], null) == "cpu", "explicit CPU");
    Console.WriteLine("PASS cache, offline repeat, wrong-range recovery, GPU selection");
}
finally
{
    Directory.Delete(scratch, true);
}

sealed class Responder(Func<HttpRequestMessage,HttpResponseMessage> handle) : HttpMessageHandler
{
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
        Task.FromResult(handle(request));
}
