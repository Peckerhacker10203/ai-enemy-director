using System.Diagnostics;

namespace EnemyDirector.Setup;

internal sealed class SetupForm : Form
{
    private readonly Installation install;
    private readonly ComboBox backend = new() { DropDownStyle=ComboBoxStyle.DropDownList, Width=190 };
    private readonly Label hardware = new() { AutoSize=true, MaximumSize=new Size(630,0), Text="Detecting graphics adapters…" };
    private readonly Label amount = new() { AutoSize=true };
    private readonly CheckBox compact = new() { Text="Compact mode — use Laya for tactics and operations", AutoSize=true };
    private readonly Label status = new() { AutoSize=true, MaximumSize=new Size(630,0) };
    private readonly ProgressBar progress = new() { Width=580, Height=12 };
    private readonly Button apply = new() { Text="Set up model host", AutoSize=true };
    private readonly Button cancel = new() { Text="Cancel", AutoSize=true, Enabled=false };
    private readonly Button driver = new() { Text="Check for graphics drivers…", AutoSize=true };
    private readonly CheckBox shortcut = new() { Text="Create a desktop shortcut to the game",AutoSize=true,Checked=true };
    private readonly CheckBox autostart = new() { Text="Start the model host when I sign in to Windows",AutoSize=true };
    private List<Adapter> adapters=[];
    private Version? cuda;
    private CancellationTokenSource? operation;

    public SetupForm(Installation installation)
    {
        install=installation;
        Text="AI Enemy Director for Factorio"; AutoScaleMode=AutoScaleMode.Dpi; StartPosition=FormStartPosition.CenterScreen;
        ClientSize=new Size(690,540); MinimumSize=new Size(630,500);
        var panel=new FlowLayoutPanel{Dock=DockStyle.Fill,FlowDirection=FlowDirection.TopDown,WrapContents=false,AutoScroll=true,Padding=new Padding(20)};
        Controls.Add(panel);
        void Add(Control c) { c.Margin=new Padding(0,4,0,7); panel.Controls.Add(c); }
        Add(new Label{Text="Local decision models",AutoSize=true,Font=new Font(Font.FontFamily,17,FontStyle.Bold)});
        Add(hardware);
        var row = new FlowLayoutPanel { AutoSize=true,WrapContents=false };
        row.Controls.Add(new Label{Text="Runtime",AutoSize=true,Margin=new Padding(0,6,12,0)});
        row.Controls.Add(backend); Add(row);
        backend.Items.AddRange(Catalog.Engines); backend.SelectedIndex=0;
        compact.Checked=install.Read()?.Current.ModelMode=="compact";
        Add(compact); Add(amount); Add(shortcut); Add(autostart);
        var buttons=new FlowLayoutPanel{AutoSize=true}; buttons.Controls.Add(apply);buttons.Controls.Add(cancel); Add(buttons);
        Add(progress); Add(status);
        var stopHost=new Button{Text="Stop model host",AutoSize=true}; Add(stopHost);
        stopHost.Click+=async (_,_)=>await Work("stop-host",async token=>{
            bool stopped=await Task.Run(install.StopHost,token);
            status.Text=stopped?"Stopped the model host and its workers.":"The model host is already stopped.";
        });
        var profiles=new Button{Text="Manage Mother Brain profiles…",AutoSize=true};
        var rollback=new Button{Text="Restore previous package",AutoSize=true};
        var tools=new FlowLayoutPanel{AutoSize=true}; tools.Controls.Add(profiles);tools.Controls.Add(rollback); Add(tools);
        var support=new Button{Text="Save host diagnostics…",AutoSize=true};
        tools.Controls.Add(support);
        support.Click+=(_,_)=>{
            using var save=new SaveFileDialog{FileName="enemy-director-host.json",Filter="Diagnostic report (*.json)|*.json"};
            if(save.ShowDialog(this)!=DialogResult.OK) return;
            try { File.WriteAllText(save.FileName,HostSupport.Export(install)); status.Text="Saved the diagnostic report on this computer."; }
            catch(Exception e){status.Text=e.Message;}
        };
        Add(driver);
        profiles.Click+=(_,_)=>ProfileEditor.ShowFor(this,install.Data);
        rollback.Click+=async (_,_)=>await Work("rollback",async token=>{
            var slot=await install.RollbackAsync(token);
            compact.Checked=slot.ModelMode=="compact";
            status.Text="Restored backend: "+slot.Backend;
        });
        backend.SelectedIndexChanged+=(_,_)=>UpdateAmount();
        compact.CheckedChanged+=(_,_)=>UpdateAmount();
        cancel.Click+=(_,_)=>operation?.Cancel();
        apply.Click+=async (_,_)=>await Work("install",async token=>
        {
            var selected=(string)backend.SelectedItem!;
            var modelMode=compact.Checked?"compact":"dual";
            var notifications=new Progress<string>(message=>status.Text=message);
            await InstallGameAndHost(selected,modelMode,notifications,token);
            if (shortcut.Checked) install.Shortcut(false);
            if (autostart.Checked) install.Shortcut(true);
            status.Text="AI Enemy Director and its Windows host are installed. Use Start.cmd in the extracted package to launch Factorio.";
        });
        driver.Click+=async (_,_)=>await Work("driver",async token=>
        {
            status.Text="Checking Windows Update for graphics drivers…";
            var offers=await Task.Run(()=>DisplayDrivers.Search(adapters),token);
            token.ThrowIfCancellationRequested();
            if (offers.Count==0) {status.Text="Windows Update found no newer driver for this graphics adapter."; return;}
            foreach (var offer in offers)
            {
                if (MessageBox.Show(this,offer.Title+"\n\nOpen Windows Update to review this optional graphics driver?",
                    "Graphics driver",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) continue;
                Process.Start(new ProcessStartInfo("ms-settings:windowsupdate-optionalupdates") { UseShellExecute = true })?.Dispose();
                status.Text="Review the driver in Windows Update. Reopen setup after installation.";
                break;
            }
        });
        Shown+=async (_,_)=>{ try { await Detect(); } catch(Exception e) { status.Text=e.Message; } };
        FormClosing+=(_,e)=>{ if(operation!=null){ operation.Cancel(); e.Cancel=true; } };
    }

    private async Task InstallGameAndHost(string selected, string mode, IProgress<string> progress, CancellationToken token)
    {
        // Reuse the same Steam checks, archive selection and installation lock as Start.cmd.
        string launcher = Path.Combine(AppContext.BaseDirectory, "Install-and-Play.ps1");
        if (!File.Exists(launcher))
            throw new FileNotFoundException("Open setup from the extracted Windows host package.");
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"))
        {
            WorkingDirectory = AppContext.BaseDirectory, UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardOutput = true, RedirectStandardError = true
        };
        string signalName = @"Local\FactorioEnemyDirector-Cancel-" + Guid.NewGuid().ToString("N");
        using var signal = new EventWaitHandle(false,EventResetMode.ManualReset,signalName);
        using var cancel = token.Register(() => signal.Set());
        string[] arguments = ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned", "-File",
            launcher, "-InstallOnly", "-InstallCancelEvent", signalName, "-HostDirectory", install.Root, "-Backend", selected, "-ModelMode", mode];
        foreach (string argument in arguments) start.ArgumentList.Add(argument);
        if (install.SelectedModDirectory() is { } directory)
        {
            start.ArgumentList.Add("-ModDirectory");
            start.ArgumentList.Add(directory);
        }
        using var child = Process.Start(start) ?? throw new IOException("Could not start Windows host setup.");
        async Task ReadProgress()
        {
            while (await child.StandardOutput.ReadLineAsync() is { } line) progress.Report(line);
        }
        Task output = ReadProgress();
        Task<string> error = child.StandardError.ReadToEndAsync();
        await child.WaitForExitAsync();
        await output;
        string message = (await error).Trim();
        token.ThrowIfCancellationRequested();
        if (child.ExitCode != 0)
            throw new IOException(message.Length == 0 ? "Windows host setup did not finish." : message);
    }

    private async Task Detect()
    {
        adapters=await Task.Run(Hardware.Adapters);
        cuda=await Hardware.CudaAsync(default);
        hardware.Text=adapters.Count==0 ? "No graphics adapter was detected. The CPU is available." :
            string.Join("  ·  ",adapters.Select(a=>$"{a.Name} ({a.DedicatedMiB:N0} MiB)")) + (cuda==null?"":$"  ·  CUDA {cuda}");
        UpdateAmount();
    }
    private void UpdateAmount()
    {
        var engine=Catalog.Select((string?)backend.SelectedItem??"auto",adapters,cuda);
        var files=Catalog.Files(engine,compact.Checked?"compact":"dual");
        var missing=files.Where(a=>!File.Exists(Path.Combine(install.Root,"cache",a.Sha256)) ||
            new FileInfo(Path.Combine(install.Root,"cache",a.Sha256)).Length!=a.Size).Sum(a=>a.Size);
        amount.Text=$"{engine}  ·  Estimated download {missing/1e9:F2} GB  ·  {(compact.Checked?"Laya Q8":"Laya Q8 and Liquid Q4")}";
    }
    private async Task Work(string name, Func<CancellationToken,Task> action)
    {
        if(operation!=null)return;
        operation=new(); apply.Enabled=driver.Enabled=backend.Enabled=compact.Enabled=false;cancel.Enabled=true;
        progress.Style=ProgressBarStyle.Marquee;
        HostSupport.Record(install.Data,name,"started");
        try {await action(operation.Token);HostSupport.Record(install.Data,name,"completed");}
        catch(OperationCanceledException){status.Text="Setup canceled. Verified files are cached for the next run.";HostSupport.Record(install.Data,name,"canceled");}
        catch(Exception e){status.Text=e.Message;HostSupport.Record(install.Data,name,"failed",e);}
        finally{operation.Dispose();operation=null;apply.Enabled=driver.Enabled=backend.Enabled=compact.Enabled=true;cancel.Enabled=false;progress.Style=ProgressBarStyle.Blocks;UpdateAmount();}
    }
}
