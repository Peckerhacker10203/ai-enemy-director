using System.Text.Json;
using EnemyDirector.Setup;
using EnemyDirector.Brain;

internal sealed class FakeVault : IProfileVault
{
    public readonly Dictionary<string,string> Secrets = new();
    public bool FailWrites;
    public Func<string,bool> CorruptRead = _ => false, FailRemove = _ => false;
    public int Calls;
    public string? Read(string target)
    {
        Calls++;
        return !Secrets.TryGetValue(target,out var secret) ? null : CorruptRead(target) ? secret+"-altered" : secret;
    }
    public void Write(string target,string secret)
    {
        Calls++;
        if (FailWrites) throw new IOException("Fixture vault refuses the write.");
        Secrets.Add(target,secret);
    }
    public void Remove(string target)
    {
        Calls++;
        if (FailRemove(target)) throw new IOException("Fixture vault refuses the removal.");
        Secrets.Remove(target);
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
    // keeps the full target, so those keys must stay readable until the player replaces them.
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
    // Setup moves keys saved under the legacy prefix before each host launch. Every failed step
    // must leave the profile file and all saved keys as they were, so the next start retries.
    static void LegacyMigration(string dir)
    {
        string path = Path.Combine(dir,"profiles.json");
        string legacyTarget = $"GegnerKI/saved/{Guid.NewGuid():N}", currentTarget = $"AI Enemy Director/current/{Guid.NewGuid():N}";
        File.WriteAllText(path,JsonSerializer.Serialize(new object[]{
            new Dictionary<string,object>{ ["id"]="saved", ["baseUrl"]="https://endpoint.invalid/v1", ["model"]="fixture",
                ["vision"]=true, ["credentialTarget"]=legacyTarget },
            new Dictionary<string,object>{ ["id"]="current", ["baseUrl"]="https://other.invalid/v1", ["model"]="fixture", ["credentialTarget"]=currentTarget },
            new Dictionary<string,object>{ ["id"]="unrecognized", ["unknownField"]=42 } }));
        var original = new Dictionary<string,string>{ [legacyTarget]="legacy-fixture-only-token", [currentTarget]="current-fixture-only-token" };
        var vault = new FakeVault();
        foreach (var pair in original) vault.Secrets.Add(pair.Key,pair.Value);
        string before = Canonical(path);
        void Intact(string step) => Check(Canonical(path)==before && vault.Secrets.Count==2 && original.All(p => vault.Secrets[p.Key]==p.Value) &&
            Profile.Load(dir)["saved"].Credential==legacyTarget, $"a migration failure at {step} leaves the profiles and every key intact");
        vault.FailWrites = true;
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Intact("the new key write");
        vault.FailWrites = false;
        vault.CorruptRead = target => target!=legacyTarget;
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Intact("the read-back check");
        vault.CorruptRead = _ => false;
        File.SetAttributes(path,FileAttributes.ReadOnly);
        try { Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault)); }
        finally { File.SetAttributes(path,FileAttributes.Normal); }
        Intact("the profile commit");
        vault.FailRemove = target => target==legacyTarget;
        Refuses(() => ProfileFile.MigrateLegacyCredentials(dir,vault));
        Intact("the old key removal");
        vault.FailRemove = _ => false;
        vault.Secrets.Remove(legacyTarget);
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==0 && Canonical(path)==before && vault.Secrets.Count==1,
            "an unreadable legacy key is left for the next start");
        vault.Secrets.Add(legacyTarget,original[legacyTarget]);
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==1, "the legacy key is migrated on start");
        var loaded = Profile.Load(dir);
        string migrated = loaded["saved"].Credential!;
        Check(migrated.StartsWith("AI Enemy Director/saved/",StringComparison.Ordinal) && !vault.Secrets.ContainsKey(legacyTarget) &&
            vault.Secrets[migrated]==original[legacyTarget] && vault.Secrets[currentTarget]==original[currentTarget] && vault.Secrets.Count==2 &&
            loaded["saved"].Vision && loaded["current"].Credential==currentTarget && File.ReadAllText(path).Contains("unknownField") &&
            !File.ReadAllText(path).Contains("GegnerKI"), "migration moves only the legacy key and keeps every other field and row");
        string after = File.ReadAllText(path);
        int calls = vault.Calls;
        Check(ProfileFile.MigrateLegacyCredentials(dir,vault)==0 && vault.Calls==calls && File.ReadAllText(path)==after,
            "a second start finds nothing to migrate and touches neither the file nor the vault");
    }
}
