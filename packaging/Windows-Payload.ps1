# Shared by the two Windows package builders (PowerShell 7).
function Get-DirectorReleaseVersion([string] $Root) {
    $game = Get-Content -Raw -LiteralPath (Join-Path $Root 'mod/info.json') | ConvertFrom-Json
    $target = Get-Content -Raw -LiteralPath (Join-Path $Root 'packaging/Factorio-2.0.json') | ConvertFrom-Json
    if ($game.version -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+$' -or $target.version -cne $game.version) {
        throw 'The Factorio target and mod/info.json must specify the same release version.'
    }
    foreach ($project in @('host/EnemyDirector.Host.csproj','setup/EnemyDirector.Setup.csproj')) {
        $version = ([xml](Get-Content -Raw -LiteralPath (Join-Path $Root $project))).Project.PropertyGroup.Version
        if ($version -cne $game.version) {
            throw "The release version in $project must match mod/info.json ($($game.version))."
        }
    }
    return $game.version
}

function Get-DirectorPayloadFiles([string] $Name) {
    "$Name.dll"
    "$Name.deps.json"
    "$Name.runtimeconfig.json"
}

function Get-DirectorHostPins([string] $Directory) {
    foreach ($file in Get-DirectorPayloadFiles 'EnemyDirector.Host') {
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $Directory $file)).Hash.ToLowerInvariant()
        "$hash  $file"
    }
}

function Get-DirectorComponentNotices {
    'Laya-Apache-2.0.txt'
    'Liquid-d1-LFM-Open-License-1.0.txt'
    'llama.cpp-MIT.txt'
    'Third-party-components.txt'
}

function Assert-DirectorApp([string] $Directory, [string] $Name, [string] $Version) {
    $deps = Get-Content -Raw -LiteralPath (Join-Path $Directory "$Name.deps.json") | ConvertFrom-Json -AsHashtable
    $project = "$Name/$Version"
    $target = '.NETCoreApp,Version=v10.0/win-x64'
    $entry = $deps.targets[$target][$project]
    if ($deps.runtimeTarget.name -cne $target -or $deps.libraries.Count -ne 1 -or
        $deps.libraries[$project].type -cne 'project' -or
        $deps.targets[$target].Count -ne 1 -or $entry.Count -ne 1 -or
        $entry.runtime.Count -ne 1 -or -not $entry.runtime.Contains("$Name.dll")) {
        throw "$Name must depend only on its own managed project in the published dependency manifest."
    }
    $runtime = (Get-Content -Raw -LiteralPath (Join-Path $Directory "$Name.runtimeconfig.json") | ConvertFrom-Json).runtimeOptions
    $expected = @('Microsoft.NETCore.App')
    if ($Name -eq 'EnemyDirector.Setup') { $expected += 'Microsoft.WindowsDesktop.App' }
    $frameworks = if ($runtime.framework) { $runtime.framework } else { $runtime.frameworks }
    if ($runtime.tfm -cne 'net10.0' -or $runtime.includedFrameworks -or
        ($frameworks.name -join '|') -cne ($expected -join '|') -or
        @($frameworks | Where-Object { $_.version -cnotmatch '^10\.0\.[0-9]+$' }).Count) {
        throw "$Name must use separately installed .NET 10 frameworks."
    }
    $dll = Join-Path $Directory "$Name.dll"
    $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll))
    if ($assembly.GetName().Name -cne $Name -or $assembly.GetName().Version.ToString(3) -ne $Version) {
        throw "$dll has an unexpected assembly identity or version."
    }
    if ($Name -eq 'EnemyDirector.Setup') {
        $stream = $assembly.GetManifestResourceStream('EnemyDirector.Host.sha256')
        if (-not $stream) { throw 'The setup lacks its host payload pins.' }
        $reader = [IO.StreamReader]::new($stream)
        try { $pins = $reader.ReadToEnd() } finally { $reader.Dispose() }
        if ($pins -cne ((Get-DirectorHostPins $Directory) -join "`n") + "`n") {
            throw 'The setup host pins differ from the packaged host payload.'
        }
    }
    $notice = $assembly.GetManifestResourceStream('EnemyDirector.HostNotice')
    if (-not $notice) { throw "$Name does not contain the host notice." }
    try {
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($notice))
    } finally { $notice.Dispose() }
    if ($hash -ne (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'Host-notice.txt')).Hash) {
        throw "The host notice in $Name does not match Host-notice.txt."
    }
}
