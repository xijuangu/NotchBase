# Build one C# file or package a prebuilt .NET WPF DLL. Run with .NET 10 SDK on Windows x64.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [string] $Author,
    [Parameter(Mandatory)] [string] $Version,
    [string] $Output
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$sourceItem = Get-Item -LiteralPath $Source -Force
if ($sourceItem.PSIsContainer -or $sourceItem.Extension -notin '.cs', '.dll' -or
    ($sourceItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Select one local .cs source file or one prebuilt .dll file.'
}
if (-not $Output) { $Output = [IO.Path]::ChangeExtension($sourceItem.FullName, '.notchplugin') }
$target = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if ([IO.Path]::GetExtension($target) -ne '.notchplugin') { throw 'The output extension must be .notchplugin.' }
$parent = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)).FullName
$temp = Join-Path $parent ('.notchbase-' + [Guid]::NewGuid().ToString('N'))
$config = Join-Path $temp 'NuGet.Config'

function Invoke-PluginBuild([string] $Project) {
    & dotnet build $Project --configfile $config -c Release --nologo --verbosity quiet --disable-build-servers
    if ($LASTEXITCODE -ne 0) { throw 'Build failed. Verify the .NET 10 SDK and module sources.' }
}

$null = [IO.Directory]::CreateDirectory($temp)
try {
    # Isolate this standalone build from project-wide targets and package feeds.
    '<Project />' | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $temp 'Directory.Build.targets')
    '<configuration><packageSources><clear/></packageSources></configuration>' |
        Set-Content -Encoding UTF8 -LiteralPath $config
    @'
<Project>
  <PropertyGroup>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
    <Deterministic>true</Deterministic>
    <DebugType>none</DebugType>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
  </PropertyGroup>
</Project>
'@ | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $temp 'Directory.Build.props')
    $dll = $sourceItem.FullName
    if ($sourceItem.Extension -eq '.cs') {
        $sdk = [IO.Directory]::CreateDirectory((Join-Path $temp 'SDK')).FullName
        $module = [IO.Directory]::CreateDirectory((Join-Path $temp 'Module')).FullName
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'SDK/Module.cs') -Destination $sdk
        Copy-Item -LiteralPath $dll -Destination (Join-Path $module 'Plugin.cs')
        @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0-windows</TargetFramework><UseWPF>true</UseWPF></PropertyGroup>
</Project>
'@ | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $sdk 'NotchBase.SDK.csproj')
        $project = Join-Path $module 'Module.csproj'
        @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0-windows</TargetFramework><UseWPF>true</UseWPF></PropertyGroup>
  <ItemGroup><ProjectReference Include="../SDK/NotchBase.SDK.csproj" /></ItemGroup>
</Project>
'@ | Set-Content -Encoding UTF8 -LiteralPath $project
        Invoke-PluginBuild $project
        $dll = Join-Path $module 'bin/Release/net10.0-windows/Module.dll'
    }

    $pack = [IO.Directory]::CreateDirectory((Join-Path $temp 'Pack')).FullName
    foreach ($name in 'Core/CardFile.cs', 'Core/LocalPaths.cs', 'Core/PluginFile.cs',
                       'Core/PluginMetadata.cs', 'SDK/Pack/Program.cs') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $pack
    }
    $project = Join-Path $pack 'Pack.csproj'
    @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0</TargetFramework><OutputType>Exe</OutputType></PropertyGroup>
</Project>
'@ | Set-Content -Encoding UTF8 -LiteralPath $project
    Invoke-PluginBuild $project
    & dotnet (Join-Path $pack 'bin/Release/net10.0/Pack.dll') $dll $Author $Version $target
    if ($LASTEXITCODE -ne 0) { throw 'Packaging failed. Check module metadata, author and version.' }
}
finally {
    if ([IO.Directory]::Exists($temp)) { [IO.Directory]::Delete($temp, $true) }
}
