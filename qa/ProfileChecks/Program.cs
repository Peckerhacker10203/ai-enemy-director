using System.Text.Json;
using EnemyDirector.Setup;
using EnemyDirector.Brain;

internal sealed class FakeVault : IProfileVault
{
    public readonly Dictionary<string,string> Secrets = new(StringComparer.OrdinalIgnoreCase);
    public bool FailWrites;
    public Func<string,bool> CorruptRead = _ => false, FailWrite = _ => false, FailRemove = _ => false;
    public int Changes;
    public Action<string> BeforeWrite = _ => { };
    public string? Read(string target) =>
        !Secrets.TryGetValue(target,out var secret) ? null : CorruptRead(target) ? secret+"-altered" : secret;
    public void Write(string target,string secret)
    {
        BeforeWrite(target);
        if (FailWrites || FailWrite(target)) throw new IOException("Fixture vault refuses the write.");
        Secrets.Add(target,secret);
        Changes++;
    }
    public void Remove(string target)
    {
        if (FailRemove(target)) throw new IOException("Fixture vault refuses the removal.");
        if (Secrets.Remove(target)) Changes++;
    }
}
static class Program
{
    static void Check(bool actual, string message) { if (!actual) throw new Exception(message); }
    static void Refuses(Action action)
    {
        try { action(); } catch (Exception ex) when (ex is InvalidDataException or IOException or UnauthorizedAccessException or ArgumentException) { return; }
        throw new Exception("Expected rejected edit");
    }
    static void Main()
    {
        string dir = Directory.CreateTempSubdirectory("profile-checks-").FullName;
        try
        {
            string path = Path.Combine(dir,"profiles.json");
            string malformed = "broken";
            File.WriteAllText(path,malformed);
            Refuses(() => ProfileFile.Open(dir));
            Check(File.ReadAllText(path) == malformed, "malformed file unchanged");
            File.WriteAllText(path,"[{\"id\":\"legacy\",\"unknownField\":42}]");
            var vault = new FakeVault();
            var editor = ProfileFile.Open(dir);
            var competing = ProfileFile.Open(dir);
            var draft = new ProfileDraft("one","http://10.0.0.42:8080/v1","fixture",4096,7,false);
            foreach (var invalid in new[]{"ftp://endpoint.invalid/v1","http://user:pass@endpoint.invalid/v1",
                "http://endpoint.invalid/v1?key=example","http://endpoint.invalid/v1#part"})
                Refuses(() => editor.Save(draft with { BaseUrl = invalid }, null, VaultChange.Keep,"",vault));
            Refuses(() => editor.Save(draft with { Model = "" }, null, VaultChange.Keep,"",vault));
            Refuses(() => editor.Save(draft with { TimeoutSeconds = 0 }, null, VaultChange.Keep,"",vault));
            Refuses(() => editor.Save(draft with { ContextTokens = 10 }, null, VaultChange.Keep,"",vault));
            string token = new string('x',64);
            editor.Save(draft, null, VaultChange.Replace,token,vault);
            string firstTarget = vault.Secrets.Keys.Single();
            Check(firstTarget.StartsWith("AI Enemy Director/one/",StringComparison.Ordinal), "new keys use the product credential prefix");
            string written = File.ReadAllText(path);
            Check(vault.Secrets[firstTarget]==token && !written.Contains(token) && written.Contains("unknownField"),
                "preserve legacy record and keep the HTTP credential in the vault");
            var stored = Profile.Load(dir)["one"];
            Check(stored.Endpoint.AbsoluteUri=="http://10.0.0.42:8080/v1/chat/completions" &&
                stored.Credential==firstTarget, "local network HTTP profile can be reloaded by the host");
            Refuses(() => competing.Save(draft with { Id = "two" }, null, VaultChange.Keep, "",vault));
            Refuses(() => editor.Save(draft, null, VaultChange.Keep, "",vault));
            var changed = draft with { BaseUrl = "https://new-endpoint.invalid/v1" };
            Refuses(() => editor.Save(changed,"one",VaultChange.Keep,"",vault));
            editor.Save(changed,"one",VaultChange.Replace,"another-fixture-only-token",vault);
            Check(vault.Secrets.Count == 1 && !vault.Secrets.ContainsKey(firstTarget), "rotate scoped credential on explicit replacement");
            using var brain = new BrainService(dir);
            Check(brain.Profiles.SequenceEqual(["one"]), "host accepts generated profile");
            editor.Save(changed,"one",VaultChange.Remove,"",vault);
            Check(vault.Secrets.Count == 0 && !File.ReadAllText(path).Contains("credentialTarget"), "remove credential");
            editor.Delete("one",vault);
            Check(JsonDocument.Parse(File.ReadAllText(path)).RootElement.GetArrayLength() == 1, "delete only selected record");
            LegacyCredentials(dir);
            LegacyMigration(dir);
            SharedVault(dir);
            RefusedRemoval(dir);
            Console.WriteLine("Profile checks passed (malformed input, concurrent edit, validation, credential rotation/removal, legacy credential targets, journaled migration, shared vault, refused removal, host compatibility).");
        }
        finally { Directory.Delete(dir,true); }
    }
    // Releases before the product rename saved keys under the code-name prefix. profiles.json
    // keeps the full target, so the host and the editor accept those keys until setup migrates them.
    static void LegacyCredentials(string dir)
    {
        string path = Path.Combine(dir,"profiles.json");
        string legacyTarget = $"GegnerKI/saved/{Guid.NewGuid():N}";
        string legacySecret = "legacy-fixture-only-token";
        File.WriteAllText(path,JsonSerializer.Serialize(new object[]{ new Dictionary<string,object>{ ["id"]="saved",
            ["baseUrl"]="https://endpoint.invalid/v1", ["model"]="fixture", ["credentialTarget"]=legacyTarget } }));
        var vault = new FakeVault();
        vault.Secrets.Add(legacyTarget,legacySecret);
        Check(Profile.Load(dir)["saved"].Credential==legacyTarget, "host resolves a key saved under the legacy prefix");
        using (var brain = new BrainService(dir)) Check(brain.Profiles.SequenceEqual(["saved"]), "host accepts a legacy-prefix profile");
        foreach (var foreign in new[]{ $"GegnerKI/other/{Guid.NewGuid():N}", $"AI Enemy Director/other/{Guid.NewGuid():N}",
            $"Other/saved/{Guid.NewGuid():N}", "GegnerKI/saved/not-a-guid", "AI Enemy Director/saved/" })
            Check(!Profile.OwnsCredential("saved",foreign), "profiles cannot reference credentials outside their own scope");
        var editor = ProfileFile.Open(dir);
        var draft = new ProfileDraft("saved","https://endpoint.invalid/v1","fixture-two",4096,7,false);
        editor.Save(draft,"saved",VaultChange.Keep,"",vault);
        Check(Profile.Load(dir)["saved"].Credential==legacyTarget && vault.Secrets.Count==1 && vault.Secrets[legacyTarget]==legacySecret,
            "editing a legacy profile keeps its saved key untouched");
        string before = File.ReadAllText(path);
        vault.FailWrites = true;
        Refuses(() => editor.Save(draft,"saved",VaultChange.Replace,"replacement-fixture-only-token",vault));
        Check(File.ReadAllText(path)==before && vault.Secrets.Count==1 && vault.Secrets[legacyTarget]==legacySecret,
            "a failed key write loses neither the profile nor the legacy key");
        vault.FailWrites = false;
        editor.Save(draft,"saved",VaultChange.Replace,"replacement-fixture-only-token",vault);
        string replaced = vault.Secrets.Keys.Single();
        Check(replaced.StartsWith("AI Enemy Director/saved/",StringComparison.Ordinal) && vault.Secrets[replaced]=="replacement-fixture-only-token" &&
            Profile.Load(dir)["saved"].Credential==replaced, "replacing a legacy key moves it to the product prefix and removes the old entry");
    }
    static string Canonical(string path) => JsonSerializer.Serialize(JsonDocument.Parse(File.ReadAllText(path)).RootElement);
    static Dictionary<string,object> Row(string id,string? target,string url="https://endpoint.invalid/v1")
    {
        var row = new Dictionary<string,object>{ ["id"]=id, ["baseUrl"]=url, ["model"]="fixture" };
        if (target != null) row["credentialTarget"]=target;
        return row;
    }
    const string Legacy = "GegnerKI", Current = "AI Enemy Director";
    static string Target(string prefix,string id) => $"{prefix}/{id}/{Guid.NewGuid():N}";
    // The deletion of a legacy key waits until profiles.json has been unchanged for a minute.
    static void Settle(string dir) => File.SetLastWriteTimeUtc(Path.Combine(dir,"profiles.json"),DateTime.UtcNow.AddMinutes(-2));
    static string Journal(string dir) => Path.Combine(dir,"credential-migration.json");
    static void WriteJournal(string dir,params (string Id,string Legacy,string Target)[] entries) =>
        File.WriteAllText(Journal(dir),JsonSerializer.Serialize(entries.Select(e => new { id=e.Id, legacy=e.Legacy, target=e.Target })));
    static int Start(string dir,FakeVault vault) { Settle(dir); return ProfileFile.MigrateLegacyCredentials(dir,vault); }

    // Setup copies keys saved under the legacy prefix before each host launch. It journals every
    // target it creates and removes only journaled targets once profiles.json no longer uses them.
    static void LegacyMigration(string root)
    {
        string dir = Directory.CreateDirectory(Path.Combine(root,"migration")).FullName;
        string path = Path.Combine(dir,"profiles.json");
        string savedOld = Target(Legacy,"saved"), secondOld = Target(Legacy,"second"), currentKey = Target(Current,"current");
        string spare = Target(Legacy,"second"), stray = Target(Current,"saved"), foreign = "Other/saved/fixture";
        var savedRow = Row("saved",savedOld);
        savedRow["vision"]=true;
        File.WriteAllText(path,JsonSerializer.Serialize(new object[]{ savedRow, Row("second",secondOld), Row("current",currentKey,"https://other.invalid/v1"),
            new Dictionary<string,object>{ ["id"]="unrecognized", ["unknownField"]=42 } }));
        var original = new Dictionary<string,string>{ [savedOld]="saved-fixture-only-token", [secondOld]="second-fixture-only-token",
            [currentKey]="current-fixture-only-token", [spare]="spare-fixture-only-token", [stray]="stray-fixture-only-token",
            [foreign]="foreign-fixture-only-token" };
        var vault = new FakeVault();
        foreach (var pair in original) vault.Secrets.Add(pair.Key,pair.Value);
        vault.BeforeWrite = target => Check(File.Exists(Journal(dir)) && File.ReadAllText(Journal(dir)).Contains(target),
            "every new key is journaled before it is written");
        string before = Canonical(path);
        bool Kept(string target) => vault.Secrets.TryGetValue(target,out var v) && v==original[target];
        void Intact(string step) => Check(Canonical(path)==before && vault.Secrets.Count==original.Count && original.Keys.All(Kept) &&
            !File.Exists(Journal(dir)) && Profile.Load(dir)["saved"].Credential==savedOld, $"a migration failure at {step} leaves the profiles and every key intact");

        var records = new List<(string Operation,string Result,Exception? Failure)>();
        void Record(string operation,string result,Exception? failure) => records.Add((operation,result,failure));
        ProfileFile.MigrateOnStart(dir,vault,() => false,Record);
        Settle(dir);
        ProfileFile.MigrateOnStart(dir,vault,() => false,Record);
        Intact("a kept pre-rename host (no migration, no deletion)");
        Check(records.Count==0 && vault.Changes==0, "a kept pre-rename host suppresses the migration entirely");

        vault.FailWrites = true;
        Refuses(() => Start(dir,vault));
        Intact("the new key write");
        vault.FailWrites = false;
        vault.CorruptRead = target => target.StartsWith(Current,StringComparison.Ordinal);
        Refuses(() => Start(dir,vault));
        Intact("the read-back check");
        vault.CorruptRead = _ => false;
        File.SetAttributes(path,FileAttributes.ReadOnly);
        try { Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault)); }
        finally { File.SetAttributes(path,FileAttributes.Normal); }
        Intact("the profile commit");
        using (new FileStream(path+".lock",FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None))
            Refuses(() => Start(dir,vault));
        Intact("a profile lock held by another process");
        vault.Secrets.Remove(savedOld);
        vault.Secrets.Remove(secondOld);
        Check(Start(dir,vault)==0 && Canonical(path)==before && !File.Exists(Journal(dir)), "unreadable legacy keys are left for the next start");
        vault.Secrets.Add(savedOld,original[savedOld]);
        vault.Secrets.Add(secondOld,original[secondOld]);

        var stale = ProfileFile.Open(dir);
        vault.FailWrite = target => target.StartsWith(Current+"/second/",StringComparison.Ordinal);
        Refuses(() => Start(dir,vault));
        vault.FailWrite = _ => false;
        var loaded = Profile.Load(dir);
        string savedNew = loaded["saved"].Credential!;
        Check(savedNew.StartsWith(Current+"/saved/",StringComparison.Ordinal) && vault.Secrets[savedNew]==original[savedOld] && Kept(savedOld) &&
            loaded["second"].Credential==secondOld && Kept(secondOld) && vault.Secrets.Count==original.Count+1 &&
            File.ReadAllText(Journal(dir)).Contains(savedNew) && !File.ReadAllText(Journal(dir)).Contains("/second/"),
            "when the second legacy profile fails, the first stays migrated and journaled and the second keeps its row and key");
        Refuses(() => stale.Save(new ProfileDraft("second","https://endpoint.invalid/v1","fixture",4096,7,false),"second",VaultChange.Keep,"",vault));
        Refuses(() => stale.Delete("second",vault));
        Check(Profile.Load(dir)["second"].Credential==secondOld, "an editor opened before the migration refuses to save or delete");

        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==1 && Kept(savedOld), "a start right after the commit migrates the second key but keeps the first legacy key");
        loaded = Profile.Load(dir);
        string secondNew = loaded["second"].Credential!;
        Check(vault.Secrets[secondNew]==original[secondOld] && Kept(secondOld), "a legacy key is never removed in the run that commits its replacement");
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==0 && Kept(savedOld) && Kept(secondOld),
            "legacy keys stay while profiles.json was written less than a minute ago");
        Check(Start(dir,vault)==2 && !vault.Secrets.ContainsKey(savedOld) && !vault.Secrets.ContainsKey(secondOld) && !File.Exists(Journal(dir)),
            "a later start removes the journaled legacy keys once profiles.json references their replacements");
        Check(Kept(spare) && Kept(stray) && Kept(foreign) && Kept(currentKey) && loaded["saved"].Vision &&
            loaded["current"].Credential==currentKey && File.ReadAllText(path).Contains("unknownField") && !File.ReadAllText(path).Contains(Legacy),
            "keys this installation never journaled are never removed, and other fields and rows stay");
        string after = File.ReadAllText(path);
        int changes = vault.Changes;
        Check(Start(dir,vault)==0 && vault.Changes==changes && File.ReadAllText(path)==after,
            "a finished migration changes neither the file nor the vault");

        // Crash after the journal write, after the new key write, and after the commit.
        File.WriteAllText(path,before);
        foreach (var target in new[]{savedOld,secondOld}) vault.Secrets[target]=original[target];
        string notWritten = Target(Current,"saved"), uncommitted = Target(Current,"second");
        vault.Secrets.Add(uncommitted,original[secondOld]);
        WriteJournal(dir,("saved",savedOld,notWritten),("second",secondOld,uncommitted));
        Check(Start(dir,vault)==4 && !vault.Secrets.ContainsKey(uncommitted) && Kept(savedOld) && Kept(secondOld),
            "a start after a crash before the commit removes the staged copy, keeps the legacy keys and migrates again");
        loaded = Profile.Load(dir);
        Check(File.ReadAllText(Journal(dir)).Contains(loaded["saved"].Credential!) && File.ReadAllText(Journal(dir)).Contains(loaded["second"].Credential!) &&
            !File.ReadAllText(Journal(dir)).Contains(notWritten) && !File.ReadAllText(Journal(dir)).Contains(uncommitted),
            "the journal keeps only the entries of the new run");
        vault.FailRemove = target => target==savedOld;
        Refuses(() => Start(dir,vault));
        Check(Kept(savedOld) && !vault.Secrets.ContainsKey(secondOld) && vault.Secrets[loaded["saved"].Credential!]==original[savedOld] &&
            File.ReadAllText(Journal(dir)).Contains(savedOld) && !File.ReadAllText(Journal(dir)).Contains(secondOld),
            "a failed removal keeps the verified new key and stays journaled");
        vault.FailRemove = _ => false;
        Check(Start(dir,vault)==1 && !vault.Secrets.ContainsKey(savedOld) && !File.Exists(Journal(dir)), "the next start completes the deferred removal");

        File.WriteAllText(path,before);
        vault.Secrets[savedOld]=original[savedOld];
        ProfileFile.MigrateOnStart(dir,vault,() => true,Record);
        Check(records.Count==1 && records[0] is ("credential-migration","completed",null), "the start wrapper records a completed migration");
        File.WriteAllText(Journal(dir),"broken");
        ProfileFile.MigrateOnStart(dir,vault,() => true,Record);
        Check(records.Count==2 && records[1] is ("credential-migration","failed",InvalidDataException) && Kept(savedOld),
            "an invalid journal removes nothing, and the wrapper records the failure without blocking the start");
        File.Delete(Journal(dir));
        ProfileFile.MigrateOnStart(dir,vault,() => throw new IOException("Fixture slot is unreadable."),Record);
        Check(records.Count==3 && records[2] is ("credential-migration","failed",IOException), "a failing host check never blocks the start");
    }

    // If Windows keeps refusing to remove a staged copy, later starts must neither stage more copies
    // nor grow the journal past what ReadJournal accepts, and the legacy key must keep working.
    static void RefusedRemoval(string root)
    {
        string dir = Directory.CreateDirectory(Path.Combine(root,"refused-removal")).FullName;
        string legacy = Target(Legacy,"stuck");
        File.WriteAllText(Path.Combine(dir,"profiles.json"),JsonSerializer.Serialize(new object[]{ Row("stuck",legacy) }));
        string before = Canonical(Path.Combine(dir,"profiles.json"));
        var vault = new FakeVault();
        vault.Secrets.Add(legacy,"stuck-fixture-only-token");
        vault.CorruptRead = target => target.StartsWith(Current,StringComparison.Ordinal);
        vault.FailRemove = _ => true;
        for (int start = 0; start < 80; start++) Refuses(() => Start(dir,vault));
        var journal = JsonDocument.Parse(File.ReadAllText(Journal(dir))).RootElement;
        Check(vault.Secrets.Count==2 && journal.GetArrayLength()==1 && journal[0].GetProperty("legacy").GetString()==legacy &&
            vault.Secrets.ContainsKey(journal[0].GetProperty("target").GetString()!),
            "a removal Windows keeps refusing leaves one staged copy and one journal entry");
        Check(Canonical(Path.Combine(dir,"profiles.json"))==before && Profile.Load(dir)["stuck"].Credential==legacy && vault.Read(legacy)=="stuck-fixture-only-token",
            "the legacy key keeps working while the removal is refused");
        vault.CorruptRead = _ => false;
        vault.FailRemove = _ => false;
        Check(Start(dir,vault)==2 && vault.Secrets.Count==2 && Profile.Load(dir)["stuck"].Credential!.StartsWith(Current,StringComparison.Ordinal),
            "once removals succeed again the staged copy goes and the migration proceeds");
        Check(Start(dir,vault)==1 && vault.Secrets.Count==1 && !File.Exists(Journal(dir)), "the following start completes the migration");
    }
    // Credential Manager is shared by every installation of a Windows user, and the same profile id
    // in two data folders is a documented setup. Neither installation may remove the other's keys.
    static void SharedVault(string root)
    {
        string a = Directory.CreateDirectory(Path.Combine(root,"installation-a")).FullName, b = Directory.CreateDirectory(Path.Combine(root,"installation-b")).FullName;
        string aOld = Target(Legacy,"main"), bCurrent = Target(Current,"main"), cOld = Target(Legacy,"main");
        string c = Directory.CreateDirectory(Path.Combine(root,"installation-c")).FullName;
        File.WriteAllText(Path.Combine(a,"profiles.json"),JsonSerializer.Serialize(new object[]{ Row("main",aOld) }));
        File.WriteAllText(Path.Combine(b,"profiles.json"),JsonSerializer.Serialize(new object[]{ Row("main",bCurrent) }));
        File.WriteAllText(Path.Combine(c,"profiles.json"),JsonSerializer.Serialize(new object[]{ Row("main",cOld) }));
        var vault = new FakeVault();
        vault.Secrets.Add(aOld,"a-fixture-only-token");
        vault.Secrets.Add(bCurrent,"b-fixture-only-token");
        vault.Secrets.Add(cOld,"c-fixture-only-token");
        Check(Start(a,vault)==1 && vault.Secrets[bCurrent]=="b-fixture-only-token" && vault.Secrets[cOld]=="c-fixture-only-token",
            "installation A migrates its own key and leaves the keys of B and C alone");
        string aNew = Profile.Load(a)["main"].Credential!;
        Check(Start(c,vault)==1 && vault.Secrets[aNew]=="a-fixture-only-token" && vault.Secrets.ContainsKey(aOld),
            "installation C migrates its own key while A's migration is still pending");
        Check(Start(a,vault)==1 && !vault.Secrets.ContainsKey(aOld) && Start(a,vault)==0 && vault.Secrets[bCurrent]=="b-fixture-only-token" &&
            vault.Secrets[cOld]=="c-fixture-only-token", "installation A removes only its own legacy entry, never the referenced key of B or the only legacy key of C");
        Check(Start(c,vault)==1 && !vault.Secrets.ContainsKey(cOld) && Start(b,vault)==0,
            "installation C completes its own migration later, and B has nothing to do");
        Check(vault.Secrets[aNew]=="a-fixture-only-token" && vault.Secrets[bCurrent]=="b-fixture-only-token" &&
            vault.Secrets[Profile.Load(c)["main"].Credential!]=="c-fixture-only-token" && vault.Secrets.Count==3,
            "every installation keeps exactly its own key");
    }
}
