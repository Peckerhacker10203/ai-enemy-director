namespace EnemyDirector.Host;

// An I/O failure the host raises itself with fixed text, so its message may be logged.
// Its text is fixed apart from numeric status codes: never a path, a user name or other local data.
internal sealed class HostFault(string message) : IOException(message) { }

// host.log and the console output may be shared by players. Framework exception messages
// can carry local paths with the Windows user name, so only fixed text is logged.
internal static class LogReason
{
    public static string Of(Exception e) => e switch
    {
        HostFault or InvalidDataException or PlatformNotSupportedException => $"{e.GetType().Name}: {e.Message}",
        ArgumentException when e.GetType() == typeof(ArgumentException) => $"{e.GetType().Name}: {e.Message}",
        FileNotFoundException missing => $"{e.GetType().Name}: missing {Path.GetFileName(missing.FileName)}",
        System.ComponentModel.Win32Exception native => $"{e.GetType().Name}: native={native.NativeErrorCode}",
        _ => e.GetType().Name
    };
}
