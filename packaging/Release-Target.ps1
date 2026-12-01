# The game ZIP builder also runs on Windows PowerShell 5.1.
function Get-DirectorReleaseTarget([string]$Root, [ValidateSet('2.0','2.1')][string]$FactorioSeries = '2.0') {
    $game = Get-Content -LiteralPath (Join-Path $Root 'mod/info.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $legacy = Get-Content -LiteralPath (Join-Path $Root 'packaging/Factorio-2.0.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($game.name -cne 'factorio-enemy-director' -or $game.factorio_version -cne '2.0' -or
        $game.version -cne $legacy.version -or ($game.dependencies -join '|') -cne ($legacy.dependencies -join '|')) {
        throw 'The shared mod manifest must match the Factorio 2.0 target.'
    }
    $current = Get-Content -LiteralPath (Join-Path $Root 'packaging/Factorio-2.1.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if (($legacy.version -replace '\.[^.]+$','') -cne ($current.version -replace '\.[^.]+$','')) {
        throw 'Both editions must use the same major and update numbers.'
    }
    $target = Get-Content -LiteralPath (Join-Path $Root "packaging/Factorio-$FactorioSeries.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $versionPattern = '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.' + $FactorioSeries.Replace('.','') + '$'
    if ($target.factorio_version -cne $FactorioSeries -or $target.version -cnotmatch $versionPattern -or
        @($target.version.Split('.') | Where-Object { [long]$_ -gt 65535 }).Count -or
        @($target.dependencies | Where-Object { $_ -cmatch ('^base >= ' + [regex]::Escape($FactorioSeries) + '\.\d+$') }).Count -ne 1) {
        throw "Invalid version or base dependency in Factorio-$FactorioSeries.json."
    }
    return $target
}

function Get-DirectorGameText([string]$Root, $Target) {
    $source = Join-Path $Root 'mod'
    $manifestText = [IO.File]::ReadAllText((Join-Path $source 'info.json'))
    if ($Target.factorio_version -ne '2.0') {
        $manifest = $manifestText | ConvertFrom-Json
        $manifest.version = $Target.version
        $manifest.factorio_version = $Target.factorio_version
        $manifest.dependencies = $Target.dependencies
        $manifestText = ($manifest | ConvertTo-Json -Compress -Depth 10) + [char]10
    }
    # Patch components 20 and 21 denote the two tracks. Earlier shared history
    # has ordinary patch numbers and is retained in both game packages.
    $other = if ($Target.factorio_version -eq '2.0') { '21' } else { '20' }
    $changelog = [IO.File]::ReadAllText((Join-Path $source 'changelog.txt'))
    $sections = [regex]::Split($changelog, '(?m)(?=^-{99}\r?$)')
    $selected = foreach ($section in $sections) {
        if ($section -and $section -notmatch ("(?m)^Version: [0-9]+\.[0-9]+\." + $other + "\r?$")) { $section }
    }
    $history = $selected -join ''
    if ($history -notmatch ('\A-{99}\r?\nVersion: ' + [regex]::Escape($Target.version) + '\r?\n')) {
        throw "The first changelog entry for Factorio $($Target.factorio_version) must be version $($Target.version)."
    }
    return @{'info.json'=$manifestText; 'changelog.txt'=$history}
}

# The game ZIP carries only Lua sources, the English locale files, JSON
# prototype migrations and six named files. Any other file under the source
# directory stops the build.
function Get-DirectorGameFiles([string]$Source) {
    $named = @('info.json','thumbnail.png','LICENSE.txt','Player-notice.txt','credits.txt','changelog.txt')
    foreach ($file in (Get-ChildItem -LiteralPath $Source -Recurse -File | Sort-Object FullName)) {
        $name = $file.FullName.Substring($Source.Length + 1).Replace('\','/')
        if ($name -cnotmatch '^([a-z0-9_-]+/)*[a-z0-9_-]+\.lua$' -and
            $name -cnotmatch '^locale/en/[a-z0-9_-]+\.cfg$' -and
            $name -cnotmatch '^migrations/[0-9]+\.[0-9]+\.[0-9]+\.json$' -and
            $name -cnotin $named) {
            throw "Unexpected game source file: $name"
        }
        [pscustomobject]@{ Name = $name; FullName = $file.FullName }
    }
}
