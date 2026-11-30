using System.Text.Json;
using EnemyDirector.Setup;
using EnemyDirector.Brain;

internal sealed class FakeVault : IProfileVault
{
    public readonly Dictionary<string,string> Secrets = new(StringComparer.OrdinalIgnoreCase);
    public bool FailWrites;
    public Func<string,bool> CorruptRead = _ => false, FailWrite = _ => false, FailRemove = _ => false;
    public int Changes;
    public string? Read(string target) =>
        !Secrets.TryGetValue(target,out var secret) ? null : CorruptRead(target) ? secret+"-altered" : secret;
    public IReadOnlyList<string> List(string prefix) =>
        Secrets.Keys.Where(k => k.StartsWith(prefix,StringComparison.OrdinalIgnoreCase)).ToList();
    public void Write(string target,string secret)
    {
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
            Console.WriteLine("Profile checks passed (malformed input, concurrent edit, validation, credential rotation/removal, legacy credential targets and their migration, host compatibility).");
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
    static string Target(string prefix,string id) => $"{prefix}/{id}/{Guid.NewGuid():N}";
    // Setup copies keys saved under the legacy prefix before each host launch and removes the legacy
    // entry only on a later start, once profiles.json read fresh from disk references the new key.
    static void LegacyMigration(string dir)
    {
        const string Legacy = "GegnerKI", Current = "AI Enemy Director";
        string path = Path.Combine(dir,"profiles.json");
        string savedOld = Target(Legacy,"saved"), secondOld = Target(Legacy,"second"), currentKey = Target(Current,"current");
        string ghost = Target(Legacy,"ghost"), foreign = "Other/saved/fixture", secondSpare = Target(Legacy,"second");
        var savedRow = Row("saved",savedOld);
        savedRow["vision"]=true;
        File.WriteAllText(path,JsonSerializer.Serialize(new object[]{ savedRow, Row("second",secondOld), Row("current",currentKey,"https://other.invalid/v1"),
            new Dictionary<string,object>{ ["id"]="unrecognized", ["unknownField"]=42 } }));
        var original = new Dictionary<string,string>{ [savedOld]="saved-fixture-only-token", [secondOld]="second-fixture-only-token",
            [currentKey]="current-fixture-only-token", [ghost]="ghost-fixture-only-token", [foreign]="foreign-fixture-only-token",
            [secondSpare]="spare-fixture-only-token" };
        var vault = new FakeVault();
        foreach (var pair in original) vault.Secrets.Add(pair.Key,pair.Value);
        string before = Canonical(path);
        void Intact(string step) => Check(Canonical(path)==before && vault.Secrets.Count==original.Count &&
            original.All(p => vault.Secrets.TryGetValue(p.Key,out var v) && v==p.Value) && Profile.Load(dir)["saved"].Credential==savedOld,
            $"a migration failure at {step} leaves the profiles and every key intact");
        vault.FailWrites = true;
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Intact("the new key write");
        vault.FailWrites = false;
        vault.CorruptRead = target => target.StartsWith(Current,StringComparison.Ordinal);
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Intact("the read-back check");
        vault.CorruptRead = _ => false;
        File.SetAttributes(path,FileAttributes.ReadOnly);
        try { Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault)); }
        finally { File.SetAttributes(path,FileAttributes.Normal); }
        Intact("the profile commit");
        using (new FileStream(path+".lock",FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None))
            Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Intact("a profile lock held by another process");
        vault.Secrets.Remove(savedOld);
        vault.Secrets.Remove(secondOld);
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==0 && Canonical(path)==before, "unreadable legacy keys are left for the next start");
        vault.Secrets.Add(savedOld,original[savedOld]);
        vault.Secrets.Add(secondOld,original[secondOld]);

        var stale = ProfileFile.Open(dir);
        vault.FailWrite = target => target.StartsWith(Current+"/second/",StringComparison.Ordinal);
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        vault.FailWrite = _ => false;
        var loaded = Profile.Load(dir);
        string savedNew = loaded["saved"].Credential!;
        Check(savedNew.StartsWith(Current+"/saved/",StringComparison.Ordinal) && vault.Secrets[savedNew]==original[savedOld] &&
            vault.Secrets.ContainsKey(savedOld) && loaded["second"].Credential==secondOld && vault.Secrets[secondOld]==original[secondOld] &&
            vault.Secrets.Count==original.Count+1, "when the second legacy profile fails, the first stays migrated and the second keeps its row and key");
        Refuses(() => stale.Save(new ProfileDraft("second","https://endpoint.invalid/v1","fixture",4096,7,false),"second",VaultChange.Keep,"",vault));
        Refuses(() => stale.Delete("second",vault));
        Check(Profile.Load(dir)["second"].Credential==secondOld, "an editor opened before the migration refuses to save or delete");

        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==2, "the next start removes one legacy key and migrates the other");
        loaded = Profile.Load(dir);
        string secondNew = loaded["second"].Credential!;
        Check(!vault.Secrets.ContainsKey(savedOld) && vault.Secrets.ContainsKey(secondOld) && vault.Secrets[secondNew]==original[secondOld] &&
            loaded["saved"].Credential==savedNew && loaded["saved"].Vision && loaded["current"].Credential==currentKey &&
            vault.Secrets.ContainsKey(ghost) && vault.Secrets.ContainsKey(foreign) && vault.Secrets.ContainsKey(secondSpare) &&
            File.ReadAllText(path).Contains("unknownField"),
            "a legacy key is removed only after a fresh profile file references its new key; other rows and foreign keys stay");
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==2 && !vault.Secrets.ContainsKey(secondOld) && !vault.Secrets.ContainsKey(secondSpare) &&
            !File.ReadAllText(path).Contains(Legacy), "the following start removes the legacy keys of the profile that now references its new key");
        string after = File.ReadAllText(path);
        int changes = vault.Changes;
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==0 && vault.Changes==changes && File.ReadAllText(path)==after &&
            vault.Secrets.Count==5, "a finished migration changes neither the file nor the vault");

        // A crash after the new write leaves an unreferenced copy; one after the commit leaves the legacy entry.
        string orphanCopy = Target(Current,"saved"), crashedOld = Target(Legacy,"current");
        vault.Secrets.Add(orphanCopy,"interrupted-fixture-only-token");
        vault.Secrets.Add(crashedOld,original[currentKey]);
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==2 && !vault.Secrets.ContainsKey(orphanCopy) && !vault.Secrets.ContainsKey(crashedOld) &&
            vault.Secrets[savedNew]==original[savedOld] && vault.Secrets[currentKey]==original[currentKey] && File.ReadAllText(path)==after,
            "a later start removes copies and legacy entries left by an interrupted run");
        string pendingOld = Target(Legacy,"saved");
        vault.Secrets.Add(pendingOld,original[savedOld]);
        vault.FailRemove = target => target==pendingOld;
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Check(vault.Secrets.ContainsKey(pendingOld) && vault.Secrets[savedNew]==original[savedOld] && Profile.Load(dir)["saved"].Credential==savedNew,
            "a failed removal keeps the verified new key and is deferred");
        vault.FailRemove = _ => false;
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==1 && !vault.Secrets.ContainsKey(pendingOld), "the next start completes the deferred removal");

        var records = new List<(string Operation,string Result,Exception? Failure)>();
        void Record(string operation,string result,Exception? failure) => records.Add((operation,result,failure));
        ProfileFile.MigrateOnStart(dir,vault,Record);
        Check(records.Count==0, "a start with nothing to migrate writes no log line");
        vault.Secrets.Add(pendingOld,original[savedOld]);
        vault.FailRemove = target => target==pendingOld;
        ProfileFile.MigrateOnStart(dir,vault,Record);
        vault.FailRemove = _ => false;
        ProfileFile.MigrateOnStart(dir,vault,Record);
        Check(records.Count==2 && records[0] is ("credential-migration","failed",IOException) && records[1] is ("credential-migration","completed",null),
            "the start wrapper records only fixed outcomes and never blocks the start");
    }
}
