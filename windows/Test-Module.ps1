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
    if ($record -cne "$sum  $leaf" -or $built.version -cne $Version -or $built.id -cne 'org.example.hydration' -or
        $built.format -ne 1 -or $built.PSObject.Properties.Name -contains 'minimumHostVersion' -or
        $built.PSObject.Properties.Name -contains 'capabilities') {
        throw "Archive mismatch for $Version"
    }
    if ($Output) {
        $null = [IO.Directory]::CreateDirectory($Output)
        [IO.File]::Copy($path, (Join-Path $Output $Name), $true)
    }
}

function Assert-Rejected([scriptblock] $Operation, [string] $Message) {
    try { & $Operation }
    catch {
        if ($Message -and $_.Exception.Message -notmatch $Message) { throw }
        return
    }
    throw 'Expected the author tool to reject this operation.'
}

function Assert-Requirements([string] $Template, [string] $Archive) {
    $contracts = Join-Path $PSScriptRoot '../Tests/Contracts/plugin-requirements.json'
    $originalCode = [IO.File]::ReadAllText($source)
    $interfaces = @{
        actions = 'IModuleActionProvider'; fileDrop = 'IFileDropReceiver'; textDrop = 'ITextDropReceiver'
        compactNotices = 'ICompactNoticeProvider'; moduleLayout = 'IModuleLayoutProvider'
    }
    foreach ($case in ([IO.File]::ReadAllText($contracts) | ConvertFrom-Json)) {
        $result = if ($case.PSObject.Properties['projectResult']) { $case.projectResult } else { $case.result }
        if ($result -eq 'skip') { continue }
        $project = $Template | ConvertFrom-Json
        foreach ($field in $case.fields.PSObject.Properties) {
            if ($field.Name -ne 'format') {
                $project | Add-Member -NotePropertyName $field.Name -NotePropertyValue $field.Value
            }
        }
        [IO.File]::WriteAllText($manifest, ($project | ConvertTo-Json -Depth 5))
        if ($result -eq 'accept') {
            # Exercise each valid declaration on a module implementing its public SDK interfaces.
            $code = $originalCode
            if ($project.PSObject.Properties['capabilities'] -and $project.capabilities.Count) {
                $contractsToImplement = ($project.capabilities | ForEach-Object { $interfaces[$_] }) -join ', '
                $code = $code.Replace('class HydrationModule', 'partial class HydrationModule') + @"

partial class HydrationModule : $contractsToImplement
{
    public IReadOnlyList<ModuleAction> ModuleActions => [];
    public bool ReceiveFiles(IReadOnlyList<string> paths) => true;
    public bool ReceiveText(string text) => true;
    public ModuleSize IdealSize(ModuleSpace space) => default;
    public void LayoutDidChange(ModuleAllocation allocation) { }
}
"@
            }
            [IO.File]::WriteAllText($source, $code)
            & $cli pack $folder
            $packed = [IO.File]::ReadAllText($Archive) | ConvertFrom-Json
            $expected = if ($case.fields.PSObject.Properties['capabilities']) { $case.fields.capabilities -join ',' } else { '' }
            if ($packed.format -ne $case.fields.format -or ($packed.format -eq 2 -and (
                $packed.minimumHostVersion -cne $case.fields.minimumHostVersion -or $packed.capabilities -isnot [array] -or
                ($packed.capabilities -join ',') -cne $expected))) {
                throw "Pack changed the requirements for $($case.name)."
            }
        }
        else {
            $message = if ($result -eq 'upgrade') { $case.fields.minimumHostVersion }
                elseif ($case.PSObject.Properties['errorField']) { $case.errorField }
                else { 'module.json' }
            Assert-Rejected { & $cli pack $folder } ([regex]::Escape($message))
        }
    }
    [IO.File]::WriteAllText($source, $originalCode)
}

Push-Location -LiteralPath $root
try {
    Assert-Rejected { & $cli test $folder -InvokeAction clear } 'pass -Trust'
    Assert-Rejected { & $cli pack $folder -InvokeAction clear } 'only with test'
    Assert-Rejected { & $cli test $folder -Drop text } 'pass -Trust'
    Assert-Rejected { & $cli check $folder -Drop files } 'only with test'
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        Assert-Rejected { & $cli test $folder -Trust } 'Windows 11 x64'
    }
    $report = & $cli doctor | Out-String
    if ($report -notmatch '\.NET 10 SDK' -or $report -notmatch 'WPF' -or
        ($report -match 'cross-compile') -eq ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) -or
        @(Get-ChildItem -LiteralPath $root -Force).Count) {
        throw "Expected project-free toolchain and preview diagnostics. $report"
    }
    if ($report -notmatch 'WPF targeting pack 10\.0\.\d+') { throw 'Expected the SDK-specific WPF reference version.' }
    if ($report -match 'NuGet cache') {
        $originalPackages = $env:NUGET_PACKAGES
        try {
            $env:NUGET_PACKAGES = Join-Path $root 'old-cache'
            $old = Join-Path $env:NUGET_PACKAGES 'microsoft.windowsdesktop.app.ref/10.0.99999/ref/net10.0'
            $null = [IO.Directory]::CreateDirectory($old)
            [IO.File]::WriteAllText((Join-Path $old 'PresentationFramework.dll'), '')
            Assert-Rejected { & $cli doctor } 'Microsoft.WindowsDesktop.App.Ref 10\.0\.'
        } finally { $env:NUGET_PACKAGES = $originalPackages }
    }
    $originalPath = $env:PATH
    try {
        $env:PATH = $root
        Assert-Rejected { & $cli doctor } 'Install .*\.NET 10 SDK.*PATH'
    }
    finally { $env:PATH = $originalPath }
    Write-Host 'PASS doctor reports the SDK and platform-specific WPF support without a project'
    & (Join-Path $PSScriptRoot 'Test-AuthorShell.ps1') -Kit ([IO.Path]::GetDirectoryName($cli)) -Root $root

    $drop = Join-Path $root 'DropCount'
    Copy-Item -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Examples/DropCount') -Destination $drop -Recurse
    $dropManifest = Join-Path $drop 'module.json'
    $dropJson = [IO.File]::ReadAllText($dropManifest)
    $incomplete = $dropJson | ConvertFrom-Json
    foreach ($declared in @('actions', 'fileDrop'), @('actions', 'textDrop'),
                          @('actions', 'fileDrop', 'textDrop', 'moduleLayout')) {
        $incomplete.capabilities = $declared
        if ($declared -contains 'moduleLayout') { $incomplete.minimumHostVersion = '2.6.0' }
        [IO.File]::WriteAllText($dropManifest, ($incomplete | ConvertTo-Json))
        foreach ($command in 'check', 'pack') {
            Assert-Rejected { & $cli $command $drop } 'module\.json.*capabilities.*\["actions","fileDrop","textDrop"\]'
        }
    }
    $incomplete.PSObject.Properties.Remove('capabilities')
    $incomplete.PSObject.Properties.Remove('minimumHostVersion')
    [IO.File]::WriteAllText($dropManifest, ($incomplete | ConvertTo-Json))
    Assert-Rejected { & $cli pack $drop } 'module\.json.*minimumHostVersion.*2\.5\.0.*capabilities.*textDrop'
    if (Get-ChildItem -LiteralPath $drop -Filter '*.notchplugin*') { throw 'Published a module with incomplete capabilities.' }
    [IO.File]::WriteAllText($dropManifest, $dropJson)
    Write-Host 'PASS check and pack identify missing and extra drop capabilities before publishing'

    $invalid = Join-Path $root 'Invalid'
    Assert-Rejected { & $cli init $invalid -Title Note }
    Assert-Rejected { & $cli doctor -Id dev.sample.card -Title Note -Author Example }
    foreach ($badId in 'shared.note', 'NoDot', 'dev.xn--bad', 'dev.bad-', 'dev."bad', 'dev..card') {
        Assert-Rejected { & $cli init $invalid -Id $badId -Title Note -Author Example }
    }
    Assert-Rejected { & $cli init $invalid -Id dev.sample.card -Title "a$([char]10)b" -Author Example }
    Assert-Rejected { & $cli init $invalid -Id dev.sample.card -Title "A$([char]0xFE0F)" -Author Example } 'Title.*variation selectors'
    Assert-Rejected { & $cli init $invalid -Id dev.sample.card -Title Note -Author ('x' * 61) }
    if ([IO.Directory]::Exists($invalid)) { throw 'Invalid input created a project.' }
    Write-Host 'PASS invalid or incomplete identity is rejected before writing'

    $card = Join-Path $root '便签'
    $title = '便签 "\$(1 + 1)" $&'
    & $cli init $card -Id dev.sample.card -Title $title -Author '示例 "A"'
    $custom = [IO.File]::ReadAllText((Join-Path $card 'module.json')) | ConvertFrom-Json
    if ($custom.type -cne 'StarterModule' -or $custom.summary -cne '' -or $custom.version -cne '1.0.0' -or
        $custom.minimumHostVersion -cne '2.5.0' -or $custom.capabilities.Count -ne 0) {
        throw 'Expected an editable starter with no requested capabilities.'
    }
    Assert-Rejected { & $cli init $card -Id dev.other.card -Title Other -Author Example }
    & $cli pack $card
    $built = [IO.File]::ReadAllText((Join-Path $card 'dev.sample.card-1.0.0.notchplugin')) | ConvertFrom-Json
    if ($built.id -cne 'dev.sample.card' -or $built.title -cne $title -or $built.author -cne '示例 "A"' -or
        $built.format -ne 2 -or $built.minimumHostVersion -cne '2.5.0' -or $built.capabilities.Count -ne 0) {
        throw 'Custom project identity changed between init and pack.'
    }
    Write-Host 'PASS custom project packs without manual edits, including literal quotes, Unicode and backslashes'

    $originalAuthor = $custom.author
    $custom.author = "A$([char]0xFE0F)"
    [IO.File]::WriteAllText((Join-Path $card 'module.json'), ($custom | ConvertTo-Json))
    Assert-Rejected { & $cli check $card } 'module\.json.*author.*variation selectors'
    $custom.author = $originalAuthor

    $starter = Join-Path $card 'Module.cs'
    $starterCode = [IO.File]::ReadAllText($starter)
    $code = $starterCode.Replace(': INotchModule', ': INotchModule, IFileDropReceiver')
    [IO.File]::WriteAllText($starter, "#pragma warning disable CS0436 // Deliberate SDK namesake.`n" + $code + @'

namespace NotchBase.SDK { public interface IFileDropReceiver { } }
public interface Unrelated : ITextDropReceiver { }
'@)
    $custom.capabilities = @('fileDrop', 'textDrop')
    [IO.File]::WriteAllText((Join-Path $card 'module.json'), ($custom | ConvertTo-Json))
    Assert-Rejected { & $cli pack $card } 'module\.json.*capabilities.*fileDrop.*textDrop.*\[\]'
    Write-Host 'PASS pack ignores an SDK namesake and capabilities of unrelated types'

    $code = $starterCode.Replace(': INotchModule', ': Base<int>, INotchModule')
    [IO.File]::WriteAllText($starter, $code + @'

public interface INotices : ICompactNoticeProvider { }
public abstract class Base<T> : INotices
{
    FrameworkElement INotchModule.CreateView(IModuleContext context) => ModuleUI.Status("Base");
}
'@)
    $custom.PSObject.Properties.Remove('capabilities')
    [IO.File]::WriteAllText((Join-Path $card 'module.json'), ($custom | ConvertTo-Json))
    Assert-Rejected { & $cli check $card } 'module\.json.*minimumHostVersion.*2\.6\.0.*capabilities.*\["compactNotices"\]'
    Write-Host 'PASS check identifies inherited SDK capabilities and their minimum version'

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
    [IO.File]::WriteAllText($source, "// one`n// two`n#error edit this line`n")
    Assert-Rejected { & $cli check $folder } ([regex]::Escape($source) + '\(3,\d+\).*CS1029')
    [IO.File]::WriteAllText($source, $original)
    Write-Host 'PASS compiler diagnostic points to the original author file and line'

    [IO.File]::WriteAllText($manifest, "{`n`n    !`n}")
    Assert-Rejected { & $cli check $folder } 'module\.json\(3,5\)'
    [IO.File]::WriteAllText($manifest, $json.Replace('HydrationModule', 'MismatchedType'))
    Assert-Rejected { & $cli check $folder } '(?=.*module\.json)(?=.*type)(?=.*Module\.cs)'
    Write-Host 'PASS malformed JSON and mismatched type identify where to edit'
    [IO.File]::WriteAllText($manifest, $json)
    $marker = Join-Path $root 'loaded'
    $probe = @'

static class LoadProbe {
    private static bool restarted;
    private const string Marker = @"__MARKER__";
    #pragma warning disable CA2255 // An initializer is exactly what the no-execution test probes.
    [System.Runtime.CompilerServices.ModuleInitializer]
    internal static void OnLoad()
    {
        System.IO.File.WriteAllText(Marker, Environment.CurrentDirectory);
        if (System.IO.File.Exists(Marker + ".quit")) Environment.Exit(0);
    }

    internal static void Begin(IModuleContext context)
    {
        if (context.Read("probe") != (restarted ? "temp" : null) ||
            !context.Write("probe", "temp") || context.Read("probe") != "temp")
            throw new Exception("Expected temporary settings to stay within one preview process.");
        restarted = true;
        System.IO.File.AppendAllText(Marker, "\nsettings");
        if (!System.IO.File.Exists(Marker + ".dev")) return;
        _ = Task.Run(async () => { await Task.Delay(12000); Environment.Exit(3); });
        Application.Current.Dispatcher.InvokeAsync(() =>
        {
            var window = Application.Current.MainWindow;
            if (window == null || !window.ShowInTaskbar || !window.IsVisible || PresentationSource.FromVisual(window) == null)
                Environment.Exit(4);
            System.IO.File.AppendAllText(Marker, "\nwindow");
            window.Close();
        }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
    }
}
'@
    $activate = 'public void Activate(IModuleContext context)'
    $instrumented = $original.Replace($activate, "$activate { LoadProbe.Begin(context); Start(context); } private void Start(IModuleContext context)")
    [IO.File]::WriteAllText($source, $instrumented + $probe.Replace('__MARKER__', $marker.Replace('"', '""')))
    & $cli check $folder
    if ([IO.File]::Exists($marker) -or @(Get-ChildItem -LiteralPath $folder -Force).Count -ne 2) {
        throw 'Check executed module code or changed the project.'
    }
    Write-Host 'PASS author check validates metadata without loading the module'

    $path = Join-Path $folder 'org.example.hydration-1.0.0.notchplugin'
    Assert-Requirements $json $path
    [IO.File]::Delete($path)
    [IO.File]::Delete("$path.sha256")
    [IO.File]::WriteAllText($manifest, $json)
    if ([IO.File]::Exists($marker)) { throw 'Pack executed module code.' }
    Write-Host 'PASS shared version and capability contracts without loading module code'
    if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        & $cli test $folder -Trust
        $events = [IO.File]::ReadAllLines($marker)
        if ($events.Count -ne 3 -or $events[1] -ne 'settings' -or $events[2] -ne 'settings' -or
            [IO.Directory]::Exists($events[0])) { throw 'Test settings or cleanup failed.' }
        Write-Host 'PASS isolated WPF preview, lifecycle, resume and disposal'

        [IO.File]::WriteAllText("$marker.quit", '')
        try {
            & $cli test $folder -Trust
            throw 'A premature Environment.Exit(0) passed the test.'
        }
        catch { if ($_.Exception.Message -notlike 'Module test exited before*') { throw } }
        finally { [IO.File]::Delete("$marker.quit") }
        Write-Host 'PASS premature zero-exit is not a successful test'

        [IO.File]::WriteAllText("$marker.dev", '')
        $devLog = & $cli dev $folder -Trust
        if (!($devLog -match '^PASS module dev \(preview exit code 0\)$')) {
            throw "Expected a successful developer preview after the window closed. $devLog"
        }
        $events = [IO.File]::ReadAllLines($marker)
        if ($events[1] -ne 'settings' -or $events[2] -ne 'window' -or [IO.Directory]::Exists($events[0])) {
            throw 'Expected an independent preview window with fresh temporary settings.'
        }
        Write-Host 'PASS developer preview opens and closes a real WPF window with fresh settings'
    }
    else {
        & $builder -Source $source -Manifest $manifest -Output (Join-Path $root 'Test.notchplugin') -PreparePreview
        if (![IO.File]::Exists((Join-Path $root 'Preview/Preview.dll'))) { throw 'Missing preview executable.' }
        Write-Host 'PASS cross-compile the preview. Run the WPF test on Windows.'
    }
    [IO.File]::WriteAllText($source, $original)

    & $cli pack $folder
    Assert-Archive '1.0.0' 'Hydration-v1.notchplugin'
    $before = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
    $revision = $env:SourceRevisionId
    $repository = $env:RepositoryUrl
    try {
        $env:SourceRevisionId = '0123456789012345678901234567890123456789'
        $env:RepositoryUrl = 'https://example.invalid/unrelated'
        & $cli pack $folder
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash -ne $before) {
            throw 'Rebuilding a module must ignore source control metadata from the temporary directory.'
        }
    } finally {
        $env:SourceRevisionId = $revision
        $env:RepositoryUrl = $repository
    }
    Write-Host 'PASS module build ignores parent repository metadata'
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
    $transfer = Join-Path $root 'Transfer'
    $notices = Join-Path $root 'Notices'
    Copy-Item -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Examples/Transfer') -Destination $transfer -Recurse
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../Tests/AuthorTools/NoticeProbe') -Destination $notices -Recurse
    $transferManifest = Join-Path $transfer 'module.json'
    $originalTransfer = [IO.File]::ReadAllText($transferManifest)
    [IO.File]::WriteAllText($transferManifest, $originalTransfer.Replace('2.9.0', '2.8.1'))
    Assert-Rejected { & $cli pack $transfer } 'minimumHostVersion.*2\.9\.0'
    [IO.File]::WriteAllText($transferManifest, $originalTransfer)
    if ($env:OS -eq 'Windows_NT') {
        & $cli test $drop -Trust -Drop files -InvokeAction clear
        & $cli test $drop -Trust -Drop text -InvokeAction clear
        Assert-Rejected { & $cli test $transfer -Trust -Drop text } 'Module test failed'
        & $cli test $transfer -Trust
        & $cli test $notices -Trust -InvokeAction announce
    }
    foreach ($sample in $transfer, $notices) {
        & $cli pack $sample
        $file = Get-ChildItem -LiteralPath $sample -Filter '*.notchplugin' -File | Select-Object -First 1
        $minimum = if ($sample -eq $transfer) { '2.9.0' } else { '2.6.0' }
        if (([IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json).minimumHostVersion -ne $minimum) {
            throw "Expected minimumHostVersion $minimum for $sample."
        }
        if ($Output) { Copy-Item -LiteralPath $file.FullName -Destination $Output }
    }
    $session = Join-Path $root 'Session'
    Copy-Item -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Examples/Session') -Destination $session -Recurse
    $sessionManifest = Join-Path $session 'module.json'
    $sessionJson = [IO.File]::ReadAllText($sessionManifest)
    [IO.File]::WriteAllText($sessionManifest, $sessionJson.Replace('2.10.0', '2.9.0'))
    Assert-Rejected { & $cli pack $session } 'minimumHostVersion.*2\.10\.0'
    [IO.File]::WriteAllText($sessionManifest, $sessionJson)
    if ($env:OS -eq 'Windows_NT') { & $cli test $session -Trust -InvokeAction 'task-6', 'start', 'stop', 'start' }
    & $cli pack $session
    if ($Output) { Copy-Item -LiteralPath (Join-Path $session 'org.example.session-1.0.0.notchplugin') -Destination $Output }
    $entry = Join-Path $session 'Module.cs'
    $helper = Join-Path $session 'Duration.cs'
    [IO.File]::WriteAllText($entry, [IO.File]::ReadAllText($entry).Replace('15_000', 'Duration.Delay'))
    [IO.File]::WriteAllText($helper, 'static class Duration { public const long Delay = 15000; }')
    [IO.File]::WriteAllText((Join-Path $session 'Ignored.cs'), '#error not declared in sources')
    $project = $sessionJson | ConvertFrom-Json
    $project | Add-Member -NotePropertyName sources -NotePropertyValue @('Module.cs','Duration.cs')
    [IO.File]::WriteAllText($sessionManifest, ($project | ConvertTo-Json))
    & $cli check $session
    [IO.File]::WriteAllText($helper, '#error rejected at original file')
    Assert-Rejected { & $cli check $session } ([regex]::Escape($helper) + '\(1,\d+\).*CS1029')
    $invalidNames = @{
        '../Duration.cs' = 'ASCII'; '*.cs' = 'ASCII'; 'dir/Duration.cs' = 'ASCII'
        '时长.cs' = 'ASCII.*\.cs'; 'MODULE.cs' = 'repeats'; 'NUL.cs' = 'reserved'
    }
    foreach ($bad in $invalidNames.Keys) {
        $project.sources = @('Module.cs',$bad)
        [IO.File]::WriteAllText($sessionManifest, ($project | ConvertTo-Json))
        Assert-Rejected { & $cli check $session } ('module\.json sources\[1\].*' + $invalidNames[$bad])
    }
    Write-Host 'PASS session SDK minimum, eight actions and explicit project sources'
    $pages = Join-Path $root 'Pages'
    Copy-Item -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Examples/Pages') -Destination $pages -Recurse
    if ($env:OS -eq 'Windows_NT') { & $cli test $pages -Trust -Drop text -InvokeAction 'complete', 'complete', 'clear' }
    & $cli pack $pages
    if ($Output) { Copy-Item -LiteralPath (Join-Path $pages 'org.example.pages-1.1.0.notchplugin') -Destination $Output }
    $quota = Join-Path $root 'Quota'
    Copy-Item -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($cli)) 'Examples/Quota') -Destination $quota -Recurse
    $quotaManifest = Join-Path $quota 'module.json'
    $initial = [IO.File]::ReadAllText($quotaManifest)
    [IO.File]::WriteAllText($quotaManifest, $initial.Replace('2.7.0', '2.6.0'))
    Assert-Rejected { & $cli pack $quota } 'minimumHostVersion.*2\.7\.0'
    [IO.File]::WriteAllText($quotaManifest, $initial)
    if ($env:OS -eq 'Windows_NT') { & $cli test $quota -Trust }
    & $cli pack $quota
    if ($Output) { Copy-Item -LiteralPath (Join-Path $quota 'org.example.quota-1.0.0.notchplugin') -Destination $Output }
    & (Join-Path $PSScriptRoot 'Tools/Test-Preview.ps1') -Kit ([IO.Path]::GetDirectoryName($cli)) -Root $root
}
finally {
    Pop-Location
    [IO.Directory]::Delete($root, $true)
}
