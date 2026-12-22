# Standalone Module Kit. Pass a project directory, never a script or MSBuild project.
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('init', 'check', 'dev', 'test', 'pack')] [string] $Action,
    [Parameter(Position = 1)] [string] $Project = '.',
    [switch] $Trust
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Project)
if ([IO.Path]::DirectorySeparatorChar -eq '\') {
    if ($root -notmatch '^[A-Za-z]:\\' -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($root)).DriveType -eq 'Network') {
        throw 'Choose a local project directory.'
    }
    for ($dir = [IO.DirectoryInfo]::new($root); $dir; $dir = $dir.Parent) {
        if ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Open the original project directory without links.'
        }
    }
}
$source = Join-Path $root 'Module.cs'
$manifest = Join-Path $root 'module.json'
$run = $Action -in 'dev', 'test'
if ($run -and !$Trust) {
    throw 'Review Module.cs and pass -Trust to run its code with your account permissions. Use check for a build-only inspection.'
}

if ($Action -eq 'init') {
    $directory = [IO.Directory]::CreateDirectory($root)
    if (($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        @(Get-ChildItem -LiteralPath $directory.FullName -Force).Count) {
        throw 'Choose a new or empty local project directory.'
    }
    $template = Join-Path $PSScriptRoot 'Examples/Hydration'
    [IO.File]::Copy((Join-Path $template 'Hydration.cs'), $source)
    [IO.File]::Copy((Join-Path $template 'module.json'), $manifest)
    Write-Host "Created $root"
    return
}

foreach ($file in $source, $manifest) {
    $item = Get-Item -LiteralPath $file -Force
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Select a project with regular Module.cs and module.json files.'
    }
}
$stage = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('nb-' + [guid]::NewGuid().ToString('N')))).FullName
$package = Join-Path $stage 'Module.notchplugin'
Push-Location -LiteralPath $stage
try {
    & (Join-Path $PSScriptRoot 'Build-Plugin.ps1') -Source $source -Manifest $manifest -Output $package `
        -Publish:($Action -eq 'pack') -PreparePreview:$run
    if ($Action -eq 'check') { Write-Host 'PASS module check' }
    if ($run) {
        Write-Host 'Running trusted module code in a separate process with temporary settings and your account permissions.'
        $arguments = @('Preview/Preview.dll', '--trust', $Action.ToLowerInvariant(), 'Module.notchplugin')
        $dotnet = (Get-Command dotnet -CommandType Application | Select-Object -First 1).Source
        $child = Start-Process -FilePath $dotnet -ArgumentList $arguments -WorkingDirectory $stage -PassThru -NoNewWindow
        try {
            if ($Action -eq 'test' -and !$child.WaitForExit(30000)) { throw 'Module test timed out after 30 seconds.' }
            $child.WaitForExit()
            if ($child.ExitCode -ne 0) { throw "Module $Action failed. Review the preview output." }
            if ($Action -eq 'test' -and ![IO.File]::Exists([IO.Path]::ChangeExtension($package, '.tested'))) {
                throw 'Module test exited before completing the preview. Check startup and lifecycle callbacks.'
            }
        }
        finally {
            if (!$child.HasExited) { $child.Kill(); $child.WaitForExit() }
            $child.Dispose()
        }
    }
}
finally {
    Pop-Location
    [IO.Directory]::Delete($stage, $true)
}
