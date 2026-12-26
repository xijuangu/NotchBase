# Run after building FocusLab from the candidate Module Kit. The baseline is a v2.2.2 checkout.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Baseline, [string] $QuotaBaseline)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Baseline = (Resolve-Path -LiteralPath $Baseline).Path
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../..')).Path
$project = Join-Path $PSScriptRoot 'HostProbe.csproj'
$counter = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../Counter-222-Windows.notchplugin')).Path
$timer = (Resolve-Path -LiteralPath (Join-Path $repo 'build/windows/plugins/FocusLab.notchplugin')).Path
if ((Get-Content -Raw -LiteralPath (Join-Path $Baseline 'VERSION')).Trim() -ne '2.2.2') {
    throw 'Supply the unmodified v2.2.2 checkout as -Baseline.'
}

# Each scenario keeps its own isolated profile across WPF processes on the same Windows account.
$work = Join-Path $repo ('build/windows/compat-' + [IO.Path]::GetRandomFileName())
$profileDir = Join-Path $work 'profile'
$null = New-Item -ItemType Directory -Path $work
try {
    $sources = [ordered]@{ baseline = $Baseline; candidate = $repo }
    if ($QuotaBaseline) {
        $sources['quota-install'] = (Resolve-Path -LiteralPath $QuotaBaseline).Path
        if ((Get-Content -Raw -LiteralPath (Join-Path $sources['quota-install'] 'VERSION')).Trim() -ne '2.7.0') {
            throw 'Supply the unmodified 2.7.0 checkout as -QuotaBaseline.'
        }
    }
    foreach ($stage in $sources.Keys) {
        $source = $sources[$stage]
        $version = (Get-Content -Raw -LiteralPath (Join-Path $source 'VERSION')).Trim()
        $output = Join-Path $work $stage
        & dotnet build $project -c Release --artifacts-path $output "-p:HostRoot=$source" -p:NotchBasePersonal=false --disable-build-servers --nologo --verbosity quiet
        if ($LASTEXITCODE) { throw "Could not build $stage desktop probe." }
        $runner = Join-Path $output 'bin/HostProbe/release_win-x64/NotchBase.DesktopChecks.exe'
        if ($stage -eq 'quota-install') {
            $oldQuota = Get-Item -LiteralPath (Join-Path $PSScriptRoot '../AIQuota-281-Windows.notchplugin')
            if ((Get-FileHash -Algorithm SHA256 -LiteralPath $oldQuota.FullName).Hash -ne '4792d8a35a57cd0f218e5ae5b35d0c5aaf4158175d2d2a5d6d9ab5f0d2d2dbcf') {
                throw 'The original v2.8.1 Windows module changed.'
            }
            $module = Get-Content -LiteralPath (Join-Path $repo 'windows/Modules/AIQuota/module.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $quota = Get-Item -LiteralPath (Join-Path $repo "build/release/NotchBase-AIQuota-v$($module.version)-Windows-x64.notchplugin")
            $quotaProfile = Join-Path $work 'quota-profile'
            & $runner $stage $version $quotaProfile $oldQuota.FullName $quota.FullName
            if ($LASTEXITCODE) { throw 'Failed 2.7.0 independent module check.' }
            $current = (Get-Content -Raw -LiteralPath (Join-Path $repo 'VERSION')).Trim()
            $candidate = Join-Path $work 'candidate/bin/HostProbe/release_win-x64/NotchBase.DesktopChecks.exe'
            foreach ($step in 'quota-upgrade', 'quota-reopen') {
                & $candidate $step $current $quotaProfile $oldQuota.FullName $quota.FullName
                if ($LASTEXITCODE) { throw "Failed $step desktop compatibility checks." }
            }
        } else {
            & $runner $stage $version $profileDir $counter $timer
        }
        if ($LASTEXITCODE) { throw "Failed $stage desktop compatibility checks." }
    }
}
finally {
    [IO.Directory]::Delete($work, $true)
}
