using System.Text.Json;
using EnemyDirector.Setup;
using EnemyDirector.Brain;

internal sealed class FakeVault : IProfileVault
{
    public readonly Dictionary<string,string> Secrets = new();
    public bool FailWrites;
    public void Write(string target,string secret)
    {
        if (FailWrites) throw new IOException("Fixture vault refuses the write.");
        Secrets.Add(target,secret);
    }
    public void Remove(string target) => Secrets.Remove(target);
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
            Console.WriteLine("Profile checks passed (malformed input, concurrent edit, validation, credential rotation/removal, legacy credential targets, host compatibility).");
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
}
