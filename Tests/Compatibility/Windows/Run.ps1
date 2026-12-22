# Run after building FocusLab from the candidate Module Kit. The baseline is a v2.2.2 checkout.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Baseline)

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

# Keep the same isolated profile and Windows account across two separate WPF processes.
$work = Join-Path $repo ('build/windows/compat-' + [IO.Path]::GetRandomFileName())
$profileDir = Join-Path $work 'profile'
$null = New-Item -ItemType Directory -Path $work
try {
    foreach ($stage in 'baseline', 'candidate') {
        $source = if ($stage -eq 'baseline') { $Baseline } else { $repo }
        $version = (Get-Content -Raw -LiteralPath (Join-Path $source 'VERSION')).Trim()
        $output = Join-Path $work $stage
        & dotnet build $project -c Release --artifacts-path $output "-p:HostRoot=$source" -p:NotchBasePersonal=false --disable-build-servers --nologo --verbosity quiet
        if ($LASTEXITCODE) { throw "Could not build $stage desktop probe." }
        $runner = Join-Path $output 'bin/HostProbe/release_win-x64/NotchBase.DesktopChecks.exe'
        & $runner $stage $version $profileDir $counter $timer
        if ($LASTEXITCODE) { throw "Failed $stage desktop compatibility checks." }
    }
}
finally {
    [IO.Directory]::Delete($work, $true)
}
