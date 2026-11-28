#requires -Version 5.1
<#
.SYNOPSIS
Installs Enemy Director and starts the local model host and Factorio through Steam.
.DESCRIPTION
Install verifies the host and its cache. Play reuses a matching installation. Stop,
Profiles and Diagnostics manage this host without launching Factorio.
.EXAMPLE
.\Install-and-Play.ps1 -Action Play
.EXAMPLE
.\Install-and-Play.ps1 -HostOnly -ImportDirectory D:\Models -Offline
#>
[CmdletBinding()]
param(
    [ValidateSet('Install','Play','Stop','Profiles','Diagnostics')]
    [string] $Action = 'Install',
    [string] $HostDirectory = (Join-Path $env:LOCALAPPDATA 'FactorioEnemyDirector'),
    [string] $ModDirectory = (Join-Path $env:APPDATA 'Factorio\mods'),
    [ValidateSet('auto','cuda-13.4','cuda-12.4','vulkan','rocm-10.0','cpu')]
    [string] $Backend = 'auto',
    [ValidateSet('dual','compact')]
    [string] $ModelMode,
    [string] $ImportDirectory,
    [switch] $Offline,
    [version] $GameVersion,
    [ValidateRange(1,65535)][int] $HostPort = 61344,
    [switch] $HostOnly,
    [switch] $AcceptProjectNotice,
    [switch] $DeclineProjectNotice
)

$ErrorActionPreference = 'Stop'
$setup = Join-Path $PSScriptRoot 'EnemyDirector.Setup.dll'
$installRoot = [IO.Path]::GetFullPath($HostDirectory)

function Find-DesktopRuntime {
    $locations = @($env:DOTNET_ROOT_X64)
    $registry = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
    try {
        $key = $registry.OpenSubKey('SOFTWARE\dotnet\Setup\InstalledVersions\x64')
        if ($null -ne $key) {
            try { $locations += $key.GetValue('InstallLocation') } finally { $key.Dispose() }
        }
    } finally { $registry.Dispose() }
    $programs = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
    $locations += Join-Path $programs 'dotnet'
    foreach ($directory in $locations | Select-Object -Unique) {
        if (-not $directory -or -not [IO.Path]::IsPathRooted($directory)) { continue }
        $candidate = Join-Path $directory 'dotnet.exe'
        if (-not [IO.File]::Exists($candidate)) { continue }
        # Read the native PE machine field before executing a host from a custom .NET root.
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($candidate))
        try {
            if ($reader.BaseStream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5A4D) { continue }
            $reader.BaseStream.Position = 60
            $header = $reader.ReadUInt32()
            if ($header + 6 -gt $reader.BaseStream.Length) { continue }
            $reader.BaseStream.Position = $header
            if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { continue }
        } finally { $reader.Dispose() }
        $runtimes = & $candidate --list-runtimes
        if ($LASTEXITCODE -eq 0 -and ($runtimes -cmatch '^Microsoft\.NETCore\.App 10\.0\.[0-9]+ \[') -and
            ($runtimes -cmatch '^Microsoft\.WindowsDesktop\.App 10\.0\.[0-9]+ \[')) { return $candidate }
    }
    throw 'Install the Microsoft .NET 10 Desktop Runtime for Windows x64 from https://dotnet.microsoft.com/en-us/download/dotnet/10.0 and run Start.cmd again. Choose the x64 installer under .NET Desktop Runtime.'
}

# Wait for the setup process itself. Its Steam and model-host children stay available.
function Invoke-DirectorSetup([string[]] $Arguments) {
    $quoted = foreach ($argument in (@($setup) + $Arguments)) {
        if ($argument.Contains('"')) { throw 'Paths must not contain double quotation marks.' }
        '"' + ($argument -replace '(\\+)$', '$1$1') + '"'
    }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $dotnet
    $info.Arguments = $quoted -join ' '
    $info.WorkingDirectory = $PSScriptRoot
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    # A long-lived Steam or model process can inherit the launcher's stderr pipe.
    # Only read to EOF for setup verbs that finish without leaving a child alive.
    $info.RedirectStandardError = $Arguments[0] -in @('--install','--check-project-notice','--review-project-notice')
    $process = [Diagnostics.Process]::Start($info)
    try {
        if ($info.RedirectStandardError) {
            while ($null -ne ($progressLine = $process.StandardError.ReadLine())) { Write-Host $progressLine }
        }
        $process.WaitForExit()
        if ($Arguments[0] -eq '--check-rollback' -and $process.ExitCode -in @(0,3)) {
            return ($process.ExitCode -eq 0)
        }
        if ($Arguments[0] -in @('--check-project-notice','--review-project-notice') -and $process.ExitCode -eq 2) {
            if ($Arguments[0] -eq '--review-project-notice' -or $Arguments -contains '--decline-project-notice') {
                [Console]::Error.WriteLine('Setup closed at the project notice.')
                exit 2
            }
            throw 'The project notice has not been acknowledged. Open Start.cmd to review it or read Host-notice.txt and use -AcceptProjectNotice to continue.'
        }
        if ($process.ExitCode -ne 0) {
            throw "Setup $($Arguments[0]) exited with code $($process.ExitCode). See $installRoot\data\setup.log."
        }
    } finally { $process.Dispose() }
}

function Get-PackageHash([string] $File) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($File)
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','').ToLowerInvariant() }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Test-CurrentHost([string] $Root) {
    $stateFile = Join-Path $Root 'active.json'
    if (-not [IO.File]::Exists($stateFile)) { return $false }
    $state = [IO.File]::ReadAllText($stateFile) | ConvertFrom-Json
    $slot = $state.Current.Directory
    if ($slot -notmatch '^bundles[\\/][a-zA-Z0-9_-][a-zA-Z0-9_.-]*$') { return $false }
    if ($state.RolledBack -is [bool] -and $state.RolledBack) {
        return (Invoke-DirectorSetup @('--check-rollback','--root',$Root))
    }
    foreach ($name in @('EnemyDirector.Host.dll','EnemyDirector.Host.deps.json','EnemyDirector.Host.runtimeconfig.json')) {
        $installed = Join-Path (Join-Path $Root $slot) $name
        if (-not [IO.File]::Exists($installed) -or
            (Get-PackageHash $installed) -ne (Get-PackageHash (Join-Path $PSScriptRoot $name))) { return $false }
    }
    return $true
}

function Confirm-GameClosed([string] $ModPath) {
    if (-not [Diagnostics.Process]::GetProcessesByName('factorio').Length) { return }
    Add-Type -AssemblyName System.Management
    $search = New-Object System.Management.ManagementObjectSearcher("SELECT CommandLine FROM Win32_Process WHERE Name='factorio.exe'")
    try {
        $processes = $search.Get()
        try {
            foreach ($process in $processes) {
                $command = [string]$process.CommandLine
                $match = [regex]::Match($command, '(?i)(?:^|\s)"?--mod-directory"?(?:=|\s+)(?:"([^"]+)"|(\S+))')
                if ($match.Success) {
                    $used = $match.Groups[1].Value + $match.Groups[2].Value
                    if ([IO.Path]::IsPathRooted($used) -and [IO.Path]::GetFullPath($used).TrimEnd('\') -ne $ModPath.TrimEnd('\')) {
                        continue
                    }
                }
                throw 'Close Factorio before running this launcher. A running instance uses this profile or has an unknown mod directory.'
            }
        } finally { $processes.Dispose() }
    } finally { $search.Dispose() }
}

function Enable-GameMod([string] $Mods, [string] $Version) {
    $file = Join-Path $Mods 'mod-list.json'
    $name = 'factorio-enemy-director'
    $exists = [IO.File]::Exists($file)
    if ($exists) {
        $before = Get-PackageHash $file
        $list = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        if ($list.mods -isnot [array]) { throw 'mod-list.json must contain a valid mod list.' }
    } else {
        $list = [pscustomobject]@{mods=@([pscustomobject]@{name='base';enabled=$true})}
    }
    $matches = @($list.mods | Where-Object { $_.name -ceq $name })
    if ($matches.Count -gt 1) { throw 'Enemy Director appears more than once in mod-list.json. Check its selection in the Factorio Mods menu.' }
    if ($matches.Count -eq 0) {
        $list.mods += [pscustomobject]@{name=$name; enabled=$true; version=$Version}
    } else {
        $entry = $matches[0]
        $pinned = $null -ne $entry.PSObject.Properties['version']
        if ($entry.enabled -is [bool] -and $entry.enabled -and $pinned -and $entry.version -ceq $Version) { return }
        $entry | Add-Member -NotePropertyName enabled -NotePropertyValue $true -Force
        $entry | Add-Member -NotePropertyName version -NotePropertyValue $Version -Force
    }
    $temporary = "$file.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temporary, ($list | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
        if ($exists) {
            if ((Get-PackageHash $file) -ne $before) { throw 'The mod list changed during setup. Run the launcher again.' }
            [IO.File]::Replace($temporary, $file, [NullString]::Value)
        } else { [IO.File]::Move($temporary, $file) }
    } finally { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
}

function Publish-Mod([string] $Source, [string] $Destination, [string] $Hash) {
    if ([IO.File]::Exists($Destination) -and (Get-PackageHash $Destination) -eq $Hash) { return }
    $temporary = "$Destination.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::Copy($Source, $temporary)
        if ((Get-PackageHash $temporary) -ne $Hash) { throw 'The copied mod ZIP failed its checksum.' }
        if ([IO.File]::Exists($Destination)) {
            [IO.File]::Replace($temporary, $Destination, [NullString]::Value)
        } else {
            [IO.File]::Move($temporary, $Destination)
        }
    } finally { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
}

if (-not [IO.File]::Exists($setup)) { throw 'Extract the complete Windows host ZIP into a folder before running this script.' }
$dotnet = Find-DesktopRuntime
function Confirm-ProjectNotice {
    if ($AcceptProjectNotice -and $DeclineProjectNotice) { throw 'Choose either -AcceptProjectNotice or -DeclineProjectNotice.' }
    $noticeArgs = @('--check-project-notice','--root',$installRoot)
    if ($DeclineProjectNotice) { $noticeArgs += '--decline-project-notice' }
    elseif ($AcceptProjectNotice) { $noticeArgs += '--accept-project-notice' }
    elseif ([Environment]::GetCommandLineArgs() -notcontains '-NonInteractive') { $noticeArgs[0] = '--review-project-notice' }
    Invoke-DirectorSetup $noticeArgs
}
switch ($Action) {
    'Stop' { Invoke-DirectorSetup @('--stop-host','--root',$installRoot); return }
    'Profiles' { Confirm-ProjectNotice; Invoke-DirectorSetup @('--profiles','--root',$installRoot); return }
    'Diagnostics' {
        Confirm-ProjectNotice
        $report = Join-Path $installRoot ('Diagnostics-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
        [void][IO.Directory]::CreateDirectory($installRoot)
        Invoke-DirectorSetup @('--support','--root',$installRoot,'--output',$report)
        Write-Output $report
        return
    }
}

$manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.modFile -cnotmatch '^factorio-enemy-director_[0-9]+\.[0-9]+\.[0-9]+\.zip$' -or
    $manifest.modSha256 -cnotmatch '^[0-9a-f]{64}$') { throw 'Package.json is invalid.' }
$package = Join-Path $PSScriptRoot $manifest.modFile
if ($HostPort -ne 61344 -and -not $HostOnly) { throw 'A custom HostPort requires -HostOnly and the same port in the mod settings.' }
if ($GameVersion -and -not $HostOnly) { throw 'Use -GameVersion only with -HostOnly. When launching Steam the script detects the installed game version.' }
$legacyReplies = $false
if ($manifest.factorioSeries) {
    . (Join-Path $PSScriptRoot 'Steam-GameVersion.ps1')
    $installedGame = $GameVersion
    if (-not $installedGame) {
        $steam = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue
        $installedGame = Get-SteamFactorioVersion $steam
    }
    if ($HostOnly -and -not $GameVersion -and (-not $installedGame -or $installedGame.ToString(2) -ne $manifest.factorioSeries)) {
        $installedGame = [version]$manifest.minimumFactorio
    }
    if (-not $installedGame) { throw 'Could not detect the installed Factorio version. Verify the installation in Steam.' }
    if ($installedGame.ToString(2) -ne $manifest.factorioSeries -or $installedGame -lt [version]$manifest.minimumFactorio) {
        throw "This package requires Factorio $($manifest.factorioSeries), patch $($manifest.minimumFactorio) or later in that series. Found $installedGame. Select a matching Steam branch or host package."
    }
    $legacyReplies = $manifest.factorioSeries -eq '2.0' -or ($manifest.nativeMultiplayerUdpSince -and $installedGame -lt [version]$manifest.nativeMultiplayerUdpSince)
}
if ((Get-PackageHash $package) -ne $manifest.modSha256) { throw 'The mod ZIP failed its SHA-256 checksum.' }
$mods = [IO.Path]::GetFullPath($ModDirectory)
Confirm-GameClosed $mods
Confirm-ProjectNotice
if ($Action -eq 'Install' -or $ModelMode -or -not (Test-CurrentHost $installRoot)) {
    Write-Host 'Checking the model host, models and runtime.'
    $options = @('--install','--root',$installRoot,'--backend',$Backend)
    if ($ModelMode) { $options += @('--model-mode',$ModelMode) }
    if ($ImportDirectory) { $options += @('--import', (Resolve-Path -LiteralPath $ImportDirectory).Path) }
    if ($Offline) { $options += '--offline' }
    Invoke-DirectorSetup $options
}
Confirm-GameClosed $mods
[void][IO.Directory]::CreateDirectory($mods)
Publish-Mod $package (Join-Path $mods $manifest.modFile) $manifest.modSha256
Enable-GameMod $mods ($manifest.modFile -replace '^factorio-enemy-director_|\.zip$','')
if ($HostOnly) {
    $launch = @('--start-host','--root',$installRoot,'--mod-directory',$mods)
} else {
    $launch = @('--play','--root',$installRoot,'--mod-directory',$mods)
}
if ($manifest.factorioSeries) { $launch += @('--factorio-series',$manifest.factorioSeries) }
if ($legacyReplies -and $manifest.factorioSeries -eq '2.1') { $launch += '--legacy-rcon' }
if ($HostOnly -and $manifest.factorioSeries) { $launch += @('--port',[string]$HostPort) }
Invoke-DirectorSetup $launch
if ($HostOnly) {
    $flags='--enable-lua-udp 61345'
    if ($legacyReplies) { $flags += ' --config "'+(Join-Path $installRoot "factorio-$($manifest.factorioSeries)-host\config.ini")+'"' }
    if ($PSBoundParameters.ContainsKey('ModDirectory')) { $flags += ' --mod-directory "'+$mods+'"' }
    Write-Host "Model host ready. Steam launch options for this host: $flags"
}
