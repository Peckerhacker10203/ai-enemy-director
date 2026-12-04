using System.Diagnostics;
using System.IO.Compression;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Win32;

namespace EnemyDirector.Setup;

// The releases with two models recorded a model mode ("dual" or "compact"). Only a rollback to such a slot still uses it.
public sealed record Slot(string Directory, string Backend, string Device,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ModelMode = null);
// Choice is the backend the player named. Start.cmd names none, and without a choice setup takes what fits the hardware.
public sealed record InstallationState(Slot Current, Slot? Previous, bool RolledBack = false,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Choice = null);
public sealed record FileStamp(string Name, string Sha256, long Bytes);
public sealed record Receipt(string Key, FileStamp[] Files);
public sealed record GameLaunch(string? Config, string? ModDirectory);

public sealed class Installation(string root)
{
    public string Root { get; } = Path.GetFullPath(root);
    public string Data => Path.Combine(Root, "data");
    private string StatePath => Path.Combine(Root, "active.json");
    private string Blobs => Path.Combine(Root, "cache");
    private static readonly JsonSerializerOptions Json = new() { WriteIndented=true };

    private FileStream Lock()
    {
        Directory.CreateDirectory(Root);
        try { return new FileStream(Path.Combine(Root, "setup.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException) { throw new IOException("Another setup process is using this directory."); }
    }

    public static string Child(string parent, string name)
    {
        var absolute = Path.GetFullPath(Path.Combine(parent, name));
        if (Path.IsPathRooted(name) || !absolute.StartsWith(Path.TrimEndingDirectorySeparator(Path.GetFullPath(parent))
            + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Invalid path in the package.");
        return absolute;
    }

    public InstallationState? Read() => File.Exists(StatePath)
        ? JsonSerializer.Deserialize<InstallationState>(File.ReadAllText(StatePath)) ?? throw new InvalidDataException("Missing active installation.")
        : null;

    private static void Save(string path, object value)
    {
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        using (var f = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
        {
            JsonSerializer.Serialize(f, value, Json); f.Flush(true);
        }
        File.Move(temp, path, true);
    }

    // The requested backend, or the one the player chose before, as long as this release has it.
    public string Choice(string? requested) =>
        requested ?? (Read()?.Choice is { } kept && Catalog.Engines.Contains(kept) ? kept : "auto");

    public async Task<Slot> InstallBestAsync(string? requested, IReadOnlyList<Adapter> devices, Version? cuda,
        string host,string? import,bool offline,IProgress<string>? progress,CancellationToken token)
    {
        string choice = Choice(requested);
        var selected = Catalog.Select(choice,devices,cuda);
        // A backend the player names now is the only one. One from an earlier choice gives way when it no longer starts, or a
        // new graphics card would keep the game from starting.
        var candidates = (requested is null or "auto") && selected!="cpu" ? new[]{selected,"vulkan","cpu"}.Distinct().ToArray() : [selected];
        for (int i=0;i<candidates.Length;i++)
        {
            try { return await InstallAsync(candidates[i],devices,host,import,offline,progress,token,choice=="auto" ? null : choice); }
            catch (BackendUnavailable e) when (i+1<candidates.Length)
            { progress?.Report(e.Message + " Trying the next backend: " + candidates[i+1]); }
        }
        throw new InvalidOperationException();
    }

    // The slot of another release counts as complete when it has a host, a runtime and the weights it was installed with.
    private static async Task<bool> ValidSlotAsync(string dir, string? key, CancellationToken token, Asset[]? expectedAssets = null, Dictionary<string,string>? expectedHost = null)
    {
        try
        {
            var receiptPath = Path.Combine(dir,"receipt.json");
            if (!File.Exists(receiptPath) || new FileInfo(receiptPath).Length > 4 * 1024 * 1024) return false;
            var receipt = JsonSerializer.Deserialize<Receipt>(await File.ReadAllBytesAsync(receiptPath,token));
            if (receipt?.Files is not { Length: > 0 and <= 8192 } || string.IsNullOrWhiteSpace(receipt.Key) || (key != null && key != receipt.Key)) return false;
            var files = new Dictionary<string,FileStamp>(StringComparer.OrdinalIgnoreCase);
            foreach (var file in receipt.Files)
            {
                if (file == null || string.IsNullOrWhiteSpace(file.Name) || file.Bytes < 0 ||
                    file.Sha256 is not {Length:64} || !file.Sha256.All(char.IsAsciiHexDigit)) return false;
                if (!files.TryAdd(Child(dir,file.Name),file)) return false;
            }
            bool legacy = files.ContainsKey(Path.Combine(dir,"EnemyDirector.Host.exe"));
            var managed = ManagedApplication.Files(ManagedApplication.Host);
            if (legacy && (expectedHost != null || managed.Any(name=>files.ContainsKey(Path.Combine(dir,name))))) return false;
            if (!legacy && managed.Any(name=>!files.TryGetValue(Path.Combine(dir,name),out var stamp) ||
                (expectedHost != null && stamp.Sha256 != expectedHost[name]))) return false;
            if (!files.ContainsKey(Path.Combine(dir,"runtime","llama-server.exe")) ||
                !files.ContainsKey(Path.Combine(dir,"runtime.sha256"))) return false;
            string weights = Path.Combine(dir,"weights") + Path.DirectorySeparatorChar;
            if (!files.Keys.Any(path=>path.StartsWith(weights,StringComparison.OrdinalIgnoreCase) && IsWeights(path))) return false;
            foreach (var asset in expectedAssets ?? [])
                if (IsWeights(asset.Name) && (!files.TryGetValue(Path.Combine(weights,asset.Name),out var model) ||
                    model.Sha256 != asset.Sha256 || model.Bytes != asset.Size)) return false;
            foreach (var path in Directory.EnumerateFiles(dir,"*",SearchOption.AllDirectories))
                if (!path.Equals(receiptPath,StringComparison.OrdinalIgnoreCase) && !files.ContainsKey(path)) return false;
            foreach (var (path, stamp) in files)
            {
                token.ThrowIfCancellationRequested();
                if (!File.Exists(path) || new FileInfo(path).Length != stamp.Bytes ||
                    !string.Equals(await ArtifactCache.HashAsync(path,token),stamp.Sha256,StringComparison.OrdinalIgnoreCase)) return false;
            }
            return true;
        }
        catch (Exception ex) when (ex is JsonException or InvalidDataException or ArgumentException or IOException or UnauthorizedAccessException)
        { return false; }
    }

    private static bool IsWeights(string name) => name.EndsWith(".gguf",StringComparison.OrdinalIgnoreCase);

    // A host writes this marker only after the game opened the installed slot
    // and its pinned model returned valid warm choices.
    private string Marker(string bundle)
    {
        string absolute = Path.TrimEndingDirectorySeparator(bundle).ToUpperInvariant();
        string id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(absolute)));
        return Path.Combine(Data,"validated-slots",id+".ok");
    }
    private bool Confirmed(Slot slot)
    {
        string marker = Marker(Child(Root,slot.Directory));
        return File.Exists(marker) && new FileInfo(marker).Length <= 16 && File.ReadAllText(marker).Trim() == "v1";
    }
    // The bundle before the previous one goes once the active one has worked, and a slot with a fault can still go back.
    private void RemoveLeftovers(InstallationState state)
    {
        Leftovers.Try(()=> { if (Confirmed(state.Current)) new Leftovers(Root,state,Marker).Remove(); });
    }
    private async Task<Slot?> PreviousForUpdate(InstallationState? state,CancellationToken token)
    {
        if (state == null) return null;
        var choices = new[]{state.Current,state.Previous}.OfType<Slot>().Distinct().OrderByDescending(Confirmed);
        foreach (var choice in choices)
            if (await ValidSlotAsync(Child(Root,choice.Directory),null,token)) return choice;
        return null;
    }

    public async Task<Slot> InstallAsync(string backend, IReadOnlyList<Adapter> adapters, string host,
        string? import, bool offline, IProgress<string>? progress, CancellationToken token, string? choice = null)
    {
        using var fileLock = Lock();
        var hostFiles = ManagedApplication.Files(ManagedApplication.Host);
        if (Path.GetFileName(host) != hostFiles[0]) throw new InvalidDataException("Use EnemyDirector.Host.dll from the extracted Windows package.");
        var source = Path.GetDirectoryName(Path.GetFullPath(host))!;
        var pins = ManagedApplication.HostPins();
        foreach (var name in hostFiles)
        {
            string path=Path.Combine(source,name);
            if (!File.Exists(path) || await ArtifactCache.HashAsync(path, token) != pins[name])
                throw new InvalidDataException($"The host file {name} is missing or its checksum does not match setup. Extract the complete host ZIP again.");
        }
        var state = Read();
        var assets = Catalog.Files(backend);
        var hostKey = string.Join("+", hostFiles.Select(name=>pins[name]));
        var key = $"{Catalog.Build}-{backend}-{hostKey}-{string.Join("+", assets.Select(a=>a.Sha256))}";
        if (state != null)
        {
            string current = Child(Root,state.Current.Directory);
            if (await ValidSlotAsync(current, key, token, assets, pins))
            {
                string device = await Hardware.VerifyRuntimeAsync(Path.Combine(current,"runtime","llama-server.exe"), backend, adapters, token);
                var verified = state.Current with { Device = device, Backend = backend };
                if (verified != state.Current || state.RolledBack || state.Choice != choice)
                    Save(StatePath,state with { Current = verified, RolledBack = false, Choice = choice });
                RefreshOwnedShortcuts();
                RemoveLeftovers(state);
                progress?.Report("Verified all installed files. The local installation is up to date.");
                return verified;
            }
        }
        if (Hardware.CppRuntimeFault(Environment.SystemDirectory) is { } fault) throw fault;
        using var http = new HttpClient { Timeout=TimeSpan.FromMinutes(25) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd($"FactorioEnemyDirector/{typeof(Installation).Assembly.GetName().Version!.ToString(3)}");
        var cache = new ArtifactCache(Blobs, http);
        // The weights are in the bundles too, so an empty download cache does not fetch them again.
        IEnumerable<string> Installed(Asset asset) => IsWeights(asset.Name)
            ? new[]{state?.Current,state?.Previous}.OfType<Slot>().Select(s=>Path.Combine(Child(Root,s.Directory),"weights",asset.Name)) : [];
        RequireSpace(assets.Sum(asset=>MissingBytes(asset,Installed(asset))));
        var bundles = Path.Combine(Root,"bundles");
        Directory.CreateDirectory(bundles);
        var id = Guid.NewGuid().ToString("N");
        // As long as the final name, so that a path which is too long for the runtime shows before the bundle is activated.
        var bundle = $"{Catalog.Build}-{backend}-{id}";
        var stage = Path.Combine(bundles, ".stage".PadRight(bundle.Length-id.Length,'-') + id);
        Directory.CreateDirectory(stage);
        try
        {
            var weights = Directory.CreateDirectory(Path.Combine(stage, "weights")).FullName;
            var runtime = Directory.CreateDirectory(Path.Combine(stage, "runtime")).FullName;
            List<(Asset Asset,string File)> downloads = [];
            foreach (var asset in assets)
            {
                token.ThrowIfCancellationRequested();
                downloads.Add((asset,await cache.EnsureAsync(asset, import, offline, progress, token, Installed(asset))));
            }
            RequireSpace(downloads.Where(d=>!IsWeights(d.Asset.Name)).Sum(d=>PackedBytes(d.File,d.Asset.Sha256)));
            foreach (var (asset,file) in downloads)
            {
                if (IsWeights(asset.Name))
                {
                    if (!NativeFiles.TryLink(Path.Combine(weights,asset.Name), file))
                        File.Copy(file, Path.Combine(weights,asset.Name));
                }
                else
                {
                    progress?.Report("Checking runtime components in " + asset.Name);
                    await MaterializeAsync(file, asset.Sha256, runtime, token);
                }
            }
            foreach (var name in hostFiles)
            {
                var destination = Path.Combine(stage,name);
                File.Copy(Path.Combine(source,name), destination);
                if (await ArtifactCache.HashAsync(destination,token) != pins[name])
                    throw new InvalidDataException($"{name} changed while staging the installation.");
            }
            var exe = Path.Combine(runtime, "llama-server.exe");
            var device = await Hardware.VerifyRuntimeAsync(exe,backend,adapters,token);
            await File.WriteAllTextAsync(Path.Combine(stage,"runtime.sha256"),await ArtifactCache.HashAsync(exe,token),token);
            List<FileStamp> files = [];
            foreach (string path in Directory.EnumerateFiles(stage, "*", SearchOption.AllDirectories))
                files.Add(new(Path.GetRelativePath(stage,path), await ArtifactCache.HashAsync(path,token),new FileInfo(path).Length));
            Save(Path.Combine(stage,"receipt.json"), new Receipt(key, files.ToArray()));
            var previous = await PreviousForUpdate(state,token);
            var relative = Path.Combine("bundles", bundle);
            // A running host keeps the models from its old slot resident.
            // Finish verifying the replacement before releasing that process.
            if (state != null) StopHost();
            Directory.Move(stage, Child(Root, relative));
            var slot = new Slot(relative,backend,device);
            Directory.CreateDirectory(Data);
            Save(StatePath, new InstallationState(slot, previous, Choice:choice));
            RefreshOwnedShortcuts();
            return slot;
        }
        finally { if (Directory.Exists(stage)) Directory.Delete(stage, true); }
    }

    internal const long SpaceReserve = 64L << 20;
    private void RequireSpace(long bytes)
    {
        long free = NativeFiles.FreeBytes(Root);
        if (bytes == 0 || free >= bytes + SpaceReserve) return;
        throw new IOException($"Setup needs {(bytes+SpaceReserve)/1e9:F1} GB of free space on {Path.GetPathRoot(Root)} and found {free/1e9:F1} GB. " +
            "The installed host stays as it is. Make room and run setup again. It continues with the files it already has.");
    }

    private long MissingBytes(Asset asset, IEnumerable<string> installed)
    {
        static long Size(string path) => File.Exists(path) ? new FileInfo(path).Length : 0;
        string cached = Path.Combine(Blobs,asset.Sha256);
        return installed.Prepend(cached).Any(path=>Size(path)==asset.Size) ? 0 : Math.Max(0,asset.Size-Size(cached+".part"));
    }

    private long PackedBytes(string archive, string digest)
    {
        string unpacked = Path.Combine(Root,"expanded",digest,"files");
        using var zip = ZipFile.OpenRead(archive);
        return zip.Entries.Where(entry=>!File.Exists(Child(unpacked,entry.FullName))).Sum(entry=>entry.Length);
    }

    private async Task MaterializeAsync(string file, string digest, string dest, CancellationToken token)
    {
        var unpack = Directory.CreateDirectory(Path.Combine(Root,"expanded",digest)).FullName;
        var journal = Path.Combine(unpack,"committed-files.json");
        Dictionary<string,FileStamp> committed = new(StringComparer.OrdinalIgnoreCase);
        if (File.Exists(journal))
        {
            try { committed = JsonSerializer.Deserialize<Dictionary<string,FileStamp>>(File.ReadAllText(journal)) ?? committed; }
            catch (JsonException) { /* The pinned archive can reconstruct this cache. */ }
        }
        using var zip = ZipFile.OpenRead(file);
        foreach (var entry in zip.Entries)
        {
            token.ThrowIfCancellationRequested();
            var path = Child(dest, entry.FullName);
            if (entry.Name.Length == 0) { Directory.CreateDirectory(path); continue; }
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var stored = Child(Path.Combine(unpack,"files"),entry.FullName);
            Directory.CreateDirectory(Path.GetDirectoryName(stored)!);
            var valid = committed.TryGetValue(entry.FullName,out var stamp) && stamp != null && stamp.Bytes==entry.Length &&
                        File.Exists(stored) && new FileInfo(stored).Length==entry.Length &&
                        await ArtifactCache.HashAsync(stored,token)==stamp.Sha256;
            if (!valid)
            {
                var tmp=stored+".part";
                await using (var input=entry.Open())
                await using (var output=new FileStream(tmp,FileMode.Create,FileAccess.Write,FileShare.None))
                {
                    await input.CopyToAsync(output,token); output.Flush(true);
                }
                if (new FileInfo(tmp).Length != entry.Length) throw new InvalidDataException("Could not extract the complete file.");
                File.Move(tmp,stored,true);
                committed[entry.FullName] = new(entry.FullName,await ArtifactCache.HashAsync(stored,token),entry.Length);
                Save(journal,committed);
            }
            if (!NativeFiles.TryLink(path,stored)) File.Copy(stored,path);
        }
    }

    public async Task<Slot> RollbackAsync(CancellationToken token)
    {
        using var fileLock = Lock();
        var state = Read() ?? throw new IOException("No package has been activated yet.");
        if (state.Previous is not { } previous || !await ValidSlotAsync(Child(Root,previous.Directory), null, token))
            throw new IOException("No verified previous package is available.");
        Save(StatePath, state with { Current = state.Previous, Previous = state.Current, RolledBack = true });
        return state.Previous;
    }

    public async Task<bool> VerifiedRollbackAsync(CancellationToken token)
    {
        var state=Read();
        return state is { RolledBack:true } && await ValidSlotAsync(Child(Root,state.Current.Directory),null,token);
    }

    public bool StopHost() => EnemyDirector.Shared.HostControl.RequestStop(Data);

    // Hosts released before the product rename read only legacy Credential Manager targets. Later
    // host builds declare the product prefix as assembly metadata; a slot without it predates it.
    const string CredentialPrefixKey = "EnemyDirector.CredentialPrefix", ProductCredentialPrefix = "AI Enemy Director";
    internal bool KeptHostsAcceptProductCredentials() =>
        Read() is { } state && new[]{state.Current,state.Previous}.OfType<Slot>().All(slot=>AcceptsProductCredentials(Child(Root,slot.Directory)));
    internal static bool AcceptsProductCredentials(string dir)
    {
        try
        {
            using var stream = File.OpenRead(Path.Combine(dir, ManagedApplication.Host + ".dll"));
            using var image = new PEReader(stream);
            if (!image.HasMetadata) return false;
            var reader = image.GetMetadataReader();
            if (!reader.IsAssembly) return false;
            foreach (var handle in reader.GetAssemblyDefinition().GetCustomAttributes())
            {
                var attribute = reader.GetCustomAttribute(handle);
                if (attribute.Constructor.Kind != HandleKind.MemberReference) continue;
                var constructor = reader.GetMemberReference((MemberReferenceHandle)attribute.Constructor);
                if (constructor.Parent.Kind != HandleKind.TypeReference) continue;
                var type = reader.GetTypeReference((TypeReferenceHandle)constructor.Parent);
                if (!reader.StringComparer.Equals(type.Name, "AssemblyMetadataAttribute") || !reader.StringComparer.Equals(type.Namespace, "System.Reflection")) continue;
                var value = reader.GetBlobReader(attribute.Value);
                if (value.ReadUInt16() == 1 && value.ReadSerializedString() == CredentialPrefixKey && value.ReadSerializedString() == ProductCredentialPrefix) return true;
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or BadImageFormatException or InvalidOperationException) { }
        return false;
    }

    internal sealed record LaunchMode(bool LegacyRcon,int Port,string? LegacySeries=null,string? ModDirectory=null);

    private string PreferencePath => Path.Combine(Root,"host-preference.json");
    private LaunchMode? ReadMode(string path) => File.Exists(path)
        ? JsonSerializer.Deserialize<LaunchMode>(File.ReadAllText(path)) : null;
    internal LaunchMode? PreferredLaunch() => ReadMode(PreferencePath) ?? ReadMode(Path.Combine(Root,"host-start.json"));
    internal string? SelectedModDirectory() => PreferredLaunch()?.ModDirectory;

    internal void RememberLaunch(bool legacyRcon, int port, string series, string mods)
    {
        using var setupLock = Lock();
        var selection = new LaunchMode(legacyRcon,port,legacyRcon ? series : null,Path.GetFullPath(mods));
        if (ReadMode(PreferencePath) != selection) Save(PreferencePath,selection);
    }

    // Rollbacks can select a user's verified, pre-0.3.5 single-file slot.
    // Re-check only the application files on launch. Full model checks belong to install and repair.
    internal static ProcessStartInfo SlotProcess(string dir, out string entry)
    {
        var receiptPath=Path.Combine(dir,"receipt.json");
        if (!File.Exists(receiptPath) || new FileInfo(receiptPath).Length > 4 * 1024 * 1024)
            throw new InvalidDataException("Invalid host receipt. Run setup to repair this installation.");
        var receipt=JsonSerializer.Deserialize<Receipt>(File.ReadAllText(receiptPath));
        if (receipt?.Files is not { Length: >0 and <=8192 }) throw new InvalidDataException("Invalid host receipt.");
        var files=receipt.Files.ToDictionary(f=>f.Name,StringComparer.OrdinalIgnoreCase);
        var managed=ManagedApplication.Files(ManagedApplication.Host);
        bool legacy=files.ContainsKey("EnemyDirector.Host.exe");
        if (legacy && managed.Any(name=>files.ContainsKey(name) || File.Exists(Path.Combine(dir,name))))
            throw new InvalidDataException("Mixed host formats. Run setup to repair this installation.");
        var names=legacy ? new[]{"EnemyDirector.Host.exe"} : managed;
        foreach (var name in names)
        {
            string path=Path.Combine(dir,name);
            if (!files.TryGetValue(name,out var stamp) || !File.Exists(path) || new FileInfo(path).Length!=stamp.Bytes ||
                ManagedApplication.Digest(path)!=stamp.Sha256)
                throw new InvalidDataException($"Unverified host file {name}. Run setup to repair this installation.");
        }
        entry=Path.Combine(dir,names[0]);
        return legacy ? new ProcessStartInfo(entry) : ManagedApplication.Launch(entry);
    }

    public GameLaunch StartHost(bool? legacyRcon=null,int? hostPort=null,string? series=null,string? modDirectory=null,Action? beforeLaunch=null)
    {
        using var setupLock = Lock();
        string modeFile = Path.Combine(Root,"host-start.json");
        var previous = ReadMode(modeFile);
        var preferred = ReadMode(PreferencePath) ?? previous;
        // Older installations were shipped on 2.0 before the launcher stored a preference.
        bool requiresRcon=legacyRcon ?? preferred?.LegacyRcon ?? true;
        var mode = new LaunchMode(requiresRcon,hostPort ?? preferred?.Port ?? 61344,
            requiresRcon ? series ?? preferred?.LegacySeries ?? "2.0" : null,
            modDirectory==null ? preferred?.ModDirectory : Path.GetFullPath(modDirectory));
        var state = Read() ?? throw new IOException("Run setup to install the model host first.");
        var slot = state.Current;
        string dir = Child(Root, slot.Directory);
        var info = SlotProcess(dir,out var entry);
        var local = mode.LegacyRcon ? LocalGameLink.Prepare(Root,series:mode.LegacySeries!) : null;
        var game = new GameLaunch(local?.Config,mode.ModDirectory);
        if (previous != null && previous with {ModDirectory=mode.ModDirectory} == mode &&
            EnemyDirector.Shared.HostControl.IsRunning(Data, entry))
        {
            if (previous!=mode) Save(modeFile,mode);
            if (preferred!=mode) Save(PreferencePath,mode);
            RemoveLeftovers(state);
            return game;
        }
        StopHost(); // Switch only this installation's previous background host.
        beforeLaunch?.Invoke(); // The host reads its profiles once, so prepare them while none is running.
        info.UseShellExecute=false;
        info.CreateNoWindow=true;
        info.WorkingDirectory=dir;
        foreach (var arg in new[]{"--assets",dir,"--data",Data,"--device",slot.Device,"--port",mode.Port.ToString()}) info.ArgumentList.Add(arg);
        // The host of such a slot starts two models without this.
        if (slot.ModelMode=="compact") { info.ArgumentList.Add("--model-mode"); info.ArgumentList.Add("compact"); }
        if (local!=null) foreach (var arg in new[]{"--legacy-rcon-port",LocalGameLink.Port.ToString(),"--legacy-rcon-password-file",local.KeyFile})
            info.ArgumentList.Add(arg);
        using var started = Process.Start(info) ?? throw new IOException("Could not start the model host.");
        if (started.WaitForExit(700) && !EnemyDirector.Shared.HostControl.IsRunning(Data, entry))
            throw new IOException($"The model host exited with code {started.ExitCode}. See data/host.log for details.");
        Save(modeFile,mode);
        if (preferred!=mode) Save(PreferencePath,mode);
        RemoveLeftovers(state);
        return game;
    }

    public void Shortcut(bool autostart)
    {
        using var setupLock=Lock();
        UpdateShortcut(autostart,existingOnly:false);
    }

    private void RefreshOwnedShortcuts()
    {
        UpdateShortcut(false,existingOnly:true);
        UpdateShortcut(true,existingOnly:true);
    }

    private void UpdateShortcut(bool autostart,bool existingOnly)
    {
        var location=Environment.GetFolderPath(autostart ? Environment.SpecialFolder.Startup : Environment.SpecialFolder.DesktopDirectory);
        if (string.IsNullOrEmpty(location))
        {
            if (existingOnly) return;
            throw new IOException("Windows could not locate the requested shortcut folder.");
        }
        UpdateShortcutAt(autostart,existingOnly,location,AppContext.BaseDirectory);
    }

    internal void UpdateShortcutAt(bool autostart,bool existingOnly,string location,string source)
    {
        var name=autostart ? "Enemy Director model host.lnk" : "Factorio with Enemy Director.lnk";
        var shortcut=Path.Combine(location,name);
        var legacy=Path.Combine(location,autostart ? "Gegner-KI Modellhost.lnk" : "Factorio mit Gegner-KI.lnk");
        if (existingOnly && !File.Exists(shortcut) && !File.Exists(legacy)) return;
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell",true)!)!;
        var targets=new[]{shortcut,legacy}.Where(path=>File.Exists(path) &&
            string.Equals((string)shell.CreateShortcut(path).WorkingDirectory,Root,StringComparison.OrdinalIgnoreCase)).ToList();
        if (targets.Count==0)
        {
            if (existingOnly) return;
            if (File.Exists(shortcut)) throw new IOException("Another installation already owns the requested shortcut.");
            targets.Add(shortcut);
        }
        string launcher=ManagedApplication.CopySetup(source,Path.Combine(Root,"tools"));
        string dotnet=ManagedApplication.Dotnet();
        string quotedRoot="\""+Root+new string('\\',Root.Length-Root.TrimEnd('\\').Length)+"\"";
        string arguments="\""+launcher+"\" "+(autostart ? "--start-host" : "--play")+" --root "+quotedRoot;
        foreach (string path in targets)
        {
            dynamic link=shell.CreateShortcut(path);
            if (File.Exists(path) && string.Equals((string)link.TargetPath,dotnet,StringComparison.OrdinalIgnoreCase) &&
                (string)link.Arguments==arguments) continue;
            link.TargetPath=dotnet;
            link.Arguments=arguments;
            link.WorkingDirectory=Root;
            link.Description="Factorio with AI Enemy Director";
            link.WindowStyle=7;
            link.Save();
        }
    }

    internal static ProcessStartInfo SteamStart(string steam, string? modDirectory,string? config=null)
    {
        var info = new ProcessStartInfo(steam) { UseShellExecute=false };
        foreach (var arg in new[]{"-applaunch","427520","--enable-lua-udp","61345"}) info.ArgumentList.Add(arg);
        if (modDirectory != null) {
            info.ArgumentList.Add("--mod-directory");
            info.ArgumentList.Add(Path.GetFullPath(modDirectory));
        }
        if (config!=null) { info.ArgumentList.Add("--config"); info.ArgumentList.Add(config); }
        return info;
    }

    public static void LaunchSteam(string? modDirectory=null,string? config=null)
    {
        var dir = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam","SteamPath",null) as string;
        if (dir == null || !File.Exists(Path.Combine(dir,"steam.exe"))) throw new IOException("Could not find Steam. Open Steam once, then run Start.cmd again.");
        Process.Start(SteamStart(Path.Combine(dir,"steam.exe"),modDirectory,config))?.Dispose();
    }
}
