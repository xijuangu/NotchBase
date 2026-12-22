# Exercise only the files in an extracted Module Kit, from an unrelated directory.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Kit, [string] $Output)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$cli = (Get-Item -LiteralPath (Join-Path $Kit 'Module.ps1')).FullName
$builder = Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Build-Plugin.ps1'
$root = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('Kit ' + [guid]::NewGuid().ToString('N')))).FullName
$folder = Join-Path $root '喝水 记录'
$manifest = Join-Path $folder 'module.json'
$source = Join-Path $folder 'Module.cs'
if ($Output) { $Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output) }

function Assert-Archive([string] $Version, [string] $Name) {
    $leaf = "org.example.hydration-$Version.notchplugin"
    $path = Join-Path $folder $leaf
    $sum = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
    $record = [IO.File]::ReadAllText("$path.sha256").TrimEnd()
    $built = [IO.File]::ReadAllText($path) | ConvertFrom-Json
    if ($record -cne "$sum  $leaf" -or $built.version -cne $Version -or $built.id -cne 'org.example.hydration') {
        throw "Archive mismatch for $Version"
    }
    if ($Output) {
        $null = [IO.Directory]::CreateDirectory($Output)
        [IO.File]::Copy($path, (Join-Path $Output $Name), $true)
    }
}

function Assert-Rejected([scriptblock] $Operation) {
    try { & $Operation }
    catch { return }
    throw 'Expected the author tool to reject this operation.'
}

Push-Location -LiteralPath $root
try {
    & $cli init $folder
    $info = [IO.File]::ReadAllText($manifest) | ConvertFrom-Json
    if ($info.id -cne 'org.example.hydration' -or $info.version -cne '1.0.0' -or
        $info.type -cne 'HydrationModule' -or ![IO.File]::Exists($source)) {
        throw 'Incomplete hydration starter.'
    }
    Assert-Rejected { & $cli init $folder }
    Write-Host 'PASS independent author init, Unicode path and overwrite protection'
    Assert-Rejected { & $cli dev $folder }
    Assert-Rejected { & $cli test $folder }
    Write-Host 'PASS explicit trust for executable actions'

    $json = [IO.File]::ReadAllText($manifest)
    $original = [IO.File]::ReadAllText($source)
    [IO.File]::WriteAllText($manifest, $json.Replace('HydrationModule', 'MismatchedType'))
    Assert-Rejected { & $cli check $folder }
    [IO.File]::WriteAllText($manifest, $json)
    $marker = Join-Path $root 'loaded'
    $probe = @'

static class LoadProbe {
    #pragma warning disable CA2255 // An initializer is exactly what the no-execution test probes.
    [System.Runtime.CompilerServices.ModuleInitializer]
    internal static void OnLoad() => System.IO.File.WriteAllText(@"__MARKER__", "loaded");
}
'@
    [IO.File]::WriteAllText($source, $original + $probe.Replace('__MARKER__', $marker.Replace('"', '""')))
    & $cli check $folder
    if ([IO.File]::Exists($marker) -or @(Get-ChildItem -LiteralPath $folder -Force).Count -ne 2) {
        throw 'Check executed module code or changed the project.'
    }
    Write-Host 'PASS author check validates metadata without loading the module'
    if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        & $cli test $folder -Trust
        if (![IO.File]::Exists($marker)) { throw 'Trusted test did not run the probe.' }
        Write-Host 'PASS isolated WPF preview, lifecycle, resume and disposal'
    }
    else {
        & $builder -Source $source -Manifest $manifest -Output (Join-Path $root 'Test.notchplugin') -PreparePreview
        if (![IO.File]::Exists((Join-Path $root 'Preview/Preview.dll'))) { throw 'Missing preview executable.' }
        Write-Host 'PASS cross-compile the preview. Run the WPF test on Windows.'
    }
    [IO.File]::WriteAllText($source, $original)

    & $cli pack $folder
    Assert-Archive '1.0.0' 'Hydration-v1.notchplugin'
    [IO.File]::WriteAllText($source, $original.Replace('SupportsUndo = false', 'SupportsUndo = true'))
    [IO.File]::WriteAllText($manifest, $json.Replace('1.0.0', '1.1.0'))
    & $cli pack $folder
    Assert-Archive '1.1.0' 'Hydration-v2.notchplugin'
    Write-Host 'PASS packaged hydration v1 and undo upgrade with SHA-256'

    $legacy = Join-Path $root 'Old Counter.notchplugin'
    & $builder (Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Examples/Counter/Counter.cs') NotchBase 1.0.0 $legacy
    if (([IO.File]::ReadAllText($legacy) | ConvertFrom-Json).id -cne 'org.example.counter') {
        throw 'The original four positional arguments must still produce Counter.'
    }
    Write-Host 'PASS original build command with positional arguments'
}
finally {
    Pop-Location
    [IO.Directory]::Delete($root, $true)
}
