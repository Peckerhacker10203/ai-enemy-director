using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace EnemyDirector.Setup;

internal static class ManagedApplication
{
    internal const string Host = "EnemyDirector.Host";
    internal const string Setup = "EnemyDirector.Setup";
    internal static string[] Files(string application) =>
        [application + ".dll", application + ".deps.json", application + ".runtimeconfig.json"];

    internal static Dictionary<string, string> HostPins()
    {
        using var stream = typeof(ManagedApplication).Assembly.GetManifestResourceStream("EnemyDirector.Host.sha256")
            ?? throw new InvalidDataException("The host checksums are missing. Build setup with Build-Windows.ps1.");
        using var reader = new StreamReader(stream);
        var required = Files(Host);
        var pins = new Dictionary<string, string>(StringComparer.Ordinal);
        while (reader.ReadLine() is { } line)
        {
            if (line.Length <= 66 || line[64..66] != "  " || !line[..64].All(char.IsAsciiHexDigit) ||
                !required.Contains(line[66..]) || !pins.TryAdd(line[66..], line[..64].ToLowerInvariant()))
                throw new InvalidDataException("Invalid host checksum manifest.");
        }
        if (pins.Count != required.Length) throw new InvalidDataException("Incomplete host checksum manifest.");
        return pins;
    }

    // The running Windows Desktop runtime determines the architecture and location of dotnet.
    // Resolving relative to that runtime also works for a private or non-default installation.
    internal static string Dotnet()
    {
        string path = Path.GetFullPath(Path.Combine(RuntimeEnvironment.GetRuntimeDirectory(), "..", "..", "..", "dotnet.exe"));
        if (!File.Exists(path)) throw new IOException("Could not locate dotnet.exe for the active Windows Desktop runtime.");
        return path;
    }

    internal static ProcessStartInfo Launch(string assembly)
    {
        var info = new ProcessStartInfo(Dotnet());
        info.ArgumentList.Add(Path.GetFullPath(assembly));
        return info;
    }

    internal static string Digest(string path)
    {
        using var stream = File.OpenRead(path);
        return Convert.ToHexStringLower(SHA256.HashData(stream));
    }

    // Keep shortcut applications addressable after the downloaded ZIP is moved or removed.
    internal static string CopySetup(string source, string tools)
    {
        string[] files = [.. Files(Setup), .. Files(Host)];
        var pins = HostPins();
        foreach (var name in Files(Setup))
            pins.Add(name, Digest(Path.Combine(source,name)));
        string id = Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(string.Join("\n", files.Select(name => pins[name])))));
        var directory = Directory.CreateDirectory(Path.Combine(tools, id)).FullName;
        foreach (var name in files)
        {
            var target = Path.Combine(directory, name);
            if (File.Exists(target) && Digest(target) == pins[name]) continue;
            string pending = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                File.Copy(Path.Combine(source, name), pending);
                if (Digest(pending) != pins[name]) throw new IOException("Setup changed while preparing the shortcut.");
                File.Move(pending, target, true);
            }
            finally { File.Delete(pending); }
        }
        return Path.Combine(directory, Setup + ".dll");
    }
}
