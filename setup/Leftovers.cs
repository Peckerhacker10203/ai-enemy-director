using System.Text.Json;
using System.Text.RegularExpressions;

namespace EnemyDirector.Setup;

// Removes what earlier setups left behind: bundles that are neither active nor kept for the rollback, and downloads that
// no kept bundle was made of. Only files that setup itself wrote go. Setup knows the files of a bundle and its downloads
// from the receipt, and an unpacked download from the journal beside it. A name alone proves nothing, because the player
// can choose a folder that has a cache of something else. Everything else stays, and so does a file in use, which goes
// the next time.
internal sealed class Leftovers(string root, InstallationState state, Func<string,string> marker)
{
    private static readonly Regex Bundle = new(@"^(.+-)[0-9a-f]{32}$");
    private static readonly Regex Stage = new(@"^\.stage-+[0-9a-f]{32}$");
    private static readonly Regex Digest = new(@"^[0-9a-f]{64}$");
    // A link leads to files somewhere else.
    private static readonly EnumerationOptions NoLinks = new() { RecurseSubdirectories=true, AttributesToSkip=FileAttributes.ReparsePoint };
    private readonly string[] kept = [.. new[]{state.Current,state.Previous}.OfType<Slot>().Select(slot=>Installation.Child(root,slot.Directory))];
    private HashSet<string>? used;
    private DateTime installed;

    // Call this only under the setup lock, and only once the active bundle has worked.
    public void Remove()
    {
        used = UsedDownloads();
        installed = File.GetLastWriteTimeUtc(Path.Combine(kept[0],"receipt.json"));
        foreach (var dir in Folders("bundles"))
        {
            string name = Path.GetFileName(dir);
            if (Stage.IsMatch(name)) Try(()=>Directory.Delete(dir,true));
            else if (Bundle.Match(name) is { Success:true } match && !kept.Contains(dir,StringComparer.OrdinalIgnoreCase))
                Try(()=>RemoveBundle(dir,match.Groups[1].Value));
        }
        if (used==null) return;
        foreach (var dir in Folders("expanded"))
            if (Digest.IsMatch(Path.GetFileName(dir)) && !used.Contains(Path.GetFileName(dir)) && Older(new DirectoryInfo(dir))) Try(()=>RemoveExpanded(dir));
    }

    // What is younger than the active bundle belongs to an update that has not finished yet.
    private bool Older(FileSystemInfo item) => item.CreationTimeUtc<installed && item.LastWriteTimeUtc<installed;

    private string[] Folders(string name)
    {
        var parent = new DirectoryInfo(Path.Combine(root,name));
        return parent.Exists && parent.LinkTarget==null ? [.. parent.GetDirectories().Where(d=>d.LinkTarget==null).Select(d=>d.FullName)] : [];
    }

    internal static void Try(Action remove)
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
        if (!DeleteListed(dir,files.Select(f=>f.Name)) || !Downloads(key).All(RemoveDownload)) return;
        File.Delete(Path.Combine(dir,"receipt.json"));
        File.Delete(marker(dir));
        DeleteEmpty(dir);
    }

    // Returns false while something of this download has to wait for a later run. A half download also goes once the whole
    // one is there.
    private bool RemoveDownload(string digest)
    {
        var cache = new DirectoryInfo(Path.Combine(root,"cache"));
        if (!cache.Exists || cache.LinkTarget!=null) return true;
        if (used==null) return false;
        string whole = Path.Combine(cache.FullName,digest);
        string[] half = [whole+".part",whole+".part.etag",whole+".import"];
        bool complete = true;
        foreach (var file in (used.Contains(digest) ? File.Exists(whole) ? half : [] : half.Append(whole)).Select(path=>new FileInfo(path)))
        {
            if (!file.Exists || file.LinkTarget!=null) continue;
            if (Older(file)) file.Delete();
            else complete = false;
        }
        return complete;
    }

    private void RemoveExpanded(string dir)
    {
        string journal = Path.Combine(dir,"committed-files.json");
        if (!File.Exists(journal) || JsonSerializer.Deserialize<Dictionary<string,FileStamp>>(File.ReadAllText(journal)) is not { } committed) return;
        if (!DeleteListed(Path.Combine(dir,"files"),committed.Keys) || !RemoveDownload(Path.GetFileName(dir))) return;
        File.Delete(journal);
        DeleteEmpty(dir);
    }

    private static bool DeleteListed(string dir, IEnumerable<string> names)
    {
        if (!Directory.Exists(dir) || new DirectoryInfo(dir).LinkTarget!=null) return true;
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

    // The key of a bundle ends with the digests of the downloads it was made of. Old keys do not name them.
    private static string[] Downloads(string? key)
    {
        var digests = key?.Split('-')[^1].Split('+') ?? [];
        return digests.All(Digest.IsMatch) ? digests : [];
    }

    // The downloads of the kept bundles and those that the next start can ask for, which is every runtime of this release:
    // setup tries the one that fits the hardware best each time. A kept bundle that does not name its own keeps all.
    private HashSet<string>? UsedDownloads()
    {
        HashSet<string> digests = [.. Catalog.Digests];
        foreach (var dir in kept)
        {
            string? key = null;
            Try(()=>key=ReadReceipt(dir)?.Key);
            var own = Downloads(key);
            if (own.Length==0) return null;
            digests.UnionWith(own);
        }
        return digests;
    }
}
