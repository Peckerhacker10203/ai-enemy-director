using System.Diagnostics;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using EnemyDirector.Setup;
using EnemyDirector.Shared;

// Updates of whole installations: from two models and from Laya alone, what goes afterwards, a broken download and a
// full disk.
static class UpdateChecks
{
    const string D1="d1-2B-Q4_K_M.gguf", Laya="Laya-Q8_0.gguf";

    static void Check(bool ok,string why) { if (!ok) throw new Exception(why); }

    // The host writes this marker once a game opened the slot and its model answered.
    internal static string Works(Installation kit,string slot)
    {
        string path=Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.Combine(kit.Root,slot))).ToUpperInvariant();
        string folder=Directory.CreateDirectory(Path.Combine(kit.Data,"validated-slots")).FullName;
        string marker=Path.Combine(folder,Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(path)))+".ok");
        File.WriteAllText(marker,"v1");
        return marker;
    }

    // One installation and the releases it goes through. Each release has the weights and the runtime it names.
    sealed class Machine
    {
        public readonly Installation Kit;
        public readonly List<string> Notices=[];
        readonly string source, host;
        public Machine(string temp,string name)
        {
            source=Directory.CreateDirectory(Path.Combine(temp,name+" source")).FullName;
            Kit=new(Path.Combine(temp,name));
            host=Path.Combine(source,"EnemyDirector.Host.dll");
            File.WriteAllText(host,"abc");
            File.WriteAllText(Path.Combine(source,"EnemyDirector.Host.deps.json"),"deps fixture");
            File.WriteAllText(Path.Combine(source,"EnemyDirector.Host.runtimeconfig.json"),"runtimeconfig fixture");
        }
        public string At(params string[] names) => Path.Combine([Kit.Root,..names]);
        public string Cached(string name) => At("cache",Catalog.Assets.Single(a=>a.Name==name).Sha256);
        public async Task Release(string runtime,string[] weights,string url="https://fixture.invalid/")
        {
            foreach (string old in Directory.GetFiles(source,"*.gguf")) File.Delete(old);
            string archive=Path.Combine(source,"runtime.zip");
            File.Delete(archive);
            using (var zip=ZipFile.Open(archive,ZipArchiveMode.Create))
            using (var writer=new StreamWriter(zip.CreateEntry("llama-server.exe").Open())) writer.Write(runtime);
            foreach (string name in weights) File.WriteAllText(Path.Combine(source,name),"weights "+name);
            List<Asset> assets=[];
            foreach (string name in weights.Append("runtime.zip"))
            {
                string path=Path.Combine(source,name);
                assets.Add(new(name,url+name,await ArtifactCache.HashAsync(path,default),new FileInfo(path).Length));
            }
            Catalog.Assets=assets.ToArray();
        }
        // A release with a runtime for each backend. Setup prefers the first one.
        public async Task ReleaseBackends(string runtime,params string[] backends)
        {
            Catalog.Backends=[];
            foreach (string backend in backends)
            {
                await Release(runtime+" "+backend,[D1]);
                string name=backend+".zip";
                File.Move(Path.Combine(source,"runtime.zip"),Path.Combine(source,name),true);
                var files=Catalog.Assets;
                files[^1]=files[^1] with { Name=name, Url="https://fixture.invalid/"+name };
                Catalog.Backends[backend]=files;
            }
            Catalog.Assets=[];
        }
        // What Start.cmd does. Without a source every file must already be here.
        public Task<Slot> Start(string? backend=null,bool source=false) =>
            Kit.InstallBestAsync(backend,[],null,host,source ? this.source : null,true,new Reports(Notices),default);
        // Removes what the release would be imported from, so that it can only come from the disk or the network.
        public void Forget(string name) => File.Delete(Path.Combine(source,name));
        public byte[] Served(string name) => File.ReadAllBytes(Path.Combine(source,name));
        public Task<Slot> Install(bool offline=true) =>
            Kit.InstallAsync("vulkan",[],host,source,offline,new Reports(Notices),default);
        public string Works(Slot slot) => UpdateChecks.Works(Kit,slot.Directory);
        // The releases with two models recorded the mode of every slot.
        public Slot RecordMode(string mode)
        {
            var state=Kit.Read()!;
            var slot=state.Current with { ModelMode=mode };
            File.WriteAllText(At("active.json"),JsonSerializer.Serialize(state with { Current=slot }));
            return slot;
        }
        public string[] Weights(Slot slot) => Directory.GetFiles(At(slot.Directory,"weights")).Select(p=>Path.GetFileName(p)).Order().ToArray();
        public string[] Bundles() => Directory.GetDirectories(At("bundles")).Select(p=>Path.Combine("bundles",Path.GetFileName(p))).Order().ToArray();
        public bool Keeps(params Slot[] slots) => Bundles().SequenceEqual(slots.Select(s=>s.Directory).Order());
    }
    static readonly List<string> links=[];
    static void Junction(string link,string target)
    {
        // Unlike a symbolic link it needs no right of an administrator.
        using var made=Process.Start(new ProcessStartInfo("cmd.exe",$"/d /c mklink /J \"{link}\" \"{target}\"") { UseShellExecute=false, CreateNoWindow=true, RedirectStandardOutput=true })!;
        made.StandardOutput.ReadToEnd(); made.WaitForExit();
        Check(new DirectoryInfo(link).LinkTarget!=null,"the fixture has a link");
        links.Add(link);
    }
    sealed class Reports(List<string> lines) : IProgress<string> { public void Report(string value) => lines.Add(value); }

    // Serves the bytes it is given to one request after the other and counts them.
    sealed class Server : IDisposable
    {
        readonly TcpListener listener=new(IPAddress.Loopback,0);
        public readonly List<string> Requests=[];
        public Func<string,byte[]> Content=_=>[];
        public string Url { get; }
        public Server()
        {
            listener.Start();
            Url=$"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/";
            _=Task.Run(async () =>
            {
                try
                {
                    while (true)
                    {
                        using var connection=await listener.AcceptTcpClientAsync();
                        using var reader=new StreamReader(connection.GetStream());
                        string name=(await reader.ReadLineAsync())!.Split(' ')[1].TrimStart('/');
                        while (await reader.ReadLineAsync() is { Length:>0 }) { }
                        byte[] body=Content(name);
                        lock (Requests) Requests.Add(name);
                        await connection.GetStream().WriteAsync(Encoding.ASCII.GetBytes(
                            $"HTTP/1.1 200 OK\r\nContent-Length: {body.Length}\r\nConnection: close\r\n\r\n").Concat(body).ToArray());
                    }
                }
                catch (Exception e) when (e is SocketException or ObjectDisposedException) { }
            });
        }
        public void Dispose() => listener.Dispose();
    }

    public static async Task RunAsync(string temp)
    {
        Notices(temp);
        await FromTwoModels(temp);
        await FromLayaAlone(temp);
        try { await Leftovers(temp); await ForeignDownloads(temp); }
        // Deleting a folder with everything in it fails at a junction.
        finally { foreach (string link in links) Directory.Delete(link); }
        try { await BrokenFirstChoice(temp); await KeptChoice(temp); }
        finally { Hardware.BrokenBackend=null; Catalog.Backends=[]; }
        await BrokenDownload(temp);
        await MissingCppRuntime(temp);
        await FullDisk(temp);
    }

    // A host starts only when its own notice was acknowledged, so a new notice must not take back the one of the host
    // the player can return to. The hosts up to 0.20.21 read acknowledged-host-notice.sha256.
    static void Notices(string temp)
    {
        string data=Directory.CreateDirectory(Path.Combine(temp,"notices")).FullName;
        string before=Path.Combine(data,"acknowledged-host-notice.sha256"), receipt=Path.Combine(data,"acknowledged-host-notices.txt");
        string older=new('a',64);
        File.WriteAllText(before,older);
        Check(!ProjectNotice.Acknowledged(data),"a new notice is shown once");
        ProjectNotice.Acknowledge(data);
        Check(ProjectNotice.Acknowledged(data) && File.ReadAllText(before)==older,"the host before this one can still start");
        string[] current=File.ReadAllLines(receipt);
        File.WriteAllLines(receipt,[older]);
        Check(!ProjectNotice.Acknowledged(data),"the notice of another host is not this one");
        ProjectNotice.Acknowledge(data); ProjectNotice.Acknowledge(data);
        Check(File.ReadAllLines(receipt).SequenceEqual([older,..current]),"a later notice keeps the earlier one");
    }

    static async Task FromTwoModels(string temp)
    {
        using var server=new Server();
        var pc=new Machine(temp,"two models");
        await pc.Release("old runtime",[Laya,D1]);
        await pc.Install();
        var old=pc.RecordMode("dual");
        pc.Works(old);
        string laya=pc.Cached(Laya);
        // The player emptied the download cache. d1 still lies in the bundle, so only the runtime is fetched.
        await pc.Release("own runtime",[D1],server.Url);
        server.Content=pc.Served;
        byte[] runtime=pc.Served("runtime.zip");
        server.Content=name=>name=="runtime.zip" ? runtime : throw new Exception("setup fetched "+name+" again");
        File.Delete(pc.Cached(D1));
        pc.Forget(D1); pc.Forget("runtime.zip");
        var slot=await pc.Install(offline:false);
        Check(server.Requests.SequenceEqual(["runtime.zip"]) && pc.Weights(slot).SequenceEqual([D1]) &&
            File.ReadAllText(pc.At(slot.Directory,"weights",D1))=="weights "+D1,"the update keeps the installed d1 and takes only d1");
        Check(!File.ReadAllText(pc.At("active.json")).Contains("ModelMode\": null"),"a slot without a mode writes none");
        Check(pc.Kit.Read()!.Previous==old && File.Exists(laya) && pc.Weights(old).Length==2,"Laya stays while the new slot has not worked");
        Check(await pc.Kit.RollbackAsync(default)==old && await pc.Kit.VerifiedRollbackAsync(default),"the slot with two models can be restored");
        Check((await pc.Install(offline:false)).Directory!=old.Directory && pc.Kit.Read()!.Previous==old,"a repair returns to d1");
        // d1 in the bundle counts only with its hash.
        var current=pc.Kit.Read()!.Current;
        File.Delete(pc.Cached(D1));
        File.WriteAllText(pc.At(current.Directory,"weights",D1),"Weights "+D1);
        File.WriteAllText(pc.At(old.Directory,"weights",D1),"Weights "+D1);
        try { await pc.Install(); throw new Exception("setup took damaged weights from a bundle"); }
        catch (IOException e) when (e.Message.Contains("verified copy of "+D1)) { }
    }

    static async Task FromLayaAlone(string temp)
    {
        var pc=new Machine(temp,"laya alone");
        await pc.Release("old runtime",[Laya]);
        await pc.Install();
        var old=pc.RecordMode("compact");
        pc.Works(old);
        await pc.Release("own runtime",[D1]);
        // The running host keeps the old model loaded until the new slot is verified.
        using var stop=new CancellationTokenSource();
        var running=new EnemyDirector.Shared.HostControl(pc.Kit.Data,"old host",stop);
        var untilStopped=Task.Run(async () =>
        {
            try { await Task.Delay(Timeout.Infinite,stop.Token); } catch (OperationCanceledException) { }
            running.Dispose();
        });
        var slot=await pc.Install();
        bool stopped=stop.IsCancellationRequested;
        await stop.CancelAsync();
        await untilStopped;
        Check(stopped,"a completed update stops the old host");
        Check(pc.Weights(slot).SequenceEqual([D1]) && slot.ModelMode==null && pc.Kit.Read()!.Previous==old,
            "an installation with Laya alone fetches d1 and has no mode any more");
        Check(await pc.Install()==slot,"the updated installation is up to date");
        Check(await pc.Kit.RollbackAsync(default)==old && await pc.Kit.VerifiedRollbackAsync(default),"the slot with Laya alone can be restored");
    }

    static async Task Leftovers(string temp)
    {
        var pc=new Machine(temp,"leftovers");
        await pc.Release("runtime 1",[Laya]);
        var first=await pc.Install();
        string firstMarker=pc.Works(first), laya=pc.Cached(Laya), firstZip=pc.Cached("runtime.zip");
        string expanded=pc.At("expanded",Catalog.Assets.Single(a=>a.Name=="runtime.zip").Sha256);
        File.WriteAllText(laya+".part","half of a download");
        // Files the player put beside ours.
        string[] foreign=[pc.At("cache","notes.txt"),pc.At(first.Directory,"weights","my-own.gguf"),pc.At("bundles","my models","x.gguf"),
            pc.At("expanded","readme.txt")];
        foreach (string path in foreign) { Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllText(path,"mine"); }
        // A bundle whose receipt is missing or is of another bundle says nothing about its files.
        string unknown=pc.At("bundles","fixture-vulkan-"+new string('a',32));
        Directory.CreateDirectory(unknown); File.WriteAllText(Path.Combine(unknown,"llama.dll"),"?");
        string renamed=pc.At("bundles","my-copy-"+new string('a',32));
        Directory.CreateDirectory(Path.Combine(renamed,"runtime")); File.WriteAllText(Path.Combine(renamed,"runtime","llama-server.exe"),"mine");
        File.Copy(pc.At(first.Directory,"receipt.json"),Path.Combine(renamed,"receipt.json"));
        // Links lead to files somewhere else, under the name of a bundle and inside one.
        string elsewhere=Path.Combine(temp,"another drive"), linked=Path.Combine(elsewhere,"runtime","llama-server.exe");
        Directory.CreateDirectory(Path.Combine(elsewhere,"runtime")); File.WriteAllText(linked,"mine");
        Directory.CreateDirectory(Path.Combine(elsewhere,"empty"));
        File.Copy(pc.At(first.Directory,"receipt.json"),Path.Combine(elsewhere,"receipt.json"));
        Junction(pc.At("bundles",first.Directory[8..^32]+new string('e',32)),elsewhere);
        Junction(pc.At(first.Directory,"weights","linked"),elsewhere);
        Directory.Delete(pc.At(first.Directory,"runtime"),true);
        Junction(pc.At(first.Directory,"runtime"),Path.Combine(elsewhere,"runtime"));
        string stage=pc.At("bundles",".stage--------"+new string('b',32));
        Directory.CreateDirectory(Path.Combine(stage,"runtime")); File.WriteAllText(Path.Combine(stage,"runtime","llama.dll"),"unfinished");

        await pc.Release("runtime 2",[Laya,D1]);
        var second=await pc.Install();
        pc.Works(second);
        await pc.Release("runtime 3",[D1]);
        var third=await pc.Install();
        Check(await pc.Install()==third && File.Exists(pc.At(first.Directory,"receipt.json")) && File.Exists(laya+".part") && Directory.Exists(stage),
            "nothing goes before the new slot worked");
        // Downloads of an update that is not finished are newer than the active bundle.
        string next=pc.At("expanded",new string('c',64),"files","llama-server.exe");
        Directory.CreateDirectory(Path.GetDirectoryName(next)!); File.WriteAllText(next,"runtime of the next release");
        File.WriteAllText(pc.At("expanded",new string('c',64),"committed-files.json"),
            JsonSerializer.Serialize(new Dictionary<string,FileStamp> { ["llama-server.exe"]=new("llama-server.exe",new string('0',64),27) }));
        pc.Works(third);
        Check(await pc.Install()==third,"the third slot is up to date");
        Check(Directory.Exists(pc.At(second.Directory)) && pc.Weights(second).Length==2 && File.Exists(laya),
            "the previous bundle and Laya in it stay for the rollback");
        Check(!File.Exists(pc.At(first.Directory,"receipt.json")) && !File.Exists(pc.At(first.Directory,"weights",Laya)) &&
            !File.Exists(firstMarker) && !File.Exists(firstZip) && !File.Exists(laya+".part") && !Directory.Exists(expanded) && !Directory.Exists(stage),
            "the bundle before the previous one goes with its downloads");
        Check(foreign.All(path=>File.ReadAllText(path)=="mine") && File.Exists(Path.Combine(unknown,"llama.dll")),"files of the player stay");
        Check(File.ReadAllText(Path.Combine(renamed,"runtime","llama-server.exe"))=="mine","the receipt of another bundle removes nothing");
        Check(File.ReadAllText(linked)=="mine" && Directory.Exists(Path.Combine(elsewhere,"empty")) && File.Exists(Path.Combine(elsewhere,"receipt.json")),
            "nothing behind a link goes");
        Check(File.Exists(next),"what an unfinished update unpacked stays");
        Check(await pc.Kit.RollbackAsync(default)==second && await pc.Kit.VerifiedRollbackAsync(default),"the rollback works after the cleaning");
        third=await pc.Install();
        pc.Works(third);

        await pc.Release("runtime 4",[D1]);
        var fourth=await pc.Install();
        // The cleaning is no reason to keep the game from starting.
        using (File.Open(pc.Works(fourth),FileMode.Open,FileAccess.Read,FileShare.None))
            Check(await pc.Install()==fourth && Directory.Exists(pc.At(second.Directory)),"a fault in the cleaning stops nothing");
        // A file in use stays for the next time, and so does the receipt that names it.
        string held=pc.At(second.Directory,"weights",Laya);
        using (File.Open(held,FileMode.Open,FileAccess.Read,FileShare.Read))
        {
            Check(await pc.Install()==fourth && File.Exists(held) && File.Exists(pc.At(second.Directory,"receipt.json")),"a file in use stops nothing");
        }
        await pc.Install();
        Check(!Directory.Exists(pc.At(second.Directory)) && !File.Exists(laya) && File.Exists(pc.Cached(D1)) && pc.Weights(third).SequenceEqual([D1]),
            "Laya goes with the last bundle that has it");

        // A kept bundle that does not say what it was made of keeps every download. The receipts that name them stay for the next time.
        await pc.Release("runtime 5",[D1]);
        string thirdZip=pc.At("cache",JsonSerializer.Deserialize<Receipt>(File.ReadAllText(pc.At(third.Directory,"receipt.json")))!.Key.Split('+')[^1]);
        var fifth=await pc.Install();
        pc.Works(fifth);
        var receipt=JsonSerializer.Deserialize<Receipt>(File.ReadAllText(pc.At(fourth.Directory,"receipt.json")))!;
        File.WriteAllText(pc.At(fourth.Directory,"receipt.json"),JsonSerializer.Serialize(receipt with { Key="legacy-release-key" }));
        await pc.Install();
        Check(File.Exists(thirdZip) && File.Exists(pc.At(third.Directory,"receipt.json")) && !File.Exists(pc.At(third.Directory,"runtime","llama-server.exe")),"downloads stay while a kept bundle does not name its own");
        File.WriteAllText(pc.At(fourth.Directory,"receipt.json"),JsonSerializer.Serialize(receipt));
        var downloaded=File.GetLastWriteTimeUtc(thirdZip);
        File.SetLastWriteTimeUtc(thirdZip,DateTime.UtcNow.AddHours(1));
        await pc.Install();
        Check(File.Exists(thirdZip) && File.Exists(pc.At(third.Directory,"receipt.json")),"a download younger than the active bundle stays, and so does the receipt that names it");
        File.SetLastWriteTimeUtc(thirdZip,downloaded);
        await pc.Install();
        Check(!File.Exists(thirdZip) && !Directory.Exists(pc.At(third.Directory)),"a download of no kept bundle goes");
    }

    // The installation can lie in a folder that has a cache of something else, and any folder of it can be a link.
    static async Task ForeignDownloads(string temp)
    {
        var pc=new Machine(temp,"chosen folder");
        string[] foreign=[pc.At("cache",new string('a',64)),pc.At("cache",new string('b',64)+".part"),pc.At("cache",new string('b',64)+".import"),
            pc.At("expanded",new string('a',64),"files","x.dll")];
        foreach (string path in foreign)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path,"mine"); File.SetCreationTimeUtc(path,new(2026,1,1)); File.SetLastWriteTimeUtc(path,new(2026,1,1));
        }
        async Task<(Slot Slot,string Zip)> Update(int release)
        {
            await pc.Release("runtime "+release,[D1]);
            var slot=await pc.Install();
            pc.Works(slot);
            return (slot,Catalog.Assets.Single(a=>a.Name=="runtime.zip").Sha256);
        }
        // Moves a folder of the installation to another drive and leaves a link in its place.
        string Move(string from,string name)
        {
            string target=Path.Combine(temp,name);
            Directory.Move(from,target); Junction(from,target);
            return target;
        }
        var first=await Update(1);
        string files=Move(pc.At("expanded",first.Zip,"files"),"moved files");
        await Update(2);
        await Update(3);
        // The player emptied the cache, and the download that followed stopped half way.
        string half=pc.Cached(D1)+".part";
        File.Delete(pc.Cached(D1)); File.WriteAllText(half,"half"); File.SetCreationTimeUtc(half,new(2026,1,1)); File.SetLastWriteTimeUtc(half,new(2026,1,1));
        await pc.Install();
        Check(File.Exists(half),"a half download that is still needed stays");
        Check(!Directory.Exists(pc.At(first.Slot.Directory)) && !File.Exists(pc.At("cache",first.Zip)),"the first bundle goes with its download");
        Check(foreign.All(path=>File.ReadAllText(path)=="mine"),"a name like that of a download does not make a file ours");
        Check(File.ReadAllText(Path.Combine(files,"llama-server.exe"))=="runtime 1","the unpacked files behind a link stay");

        var fourth=await Update(4);
        string cache=Move(pc.At("cache"),"moved cache"), expanded=Move(pc.At("expanded"),"moved expanded");
        await Update(5);
        await Update(6);
        await pc.Install();
        Check(!Directory.Exists(pc.At(fourth.Slot.Directory)) && File.Exists(Path.Combine(cache,fourth.Zip)) &&
            File.Exists(Path.Combine(expanded,fourth.Zip,"files","llama-server.exe")),"a linked cache and linked unpacked files stay whole");
        var seventh=await Update(7);
        string bundles=Move(pc.At("bundles"),"moved bundles");
        await Update(8);
        await Update(9);
        await pc.Install();
        Check(File.Exists(Path.Combine(bundles,Path.GetFileName(seventh.Slot.Directory),"receipt.json")),"linked bundles stay");
    }

    // Every start tries the runtime that fits the hardware best, also when it failed before and another one is active.
    static async Task BrokenFirstChoice(string temp)
    {
        var pc=new Machine(temp,"broken first choice");
        Hardware.BrokenBackend="cuda";
        await pc.ReleaseBackends("runtime 1","cuda","vulkan","cpu");
        string cuda=Catalog.Files("cuda")[^1].Sha256;
        var slot=await pc.Start(source:true);
        Check(slot.Backend=="vulkan","setup goes on to the next runtime");
        Check(Hardware.Checked.Length==pc.At(slot.Directory,"runtime","llama-server.exe").Length,"the runtime is checked under a path as long as its final one");
        pc.Works(slot);
        for (int start=2;start<5;start++)
            Check(await pc.Start()==slot && File.Exists(pc.At("cache",cuda)),$"start {start} without a network needs no file again");
        // The next release has no use for that runtime, which never became a bundle.
        await pc.ReleaseBackends("runtime 2","cuda","vulkan","cpu");
        var second=await pc.Start(source:true);
        pc.Works(second);
        await pc.Start();
        Check(second!=slot && !File.Exists(pc.At("cache",cuda)) && !Directory.Exists(pc.At("expanded",cuda)) && File.Exists(pc.At("cache",Catalog.Files("cuda")[^1].Sha256)),
            "the runtime that never started goes with its release");
    }

    // Start.cmd names no backend, so what the player chose must hold without being named again.
    static async Task KeptChoice(string temp)
    {
        var pc=new Machine(temp,"kept choice");
        Hardware.BrokenBackend=null;
        await pc.ReleaseBackends("runtime 1","cuda","vulkan","cpu");
        Check((await pc.Start(source:true)).Backend=="cuda" && !File.ReadAllText(pc.At("active.json")).Contains("Choice"),"without a choice setup takes what fits the hardware");
        var chosen=await pc.Start("cpu",source:true);
        Check(chosen.Backend=="cpu" && pc.Kit.Choice(null)=="cpu" && await pc.Start(source:true)==chosen,"the next start keeps the chosen runtime");
        await pc.ReleaseBackends("runtime 2","cuda","vulkan","cpu");
        Check(await pc.Start(source:true) is { Backend:"cpu" } updated && updated!=chosen,"an update keeps the chosen runtime");
        await pc.Kit.RollbackAsync(default);
        Check(await pc.Start(source:true) is { Backend:"cpu" },"the choice holds after a rollback");
        // A choice of the slot that is already active changes no file but must still be kept.
        Check((await pc.Start("auto",source:true)).Backend=="cuda" && (await pc.Start(source:true)).Backend=="cuda" && pc.Kit.Choice(null)=="auto","auto gives the choice back to setup");
        await pc.Start("cuda",source:true);
        Check(pc.Kit.Choice(null)=="cuda","a choice of the active runtime is kept too");
        // The player named it once. A card or a driver that is gone must not keep the game from starting.
        Hardware.BrokenBackend="cuda";
        Check((await pc.Start(source:true)).Backend=="vulkan" && pc.Kit.Choice(null)=="cuda","a kept runtime that no longer starts gives way to the next");
        try { await pc.Start("cuda",source:true); throw new Exception("setup replaced a runtime the player named"); }
        catch (BackendUnavailable) { }
        await pc.ReleaseBackends("runtime 3","vulkan","cpu");
        Check((await pc.Start(source:true)).Backend=="vulkan" && pc.Kit.Choice(null)=="auto","a retired runtime is no choice any more");
        await pc.ReleaseBackends("runtime 4","cuda","vulkan","cpu");
        Check(pc.Kit.Choice(null)=="auto","a forgotten choice does not come back");
    }

    static async Task BrokenDownload(string temp)
    {
        using var server=new Server();
        var pc=new Machine(temp,"broken download");
        await pc.Release("old runtime",[Laya,D1]);
        var old=await pc.Install();
        pc.Works(old);
        await pc.Release("own runtime",[D1],server.Url);
        byte[] good=pc.Served("runtime.zip"), bad=good.ToArray();
        bad[^1]^=1;
        pc.Forget("runtime.zip");
        server.Content=_=>bad;
        try { await pc.Install(offline:false); throw new Exception("setup took a damaged runtime"); }
        catch (InvalidDataException e) when (e.Message.Contains("SHA-256 mismatch")) { }
        Check(pc.Kit.Read()!.Current==old && pc.Keeps(old) && !File.Exists(pc.Cached("runtime.zip")),
            "a damaged download leaves the old slot active and no partial bundle");
        server.Content=_=>good;
        var slot=await pc.Install(offline:false);
        Check(pc.Kit.Read()!.Previous==old && File.ReadAllText(pc.At(slot.Directory,"runtime","llama-server.exe"))=="own runtime",
            "the next run finishes the update");
    }

    static async Task MissingCppRuntime(string temp)
    {
        using var server=new Server();
        var pc=new Machine(temp,"no c++ runtime");
        await pc.Release("old runtime",[Laya,D1]);
        var old=await pc.Install();
        await pc.Release("own runtime",[D1],server.Url);
        pc.Forget("runtime.zip");
        Hardware.CppRuntime=new IOException("no c++ runtime");
        try { await pc.Install(offline:false); throw new Exception("setup went on without the Visual C++ runtime"); }
        catch (IOException e) when (e==Hardware.CppRuntime) { }
        finally { Hardware.CppRuntime=null; }
        Check(server.Requests.Count==0 && pc.Kit.Read()!.Current==old && pc.Keeps(old),"a missing Visual C++ runtime is named before any download");
    }

    static async Task FullDisk(string temp)
    {
        var pc=new Machine(temp,"full disk");
        await pc.Release("old runtime",[Laya,D1]);
        var old=await pc.Install();
        pc.Works(old);
        await pc.Release(new string('x',5000),[D1]);
        long room=NativeFiles.Free;
        try
        {
            NativeFiles.Free=1000;
            try { await pc.Install(); throw new Exception("setup started a download the disk cannot hold"); }
            catch (IOException e) when (e.Message.Contains("free space")) { Check(e.Message.Contains(Path.GetPathRoot(pc.Kit.Root)!),"the message names the drive"); }
            Check(!File.Exists(pc.Cached("runtime.zip")) && pc.Kit.Read()!.Current==old && pc.Keeps(old),"a full disk changes nothing");
            // The download fits and its contents do not.
            NativeFiles.Free=Installation.SpaceReserve+Catalog.Assets.Single(a=>a.Name=="runtime.zip").Size;
            try { await pc.Install(); throw new Exception("setup unpacked more than the disk can hold"); }
            catch (IOException e) when (e.Message.Contains("free space")) { }
            Check(File.Exists(pc.Cached("runtime.zip")) && pc.Kit.Read()!.Current==old && pc.Keeps(old),
                "a disk without room for the contents keeps the download and the old slot");
        }
        finally { NativeFiles.Free=room; }
        Check((await pc.Install()).Directory!=old.Directory && pc.Kit.Read()!.Previous==old,"with room again the update goes through");
    }
}
