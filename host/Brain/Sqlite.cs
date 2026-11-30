using System.Globalization;
using System.Runtime.InteropServices;
using EnemyDirector.Host;

namespace EnemyDirector.Brain;

// The Windows system SQLite ABI uses UTF-8 paths/values and cdecl. Bound values are
// copied by SQLite before the managed marshaler releases the temporary UTF-8 buffer.
sealed class Sqlite : IDisposable
{
    const string Library = "winsqlite3.dll";
    const CallingConvention Cdecl = CallingConvention.Cdecl;
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_open_v2([MarshalAs(UnmanagedType.LPUTF8Str)] string path, out IntPtr db, int flags, IntPtr vfs);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_close_v2(IntPtr db);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_busy_timeout(IntPtr db, int milliseconds);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_prepare_v2(IntPtr db, [MarshalAs(UnmanagedType.LPUTF8Str)] string sql, int length, out IntPtr statement, IntPtr tail);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_bind_text(IntPtr statement, int index, [MarshalAs(UnmanagedType.LPUTF8Str)] string text, int length, IntPtr destructor);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_step(IntPtr statement);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_column_count(IntPtr statement);
    [DllImport(Library, CallingConvention=Cdecl)] static extern IntPtr sqlite3_column_text(IntPtr statement, int column);
    [DllImport(Library, CallingConvention=Cdecl)] static extern int sqlite3_finalize(IntPtr statement);
    IntPtr db;

    public Sqlite(string path, bool readOnly = false)
    {
        try
        {
            int access = readOnly ? 0x0001 : 0x0002 | 0x0004;
            Check(sqlite3_open_v2(path, out db, access | 0x10000, IntPtr.Zero));
            Check(sqlite3_busy_timeout(db, 150));
        }
        catch { Dispose(); throw; }
    }
    static void Check(int status)
    {
        if (status != 0) throw new HostFault($"SQLite error {status.ToString(CultureInfo.InvariantCulture)}");
    }
    public string[]? One(string sql, params string[] values) => Rows(sql, values).FirstOrDefault();
    public IEnumerable<string[]> Rows(string sql, params string[] values)
    {
        Check(sqlite3_prepare_v2(db, sql, -1, out var statement, IntPtr.Zero));
        try
        {
            for (int i = 0; i < values.Length; i++)
                Check(sqlite3_bind_text(statement, i + 1, values[i], -1, new IntPtr(-1)));
            while (true)
            {
                int status = sqlite3_step(statement);
                if (status == 101) yield break; // SQLITE_DONE
                if (status != 100) Check(status);
                var columns = new string[sqlite3_column_count(statement)];
                for (int i = 0; i < columns.Length; i++)
                    columns[i] = Marshal.PtrToStringUTF8(sqlite3_column_text(statement, i)) ?? "";
                yield return columns;
            }
        }
        finally { sqlite3_finalize(statement); }
    }
    public void Dispose()
    {
        if (db != IntPtr.Zero) sqlite3_close_v2(db);
        db = IntPtr.Zero;
    }
}
