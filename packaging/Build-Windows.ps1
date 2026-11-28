#requires -Version 7.0
[CmdletBinding()]
param(
    [string] $Sdk,
    [string] $PackageSource,
    [string] $OutputDirectory,
    [ValidateSet('2.0','2.1')][string] $FactorioSeries = '2.0'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Windows-Payload.ps1')
$version = Get-DirectorReleaseVersion $root $FactorioSeries
if (-not $Sdk) {
    $portable = Join-Path $root 'out/dotnet/dotnet.exe'
    $Sdk = if (Test-Path -LiteralPath $portable) { $portable } else { (Get-Command dotnet.exe).Source }
}
$Sdk = (Resolve-Path -LiteralPath $Sdk).Path
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'out/windows-release' }
$out = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
$work = [IO.Directory]::CreateDirectory((Join-Path $root ('out/publish-' + [guid]::NewGuid().ToString('N')))).FullName
$label = "EnemyDirector-Windows-x64-$version"

# Scope the SDK profile to this build, and restore it if invoked from an interactive shell.
$vars = @('APPDATA','DOTNET_CLI_HOME','NUGET_PACKAGES','DOTNET_ROOT','DOTNET_CLI_TELEMETRY_OPTOUT','DOTNET_ADD_GLOBAL_TOOLS_TO_PATH','DOTNET_NOLOGO')
$before = @{}
foreach ($name in $vars) { $before[$name] = [Environment]::GetEnvironmentVariable($name,'Process') }
try {
    $env:APPDATA=Join-Path $root 'out/sdk-profile'
    $env:DOTNET_CLI_HOME=Join-Path $root 'out/dotnet-home'
    $env:NUGET_PACKAGES=Join-Path $root 'out/nuget'
    $env:DOTNET_ROOT=Split-Path -Parent $Sdk
    $env:DOTNET_CLI_TELEMETRY_OPTOUT='1'
    $env:DOTNET_ADD_GLOBAL_TOOLS_TO_PATH='0'
    $env:DOTNET_NOLOGO='1'
    if (-not $PackageSource -and (Test-Path -LiteralPath (Join-Path $root 'out/package-feed'))) { $PackageSource=Join-Path $root 'out/package-feed' }
    $options=@('--artifacts-path',(Join-Path $work 'artifacts'),'-c','Release','-r','win-x64','--self-contained','false','-p:UseAppHost=false','-p:PublishSingleFile=false','-p:DebugType=None','-p:NuGetAudit=false','--nologo')
    # A source archive and a Git checkout must produce the same host and embedded installer pins.
    $options += @('-p:IncludeSourceRevisionInInformationalVersion=false', "-p:Version=$version")
    if ($PackageSource) { $options += @('--source',$PackageSource) }
    $hostOut=Join-Path $work 'host'
    & $Sdk publish (Join-Path $root 'host/EnemyDirector.Host.csproj') @options -o $hostOut
    if ($LASTEXITCODE -ne 0) {throw 'Could not build the Windows host.'}
    $pin=Join-Path $work 'host.sha256'
    [IO.File]::WriteAllText($pin,((Get-DirectorHostPins $hostOut) -join "`n") + "`n")
    $setupOut=Join-Path $work 'setup'
    & $Sdk publish (Join-Path $root 'setup/EnemyDirector.Setup.csproj') @options "-p:HostPinFile=$pin" -o $setupOut
    if ($LASTEXITCODE -ne 0) {throw 'Could not build the Windows setup.'}
    $stage=[IO.Directory]::CreateDirectory((Join-Path $work $label)).FullName
    foreach ($app in @('Host','Setup')) {
        $name = "EnemyDirector.$app"
        $folder = Join-Path $work $app.ToLowerInvariant()
        $expected = @(Get-DirectorPayloadFiles $name)
        $actual = @(Get-ChildItem -Force -LiteralPath $folder | ForEach-Object Name)
        if (Compare-Object $expected $actual -CaseSensitive) { throw "Unexpected publish output for $name." }
        foreach ($file in $expected) { Copy-Item -LiteralPath (Join-Path $folder $file) -Destination $stage }
        Assert-DirectorApp $stage $name $version
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Windows-Host-Guide.txt') -Destination $stage
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination (Join-Path $stage 'LICENSE.txt')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Host-notice.txt') -Destination $stage
    $legal=[IO.Directory]::CreateDirectory((Join-Path $stage 'legal')).FullName
    foreach ($notice in Get-DirectorComponentNotices) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "legal/$notice") -Destination $legal
    }
    $zip=Join-Path $out ($label+'.zip')
    $temp=Join-Path $work ($label+'.zip')
    [IO.Compression.ZipFile]::CreateFromDirectory($stage,$temp,[IO.Compression.CompressionLevel]::Fastest,$true)
    $binaries=[IO.Directory]::CreateDirectory((Join-Path $out $label)).FullName
    foreach ($existing in Get-ChildItem -LiteralPath $binaries -Recurse -Force -File) {
        $relative = [IO.Path]::GetRelativePath($binaries,$existing.FullName)
        if (-not [IO.File]::Exists((Join-Path $stage $relative))) {
            throw "The output directory contains an unexpected file ($relative). Use a clean -OutputDirectory."
        }
    }
    Get-ChildItem -LiteralPath $stage -Recurse -Force -File | ForEach-Object {
        $target=Join-Path $binaries ([IO.Path]::GetRelativePath($stage,$_.FullName))
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        if (-not [IO.File]::Exists($target) -or (Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $_.FullName).Hash) {
            Copy-Item -LiteralPath $_.FullName -Destination $target -Force
        }
    }
    [IO.File]::Move($temp,$zip,$true)
    $checksum=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText($zip+'.sha256',"$checksum  $label.zip")
    Write-Output $zip
} finally {
    foreach ($name in $vars) { [Environment]::SetEnvironmentVariable($name,$before[$name],'Process') }
}
