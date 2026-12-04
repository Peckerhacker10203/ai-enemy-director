#requires -Version 5.1
# Exercise the launcher's real archive selection with no installed game, host or user profile.
$ErrorActionPreference='Stop'
$launcher=Join-Path $PSScriptRoot '../packaging/Install-and-Play.ps1'
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Resolve-Path $launcher).Path,[ref]$tokens,[ref]$errors)
if($errors){ throw $errors[0] }
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){
    . ([scriptblock]::Create($fn.Extent.Text))
}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
function New-GameZip($Directory,$Version,$Series,$Id='factorio-enemy-director') {
    $name="factorio-enemy-director_$Version"
    $path=Join-Path $Directory "$name.zip"
    $zip=[IO.Compression.ZipFile]::Open($path,[IO.Compression.ZipArchiveMode]::Create)
    try {
        $writer=[IO.StreamWriter]::new($zip.CreateEntry("$name/info.json").Open())
        try { $writer.Write((@{name=$Id;version=$Version;factorio_version=$Series} | ConvertTo-Json)) }
        finally { $writer.Dispose() }
    } finally { $zip.Dispose() }
    return $path
}
function Check([bool] $Ok,[string]$Message){ if(-not $Ok){throw $Message} }
# Start.cmd passes no arguments, and setup then keeps the backend the player chose before.
$parameter=$ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Backend' }
Check ($null -eq $parameter.DefaultValue) 'The launcher names a backend that the player did not choose.'
$installOptions=@(Get-InstallOptions 'C:\Director' '' '' '' $false)
Check (($installOptions -join ' ') -ceq '--install --root C:\Director') 'Start.cmd passes an option that the player did not choose.'
$installOptions=@(Get-InstallOptions 'C:\Director' 'cpu' 'cancel' 'D:\Models' $true)
Check (($installOptions -join ' ') -ceq '--install --root C:\Director --backend cpu --cancel-event cancel --import D:\Models --offline') 'The launcher lost an option of the player.'
$scratch=[IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ("ai-director-archives-"+[guid]::NewGuid().ToString('N')))).FullName
try {
    . (Join-Path $PSScriptRoot '../packaging/Release-Target.ps1')
    $project = Join-Path $scratch 'release-targets'
    [void][IO.Directory]::CreateDirectory((Join-Path $project 'mod'))
    [void][IO.Directory]::CreateDirectory((Join-Path $project 'packaging'))
    $manifests = @('mod/info.json','packaging/Factorio-2.0.json','packaging/Factorio-2.1.json')
    foreach ($file in $manifests) {
        $value = Get-Content -LiteralPath (Join-Path "$PSScriptRoot/.." $file) -Raw | ConvertFrom-Json
        $value.version = '0.100.' + $value.factorio_version.Replace('.','')
        [IO.File]::WriteAllText((Join-Path $project $file), ($value | ConvertTo-Json -Depth 6))
    }
    foreach ($series in @('2.0','2.1')) {
        $target = Get-DirectorReleaseTarget $project $series
        Check ($target.version -eq ('0.100.' + $series.Replace('.',''))) 'Three-digit update changed track.'
    }
    $second = Join-Path $project 'packaging/Factorio-2.1.json'
    [IO.File]::WriteAllText($second, [IO.File]::ReadAllText($second).Replace('0.100.21','0.99.21'))
    $mismatch = $false
    try { Get-DirectorReleaseTarget $project '2.0' } catch { $mismatch = $_.Exception.Message -match 'same major and update' }
    Check $mismatch 'Two tracks from different updates were accepted.'
    $install=[IO.Directory]::CreateDirectory((Join-Path $scratch 'installed')).FullName
    $slot=[IO.Directory]::CreateDirectory((Join-Path $install 'bundles/fixture')).FullName
    $binaryFiles=@('EnemyDirector.Host.dll','EnemyDirector.Host.deps.json','EnemyDirector.Host.runtimeconfig.json')
    foreach($file in $binaryFiles) {
        [IO.File]::WriteAllText((Join-Path $scratch $file),'fixture')
        [IO.File]::WriteAllText((Join-Path $slot $file),'fixture')
    }
    [IO.File]::WriteAllText((Join-Path $install 'active.json'),'{"Current":{"Directory":"bundles/fixture"}}')
    Check (Test-CurrentHost $install $scratch) 'Play updates an installation that has the host of this package.'
    foreach($mode in @('dual','compact')) {
        [IO.File]::WriteAllText((Join-Path $install 'active.json'),'{"Current":{"Directory":"bundles/fixture","ModelMode":"'+$mode+'"}}')
        [IO.File]::WriteAllText((Join-Path $slot 'EnemyDirector.Host.dll'),'host of an earlier release')
        Check (-not (Test-CurrentHost $install $scratch)) "Play kept an earlier installation with the $mode mode."
    }
    $mods=[IO.Directory]::CreateDirectory((Join-Path $scratch 'mods')).FullName
    $kit=[IO.Directory]::CreateDirectory((Join-Path $scratch 'kit')).FullName
    $current=New-GameZip $kit '0.8.3' '2.0'
    $hash=Get-PackageHash $current
    $old=New-GameZip $mods '0.8.2' '2.0'
    $otherSeries=New-GameZip $mods '0.9.0' '2.1'
    $foreign=New-GameZip $mods '0.5.0' '2.0' 'different-mod'
    $broken=Join-Path $mods 'factorio-enemy-director_0.7.0.zip'
    [IO.File]::WriteAllText($broken,'broken')
    $settings=Join-Path $mods 'mod-settings.dat'
    [IO.File]::WriteAllBytes($settings,[byte[]](1,2,3))
    $modList=Join-Path $mods 'mod-list.json'
    [IO.File]::WriteAllText($modList,'{"mods":[{"name":"base","enabled":true},{"name":"unrelated","enabled":false}],"marker":"preserved"}')
    $archive=Join-Path $scratch 'mods.enemy-director-archive'
    [void][IO.Directory]::CreateDirectory($archive)
    $collision=Join-Path $archive ([IO.Path]::GetFileName($old))
    [IO.File]::WriteAllText($collision,'existing backup')
    $oldHash=Get-PackageHash $old
    $newer=New-GameZip $mods '0.8.4' '2.0'
    $listHash=Get-PackageHash $modList
    $rejected=$false
    try { Sync-GameMod $current $mods $hash '2.0' } catch { $rejected=$_.Exception.Message -match 'newer' }
    Check $rejected 'Older host failed to identify the newer same-series installation.'
    Check ((Get-PackageHash $modList) -eq $listHash -and (Test-Path $newer) -and (Test-Path $old)) 'Downgrade attempt changed selected files.'
    [IO.File]::Move($newer,(Join-Path $scratch 'held.zip'))
    Sync-GameMod $current $mods $hash '2.0'
    Check ((Get-PackageHash (Join-Path $mods ([IO.Path]::GetFileName($current)))) -eq $hash) 'Missing current archive.'
    Check ((Test-Path $foreign) -and (Test-Path $broken) -and ([IO.File]::ReadAllBytes($settings) -join '') -eq '123') 'Other mods or settings changed.'
    Check (-not (Test-Path $old) -and -not (Test-Path $otherSeries)) 'A superseded archive is active.'
    Check ([IO.File]::ReadAllText($collision) -eq 'existing backup') 'Existing backup was overwritten.'
    Check (@(Get-ChildItem -LiteralPath $archive -Recurse -File | Where-Object { (Get-PackageHash $_.FullName) -eq $oldHash }).Count -eq 1) 'The old ZIP cannot be restored.'
    $list=[IO.File]::ReadAllText($modList) | ConvertFrom-Json
    Check ($list.marker -eq 'preserved' -and $list.mods[1].enabled -eq $false -and $list.mods[2].version -eq '0.8.3') 'Unrelated mod configuration lost.'
    $listHash=Get-PackageHash $modList
    Sync-GameMod $current $mods $hash '2.0'
    Check ((Get-PackageHash $modList) -eq $listHash) 'Second update rewrote the mod list.'
    # A same-name conflict in the active folder must never be overwritten.
    $destination=Join-Path $mods ([IO.Path]::GetFileName($current))
    [IO.File]::WriteAllText($destination,'another archive with the same name')
    $rejected=$false
    try { Sync-GameMod $current $mods $hash '2.0' } catch { $rejected=$_.Exception.Message -match 'different file' }
    Check ($rejected -and [IO.File]::ReadAllText($destination) -eq 'another archive with the same name') 'Active filename collision lost data.'
    [IO.File]::Move($destination,(Join-Path $scratch 'held-conflict.zip'))
    [IO.File]::WriteAllText($modList,'{"mods":[{"name":"factorio-enemy-director"},{"name":"factorio-enemy-director"}]}')
    $rejected=$false
    try { Sync-GameMod $current $mods $hash '2.0' } catch { $rejected=$_.Exception.Message -match 'more than once' }
    Check ($rejected -and -not [IO.File]::Exists($destination)) 'Broken selection was partly updated.'
    Write-Output 'Archive selection, same-series downgrade, collision, preservation and rerun passed.'
} finally {
    $target=[IO.Path]::GetFullPath($scratch); $parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    if([IO.Path]::GetDirectoryName($target) -ne $parent -or [IO.Path]::GetFileName($target) -notmatch '^ai-director-archives-[a-f0-9]{32}$'){throw 'Unexpected test root'}
    Remove-Item -LiteralPath $target -Recurse -Force
}
