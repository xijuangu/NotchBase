using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class ModuleDropChecks
{
    public static void Run(string folder)
    {
        using var app = new DesktopHost(new StateStore(folder), testing: true);
        app.Options.ReduceMotion = true;
        app.Start(false);
        app.Workspace.Resize(2);
        var package = Path.GetFullPath("build/windows/plugins/DropCount.notchplugin");
        app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, package), 1);
        var fixture = Path.Combine(folder, "probe.notchplugin");
        var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "DropFixture.dll"));
        var manifest = JsonNode.Parse(PluginFile.Pack(dll, "Example", "1.0.0"))!.AsObject();
        manifest["format"] = 2;
        manifest["minimumHostVersion"] = "2.5.0";
        manifest["capabilities"] = new JsonArray("fileDrop", "textDrop");
        File.WriteAllText(fixture, manifest.ToJsonString());
        app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, fixture), 1);
        app.Panel.Open(1);
        Pump();

        Border Card(string title) => SettingsChecks.Find<Border>(app.Panel.Surface)
            .Single(card => AutomationProperties.GetName(card) == title);
        var counter = Card("投放计数");
        var label = SettingsChecks.Find<TextBlock>(counter).Single(t => t.Text == "拖入文件或文字");
        Require(counter.AllowDrop && !app.Panel.Surface.AllowDrop, "only the receiving card is a drop target");
        int reads = 0;
        var delayed = new DelayedText(() => reads++);
        Snapshot(app.Panel.Surface, "module-drop-before.png");
        var normal = counter.Background;
        Require(Drag(label, delayed, DragDrop.PreviewDragEnterEvent) == DragDropEffects.Copy &&
            Drag(label, delayed, DragDrop.PreviewDragOverEvent) == DragDropEffects.Copy &&
            counter.Background != normal && reads == 0, "hover highlights the target without reading its data");
        Snapshot(app.Panel.Surface, "module-drop-hover.png");
        Drag(label, delayed, DragDrop.PreviewDragLeaveEvent);
        Require(counter.Background == normal && label.Text == "拖入文件或文字" && reads == 0,
            "cancelling a drag clears feedback without opening the source");
        Require(Drag(counter, delayed, DragDrop.PreviewDropEvent, DragDropEffects.Move) == DragDropEffects.None &&
            reads == 0, "a move-only source cannot deliver data");
        string limit = new string('字', 21845) + "a";
        Require(Drag(counter, Text(limit), DragDrop.PreviewDropEvent) == DragDropEffects.Copy &&
            label.Text == "21846 个字符", "64 KiB of UTF-8 text is accepted intact");
        foreach (var invalid in new[] { limit + "b", " \n\t", "a\0b", "\ud800", "a\u0007" })
            Require(Drag(counter, Text(invalid), DragDrop.PreviewDropEvent) == DragDropEffects.None &&
                label.Text == "21846 个字符", "invalid or oversized text leaves the last result intact");
        Require(Drag(counter, new DataObject(DataFormats.Rtf, @"{\rtf1 only}"), DragDrop.PreviewDropEvent)
            == DragDropEffects.None, "rich text is not converted into a plain text offer");
        Require(Drag(label, Text("🍵e\u0301"), DragDrop.PreviewDropEvent) == DragDropEffects.Copy &&
            label.Text == "2 个字符", "author example counts user-visible characters at the point of drop");
        var probe = Card("投放检查");
        var result = SettingsChecks.Find<TextBlock>(probe).Single(t => t.Text == "等待投放");
        Require(Drag(result, Text("收件"), DragDrop.PreviewDropEvent) == DragDropEffects.Copy &&
            result.Text == "1 · 收件" && label.Text == "2 个字符", "a drop goes once to the targeted module only");
        foreach (string value in new[] { "拒绝", "抛错" })
            Require(Drag(probe, Text(value), DragDrop.PreviewDropEvent) == DragDropEffects.None &&
                result.Text == "1 · 收件" && label.Text == "2 个字符" &&
                SettingsChecks.Find<TextBlock>(app.Panel.Surface).Any(t => t.Text == "未接收"),
                "decline or failure leaves both cards intact and reports no copy");

        // Even a valid, existing file at the legacy path boundary must not
        // receive the drop intended for the longer original.
        var parent = Path.Combine(folder, new string('a', 80), "资料");
        var root = Directory.CreateDirectory(parent.PadRight(260 - @"\资料.txt".Length, 'b'));
        var prefix = Path.Combine(root.FullName, "资料.txt");
        var original = prefix + "-完整🌏.txt";
        File.WriteAllText(prefix, "prefix");
        File.WriteAllText(original, "original");
        var directory = Directory.CreateDirectory(Path.Combine(folder, "项目"));
        var both = Text("不应读取文字");
        both.SetData(DataFormats.FileDrop, new[] { original, directory.FullName, original }, false);
        Require(Drag(probe, both, DragDrop.PreviewDropEvent) == DragDropEffects.Copy &&
            result.Text == "2 · 资料.txt-完整🌏.txt、项目" && label.Text == "2 个字符",
            "files precede text and a receiver that threw can accept the next drop");
        Require(Drag(counter, both, DragDrop.PreviewDropEvent) == DragDropEffects.Copy &&
            label.Text == "2 个文件或文件夹" && result.Text == "2 · 资料.txt-完整🌏.txt、项目" &&
            File.ReadAllText(original) == "original" && File.ReadAllText(prefix) == "prefix",
            "the example gets two distinct paths and leaves the sources in place");
        var remote = Text("不应回退为文字");
        remote.SetData(DataFormats.FileDrop, new[] { original, @"\\host\share\data" }, false);
        Require(Drag(counter, remote, DragDrop.PreviewDropEvent) == DragDropEffects.None &&
            label.Text == "2 个文件或文件夹", "a bad file batch cannot fall back to text");
        Snapshot(app.Panel.Surface, "module-drop-rejected.png");
        Require(Drag(counter, Text("👩‍💻"), DragDrop.PreviewDropEvent) == DragDropEffects.Copy &&
            label.Text == "1 个字符" && SettingsChecks.Find<TextBlock>(app.Panel.Surface).Any(t => t.Text == "已接收"),
            "a rejected drop can be followed by a successful drop");
        Snapshot(app.Panel.Surface, "module-drop-accepted.png");

        var menu = ModuleActionChecks.OpenMenu(app);
        var group = menu.Items.OfType<MenuItem>().Single(item => Equals(item.Header, "模块  ·  投放计数"));
        var clear = group.Items.OfType<MenuItem>().Single(item => Equals(item.Header, "清除结果"));
        clear.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
        menu.IsOpen = false;
        Pump();
        Require(label.Text == "拖入文件或文字", "the example can clear its counter from its own menu");

        app.Panel.Navigate(-1);
        Pump();
        Require(Drag(probe, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 0,
            "a card on the previous page cannot read the source");
        app.Panel.Navigate(1);
        Pump();
        probe = Card("投放检查");
        app.Options.IslandModules = ["org.example.drop-probe"];
        app.Panel.Collapse();
        Pump();
        var indicator = OverlayChecks.FindButton(app.Panel.Surface, "查看投放检查")!;
        Require(Drag(probe, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 0 &&
            !indicator.AllowDrop && Drag(indicator, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 0,
            "a compact indicator never receives a drop");
        app.Panel.Open(1);
        Pump();

        // Simulate a replacement while the source is rendering its data. The old
        // card is still attached to the window during this particular callback.
        probe = Card("投放检查");
        manifest["version"] = "1.1.0";
        File.WriteAllText(fixture, manifest.ToJsonString());
        var update = app.Extensions.Preview(app.Workspace, fixture);
        var replacing = new DelayedText(() => app.Extensions.Install(app.Workspace, update, 1));
        Require(Drag(probe, replacing, DragDrop.PreviewDropEvent) == DragDropEffects.None &&
            app.Extensions.InstalledPlugin(update.Id)?.Version == "1.1.0" &&
            SettingsChecks.Find<TextBlock>(probe).Any(t => t.Text == "2 · 资料.txt-完整🌏.txt、项目"),
            "a late transfer reaches neither the old module nor its replacement");
        app.Panel.Refresh();
        Pump();
        var replacement = Card("投放检查");
        Require(SettingsChecks.Find<TextBlock>(replacement).Any(t => t.Text == "等待投放") &&
            Drag(probe, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 0,
            "reusing an ID does not renew the old target");
        Require(app.ChangeModule(update.Id, false) &&
            Drag(replacement, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 0 &&
            app.ChangeModule(update.Id, true), "a disabled card cannot access a delayed source");
        Pump();
        var enabled = Card("投放检查");
        Require(Drag(enabled, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.Copy && reads == 1 &&
            SettingsChecks.Find<TextBlock>(enabled).Any(t => t.Text == "1 · 延迟文字"),
            "only a fresh active card receives the payload, once");
        app.Extensions.Change(app.Workspace, update.Id, null);
        Require(Drag(enabled, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 1,
            "uninstall immediately invalidates a still-attached target");

        for (int i = 0; i < 4; ++i)
        {
            var card = new SharedCard(1, $"example.note{i}", "笔记", "Example", 1,
                Enumerable.Repeat(new CardItem("copy", "项目", "静态内容"), 6).ToArray());
            app.Workspace.Install(app.Workspace.Preview(card));
            app.Workspace.Assign(card.ModuleId, 1);
        }
        app.Panel.Refresh();
        Pump();
        counter = Card("投放计数");
        var viewport = SettingsChecks.Find<ScrollViewer>(app.Panel.Surface).First();
        viewport.ScrollToEnd();
        Pump();
        Require(viewport.VerticalOffset > counter.ActualHeight &&
            Drag(counter, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.None && reads == 1,
            "a fully clipped card cannot receive a drop even on the current page");
        viewport.ScrollToTop();
        Pump();
        Require(Drag(counter, delayed, DragDrop.PreviewDropEvent) == DragDropEffects.Copy && reads == 2,
            "returning the same card to the viewport restores its target");
        Console.WriteLine("PASS card drops, cancellation, copy, input limits, recovery and stale targets");
    }

    private static DataObject Text(string value) => new(DataFormats.UnicodeText, value);

    // Reading a delayed data object may execute another process or pump messages.
    private sealed class DelayedText(Action read) : IDataObject
    {
        public object GetData(string format, bool autoConvert) { read(); return "延迟文字"; }
        public bool GetDataPresent(string format, bool autoConvert) => format == DataFormats.UnicodeText;
        public string[] GetFormats(bool autoConvert) => [DataFormats.UnicodeText];
        public object GetData(string format) => GetData(format, true);
        public object GetData(Type format) => GetData(format.Name, true);
        public bool GetDataPresent(string format) => GetDataPresent(format, true);
        public bool GetDataPresent(Type format) => GetDataPresent(format.Name, true);
        public string[] GetFormats() => GetFormats(true);
        public void SetData(string format, object data, bool autoConvert) => throw new NotSupportedException();
        public void SetData(string format, object data) => throw new NotSupportedException();
        public void SetData(Type format, object data) => throw new NotSupportedException();
        public void SetData(object data) => throw new NotSupportedException();
    }

    // WPF has no public DragEventArgs constructor. Inject a synthetic system event
    // through the rendered control without moving the cursor or using the clipboard.
    private static DragDropEffects Drag(FrameworkElement target, IDataObject data, RoutedEvent route,
        DragDropEffects allowed = DragDropEffects.Copy | DragDropEffects.Move)
    {
        var point = new Point(target.ActualWidth / 2, target.ActualHeight / 2);
        var args = (DragEventArgs)Activator.CreateInstance(typeof(DragEventArgs),
            BindingFlags.Instance | BindingFlags.NonPublic, null,
            [data, DragDropKeyStates.None, allowed, target, point], null)!;
        args.RoutedEvent = route;
        args.Effects = DragDropEffects.None;
        target.RaiseEvent(args);
        Pump();
        return args.Effects;
    }
}
