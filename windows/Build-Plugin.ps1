# Build C# sources declared in module.json, a single source file, or package a prebuilt .NET WPF DLL. Run with .NET 10 SDK on Windows x64.
[CmdletBinding(DefaultParameterSetName = 'File')]
param(
    [Parameter(Mandatory, Position = 0)] [string] $Source,
    [Parameter(Mandatory, Position = 1, ParameterSetName = 'File')] [string] $Author,
    [Parameter(Mandatory, Position = 2, ParameterSetName = 'File')] [string] $Version,
    [Parameter(Mandatory, ParameterSetName = 'Project')] [string] $Manifest,
    [Parameter(ParameterSetName = 'Project')] [switch] $Publish,
    [Parameter(ParameterSetName = 'Project')] [switch] $PreparePreview,
    [Parameter(Position = 3)] [string] $Output
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Read dotnet's exit status ourselves so a caller's native error preference
# cannot replace a compiler location or a packer diagnostic with an exit code.
$PSNativeCommandUseErrorActionPreference = $false
# This legacy entry point can also run directly, without Module.ps1.
$management = [IO.Path]::Combine($PSHOME, 'Modules', 'Microsoft.PowerShell.Management')
Import-Module -Name ([IO.Path]::Combine($management, 'Microsoft.PowerShell.Management.psd1')) -Scope Local
$dotnet = Get-Command dotnet -CommandType Application -ErrorAction SilentlyContinue
if (!$dotnet) { throw 'Cannot find dotnet. Add the .NET 10 SDK to PATH in this shell and run Module.ps1 doctor.' }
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

$origins = @{}
function Invoke-PluginBuild([string] $Project) {
    $log = & $dotnet.Source build $Project --configfile $config -c Release --nologo --verbosity quiet --disable-build-servers --tl:off
    if ($LASTEXITCODE -ne 0) {
        # The compiler sees a byte-for-byte copy. Keep its line and column, but point to the editable file.
        foreach ($line in $log) {
            if ($line -match '(?:^|[/\\])(Plugin\d*\.cs)(\(\d+,\d+\):\s*error CS\d+.*)' -and $origins.ContainsKey($Matches[1])) {
                throw ($origins[$Matches[1]] + ($Matches[2] -replace ' \[.*\.csproj\]$', ''))
            }
        }
        $log
        throw 'Build failed. Run Module.ps1 doctor and check the build output.'
    }
    $log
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
    <!-- A temporary build directory can sit inside an unrelated Git checkout. -->
    <IncludeSourceRevisionInInformationalVersion>false</IncludeSourceRevisionInInformationalVersion>
    <GenerateRepositoryUrlAttribute>false</GenerateRepositoryUrlAttribute>
    <DebugType>none</DebugType>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
  </PropertyGroup>
</Project>
'@ | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $temp 'Directory.Build.props')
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
    $packer = Join-Path $pack 'bin/Release/net10.0/Pack.dll'

    $dll = $sourceItem.FullName
    if ($sourceItem.Extension -eq '.cs') {
        $sdk = [IO.Directory]::CreateDirectory((Join-Path $temp 'SDK')).FullName
        $module = [IO.Directory]::CreateDirectory((Join-Path $temp 'Module')).FullName
        foreach ($name in 'Module', 'ModuleUI', 'ModuleActivity', 'ModuleCardUI', 'ModuleSettingsUI', 'CompactNotice', 'CompactIndicator', 'ModuleLayout') {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot "SDK/$name.cs") -Destination $sdk
        }
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'SDK/ModuleTheme.xaml') -Destination $sdk
        $origins['Plugin.cs'] = $dll
        if ($PSCmdlet.ParameterSetName -eq 'Project') {
            $names = @(& $dotnet.Source $packer --sources $Manifest 2>&1)
            if ($LASTEXITCODE -ne 0) { throw ($names -join [Environment]::NewLine) }
            if ($names.Count -and ($sourceItem.Name -ine 'Module.cs' -or
                    $sourceItem.DirectoryName -ine (Get-Item -LiteralPath $Manifest).DirectoryName)) {
                throw 'Use Module.cs beside module.json for a project with sources.'
            }
            foreach ($name in $names) {
                if ($name -ieq 'Module.cs') { continue }
                $item = Get-Item -LiteralPath (Join-Path $sourceItem.DirectoryName $name) -Force
                if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Expected a regular sibling source file for $name."
                }
                $origins['Plugin' + $origins.Count + '.cs'] = $item.FullName
            }
        }
        foreach ($entry in $origins.GetEnumerator()) {
            Copy-Item -LiteralPath $entry.Value -Destination (Join-Path $module $entry.Key)
        }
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

    if ($PSCmdlet.ParameterSetName -eq 'Project') {
        if ($Publish) { $target = '--publish' }
        $arguments = @($dll, $Manifest, $target)
    }
    else {
        $arguments = @($dll, $Author, $Version, $target)
    }
    $report = & $dotnet.Source $packer @arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        if ($report) { throw ($report -join [Environment]::NewLine) }
        throw 'Packaging failed. Check module metadata, author and version.'
    }
    $report

    if ($PreparePreview) {
        # Compile the trusted preview executable without a reference to the author's assembly.
        $preview = [IO.Directory]::CreateDirectory((Join-Path $temp 'Preview')).FullName
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Tools/Preview.cs') -Destination $preview
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Core/DropText.cs') -Destination $preview
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'NotchBase/Platform/ModuleDrop.cs') -Destination $preview
        foreach ($name in 'NotchBase/app.manifest', 'Core/PageMeasurement.cs', 'Core/NoticeReading.cs', 'NotchBase/Panel/NoticeQueue.cs',
                           'NotchBase/Panel/NoticeUI.cs', 'NotchBase/Panel/NoticeLine.cs',
                           'NotchBase/Extensions/IndicatorState.cs', 'NotchBase/Extensions/ModuleDraft.cs', 'NotchBase/Panel/IndicatorLine.cs') {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $preview
        }
        $project = Join-Path $preview 'Preview.csproj'
        @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWPF>true</UseWPF>
    <OutputType>Exe</OutputType>
    <UseAppHost>true</UseAppHost>
    <ApplicationManifest>app.manifest</ApplicationManifest>
    <DisableWinExeOutputInference>true</DisableWinExeOutputInference>
  </PropertyGroup>
  <ItemGroup>
    <ProjectReference Include="../SDK/NotchBase.SDK.csproj" />
    <Compile Include="../Pack/*.cs" Exclude="../Pack/Program.cs" />
  </ItemGroup>
</Project>
'@ | Set-Content -Encoding UTF8 -LiteralPath $project
        Invoke-PluginBuild $project
        [IO.Directory]::Move((Join-Path $preview 'bin/Release/net10.0-windows'), (Join-Path $parent 'Preview'))
    }
}
finally {
    if ([IO.Directory]::Exists($temp)) { [IO.Directory]::Delete($temp, $true) }
}
