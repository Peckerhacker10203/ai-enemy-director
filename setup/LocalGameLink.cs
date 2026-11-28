using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;

namespace EnemyDirector.Setup;

internal sealed record LocalGameLink(string Config, string KeyFile)
{
    public const int Port = 61346;

    // Factorio's graphical multiplayer host reads these options from [other].
    internal static LocalGameLink Prepare(string root, string? original = null, string series="2.0")
    {
        if (series is not ("2.0" or "2.1")) throw new ArgumentException("Unknown Factorio release series.");
        var folder = new DirectoryInfo(Path.Combine(root,"factorio-"+series+"-host"));
        var current = WindowsIdentity.GetCurrent().User ?? throw new IOException("Could not identify the current Windows user.");
        var acl = new DirectorySecurity();
        acl.SetAccessRuleProtection(true,false);
        acl.AddAccessRule(new FileSystemAccessRule(current,FileSystemRights.FullControl,
            InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
        if (!folder.Exists) FileSystemAclExtensions.Create(folder,acl);
        else folder.SetAccessControl(acl);
        var link = new LocalGameLink(Path.Combine(folder.FullName,"config.ini"),Path.Combine(folder.FullName,"rcon.key"));
        if (!File.Exists(link.KeyFile)) WriteAtomic(link.KeyFile,Convert.ToHexString(RandomNumberGenerator.GetBytes(32)));
        string secret = File.ReadAllText(link.KeyFile).Trim();
        if (secret.Length!=64 || !secret.All(char.IsAsciiHexDigit)) throw new InvalidDataException("Invalid local RCON key.");
        original ??= Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),"Factorio","config","config.ini");
        var source = File.Exists(link.Config) ? link.Config : original;
        var lines = File.Exists(source) ? File.ReadAllLines(source).ToList() :
            new List<string>{"[path]","read-data=__PATH__system-read-data__","write-data=__PATH__system-write-data__"};
        var result = new List<string>();
        bool other=false, installed=false;
        foreach (var line in lines)
        {
            var field = line.Trim();
            if (field.StartsWith('[')) other=field.Equals("[other]",StringComparison.OrdinalIgnoreCase);
            if (other && (field.Split('=',2)[0].Trim().Equals("local-rcon-password",StringComparison.OrdinalIgnoreCase) ||
                          field.Split('=',2)[0].Trim().Equals("local-rcon-socket",StringComparison.OrdinalIgnoreCase))) continue;
            result.Add(line);
            if (!installed && other && field.StartsWith('['))
            {
                result.Add($"local-rcon-socket=127.0.0.1:{Port}");
                result.Add("local-rcon-password="+secret);
                installed=true;
            }
        }
        if (!installed) result.AddRange(["","[other]",$"local-rcon-socket=127.0.0.1:{Port}","local-rcon-password="+secret]);
        if (!File.Exists(link.Config) || !lines.SequenceEqual(result)) WriteAtomic(link.Config,string.Join(Environment.NewLine,result)+Environment.NewLine);
        return link;
    }

    private static void WriteAtomic(string path, string value)
    {
        var temp = path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try
        {
            File.WriteAllText(temp,value,new UTF8Encoding(false));
            File.Move(temp,path,true);
        }
        finally { File.Delete(temp); }
    }
}
