# Run from Test-Module.ps1 with an extracted kit and its disposable test directory.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Kit, [Parameter(Mandatory)] [string] $Root)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$cli = Join-Path $Kit 'Module.ps1'
$layout = Join-Path $Root 'Layout probe'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../../Tests/AuthorTools/LayoutProbe') -Destination $layout -Recurse
$package = Join-Path $layout 'Module.notchplugin'
& (Join-Path $Kit 'Build-Plugin.ps1') -Source (Join-Path $layout 'Module.cs') -Manifest (Join-Path $layout 'module.json') -Output $package -PreparePreview
if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    foreach ($mode in 'test', 'dev') {
        $report = & (Join-Path $layout 'Preview/Preview.exe') --trust $mode $package
        if ($LASTEXITCODE -ne 0 -or !($report -match 'Notice\.width.*Notice\.height')) {
            throw "Missing actual notice size diagnostics in $mode. $report"
        }
        if ($mode -eq 'test' -and !($report -match '356 / 480 / 560 / 420')) {
            throw "Expected standard, medium, wide and screen-limited card widths. $report"
        }
        if ($mode -eq 'test' -and (!($report -match 'PASS indicator.*single 113.*left 61.*right 79') -or
            !(($report -match '^PROBE ' -join ',') -match 'PROBE Left 113x18,PROBE Left 61x18,PROBE Right 79x18'))) {
            throw "Expected the provider to receive the actual single, left and right indicator sizes. $report"
        }
    }
    Write-Host 'PASS test and dev diagnose invalid fields on a posted notice and use natural bounds'
}
$project = [IO.Directory]::CreateDirectory((Join-Path $Root 'Preview lifecycle')).FullName
$source = Join-Path $project 'Module.cs'
$manifest = Join-Path $project 'module.json'
$marker = Join-Path $project 'events'
[IO.File]::WriteAllText($manifest, @'
{
    "id": "org.example.preview", "title": "Preview", "summary": "", "author": "Example",
    "type": "PreviewProbe", "version": "1.0.0", "minimumHostVersion": "2.5.0", "capabilities": ["actions"]
}
'@)
$probe = @'
using System.IO;
using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

[NotchModule("org.example.preview", "Preview", Summary = "")]
public sealed class PreviewProbe : IModuleActionProvider
{
    private const string Marker = @"__MARKER__";
    private static int next;
    private readonly int instance = ++next;
    private IModuleContext context = null!;
    private void Log(string name) => File.AppendAllText(Marker, name + instance + " ");

    public void Activate(IModuleContext owner)
    {
        context = owner;
        if (context.Read("saved") != (instance == 1 ? null : "yes") || !context.Write("saved", "yes"))
            throw new Exception("Expected temporary settings to survive only within this preview.");
        var presentation = (IModulePresentation)context;
        presentation.VisibilityChanged += shown => Log(shown ? "show" : "hide");
        presentation.Resumed += () => Log("resume");
        Log("start");
        if (instance == 1 && File.Exists(Marker + ".dev"))
        {
            _ = Task.Run(async () => { await Task.Delay(12000); Environment.Exit(3); });
            Application.Current.Dispatcher.InvokeAsync(ExerciseMenu, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
        }
    }

    public FrameworkElement CreateView(IModuleContext owner) => ModuleUI.Status("Preview");
    private static bool failRead;
    public IReadOnlyList<ModuleAction> ModuleActions => failRead
        ? throw new InvalidOperationException("probe list error")
        : [new("add one", "Add_one", () => Log("add")),
           new("fail", "Fail", () => { Log("fail"); throw new InvalidOperationException("probe action error"); })];

    public void Deactivate()
    {
        if (context.Write("saved", "stale") || ((IModulePresentation)context).IsVisible)
            throw new Exception("The retired context must expire before Deactivate.");
        Log("stop");
    }

    private static IEnumerable<DependencyObject> Controls(DependencyObject root)
    {
        foreach (var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
        {
            yield return child;
            foreach (var item in Controls(child)) yield return item;
        }
    }

    private static void ExerciseMenu()
    {
        var window = Application.Current.MainWindow;
        Button Actions() => Controls(window).OfType<Button>().Single(b => Equals(b.Content, "快捷操作"));
        bool Notified(string text) => Controls(window).OfType<TextBlock>().Any(b => b.Text == text);
        ContextMenu OpenMenu()
        {
            var button = Actions();
            button.RaiseEvent(new(Button.ClickEvent));
            return button.ContextMenu ?? throw new Exception("Expected the shortcut menu to open.");
        }
        var enable = Controls(window).OfType<CheckBox>().Single(b => Equals(b.Content, "启用模块"));
        failRead = true;
        Actions().RaiseEvent(new(Button.ClickEvent));
        if (!Notified("无法读取快捷操作，请检查 ModuleActions。")) throw new Exception("Missing action list feedback.");
        failRead = false;
        var menu = OpenMenu();
        var old = menu.Items.OfType<MenuItem>().Single(i => Equals(i.Header, "Add__one"));
        enable.IsChecked = false;
        if (menu.IsOpen) throw new Exception("Disable must close the menu.");
        old.RaiseEvent(new(MenuItem.ClickEvent));
        enable.IsChecked = true;
        old.RaiseEvent(new(MenuItem.ClickEvent));
        var fresh = OpenMenu();
        fresh.Items.OfType<MenuItem>().Single(i => Equals(i.Header, "Fail")).RaiseEvent(new(MenuItem.ClickEvent));
        if (!Notified("快捷操作未能完成，请检查操作回调。")) throw new Exception("Missing action feedback.");
        failRead = true;
        fresh.Items.OfType<MenuItem>().Single(i => Equals(i.Header, "Add__one")).RaiseEvent(new(MenuItem.ClickEvent));
        if (!Notified("无法读取快捷操作，请检查 ModuleActions。")) throw new Exception("Missing refresh feedback.");
        failRead = false;
        fresh.IsOpen = false;
        var current = OpenMenu();
        fresh.RaiseEvent(new(ContextMenu.ClosedEvent));
        if (Actions().ContextMenu != current) throw new Exception("A late close retired the current menu.");
        current.Items.OfType<MenuItem>().Single(i => Equals(i.Header, "Add__one")).RaiseEvent(new(MenuItem.ClickEvent));
        window.Close();
    }
}
'@
[IO.File]::WriteAllText($source, $probe.Replace('__MARKER__', $marker.Replace('"', '""')))
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    & (Join-Path $Kit 'Build-Plugin.ps1') -Source $source -Manifest $manifest -Output (Join-Path $project 'Module.notchplugin') -PreparePreview
    return
}

& $cli test $project -Trust -InvokeAction 'add one'
$events = [IO.File]::ReadAllText($marker).Trim()
if ($events -cne 'start1 add1 show1 hide1 resume1 show1 hide1 stop1 start2 show2 hide2 stop2') {
    throw "Expected one requested action, visibility, resume, restart and cleanup. $events"
}
Write-Host 'PASS test restarts the module without replaying requested actions'

[IO.File]::WriteAllText($marker, '')
try {
    & $cli test $project -Trust -InvokeAction fail
    throw 'A failing explicit action passed the test.'
}
catch {
    if ($_.Exception.Message -notlike 'Module test failed.*' -or
        [IO.File]::ReadAllText($marker).Trim() -cne 'start1 fail1 stop1') { throw }
}
Write-Host 'PASS test fails and deactivates the module when an explicit action throws'

[IO.File]::WriteAllText($marker, '')
[IO.File]::WriteAllText("$marker.dev", '')
& $cli dev $project -Trust
$events = [IO.File]::ReadAllText($marker).Trim()
if ($events -cne 'start1 show1 hide1 stop1 start2 show2 fail2 add2 hide2 stop2') {
    throw "A retired shortcut ran, or the new shortcut was unavailable. $events"
}
Write-Host 'PASS dev displays literal menu labels, ignores retired actions and recovers from list and callback errors'
