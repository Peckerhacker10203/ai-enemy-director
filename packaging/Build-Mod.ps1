[CmdletBinding()]
param(
    [string] $OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'out'),
    [ValidateSet('2.0','2.1')][string] $FactorioSeries = '2.0'
)

$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path -Parent $PSScriptRoot) 'mod'
$manifest = Get-Content -LiteralPath (Join-Path $source 'info.json') -Raw | ConvertFrom-Json
if ($FactorioSeries -eq '2.1') {
    $name = 'factorio-enemy-director_0.6.1.zip'
    $archive = Join-Path $PSScriptRoot "frozen/$name"
    $hash = '6d028c3adb29572649565fcdc4de9407e374377a4abef5eb0821f4208328c2a2'
    if (-not [IO.File]::Exists($archive)) {
        throw 'This source release builds Factorio 2.0. The optional 2.1 target requires the archived 0.6.1 game ZIP in packaging/frozen.'
    }
    if ((Get-FileHash -LiteralPath $archive).Hash -ne $hash) { throw 'Invalid archived 2.1 release.' }
    $destination = Join-Path ([IO.Directory]::CreateDirectory($OutputDirectory).FullName) $name
    if (-not [IO.File]::Exists($destination) -or (Get-FileHash -LiteralPath $destination).Hash -ne $hash) {
        Copy-Item -LiteralPath $archive -Destination $destination -Force
    }
    Write-Output $destination
    return
}
$target = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'Factorio-2.0.json') | ConvertFrom-Json
if ($manifest.factorio_version -ne $FactorioSeries -or $manifest.version -ne $target.version -or
    ($manifest.dependencies -join '|') -cne ($target.dependencies -join '|')) { throw 'Unexpected 2.0 release metadata.' }
if ($manifest.name -cnotmatch '^[a-z0-9_-]+$' -or $manifest.version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+$') {
    throw 'Invalid name or version in mod/info.json'
}
if (-not (Test-Path -LiteralPath (Join-Path $source 'control.lua') -PathType Leaf)) {
    throw 'The mod is missing control.lua'
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$output = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$archiveName = "$($manifest.name)_$($manifest.version)"
$archivePath = Join-Path $output "$archiveName.zip"
$temporaryPath = Join-Path $output ".$archiveName-$([guid]::NewGuid().ToString('N')).tmp"
$fixedTimestamp = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)

try {
    $archive = [IO.Compression.ZipFile]::Open($temporaryPath, [IO.Compression.ZipArchiveMode]::Create)
    try {
        Get-ChildItem -LiteralPath $source -Recurse -File | Sort-Object FullName | ForEach-Object {
            $relativePath = $_.FullName.Substring($source.Length + 1).Replace('\', '/')
            $entry = $archive.CreateEntry("$archiveName/$relativePath", [IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = $fixedTimestamp
            $entryStream = $entry.Open()
            try {
                $sourceStream = [IO.File]::OpenRead($_.FullName)
                try { $sourceStream.CopyTo($entryStream) } finally { $sourceStream.Dispose() }
            } finally {
                $entryStream.Dispose()
            }
        }
    } finally {
        $archive.Dispose()
    }
    try {
        [IO.File]::Move($temporaryPath, $archivePath)
    } catch [IO.IOException] {
        if (-not [IO.File]::Exists($archivePath)) { throw }
        if ((Get-FileHash -LiteralPath $temporaryPath).Hash -ne (Get-FileHash -LiteralPath $archivePath).Hash) {
            [IO.File]::Replace($temporaryPath, $archivePath, [NullString]::Value)
        }
    }
} finally {
    if ([IO.File]::Exists($temporaryPath)) { [IO.File]::Delete($temporaryPath) }
}

$archivePath
