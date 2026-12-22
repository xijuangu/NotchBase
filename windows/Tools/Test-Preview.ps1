# Run from Test-Module.ps1 with an extracted kit and its disposable test directory.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Kit, [Parameter(Mandatory)] [string] $Root)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$cli = Join-Path $Kit 'Module.ps1'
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
    public IReadOnlyList<ModuleAction> ModuleActions => [new("add one", "Add", () => Log("add"))];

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
        ContextMenu OpenMenu()
        {
            var button = Controls(window).OfType<Button>().Single(b => Equals(b.Content, "快捷操作"));
            button.RaiseEvent(new(Button.ClickEvent));
            return button.ContextMenu ?? throw new Exception("Expected the shortcut menu to open.");
        }
        var enable = Controls(window).OfType<CheckBox>().Single(b => Equals(b.Content, "启用模块"));
        var menu = OpenMenu();
        var old = menu.Items.OfType<MenuItem>().Single();
        enable.IsChecked = false;
        if (menu.IsOpen) throw new Exception("Disable must close the menu.");
        old.RaiseEvent(new(MenuItem.ClickEvent));
        enable.IsChecked = true;
        old.RaiseEvent(new(MenuItem.ClickEvent));
        OpenMenu().Items.OfType<MenuItem>().Single().RaiseEvent(new(MenuItem.ClickEvent));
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
[IO.File]::WriteAllText("$marker.dev", '')
& $cli dev $project -Trust
$events = [IO.File]::ReadAllText($marker).Trim()
if ($events -cne 'start1 show1 hide1 stop1 start2 show2 add2 hide2 stop2') {
    throw "A retired shortcut ran, or the new shortcut was unavailable. $events"
}
Write-Host 'PASS dev ignores retired menu clicks while stopped and after restart; new actions work'
