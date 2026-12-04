using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using EnemyDirector.Setup;

static class Program
{
    static void Check(bool ok,string why) { if (!ok) throw new Exception(why); }
    public static async Task Main(string[] args)
    {
        if (args.Length>0 && args[0]=="--assets")
        {
            string data=args[Array.IndexOf(args,"--data")+1];
            using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(45));
            using var running=new EnemyDirector.Shared.HostControl(data,typeof(Program).Assembly.Location,stop);
            Directory.CreateDirectory(data);
            string ready=Path.Combine(data,"fixture.pid");
            File.WriteAllLines(ready+".tmp",[Environment.ProcessId.ToString(),typeof(Program).Assembly.Location, args.Contains("--legacy-rcon-port") ? "rcon" : "udp"]);
            File.Move(ready+".tmp",ready,true);
            try { await Task.Delay(Timeout.Infinite,stop.Token); } catch(OperationCanceledException) { }
            return;
        }
        string scratch=Directory.CreateTempSubdirectory("fed-recovery-").FullName;
        try
        {
            string customMods=Path.Combine(scratch,"Mods auf zweitem Laufwerk");
            string[] normal=["-applaunch","427520","--enable-lua-udp","61345"];
            Check(Installation.SteamStart("steam.exe",null).ArgumentList.SequenceEqual(normal),"regular Steam arguments");
            Check(Installation.SteamStart("steam.exe",customMods).ArgumentList.SequenceEqual([..normal,"--mod-directory",customMods]),"custom Factorio mod directory");
            var ordinary = Path.Combine(scratch,"ordinary.ini");
            const string settings = "[path]\r\nread-data=__PATH__system-read-data__\r\nwrite-data=__PATH__system-write-data__\r\n[graphics]\r\nvsync=false\r\n[other]\r\n; local-rcon-password=\r\nlocal-rcon-socket=0.0.0.0:0\r\n[sound]\r\nvolume=0.75\r\n";
            File.WriteAllText(ordinary,settings);
            string privateDir = Path.Combine(scratch,"private host");
            var connection = LocalGameLink.Prepare(privateDir,ordinary);
            string secret = File.ReadAllText(connection.KeyFile).Trim();
            string ini = File.ReadAllText(connection.Config);
            Check(secret.Length == 64 && ini.Contains("local-rcon-password="+secret) &&
                ini.Contains("local-rcon-socket=127.0.0.1:61346") && ini.Contains("volume=0.75") &&
                File.ReadAllText(ordinary)==settings,"private Factorio config, original and local secret");
            Check(Installation.SteamStart("steam.exe",customMods,connection.Config).ArgumentList.SequenceEqual(
                [..normal,"--mod-directory",customMods,"--config",connection.Config]),"2.0 multiplayer Steam args");
            File.AppendAllText(connection.Config,"\r\n[qa]\r\nkeep=1\r\n");
            var second = LocalGameLink.Prepare(privateDir,ordinary);
            Check(second==connection && File.ReadAllText(second.KeyFile).Trim()==secret &&
                File.ReadAllText(second.Config).Contains("keep=1"),"repeated launch preserves private game settings");
            var early21 = LocalGameLink.Prepare(privateDir,ordinary,"2.1");
            Check(early21.Config!=connection.Config && File.ReadAllText(early21.KeyFile).Trim()!=secret,
                "early 2.1 gets a separate private config and key");
            var secretAcl = new FileInfo(early21.KeyFile).GetAccessControl();
            var user = WindowsIdentity.GetCurrent().User!;
            Check(secretAcl.GetAccessRules(true,true,typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>()
                .All(rule=>rule.AccessControlType!=AccessControlType.Allow || rule.IdentityReference.Equals(user)),
                "private secret can only be read by the installing Windows user");
            PreferredSeries(scratch);
            await Install(scratch);
            await RetiredBackend(scratch);
            await ShortcutLaunch(scratch,false);
            await ShortcutLaunch(scratch,true);
            await StalledDownload(scratch);
            CredentialGate(scratch);
            Console.WriteLine("PASS managed payload pins and repair, legacy slot migration and rollback, engine update with retired backend, verified launch paths, portable setup copies, receipt recovery, device rebinding, stalled HTTP and resumed downloads, credential migration gate.");
        }
        finally { Directory.Delete(scratch,true); }
    }
    // Setup migrates saved Mother Brain keys only while every kept host, including the rollback
    // slot, declares the product Credential Manager prefix. The fixture assembly declares it.
    static void CredentialGate(string temp)
    {
        var kit=new Installation(Path.Combine(temp,"credential gate"));
        string Slot(string name,string? assembly)
        {
            var dir=Directory.CreateDirectory(Path.Combine(kit.Root,"bundles",name)).FullName;
            if (assembly!=null) File.Copy(assembly,Path.Combine(dir,"EnemyDirector.Host.dll"));
            else File.WriteAllText(Path.Combine(dir,"EnemyDirector.Host.exe"),"legacy host fixture");
            return "bundles/"+name;
        }
        string renamed=Path.Combine(AppContext.BaseDirectory,"InstallRecoveryChecks.dll");
        string preRename=Path.Combine(Path.GetDirectoryName(typeof(object).Assembly.Location)!,"System.Runtime.dll");
        string current=Slot("renamed",renamed), replacement=Slot("renamed-again",renamed), old=Slot("pre-rename",preRename), single=Slot("single-file",null);
        bool Gate(string active,string? previous)
        {
            File.WriteAllText(Path.Combine(kit.Root,"active.json"),JsonSerializer.Serialize(new InstallationState(new(active,"cpu","cpu"),previous==null ? null : new(previous,"cpu","cpu"))));
            return kit.KeptHostsAcceptProductCredentials();
        }
        Check(!kit.KeptHostsAcceptProductCredentials(),"an installation without a host never migrates keys");
        Check(Installation.AcceptsProductCredentials(Path.Combine(kit.Root,current)) && !Installation.AcceptsProductCredentials(Path.Combine(kit.Root,old)) &&
            !Installation.AcceptsProductCredentials(Path.Combine(kit.Root,single)),"only a host that declares the product prefix accepts migrated keys");
        Check(!Gate(current,old) && !Gate(old,current) && !Gate(current,single),"a kept pre-rename host, current or rollback, holds the migration back");
        Check(Gate(current,null) && Gate(current,replacement),"once the rollback slot holds a renamed host the migration proceeds");
    }
    static async Task ShortcutLaunch(string temp,bool nativeUdp)
    {
        var kit=new Installation(Path.Combine(temp,nativeUdp ? "2.1 shortcut launch" : "2.0 shortcut launch"));
        const string relative="bundles/shortcut";
        var slot=Directory.CreateDirectory(Path.Combine(kit.Root,relative)).FullName;
        var fixture=Path.Combine(AppContext.BaseDirectory,"InstallRecoveryChecks");
        List<FileStamp> files=[];
        foreach (string suffix in new[]{".dll",".deps.json",".runtimeconfig.json"})
        {
            string name="EnemyDirector.Host"+suffix;
            string path=Path.Combine(slot,name);
            File.Copy(fixture+suffix,path);
            files.Add(new(name,await ArtifactCache.HashAsync(path,default),new FileInfo(path).Length));
        }
        File.WriteAllText(Path.Combine(slot,"receipt.json"),JsonSerializer.Serialize(new Receipt("fixture",files.ToArray())));
        File.WriteAllText(Path.Combine(kit.Root,"active.json"),JsonSerializer.Serialize(new InstallationState(new(relative,"cpu","cpu"),null)));
        var pid=Path.Combine(kit.Data,"fixture.pid");
        if (nativeUdp) kit.RememberLaunch(false,61344,"2.1",Path.Combine(temp,"fresh 2.1 mods"));
        int prepared=0;
        var first=kit.StartHost(beforeLaunch:()=>prepared++);
        Check(SpinWait.SpinUntil(()=>File.Exists(pid),TimeSpan.FromSeconds(15)),"managed fixture started");
        var readiness=File.ReadAllLines(pid);
        using var process=System.Diagnostics.Process.GetProcessById(int.Parse(readiness[0]));
        System.Diagnostics.Process? replacement=null;
        try
        {
            Check(EnemyDirector.Shared.HostControl.IsRunning(kit.Data,Path.Combine(slot,"EnemyDirector.Host.dll")),
                "fixture registered its matching running entry: "+readiness[1]);
            Check(nativeUdp ? first.Config==null && readiness[2]=="udp" : File.Exists(first.Config) && readiness[2]=="rcon",
                "fresh shortcut launches the transport selected at installation");
            string mods=Path.Combine(temp,"custom mod profile");
            kit.StartHost(modDirectory:mods,beforeLaunch:()=>prepared++);
            var next=new Installation(kit.Root).StartHost(beforeLaunch:()=>prepared++);
            Check(prepared==1,"profiles are prepared before a host launch and never under a running host");
            Check(next.ModDirectory==mods && next.Config==first.Config &&
                !process.HasExited && Installation.SteamStart("steam.exe",next.ModDirectory,next.Config).ArgumentList.Contains(mods),
                "shortcut reuses the selected Steam mod directory and host without restarting its process");
            kit.RememberLaunch(nativeUdp,61344,nativeUdp ? "2.0" : "2.1",mods);
            var switched=new Installation(kit.Root).StartHost(beforeLaunch:()=>prepared++);
            Check(prepared==2,"a replacement host launch prepares its profiles again");
            Check(process.WaitForExit(15000) && (switched.Config!=null)==nativeUdp &&
                SpinWait.SpinUntil(()=>File.ReadAllLines(pid)[2]==(nativeUdp ? "rcon" : "udp"),TimeSpan.FromSeconds(15)),
                "after switching series the shortcut replaces the previous host with the selected transport");
            replacement=System.Diagnostics.Process.GetProcessById(int.Parse(File.ReadAllLines(pid)[0]));
        }
        finally {
            kit.StopHost();
            using(replacement) Check(process.WaitForExit(15000) && (replacement?.WaitForExit(15000) ?? true),"fixture hosts stopped");
        }
    }
    static void PreferredSeries(string temp)
    {
        var kit=new Installation(Path.Combine(temp,"fresh 2.1 shortcut"));
        string mods=Path.Combine(temp,"factorio 2.1 mods");
        kit.RememberLaunch(false,61344,"2.1",mods);
        Check(kit.SelectedModDirectory()==mods && !File.Exists(Path.Combine(kit.Root,"host-start.json")),
            "fresh install-only 2.1 stores a selection before a host is started");
        var selection=kit.PreferredLaunch();
        Check(!selection!.LegacyRcon && selection.ModDirectory==mods,"2.1 shortcut selects native UDP");
        kit.RememberLaunch(true,61344,"2.0",mods);
        Check(kit.PreferredLaunch() is {LegacyRcon:true,LegacySeries:"2.0"},"2.0 selects RCON after 2.1");
        kit.RememberLaunch(false,61344,"2.1",mods);
        Check(!kit.PreferredLaunch()!.LegacyRcon,"2.1 selects native UDP after 2.0");
    }

    static async Task Install(string temp)
    {
        string source=Directory.CreateDirectory(Path.Combine(temp,"source")).FullName;
        var kit=new Installation(Path.Combine(temp,"kit"));
        string host=Path.Combine(source,"EnemyDirector.Host.dll");
        File.WriteAllText(host,"abc");
        string deps=Path.Combine(source,"EnemyDirector.Host.deps.json");
        string runtimeConfig=Path.Combine(source,"EnemyDirector.Host.runtimeconfig.json");
        File.WriteAllText(deps,"deps fixture");
        File.WriteAllText(runtimeConfig,"runtimeconfig fixture");
        string weights=Path.Combine(source,"d1-2B-Q4_K_M.gguf");
        File.WriteAllText(weights,"fixture d1");
        File.WriteAllText(Path.Combine(source,"Laya-Q8_0.gguf"),"fixture laya");
        string archive=Path.Combine(source,"runtime.zip");
        using(var zip=ZipFile.Open(archive,ZipArchiveMode.Create))
        using(var writer=new StreamWriter(zip.CreateEntry("llama-server.exe").Open()))
            writer.Write("fixture runtime; never executed");
        async Task<Slot> Build(string version)
        {
            File.WriteAllText(weights,version);
            List<Asset> assets=[];
            foreach(string name in new[]{"d1-2B-Q4_K_M.gguf","Laya-Q8_0.gguf","runtime.zip"})
            {
                string path=Path.Combine(source,name);
                assets.Add(new(name,"https://fixture.invalid/",await ArtifactCache.HashAsync(path,default),new FileInfo(path).Length));
            }
            Catalog.Assets=assets.ToArray();
            return await kit.InstallAsync("vulkan",[],host,source,true,null,default);
        }
        var initial=await Build("A");
        var compactKit=new Installation(Path.Combine(temp,"compact kit"));
        // A previous installation used the same 'compact' preference with Liquid-only weights.
        Catalog.LegacyCompact=true;
        var previousCompact=await compactKit.InstallAsync("vulkan",[],host,source,true,null,default,"compact");
        Catalog.LegacyCompact=false;
        string oldWeight=Path.Combine(compactKit.Root,previousCompact.Directory,"weights","d1-2B-Q4_K_M.gguf");
        Check(File.Exists(oldWeight),"legacy Compact fixture has Liquid");
        try { compactKit.StartHost(); throw new Exception("an outdated Compact shortcut started its old worker"); }
        catch(IOException e) when(e.Message.Contains("update the Compact model to Laya")) {}
        using var stop=new CancellationTokenSource();
        var running=new EnemyDirector.Shared.HostControl(compactKit.Data,host,stop);
        var untilStopped=Task.Run(async () => {
            try { await Task.Delay(Timeout.Infinite,stop.Token); } catch (OperationCanceledException) { }
            running.Dispose();
        });
        var compact=await compactKit.InstallAsync("vulkan",[],host,source,true,null,default,"compact");
        bool stopped=stop.IsCancellationRequested;
        await stop.CancelAsync();
        await untilStopped;
        Check(stopped,"completed Compact migration must stop the old worker");
        Check(compact.Directory!=previousCompact.Directory && File.Exists(oldWeight),"Compact migration must preserve the old slot");
        string[] compactWeights=Directory.GetFiles(Path.Combine(compactKit.Root,compact.Directory,"weights"));
        Check(compactWeights.Length==1 && Path.GetFileName(compactWeights[0])=="Laya-Q8_0.gguf" &&
            compact.ModelMode=="compact","compact installation must contain only the pinned Laya model");
        Check(await compactKit.InstallAsync("vulkan",[],host,source,true,null,default)==compact,
            "repair preserves compact mode and reuses the verified slot");
        var dual=await compactKit.InstallAsync("vulkan",[],host,source,true,null,default,"dual");
        Check(dual.ModelMode=="dual" && dual.Directory!=compact.Directory && await compactKit.RollbackAsync(default)==compact,
            "two-model upgrade can roll back to the verified single-model slot");
        var initialDir=Path.Combine(kit.Root,initial.Directory);
        Check(File.Exists(Path.Combine(initialDir,"EnemyDirector.Host.dll")) &&
            File.ReadAllText(Path.Combine(initialDir,"EnemyDirector.Host.deps.json"))=="deps fixture" &&
            File.ReadAllText(Path.Combine(initialDir,"EnemyDirector.Host.runtimeconfig.json"))=="runtimeconfig fixture" &&
            !File.Exists(Path.Combine(initialDir,"EnemyDirector.Host.exe")), "complete framework-dependent host installed");
        File.WriteAllText(runtimeConfig,"unverified configuration");
        try {await Build("A"); throw new Exception("altered source runtimeconfig accepted");} catch(InvalidDataException) {}
        Check(kit.Read()!.Current==initial,"invalid host source changed active slot");
        File.WriteAllText(runtimeConfig,"runtimeconfig fixture");
        File.WriteAllText(Path.Combine(initialDir,"EnemyDirector.Host.deps.json"),"damaged dependency file");
        var a=await Build("A");
        Check(a.Directory!=initial.Directory && File.ReadAllText(Path.Combine(kit.Root,a.Directory,"EnemyDirector.Host.deps.json"))=="deps fixture",
            "damaged managed host metadata repaired");
        Hardware.Device="Vulkan1";
        var again=await Build("A");
        Check(again.Directory==a.Directory && again.Device=="Vulkan1" && kit.Read()!.Current.Device=="Vulkan1","verified device persisted for unchanged installation");
        void Mark(Slot slot)
        {
            string path=Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.Combine(kit.Root,slot.Directory))).ToUpperInvariant();
            string key=Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(path)));
            string folder=Directory.CreateDirectory(Path.Combine(kit.Data,"validated-slots")).FullName;
            File.WriteAllText(Path.Combine(folder,key+".ok"),"v1");
        }
        Mark(a);
        var b=await Build("B");
        var c=await Build("C");
        Check(b!=c && kit.Read()!.Previous?.Directory==a.Directory,"two unconfirmed updates retain validated slot");
        Check((await kit.RollbackAsync(default)).Directory==a.Directory,"rollback reaches confirmed version");
        var d=await Build("D");
        string Receipt(Slot slot)=>Path.Combine(kit.Root,slot.Directory,"receipt.json");
        File.WriteAllText(Receipt(d),"{malformed");
        var repaired=await Build("D");
        Check(repaired.Directory!=d.Directory && kit.Read()!.Previous?.Directory==a.Directory,"rebuild malformed receipt from local assets");
        var original=JsonSerializer.Deserialize<Receipt>(File.ReadAllText(Receipt(repaired)))!;
        File.WriteAllText(Receipt(repaired),JsonSerializer.Serialize(original with { Files=original.Files.Where(f=>!f.Name.EndsWith("d1-2B-Q4_K_M.gguf")).ToArray() }));
        File.Delete(Path.Combine(kit.Root,repaired.Directory,"weights","d1-2B-Q4_K_M.gguf"));
        var complete=await Build("D");
        Check(complete.Directory!=repaired.Directory && File.Exists(Path.Combine(kit.Root,complete.Directory,"weights","d1-2B-Q4_K_M.gguf")),"recover even when required file also omitted from receipt");
        // Represent an existing 0.3.4 EXE-based slot, exactly as its on-disk receipt recorded it.
        var oldDir=Path.Combine(kit.Root,complete.Directory);
        var oldReceipt=JsonSerializer.Deserialize<Receipt>(File.ReadAllText(Receipt(complete)))!;
        var oldFiles=oldReceipt.Files.Where(f=>!f.Name.StartsWith("EnemyDirector.Host.",StringComparison.OrdinalIgnoreCase)).ToList();
        foreach(string name in new[]{"EnemyDirector.Host.dll","EnemyDirector.Host.deps.json","EnemyDirector.Host.runtimeconfig.json"})
            File.Delete(Path.Combine(oldDir,name));
        var legacyExe=Path.Combine(oldDir,"EnemyDirector.Host.exe");
        File.WriteAllText(legacyExe,"legacy host fixture");
        oldFiles.Add(new("EnemyDirector.Host.exe",await ArtifactCache.HashAsync(legacyExe,default),new FileInfo(legacyExe).Length));
        File.WriteAllText(Receipt(complete),JsonSerializer.Serialize(new Receipt("legacy-release-key",oldFiles.ToArray())));
        File.WriteAllText(Path.Combine(kit.Root,"active.json"),JsonSerializer.Serialize(new InstallationState(complete,null)));
        var migrated=await Build("D");
        Check(migrated.Directory!=complete.Directory && kit.Read()!.Previous==complete,
            "upgrade retains verified legacy installation for rollback");
        Check(await kit.RollbackAsync(default)==complete,"rollback restores user's verified legacy slot");
        Check(await kit.VerifiedRollbackAsync(default),"Play can reuse a deliberately restored and verified slot");
        using(var state=JsonDocument.Parse(File.ReadAllText(Path.Combine(kit.Root,"active.json"))))
            Check(state.RootElement.TryGetProperty("RolledBack",out var rolledBack) && rolledBack.GetBoolean(),
                "the public Play launcher can distinguish a restored slot from an upgrade candidate");
        var hostLaunch=Installation.SlotProcess(Path.Combine(kit.Root,migrated.Directory),out var hostEntry);
        Check(Path.GetFileName(hostLaunch.FileName)=="dotnet.exe" && File.Exists(hostLaunch.FileName) &&
            hostEntry==Path.Combine(kit.Root,migrated.Directory,"EnemyDirector.Host.dll") &&
            hostLaunch.ArgumentList.Single()==hostEntry,"new host launches pinned slot DLL with the active dotnet runtime");
        var exeLaunch=Installation.SlotProcess(oldDir,out var oldEntry);
        Check(exeLaunch.FileName==legacyExe && oldEntry==legacyExe && exeLaunch.ArgumentList.Count==0,
            "user's existing legacy slot retains its executable entry point");
        File.AppendAllText(Path.Combine(kit.Root,migrated.Directory,"EnemyDirector.Host.runtimeconfig.json"),"damaged");
        try {Installation.SlotProcess(Path.Combine(kit.Root,migrated.Directory),out _); throw new Exception("damaged runtimeconfig used for launching");}
        catch (InvalidDataException) { }
        File.AppendAllText(legacyExe,"damaged");
        Check(!await kit.VerifiedRollbackAsync(default),"Play rejects a damaged explicitly restored executable");

        foreach (var suffix in new[]{"dll","deps.json","runtimeconfig.json"})
            File.WriteAllText(Path.Combine(source,"EnemyDirector.Setup."+suffix),"setup "+suffix);
        string tools=Path.Combine(temp,"shortcut tools");
        string launcher=ManagedApplication.CopySetup(source,tools);
        var toolDir=Path.GetDirectoryName(launcher)!;
        Check(File.Exists(Path.Combine(toolDir,"EnemyDirector.Host.dll")) && Directory.GetFiles(toolDir).Length==6,
            "installed setup and its repair payload survive removal of the extracted ZIP");
        string installedConfig=Path.Combine(toolDir,"EnemyDirector.Setup.runtimeconfig.json");
        File.WriteAllText(installedConfig,"broken");
        Check(ManagedApplication.CopySetup(source,tools)==launcher &&
            File.ReadAllText(installedConfig)=="setup runtimeconfig.json",
            "shortcut repair restores verified setup metadata in the same tool directory");
        var shortcuts=Directory.CreateDirectory(Path.Combine(temp,"isolated shortcuts")).FullName;
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell",true)!)!;
        string legacyLink=Path.Combine(shortcuts,"Gegner-KI Modellhost.lnk");
        dynamic owned=shell.CreateShortcut(legacyLink);
        owned.TargetPath=legacyExe;
        owned.WorkingDirectory=kit.Root;
        owned.Save();
        string otherLink=Path.Combine(shortcuts,"Enemy Director model host.lnk");
        dynamic unrelated=shell.CreateShortcut(otherLink);
        unrelated.TargetPath=legacyExe;
        unrelated.WorkingDirectory=temp;
        unrelated.Save();
        byte[] before=File.ReadAllBytes(otherLink);
        kit.UpdateShortcutAt(true,true,shortcuts,source);
        dynamic refreshed=shell.CreateShortcut(legacyLink);
        string args=(string)refreshed.Arguments;
        Check(string.Equals((string)refreshed.TargetPath,hostLaunch.FileName,StringComparison.OrdinalIgnoreCase) &&
            args.Contains("EnemyDirector.Setup.dll\" --start-host --root \""+kit.Root+"\"") &&
            File.ReadAllBytes(otherLink).SequenceEqual(before),
            "existing autostart link now runs managed setup while preserving other installations");
        kit.UpdateShortcutAt(false,false,shortcuts,source);
        dynamic desktop=shell.CreateShortcut(Path.Combine(shortcuts,"Factorio with Enemy Director.lnk"));
        Check(((string)desktop.Arguments).Contains("EnemyDirector.Setup.dll\" --play --root"),"desktop launch uses the installed setup DLL");
    }
    // A release that moves to the next CUDA package no longer knows the backend of the slot it replaces.
    static async Task RetiredBackend(string temp)
    {
        string source=Directory.CreateDirectory(Path.Combine(temp,"engine update")).FullName;
        var kit=new Installation(Path.Combine(temp,"engine update kit"));
        string host=Path.Combine(source,"EnemyDirector.Host.dll");
        File.WriteAllText(host,"abc");
        File.WriteAllText(Path.Combine(source,"EnemyDirector.Host.deps.json"),"deps fixture");
        File.WriteAllText(Path.Combine(source,"EnemyDirector.Host.runtimeconfig.json"),"runtimeconfig fixture");
        string[] models=["d1-2B-Q4_K_M.gguf","Laya-Q8_0.gguf"];
        foreach (string name in models) File.WriteAllText(Path.Combine(source,name),"weights "+name);
        string archive=Path.Combine(source,"runtime.zip");
        async Task Release(string backend,string runtime)
        {
            File.Delete(archive);
            using (var zip=ZipFile.Open(archive,ZipArchiveMode.Create))
            using (var writer=new StreamWriter(zip.CreateEntry("llama-server.exe").Open())) writer.Write(runtime);
            Catalog.OnlyBackend=backend;
            Catalog.Assets=[..Catalog.Assets.Where(a=>a.Name.EndsWith(".gguf")),
                new("runtime.zip","https://fixture.invalid/",await ArtifactCache.HashAsync(archive,default),new FileInfo(archive).Length)];
        }
        List<Asset> weights=[];
        foreach (string name in models)
        {
            string path=Path.Combine(source,name);
            weights.Add(new(name,"https://fixture.invalid/",await ArtifactCache.HashAsync(path,default),new FileInfo(path).Length));
        }
        Catalog.Assets=weights.ToArray();
        await Release("cuda-old","old runtime");
        var old=await kit.InstallAsync("cuda-old",[],host,source,true,null,default);
        // From here the weights exist only in the installation. Offline mode fails if setup asks for them again.
        foreach (string name in models) File.Delete(Path.Combine(source,name));
        await Release("cuda-new","new runtime");
        Hardware.BrokenBackend="cuda-new";
        try { await kit.InstallAsync("cuda-new",[],host,source,true,null,default); throw new Exception("activated a runtime that does not start"); }
        catch (BackendUnavailable) { }
        Check(kit.Read()!.Current==old && Directory.GetDirectories(Path.Combine(kit.Root,"bundles")).Length==1,
            "a new runtime that does not start leaves the old slot active and no partial bundle");
        Hardware.BrokenBackend=null;
        var updated=await kit.InstallAsync("cuda-new",[],host,source,true,null,default);
        string bundle=Path.Combine(kit.Root,updated.Directory);
        Check(updated.Backend=="cuda-new" && File.ReadAllText(Path.Combine(bundle,"runtime","llama-server.exe"))=="new runtime" &&
            models.All(name=>File.ReadAllText(Path.Combine(bundle,"weights",name))=="weights "+name),
            "engine update replaces the runtime and keeps the installed weights");
        Check(kit.Read()!.Previous==old,"engine update keeps the slot of the retired backend for rollback");
        Check(await kit.RollbackAsync(default)==old && await kit.VerifiedRollbackAsync(default),"rollback restores the slot of the retired backend");
        Check(await kit.InstallAsync("cuda-new",[],host,source,true,null,default) is {Backend:"cuda-new"} && kit.Read()!.Previous==old,
            "repair after the rollback returns to the present runtime");
        Catalog.OnlyBackend=null;
    }
    static async Task StalledDownload(string temp)
    {
        using var listener=new TcpListener(IPAddress.Loopback,0);
        listener.Start();
        using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var data=Encoding.ASCII.GetBytes("abcdef");
        var hash=Convert.ToHexStringLower(SHA256.HashData(data));
        string endpoint=$"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/fixture";
        string path=Path.Combine(temp,"stalled");
        using var client=new HttpClient{Timeout=Timeout.InfiniteTimeSpan};
        var a=new Asset("fixture",endpoint,hash,data.Length);
        var cache=new ArtifactCache(path,client,TimeSpan.FromMilliseconds(200));
        async Task Feed(bool resume)
        {
            using var connection=await listener.AcceptTcpClientAsync(stop.Token);
            var stream=connection.GetStream();
            using var reader=new StreamReader(stream,leaveOpen:true);
            string? line; bool range=false;
            while((line=await reader.ReadLineAsync(stop.Token)) is {Length:>0}) if (line=="Range: bytes=3-") range=true;
            Check(range==resume,"resumption requested correct byte range");
            string text=resume ? "206 Partial Content\r\nContent-Range: bytes 3-5/6\r\nContent-Length: 3" : "200 OK\r\nContent-Length: 6";
            await stream.WriteAsync(Encoding.ASCII.GetBytes("HTTP/1.1 "+text+"\r\nETag: \"same\"\r\nConnection: close\r\n\r\n"+(resume ? "def" : "abc")),stop.Token);
            if(!resume) await Task.Delay(650,stop.Token);
        }
        var first=Feed(false);
        bool timeout=false;
        try {await cache.EnsureAsync(a,null,false,null,stop.Token);}
        catch(TimeoutException) {timeout=true;}
        Check(timeout && new FileInfo(Path.Combine(path,hash+".part")).Length==3,"bounded stall keeps received bytes");
        await first;
        var second=Feed(true);
        string final=await cache.EnsureAsync(a,null,false,null,stop.Token);
        await second;
        Check(File.ReadAllBytes(final).SequenceEqual(data),"resumed pinned contents");
    }
}
