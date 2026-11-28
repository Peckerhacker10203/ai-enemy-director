#requires -Version 7.0
[CmdletBinding()]
param(
    [string] $ModZip, [string] $WindowsRelease, [string] $OutputDirectory,
    [ValidateSet('2.0','2.1')][string] $FactorioSeries = '2.0'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Windows-Payload.ps1')
$target = Get-DirectorReleaseTarget $root $FactorioSeries
$textFiles = Get-DirectorGameText $root $target
$hostVersion = Get-DirectorReleaseVersion $root $FactorioSeries
$stageRoot = Join-Path $root "out/publication/$($target.version)"
if (-not $WindowsRelease) { $WindowsRelease = Join-Path $root "out/windows-release/EnemyDirector-Windows-x64-$hostVersion" }
$modFile = "factorio-enemy-director_$($target.version).zip"
if (-not $ModZip) { $ModZip = Join-Path $stageRoot "portal/$modFile" }
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $stageRoot windows }
$ModZip = (Get-Item -LiteralPath $ModZip).FullName
if ([IO.Path]::GetFileName($ModZip) -cne $modFile) { throw "Expected the Mod Portal asset $modFile." }
$mod = [IO.Compression.ZipFile]::OpenRead($ModZip)
try {
    $folder = [IO.Path]::GetFileNameWithoutExtension($modFile)
    $source = Join-Path $root 'mod'
    $allowed = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($file in Get-ChildItem -Recurse -File -LiteralPath $source) {
        $name = [IO.Path]::GetRelativePath($source,$file.FullName).Replace('\','/')
        if ($name -cnotmatch '^([a-z0-9_-]+/)*[a-z0-9_-]+\.lua$' -and
            $name -cnotmatch '^locale/en/[a-z0-9_-]+\.cfg$' -and
            $name -cnotin @('info.json','thumbnail.png','LICENSE.txt','Player-notice.txt','credits.txt','changelog.txt')) {
            throw "Unexpected game source file: $name"
        }
        $allowed.Add("$folder/$name",$file.FullName)
    }
    foreach ($entry in $mod.Entries) {
        $original = $null
        if (-not $allowed.Remove($entry.FullName,[ref]$original)) { throw "Unexpected game archive entry: $($entry.FullName)" }
        $name = $entry.FullName.Substring($folder.Length + 1)
        if ($name -ceq 'info.json' -and $FactorioSeries -eq '2.1') {
            # Windows PowerShell 5.1 and PowerShell 7 use different JSON escaping.
            # Compare every property of the generated track manifest in the same serializer.
            $reader = [IO.StreamReader]::new($entry.Open())
            try { $printed = $reader.ReadToEnd() | ConvertFrom-Json | ConvertTo-Json -Depth 10 -Compress }
            finally { $reader.Dispose() }
            $expected = $textFiles[$name] | ConvertFrom-Json | ConvertTo-Json -Depth 10 -Compress
            if ($printed -cne $expected) { throw "Game archive contains the wrong manifest: $($entry.FullName)" }
            continue
        }
        $stream = $entry.Open()
        try { $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) }
        finally { $stream.Dispose() }
        if ($textFiles.ContainsKey($name)) {
            $bytes = [Text.Encoding]::UTF8.GetBytes($textFiles[$name])
            $expectedHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
        } else {
            $expectedHash = (Get-FileHash -LiteralPath $original -Algorithm SHA256).Hash
        }
        if ($hash -ne $expectedHash) {
            throw "Game archive differs from the current release source: $($entry.FullName)"
        }
    }
    if ($allowed.Count) { throw 'The game archive is missing project files.' }
    $reader = [IO.StreamReader]::new($mod.GetEntry("$folder/info.json").Open())
    try { $info = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
} finally { $mod.Dispose() }
$series = $info.factorio_version
$minimum = @($info.dependencies | Where-Object { $_ -match '^base >= [0-9]+\.[0-9]+\.[0-9]+$' })
if ($info.name -cne 'factorio-enemy-director' -or $info.version -cne $target.version -or $series -cne $FactorioSeries -or
    $minimum.Count -ne 1 -or ($info.dependencies -join '|') -cne ($target.dependencies -join '|')) {
    throw "The supplied portal ZIP does not match the Factorio $FactorioSeries release metadata."
}
$sources = [ordered]@{}
foreach ($app in @('EnemyDirector.Host','EnemyDirector.Setup')) {
    Assert-DirectorApp $WindowsRelease $app $hostVersion
    foreach ($file in Get-DirectorPayloadFiles $app) {
        $sources[$file] = (Get-Item -LiteralPath (Join-Path $WindowsRelease $file)).FullName
    }
}
foreach ($file in @('Start.cmd','Install-and-Play.ps1','Steam-GameVersion.ps1','Host-notice.txt')) {
    $sources[$file] = (Get-Item -LiteralPath (Join-Path $PSScriptRoot $file)).FullName
}
$sources['README.txt'] = (Get-Item -LiteralPath (Join-Path $PSScriptRoot 'Windows-Host-Guide.txt')).FullName
$sources['LICENSE.txt'] = (Get-Item -LiteralPath (Join-Path $root 'LICENSE')).FullName
$legal = (Get-Item -LiteralPath (Join-Path $PSScriptRoot 'legal')).FullName
foreach ($notice in Get-DirectorComponentNotices) {
    $sources["legal/$notice"] = (Get-Item -LiteralPath (Join-Path $legal $notice)).FullName
}
$sources[$modFile] = $ModZip
$modHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $ModZip).Hash.ToLowerInvariant()
$manifest = [ordered]@{
    hostVersion=$hostVersion; modFile=$modFile; modSha256=$modHash; factorioSeries=$series
    minimumFactorio=$minimum[0].Substring(8); nativeMultiplayerUdpSince='2.1.25'
} | ConvertTo-Json
$directory = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
$name = "$($info.name)-host_${hostVersion}.zip"
$temp = Join-Path $directory ('.' + [guid]::NewGuid().ToString('N') + '.zip')
$zip = Join-Path $directory $name
$timestamp = [DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
try {
    $archive = [IO.Compression.ZipFile]::Open($temp,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($key in $sources.Keys | Sort-Object) {
            $entry = $archive.CreateEntry($key,[IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = $timestamp
            $inputFile = [IO.File]::OpenRead($sources[$key])
            try {
                $stream = $entry.Open()
                try { $inputFile.CopyTo($stream) } finally { $stream.Dispose() }
            } finally { $inputFile.Dispose() }
        }
        $entry = $archive.CreateEntry('Package.json')
        $entry.LastWriteTime = $timestamp
        $writer = [IO.StreamWriter]::new($entry.Open(),[Text.UTF8Encoding]::new($false))
        try { $writer.Write($manifest) } finally { $writer.Dispose() }
    } finally { $archive.Dispose() }
    [IO.File]::Move($temp,$zip,$true)
} finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()
[IO.File]::WriteAllLines((Join-Path $directory SHA256SUMS.txt),@("$hash  $name", "$modHash  $modFile"))
Write-Output $zip
