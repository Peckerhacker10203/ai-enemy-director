function Get-SteamFactorioVersion([string] $SteamDirectory) {
    if (-not $SteamDirectory -or -not (Test-Path -LiteralPath $SteamDirectory -PathType Container)) { return }
    $libraries = @($SteamDirectory)
    $index = Join-Path $SteamDirectory 'steamapps/libraryfolders.vdf'
    if ([IO.File]::Exists($index)) {
        foreach ($line in [IO.File]::ReadLines($index)) {
            if ($line -match '^\s*"path"\s+"([^"]+)"') {
                $libraries += $Matches[1].Replace('\\','\')
            }
        }
    }
    foreach ($library in $libraries | Select-Object -Unique) {
        $app = Join-Path $library 'steamapps/appmanifest_427520.acf'
        if (-not [IO.File]::Exists($app)) { continue }
        $directory = [regex]::Match([IO.File]::ReadAllText($app), '(?m)^\s*"installdir"\s+"([^"]+)"')
        if (-not $directory.Success) { continue }
        $game = Join-Path (Join-Path $library 'steamapps/common') $directory.Groups[1].Value
        $base = Join-Path $game 'data/base/info.json'
        if ([IO.File]::Exists($base) -and [IO.File]::Exists((Join-Path $game 'bin/x64/factorio.exe'))) {
            return [version](([IO.File]::ReadAllText($base) | ConvertFrom-Json).version)
        }
    }
}
