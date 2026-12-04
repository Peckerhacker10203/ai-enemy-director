using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

namespace EnemyDirector.Setup;

public sealed class BackendUnavailable(string message) : IOException(message);

public static class Hardware
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Description
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Name;
        public uint Vendor, Device, Subsystem, Revision;
        public UIntPtr Video, System, Shared;
        public uint LuidLow;
        public int LuidHigh;
        public uint Flags;
    }
    [DllImport("dxgi.dll", ExactSpelling = true)]
    private static extern int CreateDXGIFactory1(in Guid iid, out IntPtr factory);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Enumerate(IntPtr self, uint index, out IntPtr adapter);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Describe(IntPtr self, out Description desc);
    private static T Method<T>(IntPtr obj, int index) where T : Delegate =>
        Marshal.GetDelegateForFunctionPointer<T>(Marshal.ReadIntPtr(Marshal.ReadIntPtr(obj), index * IntPtr.Size));

    public static List<Adapter> Adapters()
    {
        List<Adapter> result = [];
        var iid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
        if (CreateDXGIFactory1(iid, out var factory) < 0) return result;
        try
        {
            var enumerate = Method<Enumerate>(factory, 12);
            for (uint i = 0; enumerate(factory, i, out var a) >= 0; i++)
            {
                try
                {
                    if (Method<Describe>(a, 10)(a, out var d) >= 0 && (d.Flags & 2) == 0)
                        result.Add(new Adapter(d.Name.Trim(), d.Vendor, d.Device, d.Video.ToUInt64() / (1024*1024)));
                }
                finally { Marshal.Release(a); }
            }
        }
        finally { Marshal.Release(factory); }
        return result;
    }

    public static async Task<(int Code,string Text)> RunAsync(string exe, IEnumerable<string> args,
        TimeSpan timeout, CancellationToken token)
    {
        var info = new ProcessStartInfo(exe) { UseShellExecute=false, CreateNoWindow=true,
            RedirectStandardOutput=true, RedirectStandardError=true };
        foreach (var arg in args) info.ArgumentList.Add(arg);
        using var process = Process.Start(info) ?? throw new IOException("Could not start the process.");
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(timeout);
        var stdout = process.StandardOutput.ReadToEndAsync();
        var stderr = process.StandardError.ReadToEndAsync();
        try { await process.WaitForExitAsync(deadline.Token); }
        catch (OperationCanceledException) { if (!process.HasExited) process.Kill(true); throw; }
        return (process.ExitCode, (await stdout) + "\n" + (await stderr));
    }

    public static async Task<Version?> CudaAsync(CancellationToken token)
    {
        string exe = Path.Combine(Environment.SystemDirectory, "nvidia-smi.exe");
        if (!File.Exists(exe)) return null;
        try
        {
            var (_, text) = await RunAsync(exe, ["--version"], TimeSpan.FromSeconds(5), token);
            var m = Regex.Match(text, @"CUDA(?:\s+UMD)?\s+(?:version\s*)?:\s*(\d+\.\d+)", RegexOptions.IgnoreCase);
            return m.Success ? Version.Parse(m.Groups[1].Value) : null;
        }
        catch (Exception e) when (e is IOException or System.ComponentModel.Win32Exception || e is OperationCanceledException && !token.IsCancellationRequested)
        { return null; }
    }

    // The llama.cpp files import these libraries of Windows' optional Visual C++ runtime, and no package has them.
    private static readonly string[] CppRuntime = ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"];
    private const string CppRuntimeHelp = "Install the x64 package from https://aka.ms/vc14/vc_redist.x64.exe and run setup again. The mod alone works without it.";
    public static IOException? CppRuntimeFault(string system)
    {
        var missing = CppRuntime.Where(name => !File.Exists(Path.Combine(system, name))).ToArray();
        return missing.Length == 0 ? null : new IOException("The model runtime needs Microsoft's Visual C++ runtime for x64, and Windows does not have " +
            string.Join(", ", missing) + ". " + CppRuntimeHelp);
    }

    // Every backend needs the Visual C++ runtime, so with an old or damaged one no other backend starts either.
    public static IOException? StartFault(string backend, int code) => (uint)code switch
    {
        0 => null,
        0xC0000135 or 0xC0000139 => new IOException("The model runtime does not start with the Microsoft Visual C++ runtime of this Windows. " + CppRuntimeHelp),
        0xC0000106 => new IOException("The path of the installation is too long for the model runtime. Choose a shorter one with -HostDirectory."),
        _ => new BackendUnavailable("Runtime check failed for " + backend + " (exit code " + code + ").")
    };

    public static async Task<string> VerifyRuntimeAsync(string exe, string backend, IReadOnlyList<Adapter> adapters, CancellationToken token)
    {
        (int code, string output) probe;
        try { probe = await RunAsync(exe, ["--list-devices"], TimeSpan.FromSeconds(25), token); }
        catch (Exception e) when (e is IOException or System.ComponentModel.Win32Exception ||
                                  e is OperationCanceledException && !token.IsCancellationRequested)
        { throw new BackendUnavailable("Could not start the runtime for " + backend); }
        var (code, output) = probe;
        if (StartFault(backend,code) is { } fault) throw fault;
        if (backend == "cpu") return "cpu";
        var prefix = backend.StartsWith("cuda") ? "CUDA" : "Vulkan";
        var matches = Regex.Matches(output, @"(?mi)^\s*(" + prefix + @"\d+):\s*(.+)$").Cast<Match>().ToList();
        if (matches.Count == 0) throw new BackendUnavailable("No compatible model device found for " + backend);
        foreach (var adapter in adapters.OrderByDescending(a=>a.DedicatedMiB))
        {
            var found = matches.FirstOrDefault(m => m.Groups[2].Value.Contains(adapter.Name, StringComparison.OrdinalIgnoreCase));
            if (found != null) return found.Groups[1].Value;
        }
        if (matches.Count == 1) return matches[0].Groups[1].Value;
        throw new BackendUnavailable("Could not match the reported model devices to individual graphics adapters.");
    }
}

internal static class NativeFiles
{
    [DllImport("kernel32.dll", EntryPoint="CreateHardLinkW", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern bool CreateHardLink(string name, string existing, IntPtr reserved);
    internal static bool TryLink(string name, string existing) => CreateHardLink(name, existing, IntPtr.Zero);

    [DllImport("kernel32.dll", EntryPoint="GetDiskFreeSpaceExW", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern bool GetDiskFreeSpace(string directory, out ulong available, out ulong total, out ulong free);
    internal static long FreeBytes(string directory) => GetDiskFreeSpace(directory, out ulong available, out _, out _)
        ? (long)Math.Min(available, long.MaxValue) : throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
}
