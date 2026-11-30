using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using EnemyDirector.Brain;

namespace EnemyDirector.Setup;

internal enum VaultChange { Keep, Replace, Remove }
internal interface IProfileVault
{
    string? Read(string target);
    void Write(string target,string secret);
    void Remove(string target);
}
internal sealed class WindowsProfileVault : IProfileVault
{
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct Credential
    {
        public uint Flags, Type;
        public string? TargetName, Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint BlobSize;
        public IntPtr Blob;
        public uint Persist, AttributeCount;
        public IntPtr Attributes, TargetAlias;
        public string? UserName;
    }
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    static extern bool CredWriteW(ref Credential credential, uint flags);
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    static extern bool CredDeleteW(string target, uint type, uint flags);
    public string? Read(string target) => CredentialReader.Read(target);
    public void Write(string target,string secret)
    {
        IntPtr blob = Marshal.StringToCoTaskMemUni(secret);
        try
        {
            var cred = new Credential { TargetName = target, Type = 1, Persist = 2, UserName = "AI Enemy Director", Blob = blob, BlobSize = (uint)(secret.Length * 2) };
            if (!CredWriteW(ref cred, 0)) throw new IOException("Windows could not save the API key.");
        }
        finally { Marshal.ZeroFreeCoTaskMemUnicode(blob); }
    }
    public void Remove(string target)
    {
        if (!CredDeleteW(target, 1, 0) && Marshal.GetLastWin32Error() != 1168)
            throw new IOException("Remove the unused API key from Windows Credential Manager.");
    }
}

internal sealed record ProfileDraft(string Id,string BaseUrl,string Model,int ContextTokens,int TimeoutSeconds,bool Vision)
{
    internal JsonObject AsJson(string? target)
    {
        JsonObject item = new() { ["id"]=Id, ["baseUrl"]=BaseUrl, ["model"]=Model, ["contextTokens"]=ContextTokens, ["timeoutSeconds"]=TimeoutSeconds, ["vision"]=Vision };
        if (target != null) item["credentialTarget"]=target;
        return item;
    }
}

// Writers compare the original bytes under an exclusive lock before atomically
// replacing the file. Unrecognized rows survive round trips without reinterpretation.
internal sealed class ProfileFile
{
    readonly string path;
    string version;
    List<JsonElement> rows;
    static readonly JsonSerializerOptions Indented = new(){WriteIndented=true};
    ProfileFile(string path,string version,List<JsonElement> rows) { this.path=path; this.version=version; this.rows=rows; }
    internal IEnumerable<Profile> Profiles => rows.Select(Profile.Parse).OfType<Profile>();

    static (string Version,List<JsonElement> Rows) Read(string path)
    {
        byte[] bytes;
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (file.Length > 32768) throw new InvalidDataException("The profile file exceeds 32 KiB.");
            bytes = new byte[(int)file.Length];
            file.ReadExactly(bytes);
        }
        catch (FileNotFoundException) { return ("missing",[]); }
        catch (DirectoryNotFoundException) { return ("missing",[]); }
        try
        {
            ReadOnlyMemory<byte> json = bytes;
            if (json.Span.StartsWith(new byte[]{239,187,191})) json = json[3..];
            using var doc = JsonDocument.Parse(json,new JsonDocumentOptions { MaxDepth=5 });
            var array=doc.RootElement;
            if (array.ValueKind!=JsonValueKind.Array || array.GetArrayLength()>32) throw new InvalidDataException("The profile file must contain a list of up to 32 entries.");
            var entries=array.EnumerateArray().Select(r=>r.Clone()).ToList();
            var names=entries.Select(e=>Field.Text(e,"id")).Where(id=>id.Length>0).ToArray();
            if (names.Distinct(StringComparer.OrdinalIgnoreCase).Count()!=names.Length)
                throw new InvalidDataException("The profile file contains duplicate names.");
            return (Convert.ToHexString(SHA256.HashData(bytes)),entries);
        }
        catch (JsonException) { throw new InvalidDataException("The profile file contains invalid JSON. Your existing data was preserved."); }
    }
    internal static ProfileFile Open(string directory)
    {
        string path=Path.Combine(directory,"profiles.json");
        var read=Read(path);
        return new(path,read.Version,read.Rows);
    }
    int Find(string id) => rows.FindIndex(e=>string.Equals(Field.Text(e,"id"),id,StringComparison.OrdinalIgnoreCase));
    Profile Existing(string id)
    {
        int i=Find(id);
        if (i<0 || Profile.Parse(rows[i]) is not { } parsed || parsed.Id!=id) throw new InvalidDataException("The selected profile is invalid.");
        return parsed;
    }
    FileStream Lock()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var gate=new FileStream(path+".lock",FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);
        try { CheckVersion(); return gate; }
        catch { gate.Dispose(); throw; }
    }
    void CheckVersion()
    {
        if (Read(path).Version!=version) throw new InvalidDataException("The profile file has changed. Reopen the editor to load the latest version.");
    }
    void Commit(List<JsonElement> next)
    {
        byte[] bytes=JsonSerializer.SerializeToUtf8Bytes(next,Indented);
        if(bytes.Length>32768 || next.Count>32) throw new InvalidDataException("The profile file has reached its size or entry limit.");
        string temporary=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try
        {
            using(var output=new FileStream(temporary,FileMode.CreateNew,FileAccess.Write,FileShare.None))
            { output.Write(bytes); output.Flush(true); }
            CheckVersion();
            File.Move(temporary,path,true);
            rows=next;
            version=Convert.ToHexString(SHA256.HashData(bytes));
        }
        finally { if(File.Exists(temporary)) File.Delete(temporary); }
    }
    internal void Save(ProfileDraft draft,string? existing,VaultChange change,string secret,IProfileVault vault)
    {
        using var gate=Lock();
        var previous=existing==null ? null : Existing(existing);
        if ((existing==null && Find(draft.Id)>=0) || (existing!=null && draft.Id!=existing))
            throw new InvalidDataException("That profile name is already in use or has changed.");
        string? target=change switch { VaultChange.Keep=>previous?.Credential, VaultChange.Remove=>null,
            VaultChange.Replace=>Profile.NewCredentialTarget(draft.Id), _=>throw new ArgumentOutOfRangeException(nameof(change)) };
        var entry=JsonSerializer.SerializeToElement(draft.AsJson(target));
        var parsed=Profile.Parse(entry) ?? throw new InvalidDataException("Check the profile name, model ID, context size and time limit. Enter an HTTP or HTTPS base URL without credentials, a query string or a fragment.");
        if (draft.Id.Length>48) throw new InvalidDataException("Use up to 48 characters for the in-game profile name.");
        if (change==VaultChange.Keep && target!=null && previous?.Endpoint!=parsed.Endpoint)
            throw new InvalidDataException("After changing the URL, enter a new API key or remove the saved key from this profile.");
        var next=new List<JsonElement>(rows);
        if (existing==null) next.Add(entry); else next[Find(existing)]=entry;
        bool staged=false;
        try
        {
            if (change==VaultChange.Replace)
            {
                if (secret.Length is 0 or >1280 || secret.Any(c=>c is <'!' or >'~')) throw new InvalidDataException("Use 1 to 1280 printable ASCII characters for the API key, without spaces.");
                vault.Write(target!,secret);
                staged=true;
            }
            Commit(next);
        }
        catch { if (staged) vault.Remove(target!); throw; }
        if (change!=VaultChange.Keep && previous?.Credential is { } old) vault.Remove(old);
    }
    // Keys saved before the product rename use the legacy Credential Manager prefix. A start copies
    // each one to a new target, reads it back and commits profiles.json, but never deletes in the
    // same run. Credential Manager is shared by every installation of this Windows user, so the
    // journal records each target this installation creates, and only journaled targets are ever
    // removed: the legacy entry once profiles.json, read fresh from disk and unchanged for a minute,
    // references the new key, and a staged copy that an interrupted run never committed. A failed
    // removal stays journaled for the next start; a verified, committed key is never rolled back.
    internal static int MigrateLegacyCredentials(string directory,IProfileVault vault)
    {
        var file=Open(directory);
        string journalPath=Path.Combine(directory,JournalName);
        if (!File.Exists(journalPath) && !file.Profiles.Any(p=>p.Credential is { } target && Profile.IsLegacyCredential(target))) return 0;
        using var gate=file.Lock();
        var journal=ReadJournal(journalPath);
        var referenced=file.rows.Select(row=>Field.Text(row,"credentialTarget")).Where(t=>t.Length>0).ToHashSet(StringComparer.OrdinalIgnoreCase);
        bool settled=File.GetLastWriteTimeUtc(file.path)<=DateTime.UtcNow-SettleTime;
        int changed=0;
        bool deferred=false;
        var pending=new List<MigrationEntry>();
        foreach (var entry in journal)
        {
            bool keep=false;
            foreach (string target in new[]{entry.Target,entry.Legacy})
            {
                if (referenced.Contains(target)) continue;
                if (target==entry.Legacy && !settled) { keep=true; continue; }
                try { vault.Remove(target); changed++; }
                catch (IOException) { keep=deferred=true; }
            }
            if (keep) pending.Add(entry);
        }
        if (pending.Count!=journal.Count) WriteJournal(journalPath,journal=pending);
        for (int i=0;i<file.rows.Count;i++)
        {
            // A row whose legacy key still has a pending entry waits until that entry is settled, so a
            // removal Windows keeps refusing never stages another copy or grows the journal.
            if (Profile.Parse(file.rows[i]) is not { Credential: { } old } profile || !Profile.IsLegacyCredential(old) ||
                journal.Any(e=>string.Equals(e.Legacy,old,StringComparison.OrdinalIgnoreCase)) || vault.Read(old) is not { } secret) continue;
            var entry=new MigrationEntry(profile.Id,old,Profile.NewCredentialTarget(profile.Id));
            var row=JsonNode.Parse(file.rows[i].GetRawText())!.AsObject();
            row["credentialTarget"]=entry.Target;
            var next=new List<JsonElement>(file.rows);
            next[i]=JsonSerializer.SerializeToElement(row);
            bool staged=false;
            try
            {
                journal.Add(entry);
                WriteJournal(journalPath,journal);
                vault.Write(entry.Target,secret);
                staged=true;
                if (vault.Read(entry.Target)!=secret) throw new IOException("Windows could not verify the migrated API key.");
                file.Commit(next);
            }
            catch
            {
                // A copy that cannot be removed now stays journaled and goes on a later start.
                try
                {
                    if (staged) vault.Remove(entry.Target);
                    journal.Remove(entry);
                    WriteJournal(journalPath,journal);
                }
                catch (Exception cleanup) when (cleanup is IOException or UnauthorizedAccessException) { }
                throw;
            }
            changed++;
        }
        if (deferred) throw new IOException("Setup could not remove a replaced API key and retries on the next start.");
        return changed;
    }
    const string JournalName="credential-migration.json";
    static readonly TimeSpan SettleTime=TimeSpan.FromSeconds(60);
    const int JournalEntryLimit=64, JournalByteLimit=32768;
    static readonly JsonSerializerOptions JournalJson=new(){ PropertyNamingPolicy=JsonNamingPolicy.CamelCase, WriteIndented=true };
    internal sealed record MigrationEntry(string Id,string Legacy,string Target);
    static List<MigrationEntry> ReadJournal(string path)
    {
        if (!File.Exists(path)) return [];
        try
        {
            if (new FileInfo(path).Length>JournalByteLimit) throw new InvalidDataException("The credential migration journal exceeds 32 KiB.");
            var entries=JsonSerializer.Deserialize<List<MigrationEntry>>(File.ReadAllBytes(path),JournalJson);
            if (entries==null || entries.Count>JournalEntryLimit || entries.Any(e=>e is not { Id: { } id, Legacy: { } legacy, Target: { } target } ||
                !Profile.IsLegacyCredential(legacy) || !Profile.OwnsCredential(id,legacy) || Profile.IsLegacyCredential(target) || !Profile.OwnsCredential(id,target)))
                throw new InvalidDataException("The credential migration journal is invalid.");
            return entries;
        }
        catch (JsonException) { throw new InvalidDataException("The credential migration journal is invalid."); }
    }
    static void WriteJournal(string path,List<MigrationEntry> entries)
    {
        if (entries.Count==0) { File.Delete(path); return; }
        byte[] bytes=JsonSerializer.SerializeToUtf8Bytes(entries,JournalJson);
        if (entries.Count>JournalEntryLimit || bytes.Length>JournalByteLimit)
            throw new InvalidDataException("The credential migration journal has reached its size or entry limit.");
        string temporary=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try
        {
            using(var output=new FileStream(temporary,FileMode.CreateNew,FileAccess.Write,FileShare.None))
            { output.Write(bytes); output.Flush(true); }
            File.Move(temporary,path,true);
        }
        finally { if(File.Exists(temporary)) File.Delete(temporary); }
    }
    // Runs before each host launch, and only while every host this installation keeps, including
    // the rollback slot, reads the product prefix. A failure leaves every referenced key in place
    // and never blocks the start; only fixed text reaches the setup log, never a target or a secret.
    internal static void MigrateOnStart(string directory,IProfileVault vault,Func<bool> keptHostsAcceptProductCredentials,
        Action<string,string,Exception?> record)
    {
        try
        {
            if (keptHostsAcceptProductCredentials() && MigrateLegacyCredentials(directory,vault)>0) record("credential-migration","completed",null);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException)
        { record("credential-migration","failed",ex); }
    }
    internal void Delete(string id,IProfileVault vault)
    {
        using var gate=Lock();
        var previous=Existing(id);
        var next=new List<JsonElement>(rows);
        next.RemoveAt(Find(id));
        Commit(next);
        if(previous.Credential!=null) vault.Remove(previous.Credential);
    }
}

public static class ProfileEditor
{
    public static void ShowFor(IWin32Window owner,string dataDirectory)
    {
        ProfileFile file;
        try { file=ProfileFile.Open(dataDirectory); }
        catch(Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException)
        { MessageBox.Show(owner,Message(ex),"Mother Brain profiles",MessageBoxButtons.OK,MessageBoxIcon.Warning); return; }
        using var form = new Form { Text="Mother Brain profiles", StartPosition=FormStartPosition.CenterParent,
            AutoScaleMode=AutoScaleMode.Dpi, MinimumSize=new Size(660,560), ClientSize=new Size(690,560) };
        var layout = new TableLayoutPanel { Dock=DockStyle.Fill,Padding=new Padding(14),ColumnCount=2,AutoScroll=true };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        form.Controls.Add(layout);
        void Row(string label,Control input)
        {
            int row=layout.RowCount++;
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.Controls.Add(new Label { Text=label,AutoSize=true,Anchor=AnchorStyles.Left,Margin=new Padding(2,6,14,6) },0,row);
            input.Dock=DockStyle.Fill;
            layout.Controls.Add(input,1,row);
        }
        ComboBox Combo() => new(){ DropDownStyle=ComboBoxStyle.DropDownList };
        var selection=Combo(); var name=new TextBox{MaxLength=48}; var url=new TextBox{MaxLength=2048};
        var model=new TextBox{MaxLength=160}; var context=new NumericUpDown{Minimum=1024,Maximum=1048576};
        var timeout=new NumericUpDown{Minimum=1,Maximum=60}; var vision=new CheckBox{ Text="Allow schematic maps",AutoSize=true };
        var change=Combo(); change.Items.AddRange(["Keep current key","Set a new key","Remove key"]);
        var secret=new TextBox{UseSystemPasswordChar=true,MaxLength=1280};
        var status=new Label {AutoSize=true,MaximumSize=new Size(430,0)};
        Row("Profile",selection); Row("In-game profile name",name); Row("OpenAI-compatible base URL",url); Row("Model ID",model);
        Row("Context size in tokens",context); Row("Timeout in seconds",timeout); Row("Image support",vision);
        Row("Windows credential",change); Row("New API key",secret); Row("",status);
        var actions=new FlowLayoutPanel{ AutoSize=true };
        var save=new Button{Text="Save",AutoSize=true}; var delete=new Button{Text="Delete profile",AutoSize=true};
        var close=new Button{Text="Close",AutoSize=true,DialogResult=DialogResult.Cancel};
        var memory=new Button{Text="World memory…",AutoSize=true};
        memory.Click+=(_,_)=>ShowWorldsFor(form,dataDirectory);
        actions.Controls.AddRange([save,delete,memory,close]); Row("",actions); form.CancelButton=close;
        var vault=new WindowsProfileVault();
        string? Selected() => selection.SelectedIndex>0 ? selection.SelectedItem?.ToString() : null;
        void Populate(string? selected)
        {
            selection.Items.Clear(); selection.Items.Add("(New profile)");
            selection.Items.AddRange(file.Profiles.Select(p=>p.Id).Order().ToArray());
            selection.SelectedIndex=selected==null ? 0 : Math.Max(0,selection.Items.IndexOf(selected));
        }
        selection.SelectedIndexChanged+=(_,_) =>
        {
            var p=file.Profiles.FirstOrDefault(p=>p.Id==Selected());
            name.ReadOnly=p!=null; delete.Enabled=p!=null; name.Text=p?.Id??"";
            url.Text=p==null ? "" : p.Endpoint.AbsoluteUri[..^"/chat/completions".Length]; model.Text=p?.Model??"";
            context.Value=p?.ContextTokens??32768; timeout.Value=p?.TimeoutSeconds??8; vision.Checked=p?.Vision??false;
            change.SelectedIndex=0; secret.Clear(); status.Text=p?.Credential==null ? "No API key is assigned." : "The API key is stored in Windows Credential Manager.";
        };
        change.SelectedIndexChanged+=(_,_)=>{ secret.Enabled=change.SelectedIndex==1; secret.Clear(); };
        save.Click+=(_,_)=>
        {
            try
            {
                string id=name.Text.Trim();
                file.Save(new(id,url.Text.Trim(),model.Text.Trim(),(int)context.Value,(int)timeout.Value,vision.Checked),
                    Selected(),(VaultChange)change.SelectedIndex,secret.Text,vault);
                secret.Clear(); Populate(id);
                status.Text="Profile saved. The host will load it for the next map session.";
            }
            catch(Exception ex) when(ex is IOException or UnauthorizedAccessException or InvalidDataException) { status.Text=Message(ex); }
        };
        delete.Click+=(_,_)=> {
            if(Selected() is not { } id || MessageBox.Show(form,$"Delete profile {id} and its saved API key?","Delete profile",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return;
            try { file.Delete(id,vault); Populate(null); }
            catch(Exception ex) when(ex is IOException or UnauthorizedAccessException or InvalidDataException) { status.Text=Message(ex); }
        };
        Populate(null);
        form.ShowDialog(owner);
    }
    public static void ShowWorldsFor(IWin32Window owner,string dataDirectory)
    {
        using var dialog=new Form { Text="Local world memory",StartPosition=FormStartPosition.CenterParent,
            AutoScaleMode=AutoScaleMode.Dpi,ClientSize=new Size(740,480),MinimumSize=new Size(560,400) };
        var layout=new TableLayoutPanel { Dock=DockStyle.Fill,ColumnCount=1,RowCount=4,Padding=new Padding(12) };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize)); layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent,100)); layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        dialog.Controls.Add(layout);
        var select=new ComboBox {Dock=DockStyle.Fill,DropDownStyle=ComboBoxStyle.DropDownList,DisplayMember=nameof(WorldSummary.World)};
        var info=new Label {Dock=DockStyle.Fill,AutoSize=true};
        var preview=new TextBox {Dock=DockStyle.Fill,Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical};
        var buttons=new FlowLayoutPanel {Dock=DockStyle.Fill,AutoSize=true};
        var next=new Button {AutoSize=true,Text="Load more worlds"};
        var erase=new Button {AutoSize=true,Text="Delete selected world"};
        var close=new Button {AutoSize=true,Text="Close",DialogResult=DialogResult.Cancel};
        buttons.Controls.AddRange([next,erase,close]); dialog.CancelButton=close;
        layout.Controls.Add(select,0,0); layout.Controls.Add(info,0,1); layout.Controls.Add(preview,0,2); layout.Controls.Add(buttons,0,3);
        string after="";
        void Page(bool reset)
        {
            if(reset) { after=""; select.Items.Clear(); preview.Clear(); erase.Enabled=false; }
            var worlds=WorldMemory.List(dataDirectory,after);
            select.Items.AddRange(worlds);
            if(worlds.Length>0) after=worlds[^1].World;
            next.Enabled=worlds.Length==128;
            if(select.Items.Count==0) info.Text="This host has no saved world episodes.";
            else if(select.SelectedIndex<0) select.SelectedIndex=0;
        }
        bool Readable(Exception ex) => ex is IOException or InvalidDataException or UnauthorizedAccessException or DllNotFoundException or EntryPointNotFoundException;
        select.SelectedIndexChanged+=(_,_)=>{
            if(select.SelectedItem is not WorldSummary w) return;
            try
            {
                info.Text=$"{w.Episodes} episodes, {w.Checkpoints} checkpoints, last tick {w.LastTick}. Showing up to eight recent reports across all branches of this world.";
                preview.Text=string.Join("\r\n\r\n",WorldMemory.Inspect(dataDirectory,w.World));
                erase.Enabled=true;
            }
            catch(Exception ex) when(Readable(ex)) { erase.Enabled=false; preview.Clear(); info.Text="World memory is temporarily unavailable."; }
        };
        next.Click+=(_,_)=>{try { Page(false); } catch(Exception ex) when(Readable(ex)) { info.Text="Could not load the list of worlds."; }};
        erase.Click+=(_,_)=>{
            if(select.SelectedItem is not WorldSummary w || MessageBox.Show(dialog,
                $"Delete all {w.Episodes} episodes and every branch of {w.World} from this host? The world will start with empty memory the next time it loads.",
                "Delete world memory",MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)!=DialogResult.Yes) return;
            try
            {
                bool deleted=WorldMemory.Delete(dataDirectory,w); Page(true);
                if (!deleted) info.Text="World data changed. Check the updated selection.";
            }
            catch(Exception ex) when(Readable(ex)) { info.Text="Could not delete the data. Close active AI sessions for this world and check file permissions."; }
        };
        try { Page(true); }
        catch(Exception ex) when(Readable(ex)) { erase.Enabled=false; next.Enabled=false; info.Text="Could not load the list of worlds."; }
        dialog.ShowDialog(owner);
    }
    static string Message(Exception error) => error is InvalidDataException ? error.Message :
        "Could not access the profile file or Windows Credential Manager. Check your permissions and whether another process is editing the file.";
}
