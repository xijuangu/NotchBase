# Standalone Module Kit. Pass a project directory, never a script or MSBuild project.
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('doctor', 'init', 'check', 'dev', 'test', 'pack')] [string] $Action,
    [Parameter(Position = 1)] [string] $Project = '.',
    [switch] $Trust,
    [string] $Id,
    [string] $Title,
    [string] $Author,
    [ValidateLength(1, 80)] [string[]] $InvokeAction = @(),
    [ValidateSet('files', 'text')] [string] $Drop
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# A PowerShell 7 parent can pass a module path without Windows PowerShell's built-ins.
# Import from this shell only and leave the caller's environment and policy intact.
foreach ($name in 'Microsoft.PowerShell.Management', 'Microsoft.PowerShell.Utility') {
    Import-Module -Name ([IO.Path]::Combine($PSHOME, 'Modules', $name, "$name.psd1")) -Scope Local
}

if ($Drop -and $Action -ne 'test') { throw 'Use -Drop only with test.' }
if ($InvokeAction.Count -and $Action -ne 'test') { throw 'Use -InvokeAction only with test.' }
if ($Trust -and $Action -notin 'dev', 'test') { throw 'Use -Trust only with dev or test.' }
$custom = $PSBoundParameters.ContainsKey('Id') -or $PSBoundParameters.ContainsKey('Title') -or $PSBoundParameters.ContainsKey('Author')
if ($custom -and ($Action -ne 'init' -or !$Id -or !$Title -or !$Author)) {
    throw 'Use all three options together: Module.ps1 init MyCard -Id dev.sample.card -Title Note -Author Example'
}

if ($Action -eq 'doctor') {
    if ($PSBoundParameters.ContainsKey('Project')) { throw 'Run doctor without a project.' }
    # Host inventory queries do not build a project, load module code or restore packages.
    $dotnet = Get-Command dotnet -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $sdk = if ($dotnet) { & $dotnet.Source --list-sdks | Where-Object { $_ -match '^10\.0\.\d+ ' } | Select-Object -Last 1 }
    if (!$sdk -or $sdk -notmatch '^(10\.0\.\d+) \[(.+)\]$') {
        throw 'Install the .NET 10 SDK for Windows x64 and add dotnet to PATH. Then run Module.ps1 doctor again.'
    }
    Write-Output ".NET 10 SDK $($Matches[1])"
    $packs = Join-Path (Split-Path -Parent $Matches[2]) 'packs/Microsoft.WindowsDesktop.App.Ref'
    $cache = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }
    # The offline build needs the targeting pack pinned by this SDK, including the patch version.
    $versions = Join-Path $Matches[2] "$($Matches[1])/Microsoft.NETCoreSdk.BundledVersions.props"
    $wpf = Select-Xml -LiteralPath $versions -XPath "//*[local-name()='KnownFrameworkReference' and @Include='Microsoft.WindowsDesktop.App.WPF' and @TargetFramework='net10.0']" |
        Select-Object -First 1
    if (!$wpf -or $wpf.Node.TargetingPackVersion -notmatch '^10\.0\.\d+$') {
        throw 'Cannot identify the WPF targeting pack. Check the .NET 10 SDK installation.'
    }
    $required = $wpf.Node.TargetingPackVersion
    $ref = "$required/ref/net10.0/PresentationFramework.dll"
    if ([IO.File]::Exists((Join-Path $packs $ref))) { Write-Output "WPF targeting pack $required (SDK)" }
    elseif ([IO.File]::Exists((Join-Path $cache "microsoft.windowsdesktop.app.ref/$ref"))) {
        Write-Output "WPF targeting pack $required (NuGet cache)"
    }
    else {
        throw "Missing WPF targeting pack. Provide Microsoft.WindowsDesktop.App.Ref $required in the offline NuGet cache or repair the .NET 10 SDK on Windows x64."
    }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        Write-Output 'WPF cross-compile only (check, pack). Run dev and test on Windows 11 x64 with the .NET 10 Desktop Runtime.'
    }
    elseif ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        !(& $dotnet.Source --list-runtimes | Where-Object { $_ -match '^Microsoft\.WindowsDesktop\.App 10\.0\.' })) {
        throw 'For WPF preview, run x64 PowerShell on Windows 11 x64 and install the .NET 10 Desktop Runtime (x64).'
    }
    else { Write-Output 'WPF targeting pack and Windows x64 preview runtime available.' }
    return
}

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
    throw 'Review Module.cs and any files named in sources, then pass -Trust to run its code with your account permissions. Use check for a build-only inspection.'
}

if ($run -and [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run dev and test on Windows 11 x64 with the .NET 10 Desktop Runtime. Use check and pack for cross-compilation.'
}

if ($Action -eq 'init') {
    if ($custom) {
        $parts = $Id.Split('.')
        if ($Id.Length -gt 80 -or $parts.Count -lt 2 -or $parts[0] -eq 'shared' -or
            ($parts -cnotmatch '\A(?!xn--)[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?\z').Count) {
            throw 'Use a lower-case reverse-domain -Id such as dev.sample.card. The shared prefix is reserved.'
        }
        # Follow the host's single-line label limits, counting Unicode scalars on PowerShell 5.1 and 7.
        function Assert-Label([string] $Name, [string] $Text, [int] $Limit) {
            $message = "Use 1 to $Limit visible characters on one line for -$Name. Remove surrounding spaces, variation selectors and zero-width characters."
            if ($Text.Length -gt 2 * $Limit -or $Text.Trim().Length -ne $Text.Length -or
                $Text -match '[\u034f\u115f\u1160\u17b4\u17b5\u180b-\u180f\u3164\ufe00-\ufe0f\uffa0]') { throw $message }
            $count = 0
            for ($i = 0; $i -lt $Text.Length; $i++) {
                $category = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($Text, $i)
                if ($category -in 'Control', 'Format', 'LineSeparator', 'ParagraphSeparator', 'PrivateUse', 'OtherNotAssigned', 'Surrogate' -or
                    ++$count -gt $Limit) { throw $message }
                $point = [char]::ConvertToUtf32($Text, $i)
                if ($point -ge 0xe0000 -and $point -le 0xe0fff) { throw $message }
                if ($point -gt 0xffff) { $i++ }
            }
        }
        Assert-Label Title $Title 40
        Assert-Label Author $Author 60
    }
    $directory = [IO.Directory]::CreateDirectory($root)
    if (($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        @(Get-ChildItem -LiteralPath $directory.FullName -Force).Count) {
        throw 'Choose a new or empty local project directory.'
    }
    if ($custom) {
        $info = [ordered]@{
            id = $Id; title = $Title; summary = ''; author = $Author
            version = '1.0.0'; type = 'StarterModule'
            minimumHostVersion = '2.5.0'; capabilities = @()
        }
        # Keep the title as a C# verbatim string. The type name never depends on user input.
        $code = @"
using System.Windows;
using NotchBase.SDK;

[NotchModule("$Id", StarterModule.Title, Summary = "")]
public sealed class StarterModule : INotchModule
{
    public const string Title = @"$($Title.Replace('"', '""'))";

    public FrameworkElement CreateView(IModuleContext context) => ModuleUI.Status(Title);
}
"@
        function Write-StarterFile([string] $Path, [string] $Content) {
            $file = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
            try {
                $bytes = [Text.Encoding]::UTF8.GetBytes($Content + [Environment]::NewLine)
                $file.Write($bytes, 0, $bytes.Length)
            }
            finally { $file.Dispose() }
        }
        Write-StarterFile $source $code
        Write-StarterFile $manifest ($info | ConvertTo-Json)
    }
    else {
        $template = Join-Path $PSScriptRoot 'Examples/Hydration'
        [IO.File]::Copy((Join-Path $template 'Hydration.cs'), $source)
        [IO.File]::Copy((Join-Path $template 'module.json'), $manifest)
    }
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
        # Launch the app host so Windows applies the desktop's PerMonitorV2 manifest.
        $arguments = @('--trust', $Action.ToLowerInvariant(), 'Module.notchplugin')
        if ($Drop) { $arguments += '--drop=' + $Drop.ToLowerInvariant() }
        # All arguments are fixed tokens or base64, including action IDs with spaces and Unicode.
        foreach ($name in $InvokeAction) {
            $arguments += [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($name))
        }
        $preview = Join-Path $stage 'Preview/Preview.exe'
        # Keep the original process handle so fast exits can be read on Windows PowerShell 5.1.
        $start = [Diagnostics.ProcessStartInfo]::new($preview, ($arguments -join ' '))
        $start.WorkingDirectory = $stage
        $start.UseShellExecute = $false
        try { $child = [Diagnostics.Process]::Start($start) }
        catch { throw "Cannot start the $Action preview. Run Module.ps1 doctor. $($_.Exception.Message)" }
        try {
            if ($Action -eq 'test' -and !$child.WaitForExit(30000)) { throw 'Module test timed out after 30 seconds.' }
            $child.WaitForExit()
            $code = $child.ExitCode
            if ($code -ne 0) { throw "Module $Action failed. Preview exit code $code. Review the preview output." }
            if ($Action -eq 'dev' -and ![IO.File]::Exists([IO.Path]::ChangeExtension($package, '.shown'))) {
                throw 'Module dev exited before showing the preview (exit code 0, no first frame). Check startup and activation callbacks.'
            }
            if ($Action -eq 'test' -and ![IO.File]::Exists([IO.Path]::ChangeExtension($package, '.tested'))) {
                throw 'Module test exited before completing the preview (exit code 0, no completion record). Check startup and lifecycle callbacks.'
            }
            Write-Output "PASS module $Action (preview exit code $code)"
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
