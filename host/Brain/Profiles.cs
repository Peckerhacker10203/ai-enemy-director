using System.Runtime.InteropServices;
using System.Text.Json;

namespace EnemyDirector.Brain;

sealed record Profile(string Id, Uri Endpoint, string Model, int ContextTokens, int TimeoutSeconds, bool Vision, string? Credential)
{
    internal volatile bool LegacyFormat = false;
    internal static Dictionary<string, Profile> Load(string directory)
    {
        var result = new Dictionary<string, Profile>(StringComparer.Ordinal);
        try
        {
            using var stream = File.OpenRead(Path.Combine(directory, "profiles.json"));
            if (stream.Length > 32768) return result;
            using var doc = JsonDocument.Parse(stream, new JsonDocumentOptions { MaxDepth = 5 });
            var array = doc.RootElement;
            if (array.ValueKind != JsonValueKind.Array || array.GetArrayLength() > 32) return result;
            foreach (var item in array.EnumerateArray())
            {
                var parsed = Parse(item);
                if (parsed == null) continue;
                if (!result.TryAdd(parsed.Id, parsed))
                    return new(StringComparer.Ordinal); // ambiguous profile file
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException or InvalidOperationException) { result.Clear(); }
        return result;
    }
    internal static Profile? Parse(JsonElement item)
    {
        string id = Field.Text(item, "id"), url = Field.Text(item, "baseUrl"), model = Field.Text(item, "model");
        if (!Field.Id(id) || id == "off" || !Field.Line(model, 160) || url.Length > 2048 || !Uri.TryCreate(url, UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme is not ("http" or "https") || uri.Host.Length == 0 ||
            uri.UserInfo.Length > 0 || uri.Query.Length > 0 || uri.Fragment.Length > 0) return null;
        var keys = item.EnumerateObject().Select(p => p.Name).ToArray();
        if (keys.Distinct().Count() != keys.Length || keys.Any(key => key is not ("id" or "baseUrl" or "model" or "contextTokens" or "timeoutSeconds" or "vision" or "credentialTarget"))) return null;
        string credential = Field.Text(item, "credentialTarget");
        if (item.TryGetProperty("credentialTarget", out _) && !OwnsCredential(id, credential)) return null;
        int context = Field.Int(item, "contextTokens", 32768), timeout = Field.Int(item, "timeoutSeconds", 8);
        if (context is < 1024 or > 1048576 || timeout is < 1 or > 60) return null;
        var endpoint = new Uri(uri.AbsoluteUri.TrimEnd('/') + "/chat/completions");
        bool vision = item.TryGetProperty("vision", out var v) && v.ValueKind == JsonValueKind.True;
        if (v.ValueKind is not (JsonValueKind.True or JsonValueKind.False or JsonValueKind.Undefined)) return null;
        return new Profile(id, endpoint, model, context, timeout, vision, credential.Length == 0 ? null : credential);
    }
    // profiles.json stores each Credential Manager target by its full name. New keys use the
    // product prefix; setup copies keys saved by earlier releases to it before the host starts.
    const string CredentialPrefix = "AI Enemy Director";
    // Only recognizes Credential Manager targets written by releases before the product rename.
    const string LegacyCredentialPrefix = "GegnerKI";
    internal static string NewCredentialTarget(string id) => $"{CredentialPrefix}/{id}/{Guid.NewGuid():N}";
    internal static readonly string[] CredentialScopes = [CredentialPrefix + "/", LegacyCredentialPrefix + "/"];
    internal static bool IsLegacyCredential(string target) => target.StartsWith(LegacyCredentialPrefix + "/", StringComparison.Ordinal);
    internal static bool OwnsCredential(string id, string target) =>
        OwnsCredential(CredentialPrefix, id, target) || OwnsCredential(LegacyCredentialPrefix, id, target);
    static bool OwnsCredential(string product, string id, string target)
    {
        string prefix = $"{product}/{id}";
        return target == prefix || (target.StartsWith(prefix + "/", StringComparison.Ordinal) &&
            Guid.TryParseExact(target.AsSpan(prefix.Length + 1), "N", out _));
    }
}

static class Field
{
    public static string Text(JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
    public static int Int(JsonElement item, string key, int fallback) =>
        !item.TryGetProperty(key, out var v) ? fallback : v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out int number) ? number : -1;
    public static bool Id(string text, bool sector = false) => text.Length is > 0 and <= 96 &&
        text.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '.' or '-' or ':' || (sector && c is (',' or '/')));
    public static bool Line(string text, int limit) => !string.IsNullOrWhiteSpace(text) && text.Length <= limit && !text.Any(char.IsControl);
}

static class CredentialReader
{
    [StructLayout(LayoutKind.Sequential)]
    struct Credential
    {
        public uint Flags, Type;
        public IntPtr TargetName, Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint BlobSize;
        public IntPtr Blob;
    }
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern bool CredReadW(string target, uint type, uint flags, out IntPtr credential);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr credential);
    public static string? Read(string target)
    {
        if (!CredReadW(target, 1, 0, out var pointer)) return null;
        try
        {
            var entry = Marshal.PtrToStructure<Credential>(pointer);
            if (entry.BlobSize is 0 or > 2560 || (entry.BlobSize & 1) != 0 || entry.Blob == IntPtr.Zero) return null;
            string? token = Marshal.PtrToStringUni(entry.Blob, (int)entry.BlobSize / 2);
            return token != null && token.All(c => c is >= '!' and <= '~') ? token : null;
        }
        finally { CredFree(pointer); }
    }
}
