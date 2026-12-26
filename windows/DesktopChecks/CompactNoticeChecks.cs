using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using NotchBase.Core;
using NotchBase.FocusTimer;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class CompactNoticeChecks
{
    private const string Source = "org.example.build";

    public static void Run(string folder)
    {
        Directory.CreateDirectory(folder);
        TimerReminders(Path.Combine(folder, "timer"));
        EdgeClick(Path.Combine(folder, "edge"));
        ReturnSummary(Path.Combine(folder, "return"));
        var package = Path.Combine(folder, "build.notchplugin");
        var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "NoticeFixture.dll"));
        try
        {
            PluginFile.Pack(dll, "Example", "1.0.0", "2.8.1", ["compactNotices"]);
            throw new InvalidOperationException("The packer must report the minimum host for delivery types.");
        }
        catch (InvalidDataException error) when (error.Message.Contains("2.9.0")) { }
        void Pack(string version) => File.WriteAllBytes(package,
            PluginFile.Pack(dll, "Example", version, "2.9.0", ["compactNotices"]));
        Pack("1.0.0");
        long now = 0;
        int sounds = 0;
        using var app = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => now,
            resultSound: () => sounds++);
        app.Options.ReduceMotion = true;
        app.Options.ClickThrough = false;
        app.Options.IslandModules = [Workspace.Monitor, Workspace.Timer];
        app.Start(false);
        var panel = app.Panel;
        panel.Session.Resize(2);
        app.Options.ExtensionData[Source] = new() { ["startup"] = "fail" };
        var rejected = app.Extensions.Preview(app.Workspace, package);
        try { app.Extensions.Install(app.Workspace, rejected); }
        catch (IOException) when (rejected.InstallFailed) { }
        Require(rejected.InstallFailed && app.Notices.Current == null && app.Notices.Recent.Count == 0,
            "a rejected candidate cannot leak activation notices");
        app.Options.ExtensionData[Source]["startup"] = "start";
        var review = app.Extensions.Preview(app.Workspace, package);
        app.Extensions.Install(app.Workspace, review);
        Pump();
        Require(app.Notices.Current is { Source: Source, Notice.Right.Text: "已启动" } activation &&
            app.Notices.Consume(activation.Id), "the first activation notice arrives after the approved install");
        Pump();
        var surface = panel.Surface;
        Button SourceAction(string name = "报告完成") => SettingsChecks.Find<Button>(app.Extensions.CreateView(Source))
            .Single(b => Equals(b.Content, name));
        var progressAction = SourceAction("报告进度");
        Click(progressAction);
        var running = (ICompactNoticeTicket)progressAction.Tag;
        Require(running.Update(NoticeSide.Right, "45%") && app.Notices.Current?.Notice.Right?.Value == "45%" &&
            app.Notices.Recent.Count == 1 && running.Cancel(), "the installed provider updates and withdraws text-only progress");
        Pump();
        var action = SourceAction();
        double restingHeight = surface.ActualHeight;
        Snapshot(surface, "notice-before.png");
        Click(action);
        var first = (ICompactNoticeTicket)action.Tag;
        var notice = Control<Button>(surface, "CompactNotice")!;
        Require(first.Id != Guid.Empty && AutomationProperties.GetName(notice).Contains("构建状态") &&
            AutomationProperties.GetName(notice).Contains("构建完成") &&
            SettingsChecks.Find<TextBlock>(surface).Select(t => t.Text).SequenceEqual(["构建状态", "构建完成"]) &&
            surface.ActualHeight > restingHeight && app.Notices.Remaining == 6000,
            "a result extends the compact surface just enough for its source and message");
        Snapshot(surface, "notice-during.png");
        app.Workspace.Assign(Source, 1);
        Click(notice);
        Require(panel.Session is { Expanded: true, Page: 1 } && !first.Cancel(),
            "clicking marks the notice read and follows the card to its current page");
        Require(app.Notices.UnreadCount == 0 && sounds == 0, "live results default to silent and clicks mark them read");
        app.Options.ResultNoticeSound = true;
        Require(app.Commit(), "opt in to result sounds");
        CheckBell(app, action);
        Require(sounds == 1, "a burst from different sources has one audible result");
        panel.Collapse();
        Pump();
        Require(OverlayChecks.FindButton(surface, "查看CPU 与内存") != null &&
            OverlayChecks.FindButton(surface, "查看专注计时") != null, "both indicators return");
        Snapshot(surface, "notice-after.png");

        app.Options.Island = false;
        app.Options.ClickThrough = true;
        app.Commit();
        Click(action);
        var hwnd = new System.Windows.Interop.WindowInteropHelper(panel).Handle;
        Require(panel.IsVisible && Native.WindowReady(hwnd, passThrough: true), "a temporary island respects pass-through");
        now += 6000;
        app.Notices.Tick();
        Pump();
        Require(!panel.IsVisible && !app.Options.Island && app.Notices.UnreadCount == 1,
            "an unseen notice expires back to hidden without being marked read");
        Click(action);
        app.TogglePanel();
        Pump();
        Require(panel.Session is { Expanded: true, Page: 1 } && app.Notices.Current == null,
            "the regular tray or shortcut action opens the visible source");
        panel.Collapse();
        Pump();
        Click(action);
        var pressed = panel.WakeTarget;
        app.Notices.SetPaused(true, NoticePause.Gesture);
        Pump();
        now += 170;
        Require(pressed.HasValue && !panel.IsVisible, "an external press lasting two pointer samples masks the island");
        app.ToggleFromTray(pressed);
        Pump();
        Require(panel.Session is { Expanded: true, Page: 1 } && app.Notices.Current == null,
            "a held tray click still reaches the notice visible on mouse-down");
        panel.Collapse();
        Pump();
        Click(action);
        var retired = panel.WakeTarget;
        app.Notices.SetPaused(true, NoticePause.Gesture);
        Pump();
        Require(((ICompactNoticeTicket)action.Tag).Cancel(), "withdraw the notice during a tray click");
        Click(action);
        var replacement = (ICompactNoticeTicket)action.Tag;
        app.ToggleFromTray(retired);
        Pump();
        Require(panel.Session.Expanded && app.Notices.Current?.Id == replacement.Id &&
            app.Notices.Remaining == 6000 && replacement.Cancel(), "a tray click cannot consume a replacement it never showed");
        panel.Collapse();
        Pump();
        Click(action);
        var interrupted = (ICompactNoticeTicket)action.Tag;
        now += 1000;
        var menu = ModuleActionChecks.OpenMenu(app);
        Require(app.Notices.IsPaused && !panel.IsVisible, "native menu tracking masks a temporary notice");
        app.Modal(() =>
        {
            menu.IsOpen = false;
            Pump();
            now += 1_200_000;
            app.Notices.Tick();
            Require(!panel.IsVisible && app.Notices.IsPaused && app.Notices.Elapsed == 1000,
                "closing the menu cannot resume playback while a dialog is active");
        });
        Pump();
        Require(panel.IsVisible && app.Notices.Remaining == 5000, "resume the same notice after the last interruption");
        Click(action);
        var waiting = (ICompactNoticeTicket)action.Tag;
        Pack("1.1.0");
        app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, package));
        Pump();
        Require(!interrupted.Cancel() && !waiting.Cancel() && !panel.IsVisible && app.Notices.Recent.Count == 0,
            "replacing the module retires all of its current and queued tickets");
        Click(action);
        Require(action.Tag == null && app.Notices.Current == null, "a retired view cannot post as the new module");
        var updated = SourceAction();
        Click(updated);
        Require(panel.IsVisible && app.ChangeModule(Source, false), "new instance posts until disabled");
        Pump();
        Require(!panel.IsVisible && !((ICompactNoticeTicket)updated.Tag).Cancel() && app.Notices.Recent.Count == 0,
            "disable withdraws a temporary notice and its history");
        Require(app.ChangeModule(Source, true) && app.SupportsCompactNotices(Source), "re-enable the notification provider");
        var enabled = SourceAction();
        Click(enabled);
        var sibling = app.PostNotice(Workspace.Timer, new(Right: new(Text: "专注结束")))!;
        Click(enabled);
        app.Options.SetNoticeEnabled(Source, false);
        Require(app.Commit(), "mute one source");
        Pump();
        Require(app.Notices.Current?.Id == sibling.Id && !((ICompactNoticeTicket)enabled.Tag).Cancel() &&
            app.Notices.Recent.Single().Id == sibling.Id,
            "mute withdraws all matching notices and preserves unrelated ones");
        Click(enabled);
        Require(enabled.Tag == null && app.Workspace.Active(Source), "a muted module remains active");
        app.Options.CompactNotices = false;
        Require(app.Commit(), "turn off compact notices");
        Pump();
        Require(app.Notices.Current == null && app.Notices.Recent.Count == 0 && !sibling.Cancel() && !panel.IsVisible,
            "the master switch clears all pending events and recent results");
        app.Options.CompactNotices = true;
        Require(app.Commit() && !app.Options.NoticeEnabled(Source), "turning notices back on preserves the mute");
        app.Options.SetNoticeEnabled(Source, true);
        Require(app.Commit(), "unmute the updated provider");
        int silent = sounds;
        var transfer = app.PostNotice(Source,
            new(new(NoticeIcon.Download, "下载中"), new(Value: "68%", Progress: .68)))!;
        Pump();
        var actionView = Control<Button>(surface, "CompactNotice")!;
        Require(surface.ActualHeight == restingHeight, "progress still uses a single compact line");
        var number = SettingsChecks.Find<TextBlock>(surface).Single(t => t.Text == "68%");
        Snapshot(surface, "notice-progress.png");
        var bounds = (number.TranslatePoint(new Point(), surface), number.RenderSize, surface.RenderSize);
        now += 1200;
        for (int i = 69; i <= 100; i++)
            Require(transfer.Update(NoticeSide.Right, $"{i}%", i / 100d), "update a running transfer");
        Pump();
        Snapshot(surface, "notice-complete.png");
        var after = (number.TranslatePoint(new Point(), surface), number.RenderSize, surface.RenderSize);
        Require(Control<Button>(surface, "CompactNotice") == actionView && number.Text == "100%",
            $"live updates must retain the original line, final value {number.Text}");
        Require(bounds == after, $"digit carry keeps geometry {bounds}, saw {after}");
        Require(app.Notices.Remaining == 1800, $"progress keeps the deadline, saw {app.Notices.Remaining} ms");
        now += 1800;
        app.Notices.Tick();
        Pump();
        Require(!panel.IsVisible && !transfer.Update(NoticeSide.Right, "100%", 1), "late progress cannot reopen a finished event");

        app.Notices.SetPaused(true, NoticePause.FullScreen);
        Click(enabled);
        var deferred = enabled.Tag as ICompactNoticeTicket ?? throw new InvalidOperationException("Missing deferred notice");
        app.TogglePanel();
        Pump();
        Require(panel.Session.Expanded && app.Notices.Current?.Id == deferred.Id && !app.Notices.Remaining.HasValue &&
            sounds == silent,
            "ordinary wake leaves an unseen notification queued");
        app.Notices.SetPaused(false, NoticePause.FullScreen);
        Pump();
        Require(Control<Button>(surface, "CompactNotice") != null && app.Notices.Remaining == 6000 &&
            sounds == silent + 1 &&
            deferred.Cancel(), "the deferred notice starts in the panel title");
        panel.Collapse();
        Pump();

        var message = string.Concat(Enumerable.Repeat("安装包 NotchBase 已就绪 👩🏽‍💻 A\u0301。", 10));
        var longItem = app.PostNotice(Source, new(Right: new(Text: message)))!;
        Pump();
        Require(app.Notices.Remaining > 6000 &&
            AutomationProperties.GetName(Control<Button>(surface, "CompactNotice")!).Contains(message),
            "a long notice is announced whole and stays until the last measured page");
        var read = "";
        while (app.Notices.Current?.Id == longItem.Id && read.Length <= message.Length)
        {
            var part = SettingsChecks.Find<TextBlock>(surface).Single(t => t.Text != "构建状态").Text;
            Require(part.Length > 0, "each measured page contains readable text");
            read += part;
            now += 1600;
            app.Notices.Tick();
            panel.Refresh();
            Pump();
        }
        Require(read == message && !panel.IsVisible, "the reduced motion pages reconstruct the full notification exactly once");
        CheckTitle(app, elapsed => { now += elapsed; app.Notices.Tick(); Pump(); });
        Require(app.Notices.Recent.Count > 0 && app.Save(), "save user preferences while results remain");
        app.Dispose();
        using var reopened = new DesktopHost(new StateStore(folder), testing: true);
        reopened.Start(false);
        Pump();
        Require(reopened.Notices.Recent.Count == 0 && reopened.Notices.Current == null, "a new session starts with an empty bell");
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DisplayEvent
    {
        public Guid Setting;
        public uint Length;
        public int State;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern nint SendMessage(nint hwnd, int message, nint parameter, ref DisplayEvent data);

    private static void ReturnSummary(string folder)
    {
        long now = 0;
        int sounds = 0;
        using var app = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => now,
            resultSound: () => sounds++);
        app.Options.ReduceMotion = true;
        app.Options.ResultNoticeSound = true;
        app.Options.Island = false;
        app.Options.ClickThrough = false;
        app.Start(false);
        var panel = app.Panel;
        var hwnd = new System.Windows.Interop.WindowInteropHelper(panel).Handle;
        void Display(int state)
        {
            var data = new DisplayEvent { Setting = new("2B84C20E-AD23-4DDF-93DB-05FFBD7EFCA5"), Length = 4, State = state };
            SendMessage(hwnd, 0x218, 0x8013, ref data);
            Pump();
        }
        Display(2);
        Require(!app.Notices.IsAway, "display dimming keeps the session present");
        Focus(app).Clock.SetSeconds(30);
        Focus(app).Clock.Start();
        Focus(app).Refresh();
        Display(0);
        Require(app.Notices.IsAway, "the session display event reaches the hidden overlay");
        app.SetSessionLocked(true);
        var other = app.PostNotice(Workspace.Timer, new(new(Text: "休息结束")))!;
        now += 30000;
        Display(1);
        app.Notices.SetPaused(true, NoticePause.FullScreen);
        app.SetSessionLocked(false);
        Pump();
        Require(!panel.IsVisible && sounds == 0 && app.Notices.Recent.Count == 2,
            "a timer due during lock joins the held results while fullscreen still masks presentation");
        app.Notices.SetPaused(false, NoticePause.FullScreen);
        Pump();
        var surface = panel.Surface;
        var summary = Control<Button>(surface, "CompactNotice")!;
        Require(sounds == 1 && AutomationProperties.GetName(summary).Contains("离开期间，2 条新提醒") &&
            app.Notices.Remaining == 6000, "one summary appears and sounds on return");
        Snapshot(surface, "notice-return.png");
        Click(summary);
        Require(panel.Session.Expanded && app.Notices.UnreadCount == 2 && app.Notices.Current == null &&
            Control<Button>(surface, "RecentNotice-" + other.Id) != null && sounds == 1,
            "the summary opens the list without marking or replaying individual results");
        Snapshot(surface, "notice-return-list.png");
    }

    private static void CheckBell(DesktopHost app, Button action)
    {
        var panel = app.Panel;
        var surface = panel.Surface;
        Button Button(string automationId) => Control<Button>(surface, automationId)
            ?? throw new InvalidOperationException($"Missing {automationId}");
        Click(action);
        var pending = (ICompactNoticeTicket)action.Tag;
        var sibling = app.PostNotice(Workspace.Timer, new(new(Text: "专注结束"), new(Value: "5 分钟")))!;
        Pump();
        Require(AutomationProperties.GetName(Button("RecentNotices")).Contains("2 条未读"), "the bell counts waiting results");
        Click(Button("RecentNotices"));
        var row = Button("RecentNotice-" + pending.Id);
        string label = AutomationProperties.GetName(row);
        Require(app.Notices.UnreadCount == 2 && label.Contains("未读") && label.Contains("构建状态") &&
            label.Contains("构建完成") && label.Contains(app.Notices.Recent[1].PostedAt.ToString("HH:mm")),
            "the list presents source, time, message and unread state without marking");
        Snapshot(surface, "notice-recent.png");
        Click(Button("MarkNoticeRead-" + sibling.Id));
        Require(app.Notices.UnreadCount == 1 && app.Notices.Recent[1].Unread, "marking just one leaves the others unread");
        app.Workspace.Assign(Source, 0);
        Click(Button("RecentNotice-" + pending.Id));
        Require(panel.Session.Page == 0 && app.Notices.UnreadCount == 0 && app.Notices.Current?.Id == sibling.Id,
            "a recent result follows a moved source and consumes only that live event");
        app.Workspace.Assign(Source, 1);
        Click(action);
        Click(Button("RecentNotices"));
        var stale = Button("RecentNotice-" + ((ICompactNoticeTicket)action.Tag).Id);
        Click(Button("MarkAllNoticesRead"));
        Require(app.Notices.UnreadCount == 0 && app.Notices.Recent.Count > 0, "mark all keeps the rows");
        Click(Button("ClearRecentNotices"));
        Click(stale);
        Require(panel.Session.Page == 0 && app.Notices.Recent.Count == 0 &&
            SettingsChecks.Find<TextBlock>(surface).Any(t => t.IsVisible && t.Text == "暂无通知"),
            "a cleared row cannot reveal an unrelated or newly moved card");
        Snapshot(surface, "notice-empty.png");
        app.Notices.Clear();
        Click(Button("RecentNotices"));
    }

    private static void CheckTitle(DesktopHost app, Action<int> advance)
    {
        var panel = app.Panel;
        var surface = panel.Surface;
        for (int i = 0; i < 8; i++)
        {
            var card = new SharedCard(1, $"example.copy{i}", "文档", "Example", 1,
                Enumerable.Repeat(new CardItem("copy", "版本", "构建结果"), 4).ToArray());
            app.Workspace.Install(app.Workspace.Preview(card));
            app.Workspace.Assign(card.ModuleId, 1);
        }
        panel.Open(1);
        Pump();
        Click(OverlayChecks.FindButton(surface, "固定面板")!);
        var viewport = SettingsChecks.Find<ScrollViewer>(surface).First();
        viewport.ScrollToVerticalOffset(18);
        Pump();
        var editor = SettingsChecks.Find<TextBox>(surface).Single();
        editor.Text = "正在编辑说明";
        System.Windows.Input.FocusManager.SetFocusedElement(panel, editor);
        editor.Select(2, 2);
        Pump();
        Point Position(string name) => OverlayChecks.FindButton(surface, name)!.TranslatePoint(new Point(), surface);
        var before = (surface.RenderSize, Position("第 1 页"), Position("取消固定"), Position("设置"), Position("收起面板"),
            viewport.VerticalOffset);
        void CheckStationary()
        {
            Require(before == (surface.RenderSize, Position("第 1 页"), Position("取消固定"), Position("设置"),
                    Position("收起面板"), viewport.VerticalOffset) && viewport.VerticalOffset > 0 &&
                panel.Session is { Pinned: true, Page: 1 } && editor.IsLoaded && editor.Text == "正在编辑说明" &&
                editor.SelectionStart == 2 && editor.SelectionLength == 2 &&
                System.Windows.Input.FocusManager.GetFocusedElement(panel) == editor,
                "only the title changes while paging controls, input and scroll stay put");
        }
        Snapshot(surface, "notice-title-before.png");
        Focus(app).Clock.Start();
        Focus(app).Refresh();
        advance(1_500_000);
        Focus(app).Refresh();
        Pump();
        var result = Control<Button>(surface, "CompactNotice")!;
        var brand = SettingsChecks.Find<TextBlock>(surface).Single(t => t.Text == "NotchBase" && t.IsVisible);
        Require(result.TranslatePoint(new Point(), surface).Y >= brand.TranslatePoint(new Point(0, brand.ActualHeight), surface).Y &&
            SettingsChecks.Find<TextBlock>(result).Any(t => t.Text == "专注计时" && t.IsVisible),
            "the clickable result and its source sit below the unchanged title");
        CheckStationary();
        Snapshot(surface, "notice-title-during.png");
        advance(6000);
        Require(Control<Button>(surface, "CompactNotice") == null &&
            SettingsChecks.Find<TextBlock>(surface).Any(t => t.IsVisible && t.Text == "NotchBase"), "restore the brand");
        CheckStationary();
        Snapshot(surface, "notice-title-after.png");

        app.PostNotice(Source, new(Right: new(Text: "构建完成")));
        var next = app.PostNotice(Workspace.Timer, new(Right: new(Text: "休息结束")))!;
        Pump();
        app.Workspace.Assign(Source, 0);
        Click(Control<Button>(surface, "CompactNotice")!);
        Require(panel.Session is { Pinned: true, Page: 0 } && app.Notices.Current?.Id == next.Id &&
            Control<Button>(surface, "CompactNotice") != null, "title click follows a moved card and leaves the next event pinned");
        advance(800);
        panel.Collapse();
        Pump();
        Require(app.Notices.Remaining == 5200 && Control<Button>(surface, "CompactNotice") != null,
            "collapsing moves the current notice without resetting its deadline");
        app.RevealModule(Source);
        Pump();
        Require(panel.Session.Page == 0 && app.Notices.Current?.Id == next.Id,
            "an explicit card target keeps priority over the currently visible notice");
        advance(5200);
        var dense = app.PostNotice(Source, new(new(NoticeIcon.Download, "传输", "100%", 1),
            new(NoticeIcon.Check, "完成", "182 MB", 1)))!;
        Pump();
        bool Shows(string label) => SettingsChecks.Find<TextBlock>(Control<Button>(surface, "CompactNotice")!)
            .Any(t => t.IsVisible && t.Text == label);
        Require(Shows("传输") && !Shows("完成"), "an extremely narrow title shows the first complete segment");
        advance(1600);
        panel.Refresh();
        Pump();
        Require(app.Notices.Current?.Id == dense.Id && !Shows("传输") && Shows("完成"),
            "the second segment stays on the same clickable notice");
    }

    private static void EdgeClick(string folder)
    {
        Directory.CreateDirectory(folder);
        long now = 0;
        using var app = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => now);
        app.Options.ReduceMotion = true;
        app.Options.ClickThrough = true;
        app.Options.EdgeWake = EdgeWake.Click;
        app.Options.RememberPage = false;
        app.Start(false);
        app.Workspace.Resize(2);
        app.Workspace.Assign(Workspace.Timer, 1);
        var panel = app.Panel;
        var release = panel.BeginEdgeClick();
        var first = app.PostNotice(Workspace.Timer, new(Right: new(Text: "专注结束")))!;
        var next = app.PostNotice(Workspace.Timer, new(Right: new(Text: "休息结束")))!;
        Pump();
        release();
        Pump();
        Require(panel.Session is { Expanded: true, Page: 0 } && app.Notices.Current?.Id == first.Id,
                "a result arriving after mouse-down stays on the ordinary page");
        panel.Collapse();
        Pump();

        now += app.Notices.Remaining!.Value - 1;
        Require(panel.WakeTarget == first.Id && app.Notices.Remaining == 1, "the press starts on the first result");
        release = panel.BeginEdgeClick();
        now++;
        app.Notices.Tick();
        Pump();
        Require(panel.WakeTarget == next.Id, "the second result replaces the first during the click");
        release();
        Pump();
        Require(panel.Session is { Expanded: true, Page: 0 } && app.Notices.Current?.Id == next.Id &&
                app.Notices.UnreadCount == 2, "an edge click cannot read or follow a replacement");
        panel.Collapse();
        Pump();

        release = panel.BeginEdgeClick();
        app.Notices.SetPaused(true, NoticePause.Gesture);
        Pump();
        release();
        Pump();
        Require(panel.Session is { Expanded: true, Page: 0 } && app.Notices.UnreadCount == 2,
                "an edge click leaves a hidden result unread");
        app.Notices.SetPaused(false, NoticePause.Gesture);
        panel.Collapse();
        Pump();

        release = panel.BeginEdgeClick();
        release();
        Pump();
        Require(panel.Session is { Expanded: true, Page: 1 } && app.Notices.Current == null &&
                app.Notices.UnreadCount == 1, "a new edge click follows only the result it pressed");
    }

    private static void TimerReminders(string folder)
    {
        int sent = 0;
        long now = 0;
        using var app = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => now,
            systemNotification: _ => { sent++; throw new System.ComponentModel.Win32Exception(); });
        app.Options.Island = false;
        app.Options.ReduceMotion = true;
        app.Start(false);
        foreach (bool master in new[] { true, false })
        foreach (bool allowed in new[] { true, false })
        foreach (bool system in new[] { false, true })
        {
            app.Options.CompactNotices = master;
            app.Options.SetNoticeEnabled(Workspace.Timer, allowed);
            app.Options.SetSystemNotification(Workspace.Timer, system);
            Require(app.Commit(), "store independent timer choices");
            int before = sent;
            Focus(app).Clock.Select(system);
            Focus(app).Clock.SetSeconds(90);
            Focus(app).Clock.Start();
            Focus(app).Refresh();
            now += 1_200_000;
            Focus(app).Refresh();
            Focus(app).Refresh();
            Pump();
            bool compact = master && allowed;
            string expected = system ? "休息结束，01:30" : "专注结束，01:30";
            Require(app.Panel.IsVisible == compact && !app.Panel.Session.Expanded && !Ticking(app) &&
                (app.Notices.Current?.Notice.AccessibilityLabel == expected) == compact &&
                sent == before + (system ? 1 : 0) && Focus(app).Clock.Status == TimerStatus.Finished,
                "one completion per round, independent compact and system choices, rejected delivery retains the result");
            now += 6000;
            app.Notices.Tick();
            Pump();
            Require(app.Notices.Current == null && !app.Panel.IsVisible, "refresh cannot duplicate a completion");
            Focus(app).Clock.Reset();
        }
        app.Options.CompactNotices = true;
        app.Options.SetNoticeEnabled(Workspace.Timer, true);
        app.Options.SetSystemNotification(Workspace.Timer, false);
        app.Options.ClickThrough = false;
        Require(app.Commit(), "show the timer reminder in both positions");
        Focus(app).Clock.Select(false);
        Focus(app).Clock.SetSeconds(1500);
        Focus(app).Clock.Start();
        Focus(app).Refresh();
        now += 1_500_000;
        Focus(app).Refresh();
        Pump();
        var completed = app.Notices.Current!;
        Require(completed.Notice.AccessibilityLabel == "专注结束，25 分钟", "whole-minute rounds use a short duration");
        Snapshot(app.Panel.Surface, "timer-notice.png");
        now += 1000;
        app.Panel.Open(0);
        Pump();
        Require(app.Notices.Current?.Id == completed.Id && app.Notices.Remaining == 5000,
            "opening a page manually carries the unfinished timer message to its title");
        Snapshot(app.Panel.Surface, "timer-notice-title.png");
    }

    private static void Click(Button button)
    {
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
    }
}
