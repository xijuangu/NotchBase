# Run from Test-Module.ps1 against an extracted kit. Isolate shell settings in a new process.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Kit, [Parameter(Mandatory)] [string] $Root, [switch] $Probe)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$windows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT

if (!$Probe) {
    $shell = if ($windows) { Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe' }
        else { Join-Path $PSHOME 'pwsh' }
    $out = Join-Path $Root 'shell.out'
    $err = Join-Path $Root 'shell.err'
    $arguments = "-NoProfile -NonInteractive -File `"$PSCommandPath`" -Kit `"$Kit`" -Root `"$Root`" -Probe"
    $child = Start-Process -FilePath $shell -ArgumentList $arguments -Wait -PassThru -NoNewWindow `
        -RedirectStandardOutput $out -RedirectStandardError $err
    try {
        $log = [IO.File]::ReadAllText($out)
        if ($child.ExitCode -ne 0 -or $log -notmatch 'PASS shell checks' -or
            ($windows -and ($log -notmatch 'PowerShell 5\.1\.' -or $log -notmatch 'PASS module test.*exit code 0'))) {
            throw "Author shell failed (exit $($child.ExitCode)). $log $([IO.File]::ReadAllText($err))"
        }
        $log
    }
    finally { $child.Dispose() }
    return
}

# A parent shell or a portable installation can omit the child's built-in module path.
$originalModules = $env:PSModulePath
$originalPath = $env:PATH
try {
    $isolated = [IO.Directory]::CreateDirectory([IO.Path]::Combine($Root, 'Empty Modules')).FullName
    $env:PSModulePath = $isolated
    $PSModuleAutoLoadingPreference = 'None'
    $PSNativeCommandUseErrorActionPreference = $true
    $tool = [IO.Path]::Combine($Kit, 'Module.ps1')
    $report = & $tool doctor
    if (!($report -match '\.NET 10 SDK') -or !($report -match 'WPF targeting pack')) { throw 'Incomplete doctor output.' }
    [Console]::WriteLine('PASS environment diagnostics with isolated module paths')

    $builder = [IO.Path]::Combine($Kit, 'Build-Plugin.ps1')
    $counter = [IO.Path]::Combine($Kit, 'Examples', 'Counter', 'Counter.cs')
    $archive = [IO.Path]::Combine($Root, 'Shell counter.notchplugin')
    & $builder $counter Example 1.0.0 $archive
    if (![IO.File]::Exists($archive)) { throw 'Build-Plugin.ps1 did not publish the legacy example.' }

    $sample = [IO.Path]::Combine($Kit, 'Examples', 'DropCount')
    $project = [IO.Directory]::CreateDirectory([IO.Path]::Combine($Root, 'Shell preview')).FullName
    [IO.File]::Copy([IO.Path]::Combine($sample, 'module.json'), [IO.Path]::Combine($project, 'module.json'), $true)
    $exitFile = [IO.Path]::Combine($project, 'probe.exit')
    $probeCode = @'

static class ExitProbe
{
    #pragma warning disable CA2255
    [System.Runtime.CompilerServices.ModuleInitializer]
    internal static void Start()
    {
        const string path = @"__EXIT_FILE__";
        if (System.IO.File.Exists(path)) Environment.Exit(int.Parse(System.IO.File.ReadAllText(path)));
    }
}
'@
    $drop = [IO.File]::ReadAllText([IO.Path]::Combine($sample, 'Module.cs'))
    $source = [IO.Path]::Combine($project, 'Module.cs')
    [IO.File]::WriteAllText($source, '#error Author diagnostic')
    $env:PATH = $isolated
    try {
        & $tool check $project
        throw 'A check without a .NET SDK succeeded.'
    }
    catch { if ($_.Exception.Message -notmatch 'dotnet.*PATH.*Module\.ps1 doctor') { throw } }
    $env:PATH = $originalPath
    try {
        & $tool check $project
        throw 'A check with a compiler error succeeded.'
    }
    catch { if ($_.Exception.Message -notmatch ([regex]::Escape($source) + '\(1,\d+\).*CS1029')) { throw } }
    [IO.File]::WriteAllText($source, $drop + $probeCode.Replace('__EXIT_FILE__', $exitFile.Replace('"', '""')))
    & $tool check $project

    if ($windows) {
        & $tool test $project -Trust -InvokeAction clear,clear
        foreach ($case in @('test', 7), @('test', 0), @('dev', 0)) {
            $mode, $code = $case
            [IO.File]::WriteAllText($exitFile, [string]$code)
            try {
                & $tool $mode $project -Trust
                throw "A premature $mode preview exit $code passed."
            }
            catch {
                $expected = if ($code) { 'Module test failed.*exit code 7' } else { "Module $mode exited before.*exit code 0" }
                if ($_.Exception.Message -notmatch $expected) { throw }
                [Console]::WriteLine("PASS detected premature $mode preview exit $code")
            }
            finally { [IO.File]::Delete($exitFile) }
        }
    }
    if ($env:PSModulePath -cne $isolated) { throw 'Author tools changed the parent shell module path.' }
    [Console]::WriteLine("PASS shell checks in PowerShell $($PSVersionTable.PSVersion)")
}
finally {
    $env:PATH = $originalPath
    $env:PSModulePath = $originalModules
}
