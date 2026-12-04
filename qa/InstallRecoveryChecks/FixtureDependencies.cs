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
    // Like the real catalog, the fixture knows only the runtimes of the present release.
    public static string? OnlyBackend;
    public static Asset[] Files(string backend) =>
        OnlyBackend!=null && backend!=OnlyBackend ? throw new KeyNotFoundException(backend) : Assets;
    public static string Select(string requested,IReadOnlyList<Adapter> devices,Version? cuda) => requested;
}
public static class Hardware
{
    public static string Device="Vulkan0";
    public static string? BrokenBackend;
    public static IOException? CppRuntime;
    public static IOException? CppRuntimeFault(string system) => CppRuntime;
    public static Task<string> VerifyRuntimeAsync(string exe,string backend,IReadOnlyList<Adapter> devices,CancellationToken token)
    {
        if (backend==BrokenBackend) throw new BackendUnavailable("fixture runtime does not start");
        if (!File.Exists(exe)) throw new BackendUnavailable("fixture executable missing");
        return Task.FromResult(Device);
    }
}
internal static class NativeFiles
{
    internal static bool TryLink(string name,string existing) => false;
    internal static long Free=1L<<40;
    internal static long FreeBytes(string directory) => Free;
}
