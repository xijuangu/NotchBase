#requires -Version 7.2
param([switch] $FromPreviousReleases)
# Use only a fresh GitHub-hosted Windows VM. Never exercise the real user's registry or workspace.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw '安装测试仅在一次性的 GitHub 托管 Windows 运行器中执行。'
}
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$version = (Get-Content "$root/VERSION" -Raw).Trim()
$base = "NotchBase-v$version-Windows-x64-Setup.exe"
$package = (Resolve-Path "$root/build/release/$base").Path
$app = Join-Path $env:LOCALAPPDATA 'Programs\NotchBase'
$program = Join-Path $app 'NotchBase.exe'
$profileDir = Join-Path $env:LOCALAPPDATA 'NotchBase'
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'NotchBase.lnk'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$programId = 'HKCU:\Software\Classes\NotchBase.SharedCard'
$extension = 'HKCU:\Software\Classes\.notchmodule'
$pluginProgramId = 'HKCU:\Software\Classes\NotchBase.NativePlugin'
$pluginExtension = 'HKCU:\Software\Classes\.notchplugin'
$uninstall = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\dev.notchbase.desktop_is1'
$autoStart = '"' + $program + '" --startup'
$testDir = Join-Path $env:RUNNER_TEMP "nb-setup-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory $testDir | Out-Null

function Confirm-Result([bool] $Passed, [string] $Description) {
    if (!$Passed) { throw "Failed: $Description" }
    Write-Host "PASS $Description"
}

function Invoke-Installer([string] $Path, [string] $Name, [string] $Extra = '', [switch] $Blocked) {
    $log = Join-Path $testDir "$Name.log"
    $options = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /LOG="' + $log + '" ' + $Extra
    # Inno's uninstaller runs a temporary second process. -Wait includes the full process tree.
    $process = Start-Process -FilePath $Path -ArgumentList $options -PassThru -Wait
    if (Test-Path -LiteralPath $log) {
        Select-String -LiteralPath $log -Pattern 'NotchBase Run HKCU|NotchBase profile:|Removed all\?|raised an exception|AppMutex' |
            ForEach-Object { Write-Host $_.Line }
    }
    if (($process.ExitCode -eq 0) -eq [bool]$Blocked) {
        if (Test-Path $log) { Get-Content $log -Tail 25 }
        throw "$Name exited with $($process.ExitCode)"
    }
    Write-Host "PASS $Name (exit $($process.ExitCode))"
}

function Confirm-Installation {
    Confirm-Result ((Test-Path $program) -and (Test-Path $shortcut)) 'current-user program + Start menu'
    Confirm-Result ((Get-ItemPropertyValue $uninstall DisplayVersion) -eq $version) 'installed version'
    $open = (Get-Item "$programId\shell\open\command").GetValue('')
    Confirm-Result ($open -eq ('"' + $program + '" "%1"')) 'quoted file activation'
    Confirm-Result ((Get-Item "$extension\OpenWithProgids").GetValueNames() -contains 'NotchBase.SharedCard') 'Open With registration'
    Confirm-Result ((Get-Item $extension).GetValue('') -eq 'Example.OtherApp') 'preserve pre-existing choice'
    $nativeOpen = (Get-Item "$pluginProgramId\shell\open\command").GetValue('')
    Confirm-Result ($nativeOpen -eq ('"' + $program + '" "%1"')) 'quoted plugin activation'
    Confirm-Result ((Get-Item "$pluginExtension\OpenWithProgids").GetValueNames() -contains 'NotchBase.NativePlugin') 'Open With native module'
    Confirm-Result ((Get-Item $pluginExtension).GetValue('') -eq 'NotchBase.NativePlugin') 'open unassigned plugin format by default'
    $handlers = Get-Item 'HKCU:\Software\NotchBase\Capabilities\FileAssociations'
    Confirm-Result ($handlers.GetValue('.notchplugin') -eq 'NotchBase.NativePlugin' -and $handlers.GetValue('.notchmodule') -eq 'NotchBase.SharedCard') 'both module formats in Windows default apps'
    Confirm-Result ((Get-ChildItem "$app/SharedCards" -File).Count -eq 3) 'only three sample cards'
    foreach ($file in 'LICENSE','NOTICE','Microsoft.NETCore.App-LICENSE.txt','Microsoft.WindowsDesktop.App-LICENSE.txt','Microsoft.NETCore.App-THIRD-PARTY-NOTICES.txt') {
        Confirm-Result ((Get-Item "$app/Licenses/$file").Length -gt 0) "license $file"
    }
    foreach ($file in 'NotchBase.exe','NotchBase.dll','NotchBase.Core.dll','NotchBase.SDK.dll','coreclr.dll','PresentationFramework.dll') {
        $expected = (Get-FileHash "$root/build/windows/publish/$file").Hash
        Confirm-Result ((Get-FileHash "$app/$file").Hash -eq $expected) "payload $file"
    }
}

# Refuse a dirty installation test profile, even if the runner label was accidentally set.
foreach ($path in $app,$shortcut,$profileDir,$programId,$extension,$pluginProgramId,$pluginExtension,$uninstall) {
    if (Test-Path -LiteralPath $path) { throw "Expected clean profile, found $path" }
}
if ((Test-Path $run) -and (Get-Item $run).GetValueNames() -contains 'NotchBase') { throw 'Run entry already exists' }
$checksum = (Get-FileHash $package -Algorithm SHA256).Hash.ToLowerInvariant()
Confirm-Result ((Get-Content "$package.sha256" -Raw).Trim() -ceq "$checksum  $base") 'published SHA-256'

New-Item -Path $extension -Value 'Example.OtherApp' | Out-Null
function Save-InstalledProfile([string] $Stage) {
    $settingsPath = Join-Path $profileDir 'settings.json'
    $digest = (Get-FileHash -LiteralPath $settingsPath).Hash
    $instance = Start-Process $program -ArgumentList '--startup' -PassThru
    try {
        Confirm-Result ($instance.WaitForInputIdle(20000) -and !$instance.HasExited) "installed app starts $Stage"
        # Startup alone deliberately leaves existing settings untouched. Invoke
        # the actual settings window's Exit button to exercise the first save.
        dotnet run --project "$root/windows/InputChecks" -c Release -- --installer $instance.Id $digest
        Confirm-Result ($LASTEXITCODE -eq 0 -and $instance.WaitForExit(20000) -and $instance.ExitCode -eq 0) "save and exit $Stage"
    } finally {
        if (!$instance.HasExited) { $instance.Kill(); $instance.WaitForExit() }
    }
}

function Confirm-MigratedProfile([string] $Stage, [string] $FullPath, [string] $PrefixPath) {
    $settings = Get-Content -LiteralPath "$profileDir/settings.json" -Raw | ConvertFrom-Json -AsHashtable
    $timer = 'dev.notchbase.focus-timer'
    $links = 'dev.notchbase.quick-access'
    $monitor = 'dev.notchbase.system-monitor'
    $slots = @($settings.Order | Where-Object { $_.Id -cin @($timer, $links, $monitor) })
    Confirm-Result ($settings.Pages -eq 4 -and $settings.RememberPage -and $settings.LastPage -eq 1 -and
        $slots.Count -eq 3 -and $slots[0].Id -ceq $timer -and $slots[0].Page -eq 1 -and $slots[0].Enabled -and
        $slots[1].Id -ceq $links -and $slots[1].Page -eq 3 -and !$slots[1].Enabled -and !$slots[1].Removed -and
        $slots[2].Id -ceq $monitor -and $slots[2].Removed -and !$slots[2].Enabled -and
        @($settings.Order | Where-Object { $_.Id -cin @('focus-timer', 'quick-access', 'system-monitor', 'text-shelf', 'file-shelf') }).Count -eq 0
    ) "$Stage preserves ordered canonical slots, pages, disabled and removed states"
    $data = $settings.ExtensionData
    $paths = $settings.ExtensionLists[$links].Shortcuts
    Confirm-Result ($data[$timer].FocusSeconds -ceq '2161' -and $data[$timer].RestSeconds -ceq '65' -and
        $data[$monitor].SampleSeconds -ceq '5' -and $data[$monitor].ShowCores -ceq 'False' -and
        $data[$links].ShortcutCount -ceq '8' -and $data[$links].ShortcutFolders -ceq 'False' -and
        $data[$links].ShortcutActions -ceq 'False' -and $data[$links].Terminal -ceq 'powershell' -and
        $paths.Count -eq 2 -and $paths[0] -ceq $FullPath -and $paths[1] -ceq $PrefixPath -and
        ($settings.IslandModules -join ',') -ceq "$timer,$monitor" -and
        $settings.MutedNoticeModules -ccontains $timer -and $settings.SystemNotificationModules -ccontains $timer -and
        !$settings.ContainsKey('Shortcuts') -and !$settings.ContainsKey('FocusSeconds') -and !$settings.ContainsKey('SampleSeconds')
    ) "$Stage preserves durations, notification switches, pinned modules, sampling and exact shortcut paths"
}

# Exercise each upgrade directly. Only launch a public build after verifying its pinned digest.
function Test-Upgrade([string] $FromVersion, [string] $Digest) {
    if ($FromVersion -eq $version) {
        # Ordinary CI can exercise a legacy profile without downloading older installers.
        Invoke-Installer $package 'install-current-with-legacy-profile'
    } else {
        $name = "NotchBase-v$FromVersion-Windows-x64-Setup.exe"
        $previous = Join-Path $testDir $name
        $url = "https://github.com/xijuangu/NotchBase/releases/download/v$FromVersion/$name"
        Invoke-WebRequest -Uri $url -OutFile $previous -MaximumRetryCount 3 -RetryIntervalSec 3 -TimeoutSec 90
        Confirm-Result ((Get-FileHash $previous).Hash -eq $Digest) "v$FromVersion release SHA-256"
        Invoke-Installer $previous "install-v$FromVersion"
    }
    Confirm-Result ((Get-ItemPropertyValue $uninstall DisplayVersion) -eq $FromVersion) "installed v$FromVersion"

    # 2.0.0 could retain a 260-character prefix. Preserve both files and the actual
    # legacy record, including uncommitted writes, without trying to resolve paths.
    New-Item -ItemType Directory -Force $profileDir | Out-Null
    $prefix = (Join-Path $testDir "旧记录 $FromVersion").PadRight(256,'a') + '.txt'
    $full = $prefix + '-original.txt'
    [IO.File]::WriteAllText($prefix, 'different contents')
    [IO.File]::WriteAllText($full, 'original contents')
    $recorded = if ($FromVersion -eq '2.0.0') { $prefix } else { $full }
    $legacy = @{
        Schema = 1; Pages = 4; RememberPage = $true; LastPage = 1; RestoreFiles = $true; RestoreText = $true
        FocusSeconds = 2161; RestSeconds = 65; SampleSeconds = 5; ShowCores = $false
        ShortcutCount = 8; ShortcutFolders = $false; ShortcutActions = $false; Terminal = 'powershell'
        Shortcuts = @($full, $prefix); TimerSystemNotifications = $true; MutedNoticeModules = @('focus-timer')
        IslandModules = @('focus-timer', 'system-monitor')
        Order = @(
            @{ Id = 'file-shelf'; Page = 2 }, @{ Id = 'text-shelf'; Page = 3 }, @{ Id = 'focus-timer'; Page = 1 },
            @{ Id = 'quick-access'; Page = 3; Enabled = $false }, @{ Id = 'system-monitor'; Removed = $true; Enabled = $false }
        )
    }
    $snapshot = @{
        'settings.json' = ConvertTo-Json -InputObject $legacy -Depth 5
        'file-shelf.json' = ConvertTo-Json -InputObject @($recorded)
        'text-shelf.json' = '["  海边日记  ","会议\r\n\t记录"]'
    }
    foreach ($id in 'file-shelf','text-shelf') {
        $snapshot["$id.json.$([guid]::NewGuid().ToString('N')).tmp"] = 'unfinished write'
    }
    $hashes = @{}
    foreach ($entry in $snapshot.GetEnumerator()) {
        $path = Join-Path $profileDir $entry.Key
        [IO.File]::WriteAllText($path, $entry.Value)
        $hashes[$path] = (Get-FileHash -LiteralPath $path).Hash
    }

    Invoke-Installer $package "upgrade-from-$FromVersion"
    Confirm-Installation
    foreach ($path in $hashes.Keys) {
        Confirm-Result ((Get-FileHash -LiteralPath $path).Hash -eq $hashes[$path]) "installer preserves $(Split-Path $path -Leaf)"
    }
    foreach ($stage in "upgrade from $FromVersion", "reopen after $FromVersion") {
        Save-InstalledProfile $stage
        Confirm-MigratedProfile $stage $full $prefix
    }
    $migrated = (Get-FileHash -LiteralPath "$profileDir/settings.json").Hash
    Invoke-Installer "$app/unins000.exe" "uninstall-after-$FromVersion"
    Confirm-Result (!(Test-Path $pluginExtension) -or !(Get-Item $pluginExtension).GetValue('')) 'remove own default handler'
    Confirm-Result ((Get-FileHash -LiteralPath "$profileDir/settings.json").Hash -eq $migrated) 'uninstall preserves the saved profile'
    Confirm-MigratedProfile "uninstall after $FromVersion" $full $prefix
    foreach ($path in $hashes.Keys) {
        if ((Split-Path $path -Leaf) -ne 'settings.json') {
            Confirm-Result ((Get-FileHash -LiteralPath $path).Hash -eq $hashes[$path]) "launch and uninstall preserve $(Split-Path $path -Leaf)"
        }
        Remove-Item -LiteralPath $path
    }
    Confirm-Result ([IO.File]::ReadAllText($prefix) -ceq 'different contents' -and
        [IO.File]::ReadAllText($full) -ceq 'original contents') 'upgrade and launch preserve both originals'
}

if ($FromPreviousReleases) {
    Test-Upgrade '2.0.0' '7b57175f34f1cebaa638ca6be48e21a517a4fba77b764164c379961341c4112c'
    Test-Upgrade '2.0.1' 'b51df5761f1020fdbe980a8e13c31f72d65df8aeba779012e9e58371b696c159'
} else {
    Test-Upgrade $version ''
}
Invoke-Installer $package 'install'
Confirm-Installation

# Start the actual installed binary and forward a path with spaces and Chinese characters.
$sharedFile = Join-Path $testDir '世界时钟 1.notchmodule'
Copy-Item "$app/SharedCards/WorldClock.notchmodule" $sharedFile
$pluginFile = Join-Path $testDir '随手 计数.notchplugin'
Copy-Item "$root/build/windows/plugins/Counter-v1.notchplugin" $pluginFile
$pluginHash = (Get-FileHash -LiteralPath $pluginFile).Hash.ToLowerInvariant()
$pluginDir = Join-Path $profileDir 'Plugins'
$archive = Join-Path $pluginDir "$pluginHash.notchplugin"
function Test-FileActivation([string] $Path, [switch] $VerifyMutex) {
    $first = Start-Process $program -ArgumentList '--startup' -PassThru
    try {
        Confirm-Result ($first.WaitForInputIdle(20000) -and !$first.HasExited) 'installed app starts'
        $second = Start-Process $program -ArgumentList ('"' + $Path + '"') -PassThru
        try {
            Confirm-Result ($second.WaitForExit(20000) -and $second.ExitCode -eq 0 -and !$first.HasExited) "running app accepts $(Split-Path $Path -Leaf)"
        } finally {
            if (!$second.HasExited) { $second.Kill() }
        }
        if ($VerifyMutex) {
            Invoke-Installer $package 'prevent-upgrade-while-open' -Blocked
            Invoke-Installer "$app/unins000.exe" 'prevent-uninstall-while-open' -Blocked
            Confirm-Result (!$first.HasExited) 'installer leaves running instance open'
        } else {
            for ($i = 0; $i -lt 100 -and $first.MainWindowTitle -ne '导入模块'; $i++) {
                Start-Sleep -Milliseconds 100
                $first.Refresh()
            }
            Confirm-Result ($first.MainWindowTitle -eq '导入模块' -and !(Test-Path -LiteralPath $archive)) 'plugin activation opens preview and waits for consent'
        }
    } finally {
        # Stop only the test instance started by this script.
        if (!$first.HasExited) { $first.Kill(); $first.WaitForExit() }
    }
}
Test-FileActivation $sharedFile -VerifyMutex
Test-FileActivation $pluginFile

$uninstaller = Join-Path $app 'unins000.exe'
$original = Join-Path $testDir '原文件.txt'
Set-Content -LiteralPath $original -Value 'untouched'
New-Item -ItemType Directory -Force $profileDir | Out-Null
New-Item -ItemType Directory -Force $pluginDir | Out-Null
Copy-Item -LiteralPath $pluginFile -Destination $archive
$foreignArchive = Join-Path $pluginDir (('x' * 64) + '.notchplugin')
Set-Content -LiteralPath $foreignArchive -Value 'unrelated'
if (!(Test-Path $run)) { New-Item -Path $run | Out-Null }
New-ItemProperty $run -Name NotchBase -Value $autoStart -PropertyType String -Force | Out-Null
$records = @{
    'settings.json' = '{"Schema":1,"Pages":4,"RememberPage":true,"LastPage":1}'
    'settings.recovered.json' = '{"previous":"preserve until explicit cleanup"}'
    'text-shelf.json' = '["  海边日记  "]'
    'file-shelf.json' = ConvertTo-Json -InputObject @($original)
}
foreach ($record in $records.GetEnumerator()) {
    Set-Content -LiteralPath "$profileDir/$($record.Key)" -Value $record.Value -NoNewline -Encoding utf8
}
$transactions = foreach ($name in 'settings', 'file-shelf', 'text-shelf') {
    $path = Join-Path $profileDir "$name.json.$([guid]::NewGuid().ToString('N')).tmp"
    Set-Content -LiteralPath $path -Value 'unfinished write'
    $path
}
$similar = @(
    "text-shelf.json.$('x' * 32).tmp"
    "text-shelf.json.$([guid]::NewGuid().ToString('N')).tmp.keep"
    "other.json.$([guid]::NewGuid().ToString('N')).tmp"
)
foreach ($name in $similar) {
    Set-Content -LiteralPath "$profileDir/$name" -Value 'preserve'
}
Set-Content -LiteralPath "$profileDir/other-user-file.txt" -Value 'preserve'
Set-Content -LiteralPath "$app/SharedCards/Markdown.notchmodule" -Value 'stale version'
Invoke-Installer $package 'overwrite'
Confirm-Installation
Confirm-Result ((Get-FileHash "$app/SharedCards/Markdown.notchmodule").Hash -eq
    (Get-FileHash "$root/Examples/SharedCards/Markdown.notchmodule").Hash) 'overwrite old sample'
Confirm-Result ((Get-ItemPropertyValue $run NotchBase) -eq $autoStart) 'preserve startup setting'

Set-Item -LiteralPath $pluginExtension -Value 'Example.OtherPlugin'
foreach ($step in 'overwrite','uninstall') {
    if ($step -eq 'uninstall') { Invoke-Installer $uninstaller 'uninstall' }
    Confirm-Result ((Get-FileHash -LiteralPath $archive).Hash -eq $pluginHash) "$step preserves installed plugin"
    foreach ($record in $records.GetEnumerator()) {
        Confirm-Result ((Get-Content "$profileDir/$($record.Key)" -Raw) -ceq $record.Value) "$step preserves $($record.Key)"
    }
    foreach ($path in $transactions) {
        Confirm-Result (Test-Path -LiteralPath $path) "$step preserves profile transactions"
    }
}
Confirm-Result (!(Test-Path $program) -and !(Test-Path $shortcut) -and !(Test-Path $programId) -and !(Test-Path $uninstall)) 'remove program and registrations'
Confirm-Result (!(Test-Path $pluginProgramId) -and (Get-Item $pluginExtension).GetValue('') -eq 'Example.OtherPlugin') 'uninstall preserves later plugin handler'
if (Test-Path "$pluginExtension\OpenWithProgids") {
    Confirm-Result ((Get-Item "$pluginExtension\OpenWithProgids").GetValueNames() -notcontains 'NotchBase.NativePlugin') 'unregister plugin candidate'
}
Confirm-Result ((Get-Item $run).GetValueNames() -notcontains 'NotchBase') 'remove startup registration'
Confirm-Result ((Get-Item $extension).GetValue('') -eq 'Example.OtherApp') 'uninstall preserves existing file handler'
if (Test-Path "$extension\OpenWithProgids") {
    Confirm-Result ((Get-Item "$extension\OpenWithProgids").GetValueNames() -notcontains 'NotchBase.SharedCard') 'unregister candidate'
}

Invoke-Installer $package 'reinstall'
Confirm-Result ((Get-FileHash -LiteralPath $archive).Hash -eq $pluginHash) 'reinstall retains module package'
Confirm-Result ((Get-Item $pluginExtension).GetValue('') -eq 'Example.OtherPlugin') 'reinstall preserves plugin handler'
$lockPath = Join-Path $profileDir 'profile.lock'
$lease = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try {
    Invoke-Installer $uninstaller 'busy-profile-cleanup' '/CLEANPROFILE=1'
    Confirm-Result ((Get-FileHash -LiteralPath $archive).Hash -eq $pluginHash) 'busy profile retains module package'
    Confirm-Result ((Test-Path "$profileDir/settings.json") -and (Test-Path -LiteralPath $transactions[0])) 'preserve active profile'
} finally {
    $lease.Dispose()
}
Invoke-Installer $package 'reinstall-after-busy-profile'
$foreign = '"%LOCALAPPDATA%\Programs\NotchBase-Other\NotchBase.exe" --startup'
New-ItemProperty $run -Name NotchBase -Value $foreign -PropertyType ExpandString -Force | Out-Null
Invoke-Installer $uninstaller 'explicit-profile-cleanup' '/CLEANPROFILE=1'
$unchanged = (Get-Item $run).GetValue('NotchBase', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
Confirm-Result ($unchanged -ceq $foreign) 'preserve another installation startup command'
Confirm-Result (!(Test-Path -LiteralPath $archive) -and (Get-FileHash -LiteralPath $pluginFile).Hash -eq $pluginHash) 'explicit cleanup deletes only installed copy'
Confirm-Result ((Get-Content -LiteralPath $foreignArchive) -eq 'unrelated') 'retain unrelated package'
Remove-Item -LiteralPath $foreignArchive
if (!(Get-ChildItem -LiteralPath $pluginDir -Force)) { [IO.Directory]::Delete($pluginDir) }
foreach ($name in $records.Keys) {
    Confirm-Result (!(Test-Path "$profileDir/$name")) "explicitly delete $name"
}
foreach ($path in $transactions + $lockPath) {
    Confirm-Result (!(Test-Path -LiteralPath $path)) 'explicit cleanup removes unfinished writes and lock'
}
foreach ($name in $similar) {
    Confirm-Result ((Get-Content -LiteralPath "$profileDir/$name") -eq 'preserve') 'retain similarly named unrelated file'
    Remove-Item -LiteralPath "$profileDir/$name"
}
Confirm-Result ((Test-Path "$profileDir/other-user-file.txt") -and (Get-Content $original) -eq 'untouched' -and (Test-Path $sharedFile)) 'preserve unrelated files, originals, and downloaded card'
Invoke-Installer $package 'install-expandable-path'
New-ItemProperty $run -Name NotchBase -Value '"%localappdata%\programs\NOTCHBASE\NotchBase.EXE" --startup' -PropertyType ExpandString -Force | Out-Null
Invoke-Installer $uninstaller 'uninstall-expandable-path'
Confirm-Result ((Get-Item $run).GetValueNames() -notcontains 'NotchBase') 'remove this user expanded case-insensitive startup command'
Remove-Item -LiteralPath "$profileDir/other-user-file.txt"
if (!(Get-ChildItem -LiteralPath $profileDir -Force)) { [IO.Directory]::Delete($profileDir) }
Write-Host "PASS Windows installer lifecycle for $base"
