namespace EnemyDirector.Setup;

public sealed record Asset(string Name, string Url, string Sha256, long Size);
public sealed record Adapter(string Name, uint VendorId, uint DeviceId, ulong DedicatedMiB);

public static class Catalog
{
    public const string Build = "b12973";
    private const string Release = "https://github.com/ggml-org/llama.cpp/releases/download/b12973/";
    private static Asset Zip(string name, long size, string hash) => new(name, Release + name, hash, size);
    private static readonly Asset Weights =
        new("d1-2B-Q4_K_M.gguf", "https://huggingface.co/LiquidAI/d1-2B-GGUF/resolve/4a181094d1b6addfaa3a0956f78e7ab2aa406a0c/d1-2B-Q4_K_M.gguf", "adca5789ad30ae6027e8e936749bb9f19673097492ab26fa1c5b69643ca50b4b", 1099629888);
    private static readonly Dictionary<string, Asset[]> Backends = new() {
        ["cpu"] = [Zip("llama-b12973-bin-win-cpu-x64.zip",25598826,"617e10f8d9ad0029660fa2507c330e2141f98fb29c8712af6f4e4af7a2b3785f")],
        ["vulkan"] = [Zip("llama-b12973-bin-win-vulkan-x64.zip",38599366,"773341304d3cec928b746586ecc2d7d08a8a03e12dbaef13bc01b5353b1de87e")],
        ["cuda-13.5"] = [
            Zip("llama-b12973-bin-win-cuda-13.5-x64.zip",234761071,"dc5f735d0804ce17ceae5bca3cf6becb22f165df28620ed6f343432ea2f67226"),
            Zip("cudart-llama-bin-win-cuda-13.5-x64.zip",426314199,"c2bf4cc202bfbaaa7a0b75f5082457c3811326947bb216059b72839d844e9cba")],
        ["cuda-12.4"] = [
            Zip("llama-b12973-bin-win-cuda-12.4-x64.zip",375547479,"a66111df88e53aef4cfb17309be34b5f368b8a072168efbf8764b49a7dff7aa2"),
            Zip("cudart-llama-bin-win-cuda-12.4-x64.zip",391443627,"8c79a9b226de4b3cacfd1f83d24f962d0773be79f1e7b75c6af4ded7e32ae1d6")]
    };
    public static string[] Engines => ["auto", .. Backends.Keys];
    public static Asset[] Files(string engine) => [Weights, .. Backends[engine]];
    public static IEnumerable<string> Digests => Backends.Keys.SelectMany(Files).Select(file => file.Sha256);
    public static string Select(string requested, IReadOnlyList<Adapter> devices, Version? cuda)
    {
        if (requested != "auto")
            return Backends.ContainsKey(requested) ? requested : throw new ArgumentException($"Unknown backend {requested}. Choose one of {string.Join(", ", Engines)}.");
        if (devices.Count == 0) return "cpu";
        var preferred = devices.OrderByDescending(d => d.DedicatedMiB).First();
        // Every CUDA 13 runtime runs on the driver of an earlier CUDA 13 release. The driver branch of CUDA 13.0 still
        // serves Maxwell, Pascal and Volta cards, for which the 13.5 build has no kernels, so it keeps the 12.4 build.
        if (preferred.VendorId == 0x10de && cuda >= new Version(13,1)) return "cuda-13.5";
        if (preferred.VendorId == 0x10de && cuda >= new Version(12,4)) return "cuda-12.4";
        return "vulkan";
    }

    // d1 takes about 1.5 GB of graphics memory beside the game. On a smaller card setup leaves the choice to the player.
    public const ulong EnoughMiB = 4000;
    public static string? Advice(string engine, IReadOnlyList<Adapter> devices)
    {
        const string Alone = "The mod also works alone, without this host.";
        if (engine == "cpu") return "d1-2B runs on the CPU and takes seconds for an answer. " + Alone;
        ulong memory = devices.Select(d => d.DedicatedMiB).DefaultIfEmpty().Max();
        return memory >= EnoughMiB ? null : string.Create(System.Globalization.CultureInfo.InvariantCulture,
            $"This graphics card has {memory:N0} MiB of its own memory. d1-2B needs about 1.5 GB beside the game, so the game can stutter below {EnoughMiB:N0} MiB. Choose the CPU backend for slower answers. {Alone}");
    }
}
