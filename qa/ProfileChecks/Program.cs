using System.Text.Json;
using EnemyDirector.Setup;
using GegnerKI.Brain;

internal sealed class FakeVault : IProfileVault
{
    public readonly Dictionary<string,string> Secrets = new();
    public void Write(string target,string secret) => Secrets.Add(target,secret);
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
            Console.WriteLine("Profile checks passed (malformed input, concurrent edit, validation, credential rotation/removal, host compatibility).");
        }
        finally { Directory.Delete(dir,true); }
    }
}
