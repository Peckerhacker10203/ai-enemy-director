namespace EnemyDirector.Setup;

public sealed record Asset(string Name, string Url, string Sha256, long Size);
public sealed record Adapter(string Name, uint VendorId, uint DeviceId, ulong DedicatedMiB);

public static class Catalog
{
    public const string Build = "b11960";
    private const string Release = "https://github.com/ggml-org/llama.cpp/releases/download/b11960/";
    private static Asset Zip(string name, long size, string hash) => new(name, Release + name, hash, size);
    private static readonly Asset[] Weights = [
        new("Laya-Q8_0.gguf", "https://huggingface.co/ggml-org/Laya-GGUF/resolve/f9a697b4e5a39d085bded9576a592e6850d139e7/Laya-Q8_0.gguf", "ac6a51fd7a7907bc9dd61e85f7e6b989f57a635e2232a8f0345f5c51ca6cb3ea", 449397728),
        new("d1-2B-Q4_K_M.gguf", "https://huggingface.co/LiquidAI/d1-2B-GGUF/resolve/4a181094d1b6addfaa3a0956f78e7ab2aa406a0c/d1-2B-Q4_K_M.gguf", "adca5789ad30ae6027e8e936749bb9f19673097492ab26fa1c5b69643ca50b4b", 1099629888)
    ];
    private static readonly Dictionary<string, Asset[]> Backends = new() {
        ["cpu"] = [Zip("llama-b11960-bin-win-cpu-x64.zip",24407745,"73f962f82850d244db47eaacb9d913637027b82399124324298576d58c5f4287")],
        ["vulkan"] = [Zip("llama-b11960-bin-win-vulkan-x64.zip",37345851,"bac6914b5e83523eb008c6789eaa12669f93fbc196c3b9e8237b6672323b33e9")],
        ["cuda-13.4"] = [
            Zip("llama-b11960-bin-win-cuda-13.4-x64.zip",164986387,"31c75ea62b80f0816c855ea783ef68757bc2d48028edaa57d904e4982bddea4a"),
            Zip("cudart-llama-bin-win-cuda-13.4-x64.zip",423535356,"738f8c251ac22b70c3ae6f83a10cf222725df0395246a2cf58f32bdb85fbe668")],
        ["cuda-12.4"] = [
            Zip("llama-b11960-bin-win-cuda-12.4-x64.zip",279763224,"8d9d819261de10cc2f03921b8b79c779c5c458e21edb60c170ee30a7d462d684"),
            Zip("cudart-llama-bin-win-cuda-12.4-x64.zip",391443627,"8c79a9b226de4b3cacfd1f83d24f962d0773be79f1e7b75c6af4ded7e32ae1d6")],
        ["rocm-10.0"] = [Zip("llama-b11960-bin-win-rocm-10.0-x64.zip",264908778,"7036a6008ea4b83229f5db5b0624f5c880a0c49c57aa38d904d0419ce74783b4")]
    };
    public static string[] Engines => ["auto", .. Backends.Keys];
    // An installed slot can carry a backend that this release no longer offers, so its check names only the models.
    public static Asset[] Models(string modelMode) => modelMode switch
    {
        "dual" => Weights,
        "compact" => [Weights[0]],
        _ => throw new ArgumentException("Choose dual or compact model mode.")
    };
    public static Asset[] Files(string engine, string modelMode = "dual") => [.. Models(modelMode), .. Backends[engine]];
    public static string Select(string requested, IReadOnlyList<Adapter> devices, Version? cuda)
    {
        if (requested != "auto")
            return Backends.ContainsKey(requested) ? requested : throw new ArgumentException("Unknown backend: " + requested);
        if (devices.Count == 0) return "cpu";
        var preferred = devices.OrderByDescending(d => d.DedicatedMiB).First();
        if (preferred.VendorId == 0x10de && cuda >= new Version(13,4)) return "cuda-13.4";
        if (preferred.VendorId == 0x10de && cuda >= new Version(12,4)) return "cuda-12.4";
        return "vulkan";
    }
}
