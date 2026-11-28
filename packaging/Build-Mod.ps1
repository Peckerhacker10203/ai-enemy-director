[CmdletBinding()]
param(
    [string] $OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'out'),
    [ValidateSet('2.0','2.1')][string] $FactorioSeries = '2.0'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'mod'
. (Join-Path $PSScriptRoot 'Release-Target.ps1')
$target = Get-DirectorReleaseTarget $root $FactorioSeries
$textFiles = Get-DirectorGameText $root $target
if (-not (Test-Path -LiteralPath (Join-Path $source 'control.lua') -PathType Leaf)) {
    throw 'The mod is missing control.lua'
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$output = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$archiveName = "factorio-enemy-director_$($target.version)"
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
                if ($textFiles.ContainsKey($relativePath)) {
                    $bytes = [Text.Encoding]::UTF8.GetBytes($textFiles[$relativePath])
                    $entryStream.Write($bytes, 0, $bytes.Length)
                } else {
                    $sourceStream = [IO.File]::OpenRead($_.FullName)
                    try { $sourceStream.CopyTo($entryStream) } finally { $sourceStream.Dispose() }
                }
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
