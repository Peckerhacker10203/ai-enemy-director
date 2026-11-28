using System.Security.Cryptography;
using System.Text;

namespace EnemyDirector.Shared;

internal static class ProjectNotice
{
    private static readonly byte[] content = ReadNotice();
    private static readonly string fingerprint = Convert.ToHexStringLower(SHA256.HashData(content));
    internal static string Text => Encoding.UTF8.GetString(content);
    internal const string Required = "Read Host-notice.txt or use --show-project-notice. Review the notice in setup or use --accept-project-notice to continue.";

    private static byte[] ReadNotice()
    {
        using var stream = typeof(ProjectNotice).Assembly.GetManifestResourceStream("EnemyDirector.HostNotice")
            ?? throw new InvalidDataException("The Windows host notice is missing from this application.");
        using var buffer = new MemoryStream();
        stream.CopyTo(buffer);
        return buffer.ToArray();
    }

    private static string Receipt(string data) => Path.Combine(data, "acknowledged-host-notice.sha256");

    internal static bool Acknowledged(string data)
    {
        var file = new FileInfo(Receipt(data));
        return file.Exists && file.Length == fingerprint.Length && File.ReadAllText(file.FullName) == fingerprint;
    }

    internal static void Acknowledge(string data)
    {
        if (Acknowledged(data)) return;
        Directory.CreateDirectory(data);
        string path = Receipt(data);
        string temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporary, fingerprint);
            File.Move(temporary, path, true);
        }
        finally { File.Delete(temporary); }
    }
}
