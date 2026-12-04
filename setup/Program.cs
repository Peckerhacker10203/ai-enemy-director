using System.Text.Json;
using EnemyDirector.Shared;

namespace EnemyDirector.Setup;

internal static class Program
{
    internal static string DefaultRoot => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"FactorioEnemyDirector");
    internal static string Payload => Path.Combine(AppContext.BaseDirectory,"EnemyDirector.Host.dll");

    [STAThread]
    public static int Main(string[] args)
    {
        bool gui = args.Length == 0;
        string? journal = null, action = null;
        try
        {
            if (gui)
            {
                ApplicationConfiguration.Initialize();
                var installation=new Installation(DefaultRoot);
                if (!ProjectNoticeForm.Review(installation.Data)) return 2;
                Application.Run(new SetupForm(installation));
                return 0;
            }
            if (args is ["--show-project-notice"]) { Console.Write(ProjectNotice.Text); return 0; }
            if (args is ["--help"])
            {
                Console.WriteLine("""
                    EnemyDirector.Setup [COMMAND] [--root PATH]
                    Copyright (c) 2026 Enemy Director contributors
                    With no arguments, open the model host setup window.
                    --probe      Show detected hardware, selected backend and download sizes.
                    --install    Verify or install the host. Options: --import PATH, --offline,
                                 --backend auto|cpu|vulkan|cuda-13.5|cuda-12.4
                                 Setup keeps the backend until another one or auto is named.
                    --start-host Start only the local host. Options: --factorio-series 2.0|2.1,
                                 --port PORT, --legacy-rcon, --mod-directory PATH
                    --play       Start the host and Factorio through Steam. Options:
                                 --mod-directory PATH, --factorio-series 2.0|2.1, --legacy-rcon
                    --stop-host  Stop this installation's host and its workers.
                    --profiles   Manage optional Mother Brain profiles and world memory.
                    --support    Save host diagnostics. Requires --output FILE.
                    --rollback   Restore the previous verified host installation.
                    --check-rollback  Check the explicitly restored slot (exit 3 if unavailable).
                    --show-project-notice    Display the Windows host notice.
                    --check-project-notice   Check this installation's acknowledgment (exit 2 if missing).
                                             Add --accept-project-notice to acknowledge it explicitly,
                                             or --decline-project-notice to exit without changes.
                    --review-project-notice  Open the first-use dialog if acknowledgment is needed.
                    """);
                return 0;
            }
            var verb = args[0];
            bool accept=false, decline=false;
            string? series=null; bool legacyOverride=false; int? hostPort=null;
            string root=DefaultRoot; string? backend=null, import=null, output=null, modDirectory=null; bool offline=false;
            string? cancelEvent=null;
            for (int i=1;i<args.Length;i++)
            {
                switch(args[i])
                {
                    case "--root" when i+1<args.Length: root=args[++i]; break;
                    case "--accept-project-notice" when verb=="--check-project-notice": accept=true; break;
                    case "--decline-project-notice" when verb=="--check-project-notice": decline=true; break;
                    case "--mod-directory" when (verb is "--play" or "--start-host" or "--remember-launch") && i+1<args.Length: modDirectory=Path.GetFullPath(args[++i]); break;
                    case "--backend" when i+1<args.Length: backend=args[++i]; break;
                    case "--model-mode":
                        Console.Error.WriteLine("Setup ignores --model-mode. The host runs d1-2B for every decision, so there is only one mode.");
                        if (i+1<args.Length && !args[i+1].StartsWith("--")) i++;
                        break;
                    case "--cancel-event" when verb=="--install" && i+1<args.Length:
                        cancelEvent=args[++i]; break;
                    case "--import" when i+1<args.Length: import=Path.GetFullPath(args[++i]); break;
                    case "--output" when i+1<args.Length: output=Path.GetFullPath(args[++i]); break;
                    case "--offline": offline=true; break;
                    case "--factorio-series" when (verb is "--play" or "--start-host" or "--remember-launch") && i+1<args.Length:
                        series=args[++i]; if(series is not ("2.0" or "2.1")) throw new ArgumentException("Unknown Factorio release series."); break;
                    case "--legacy-rcon" when verb is "--play" or "--start-host" or "--remember-launch": legacyOverride=true; break;
                    case "--port" when (verb is "--start-host" or "--remember-launch") && i+1<args.Length:
                        if (!int.TryParse(args[++i],out var port) || port is <1 or >65535) throw new ArgumentException("Invalid UDP port.");
                        hostPort=port; break;
                    default: throw new ArgumentException("Unknown or incomplete option.");
                }
            }
            var install = new Installation(root);
            if (accept && decline) throw new ArgumentException("Choose either acceptance or decline.");
            if (decline) { Console.Error.WriteLine("Setup stopped at the user's request."); return 2; }
            if (verb is "--review-project-notice" or "--check-project-notice" or "--install" or "--rollback" or "--start-host" or "--play" or "--remember-launch" or "--profiles" or "--support")
            {
                if (accept) ProjectNotice.Acknowledge(install.Data);
                if (!ProjectNotice.Acknowledged(install.Data))
                {
                    if (verb != "--review-project-notice") { Console.Error.WriteLine(ProjectNotice.Required); return 2; }
                    ApplicationConfiguration.Initialize();
                    if (!ProjectNoticeForm.Review(install.Data)) return 2;
                }
                if (verb is "--review-project-notice" or "--check-project-notice") return 0;
            }
            bool? legacy = legacyOverride ? true : series==null ? null : series=="2.0";
            if (verb is "--install" or "--rollback" or "--start-host" or "--play" ||
                (verb == "--stop-host" && ProjectNotice.Acknowledged(install.Data))) {
                journal=install.Data;
                action=verb[2..];
                HostSupport.Record(journal,action,"started");
            }
            int Success() { if (journal!=null) HostSupport.Record(journal,action!,"completed"); return 0; }
            switch (verb)
            {
                case "--profiles": ApplicationConfiguration.Initialize(); ProfileEditor.ShowFor(null!,install.Data); return 0;
                case "--support":
                    if(output==null) throw new ArgumentException("--support requires --output FILE.");
                    File.WriteAllText(output, HostSupport.Export(install)); return 0;
                case "--rollback": Console.WriteLine(JsonSerializer.Serialize(install.RollbackAsync(default).GetAwaiter().GetResult())); return Success();
                case "--check-rollback": return install.VerifiedRollbackAsync(default).GetAwaiter().GetResult() ? 0 : 3;
                case "--remember-launch":
                    if (series==null || modDirectory==null) throw new ArgumentException("Select the game series and mod directory.");
                    install.RememberLaunch(legacy!.Value,hostPort ?? 61344,series,modDirectory);
                    return Success();
                case "--start-host": install.StartHost(legacy,hostPort,series,modDirectory,()=>MigrateCredentials(install)); return Success();
                case "--stop-host": Console.WriteLine(install.StopHost() ? "Stopped the model host." : "The model host is already stopped."); return Success();
                case "--play":
                    var game=install.StartHost(legacy,series==null ? null : 61344,series,modDirectory,()=>MigrateCredentials(install));
                    Installation.LaunchSteam(game.ModDirectory,game.Config); return Success();
                case "--probe":
                case "--install":
                    var adapters=Hardware.Adapters();
                    var cuda=Hardware.CudaAsync(default).GetAwaiter().GetResult();
                    var engine=Catalog.Select(install.Choice(backend),adapters,cuda);
                    if (verb=="--probe")
                    {
                        var files=Catalog.Files(engine);
                        Console.WriteLine(JsonSerializer.Serialize(new {adapters,cuda=cuda?.ToString(),backend=engine,advice=Catalog.Advice(engine,adapters),
                            files=files.Select(a=>new {a.Name,a.Size}),bytes=files.Sum(a=>a.Size)}));
                    }
                    else
                    {
                        if (Catalog.Advice(engine,adapters) is { } advice) Console.Error.WriteLine(advice);
                        using var cancel = new CancellationTokenSource();
                        using var signal = cancelEvent==null ? null : EventWaitHandle.OpenExisting(cancelEvent);
                        var poll = signal==null ? null : new System.Threading.Timer(_ =>
                        {
                            if (signal.WaitOne(0)) cancel.Cancel();
                        },null,TimeSpan.Zero,TimeSpan.FromMilliseconds(200));
                        try
                        {
                            Console.WriteLine(JsonSerializer.Serialize(install.InstallBestAsync(backend,adapters,cuda,Payload,import,offline,
                                new Progress<string>(s=>Console.Error.WriteLine(s)),cancel.Token).GetAwaiter().GetResult()));
                        }
                        finally { poll?.DisposeAsync().AsTask().GetAwaiter().GetResult(); }
                    }
                    return Success();
                default: throw new ArgumentException("Unknown command. Use --help to list the available commands.");
            }
        }
        catch (Exception error)
        {
            if(journal!=null) HostSupport.Record(journal,action!,"failed",error);
            if (gui)
                MessageBox.Show(error.Message,"AI Enemy Director",MessageBoxButtons.OK,MessageBoxIcon.Error);
            Console.Error.WriteLine(error.Message);
            return 1;
        }
    }

    static void MigrateCredentials(Installation install) =>
        ProfileFile.MigrateOnStart(install.Data,new WindowsProfileVault(),install.KeptHostsAcceptProductCredentials,
            (operation,result,failure)=>HostSupport.Record(install.Data,operation,result,failure));
}
