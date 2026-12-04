using System.Text.Json;
using System.Text.RegularExpressions;

namespace EnemyDirector.Setup;

// Removes what earlier setups left behind: bundles that are neither active nor kept for the rollback, and downloads that
// no kept bundle was made of. Only files that setup itself wrote go, and setup knows them from the receipt or the journal
// that lies beside them. Everything else stays, and so does a file in use, which goes the next time.
internal sealed class Leftovers(string root, InstallationState state, Func<string,string> marker)
{
    private static readonly Regex Bundle = new(@"^(.+-)[0-9a-f]{32}$");
    private static readonly Regex Stage = new(@"^\.stage-[0-9a-f]{32}$");
    private static readonly Regex Download = new(@"^([0-9a-f]{64})(\.import|\.part(?:\.etag)?)?$");
    // A link leads to files somewhere else.
    private static readonly EnumerationOptions NoLinks = new() { RecurseSubdirectories=true, AttributesToSkip=FileAttributes.ReparsePoint };
    private readonly string[] kept = [.. new[]{state.Current,state.Previous}.OfType<Slot>().Select(slot=>Installation.Child(root,slot.Directory))];

    // Call this only under the setup lock, and only once the active bundle has worked.
    public void Remove()
    {
        foreach (var dir in Folders("bundles"))
        {
            string name = Path.GetFileName(dir);
            if (Stage.IsMatch(name)) Try(()=>Directory.Delete(dir,true));
            else if (Bundle.Match(name) is { Success:true } match && !kept.Contains(dir,StringComparer.OrdinalIgnoreCase))
                Try(()=>RemoveBundle(dir,match.Groups[1].Value));
        }
        if (Digests() is not { } used) return;
        // The kept bundles need no half downloads. One that is younger than the active bundle belongs to an update that has
        // not finished yet.
        var installed = File.GetLastWriteTimeUtc(Path.Combine(kept[0],"receipt.json"));
        bool Unused(string name, string path) => Download.Match(name) is { Success:true } match &&
            (match.Groups[2].Success || !used.Contains(match.Groups[1].Value)) && File.GetCreationTimeUtc(path)<installed && File.GetLastWriteTimeUtc(path)<installed;
        string cache = Path.Combine(root,"cache");
        if (Directory.Exists(cache))
            foreach (var file in Directory.GetFiles(cache))
                if (Unused(Path.GetFileName(file),file)) Try(()=>File.Delete(file));
        foreach (var dir in Folders("expanded"))
            if (Unused(Path.GetFileName(dir),dir)) Try(()=>RemoveExpanded(dir));
    }

    private string[] Folders(string name)
    {
        var parent = new DirectoryInfo(Path.Combine(root,name));
        return parent.Exists ? [.. parent.GetDirectories().Where(d=>d.LinkTarget==null).Select(d=>d.FullName)] : [];
    }

    private static void Try(Action remove)
    {
        try { remove(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or InvalidDataException or ArgumentException) { }
    }

    private static Receipt? ReadReceipt(string bundle)
    {
        var file = new FileInfo(Path.Combine(bundle,"receipt.json"));
        return file.Exists && file.Length<=4*1024*1024 ? JsonSerializer.Deserialize<Receipt>(File.ReadAllText(file.FullName)) : null;
    }

    // A bundle is named after the beginning of its key, so the receipt of another bundle removes nothing.
    private void RemoveBundle(string dir, string prefix)
    {
        if (ReadReceipt(dir) is not { Files: { } files, Key: { } key } || !key.StartsWith(prefix,StringComparison.Ordinal)) return;
        // The receipt goes last: what an interrupted run leaves can still be removed by the next one.
        if (!DeleteListed(dir,files.Select(f=>f.Name))) return;
        File.Delete(Path.Combine(dir,"receipt.json"));
        File.Delete(marker(dir));
        DeleteEmpty(dir);
    }

    private static void RemoveExpanded(string dir)
    {
        string journal = Path.Combine(dir,"committed-files.json");
        if (!File.Exists(journal) || JsonSerializer.Deserialize<Dictionary<string,FileStamp>>(File.ReadAllText(journal)) is not { } committed) return;
        if (!DeleteListed(Path.Combine(dir,"files"),committed.Keys)) return;
        File.Delete(journal);
        DeleteEmpty(dir);
    }

    private static bool DeleteListed(string dir, IEnumerable<string> names)
    {
        if (!Directory.Exists(dir)) return true;
        var listed = names.Select(name=>Installation.Child(dir,name)).ToHashSet(StringComparer.OrdinalIgnoreCase);
        bool complete = true;
        foreach (var path in Directory.GetFiles(dir,"*",NoLinks).Where(listed.Contains))
        {
            try { File.Delete(path); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { complete = false; }
        }
        return complete;
    }

    private static void DeleteEmpty(string dir)
    {
        foreach (var child in new DirectoryInfo(dir).GetDirectories())
            if (child.LinkTarget==null) DeleteEmpty(child.FullName);
        if (!Directory.EnumerateFileSystemEntries(dir).Any()) Directory.Delete(dir);
    }

    // The downloads the kept bundles were made of, which their keys end with. A bundle that does not name them keeps all.
    private HashSet<string>? Digests()
    {
        HashSet<string> used = [];
        foreach (var dir in kept)
        {
            string? key = null;
            Try(()=>key=ReadReceipt(dir)?.Key);
            var digests = key?.Split('-')[^1].Split('+') ?? [];
            if (digests.Length==0 || !digests.All(d=>d.Length==64 && d.All(char.IsAsciiHexDigitLower))) return null;
            used.UnionWith(digests);
        }
        return used;
    }
}
