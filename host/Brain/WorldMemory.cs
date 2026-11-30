using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace EnemyDirector.Brain;

internal sealed record WorldSummary(string World, long Episodes, long Checkpoints, long LastTick);
internal static class WorldMemory
{
    static string Database(string directory) => Path.Combine(directory,"experience.sqlite3");
    internal static FileStream Lease(string directory,string world,bool exclusive)
    {
        if (!Field.Id(world)) throw new InvalidDataException("Invalid world ID.");
        string locks = Path.Combine(directory,"memory-locks");
        Directory.CreateDirectory(locks);
        string key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(world)));
        return new FileStream(Path.Combine(locks,key+".lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,exclusive ? FileShare.None : FileShare.ReadWrite);
    }
    static long Number(string value) => long.Parse(value,CultureInfo.InvariantCulture);
    static WorldSummary Summary(string[] row) => new(row[0],Number(row[1]),Number(row[2]),Number(row[3]));
    internal static WorldSummary[] List(string directory,string after = "")
    {
        string path = Database(directory);
        if (!File.Exists(path)) return [];
        using var db = new Sqlite(path,readOnly:true);
        return db.Rows("SELECT world,count(id),count(*),max(tick) FROM episodes WHERE world>? GROUP BY world ORDER BY world LIMIT 128", after)
            .Select(Summary).ToArray();
    }
    internal static string[] Inspect(string directory,string world)
    {
        if (!Field.Id(world)) return [];
        using var db = new Sqlite(Database(directory),readOnly:true);
        return db.Rows("SELECT tick,sector,outcome,summary,node,parent FROM episodes WHERE world=? AND id IS NOT NULL ORDER BY tick DESC,node DESC LIMIT 8",world)
            .Select(r=>$"Tick {r[0]} · {r[1]} · {r[2]}\r\n{r[3]}\r\nCheckpoint {r[4]} ← {r[5]}").ToArray();
    }
    internal static bool Delete(string directory,WorldSummary expected)
    {
        using var lease = Lease(directory,expected.World,true);
        using var db = new Sqlite(Database(directory));
        db.One("BEGIN IMMEDIATE");
        try
        {
            var row = db.One("SELECT world,count(id),count(*),max(tick) FROM episodes WHERE world=? GROUP BY world",expected.World);
            bool unchanged = row != null && Summary(row) == expected;
            if (unchanged) db.One("DELETE FROM episodes WHERE world=?",expected.World);
            db.One("COMMIT");
            return unchanged;
        }
        catch { db.One("ROLLBACK"); throw; }
    }
}
