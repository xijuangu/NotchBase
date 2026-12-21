# Build the reviewed C# files under LocalModules/Windows, or the standalone sample.
[CmdletBinding()]
param([switch] $Example)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
$noModules = 'No personal modules found. Existing output is unchanged and may still contain removed modules. ' +
    'Use the standard NotchBase installation, add LocalModules/Windows/MyCard/MyCard.cs or run Build-Personal.ps1 -Example.'

function Assert-OrdinaryItem([System.IO.FileSystemInfo] $Item) {
    if (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Use original files and directories: $($Item.FullName)"
    }
}

if ($Example) {
    $source = Join-Path $PSScriptRoot 'Examples/Counter'
    $mode = 'example'
    $groups = @(Get-Item -LiteralPath $source -Force)
}
else {
    $source = Join-Path $root 'LocalModules/Windows'
    if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw $noModules }
    Assert-OrdinaryItem (Get-Item -LiteralPath (Join-Path $root 'LocalModules') -Force)
    Assert-OrdinaryItem (Get-Item -LiteralPath $source -Force)
    $mode = 'local'
    $groups = @(Get-ChildItem -LiteralPath $source -Directory -Force)
}

$count = 0
foreach ($group in $groups) {
    Assert-OrdinaryItem $group
    foreach ($item in Get-ChildItem -LiteralPath $group.FullName -File -Filter '*.cs' -Force) {
        Assert-OrdinaryItem $item
        Write-Host "Including $($group.Name)/$($item.Name)"
        $count++
    }
}
if ($count -eq 0) {
    if ($Example) { throw 'The counter example has no C# source files. Existing output is unchanged.' }
    throw $noModules
}

$destination = Join-Path $root 'build/windows/personal'
$artifacts = Join-Path $root "build/windows/obj-personal-$mode"
$project = Join-Path $PSScriptRoot 'NotchBase/NotchBase.csproj'
$withExample = $Example.IsPresent.ToString().ToLowerInvariant()
$publishArgs = @(
    'publish', $project, '-c', 'Release', '-r', 'win-x64', '--self-contained', 'true',
    '--artifacts-path', $artifacts, '--output', $destination,
    '-p:NotchBasePersonal=true', "-p:NotchBaseExample=$withExample"
)
& dotnet @publishArgs
if ($LASTEXITCODE -ne 0) { throw 'Personal build failed. Close a running personal copy and verify the SDK and your sources.' }
foreach ($name in 'NotchBase.exe', 'NotchBase.Personal.dll') {
    if (-not (Test-Path -LiteralPath (Join-Path $destination $name) -PathType Leaf)) {
        throw "Missing personal output: $name"
    }
}
Write-Host "Personal build: $(Join-Path $destination 'NotchBase.exe')"
