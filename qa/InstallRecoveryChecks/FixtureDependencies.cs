// The installer itself runs unmodified. Its model catalog and device enumerator
// use tiny generated files so this check never downloads or executes a model.
namespace EnemyDirector.Setup;
public sealed record Asset(string Name,string Url,string Sha256,long Size);
public sealed record Adapter(string Name);
public sealed class BackendUnavailable(string message):IOException(message);
public static class Catalog
{
    public const string Build = "fixture";
    public static Asset[] Assets = [];
    public static bool LegacyCompact;
    public static Asset[] Files(string backend,string mode="dual") =>
        Assets.Where(a=>mode!="compact" || !a.Name.StartsWith(LegacyCompact ? "Laya-" : "d1-")).ToArray();
    public static string Select(string requested,IReadOnlyList<Adapter> devices,Version? cuda) => requested;
}
public static class Hardware
{
    public static string Device="Vulkan0";
    public static Task<string> VerifyRuntimeAsync(string exe,string backend,IReadOnlyList<Adapter> devices,CancellationToken token)
    {
        if (!File.Exists(exe)) throw new BackendUnavailable("fixture executable missing");
        return Task.FromResult(Device);
    }
}
internal static class NativeFiles
{
    internal static bool TryLink(string name,string existing) => false;
}
