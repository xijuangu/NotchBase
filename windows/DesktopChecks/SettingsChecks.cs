using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class SettingsChecks
{
    internal static void CheckEditor(Window panel, Window? main, string module, Action click, Action<Window> inspect)
    {
        var before = Application.Current.Windows.OfType<Window>().ToHashSet();
        Console.WriteLine($"Checking {module} module editor");
        var inspection = panel.Dispatcher.InvokeAsync(() =>
        {
            var visible = Application.Current.Windows.OfType<Window>()
                .Where(w => w.IsVisible && w != panel && w != main).ToArray();
            var opened = visible.Except(before).ToArray();
            try
            {
                Require(visible.Length == 1 && opened.Length == 1,
                    $"{module} expected one new editor, found {visible.Length} visible and {opened.Length} new");
                inspect(opened[0]);
            }
            finally
            {
                // ShowDialog must return before this dispatcher task can report a failed assertion.
                foreach (var window in opened) if (window.IsVisible) window.Close();
            }
        }, DispatcherPriority.ApplicationIdle);
        try { click(); Program.Pump(); }
        finally { if (inspection.Status == DispatcherOperationStatus.Pending) inspection.Abort(); }
        inspection.Task.GetAwaiter().GetResult();
    }

    public static void ModuleEditors(string folder)
    {
        Directory.CreateDirectory(folder);
        var package = Path.Combine(folder, "reading.notchplugin");
        var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "SettingsFixture.dll"));
        File.WriteAllBytes(package, PluginFile.Pack(dll, "Example", "1.0.0", PluginFile.CurrentHostVersion, []));
        using var host = new DesktopHost(new StateStore(folder), testing: true);
        host.Options.ReduceMotion = true;
        host.Start(false);
        host.Workspace.Resize(2);
        const string quota = "dev.notchbase.ai-quota";
        host.Workspace.Assign(quota, 1);
        host.Extensions.Install(host.Workspace, host.Extensions.Preview(host.Workspace, package), page: 1);
        Require(host.Commit(), "save the imported module's page");
        var panel = host.Panel;
        panel.Open(1, 5000);
        Program.Pump();

        void Open(Button trigger, string module, SettingsWindow? main = null, bool fromMain = false,
            string? snapshot = null)
        {
            var state = main?.WindowState;
            CheckEditor(panel, main, module, () => Click(trigger), dialog =>
            {
                Require(Application.Current.Windows.OfType<SettingsWindow>().SingleOrDefault() == main &&
                    main?.WindowState == state,
                    "opening the module preserves the main window's presence and state");
                Require(!dialog.Topmost && host.Busy && !panel.IsVisible && dialog.Title.Contains(module),
                    "only the requested editor is above the panel");
                Require(fromMain ? dialog.Owner == main && !dialog.ShowInTaskbar :
                    dialog.Owner == null && dialog.ShowInTaskbar && dialog.Title.Contains("NotchBase"),
                    "the entry point determines taskbar visibility and ownership");
                if (snapshot != null) Program.Snapshot((FrameworkElement)dialog.Content, snapshot);
                if (module == "阅读计划")
                    Require(Find<TextBlock>(dialog).Any(t => t.Text == "每日阅读目标"),
                        "the imported card opens its own settings view");
                if (module == "阅读计划" && main == null)
                {
                    dialog.WindowState = WindowState.Minimized;
                    host.OpenSettings();
                    Require(dialog.WindowState == WindowState.Normal && dialog.IsVisible &&
                        !Application.Current.Windows.OfType<SettingsWindow>().Any(),
                        "a second request brings back the existing editor without opening another window");
                }
                if (module == "AI 额度")
                    Require(Find<CheckBox>(dialog).Any(c => c.Content is "允许紧凑通知"),
                        "the quota editor includes the host's notification setting");
            });
            Require(!host.Busy && main?.WindowState == state, "close returns to the previous settings state");
        }

        Button Card(string label) => OverlayChecks.FindButton(panel.Surface, label) ??
            throw new InvalidOperationException("Missing card control " + label);
        Open(Card("编辑计划"), "阅读计划", snapshot: "settings-imported-card.png");
        Require(panel.IsVisible && panel.Session.Expanded && panel.Session.Page == 1,
            "closing the editor returns to the original card page");
        Open(Card("添加账户"), "AI 额度");
        Require(host.ChangeModule(quota, false), "stop the empty quota card");
        host.Options.ExtensionData[quota] = new()
        {
            ["options"] = """{"Minutes":0}""",
            ["account-0"] = JsonSerializer.Serialize(new AIQuota.QuotaAccount(AIQuota.QuotaProvider.Custom,
                "https://gateway.example/quota", "remaining", Alias: "示例账户"))
        };
        Require(host.ChangeModule(quota, true), "open a synthetic quota account with manual refresh");
        Program.Pump();
        Open(Card("管理账户"), "AI 额度", snapshot: "settings-quota-card.png");
        host.OpenSettings();
        var window = host.VisibleSettings ?? throw new InvalidOperationException("Missing settings window");
        try
        {
            Settle(window);
            Open(Control<Button>(window, "Configure-" + Workspace.Monitor), "CPU 与内存", window, fromMain: true);
            Require(window.IsEnabled && window.SectionTitle.Text == "模块与页面", "main settings stay on the same page");
            host.TogglePreview(1);
            Program.Pump();
            Open(Card("阅读计划设置"), "阅读计划", window);
            Require(host.PreviewPage == 1, "a panel gear preserves the main window's preview");
            host.EndPreview();
            window.WindowState = WindowState.Minimized;
            panel.Open(1, 5000);
            Program.Pump();
            Open(Card("编辑计划"), "阅读计划", window);
            Require(window.WindowState == WindowState.Minimized, "a minimized main window stays minimized");
        }
        finally { window.Close(); }
        Console.WriteLine("PASS imported settings button, panel gear and main settings ownership");
    }

    public static void PreviewFromSamePosition(DesktopHost host)
    {
        host.Start(false);
        host.OpenSettings();
        var window = host.VisibleSettings ?? throw new InvalidOperationException("No settings window");
        try
        {
            // The host registers packaged SDK modules in addition to the core-only profile below.
            Settle(window);
            var fresh = (FrameworkElement)window.Content;
            Require(Control<CheckBox>(fresh, "Enable-dev.notchbase.ai-quota").IsChecked == true &&
                Find<TextBlock>(fresh).Any(text => text.Text == "已启用 · 4"),
                "The first-launch settings include AI quota once and enabled");
            Program.Snapshot(fresh, "settings-default.png");
            var area = SystemParameters.WorkArea;
            window.Width = window.MinWidth;
            window.Top = area.Top + 20;
            Settle(window);
            var surface = (FrameworkElement)window.Content;
            static Rect Bounds(FrameworkElement element) => new(element.PointToScreen(new Point()),
                element.PointToScreen(new Point(element.ActualWidth, element.ActualHeight)));

            foreach (var id in new[] { "PreviewPage1", "PageTitle1", "PreviewPanel" })
            {
                var start = Control<Button>(surface, id);
                var center = start.TranslatePoint(new Point(start.ActualWidth / 2, 0), window);
                window.Left = Math.Clamp(area.Left + area.Width / 2 - center.X,
                    area.Left, Math.Max(area.Left, area.Right - window.Width));
                Settle(window);
                var click = start.PointToScreen(new Point(start.ActualWidth / 2, start.ActualHeight / 2));
                Click(start);
                Settle(window);
                var panel = Bounds(host.Panel.Surface);
                var end = Control<Button>(surface, id);
                Require(host.PreviewPage == 0 && panel.Width > 0 && panel.Height > 0 &&
                    !panel.Contains(click) && Bounds(end).Contains(click), "second click remains reachable " + id);
                Require(!panel.IntersectsWith(Bounds(Control<Button>(surface, "PreviewPanel"))),
                    "global end preview remains visible");
                Click(end);
                Settle(window);
                Require(host.PreviewPage == null && !host.Panel.Session.Expanded && host.Panel.IsVisible &&
                    host.Panel.Surface.ActualHeight <= 32, "preview returns to the compact island " + id);
            }
        }
        finally { window.Close(); }
    }

    // Real WPF windows and controls, with new in-memory preferences for every run.
    public static void Run(ISettingsHost host, Action<FrameworkElement, string> snapshot)
    {
        var user = new Profile(host.Displays);
        var settings = user.Workspace.Settings;
        var window = new SettingsWindow(user);
        try
        {
            window.Show();
            Settle(window);
            var surface = (FrameworkElement)window.Content;
            Require(settings.Pages == 1 && window.AllowDrop && Find<CheckBox>(surface).Count() == 3 &&
                user.Workspace.OnPage(0).Select(m => m.Id).SequenceEqual([Workspace.Monitor, Workspace.Timer, Workspace.Links]),
                "one page of three built-ins with shared card import");
            Require(!Find<Button>(surface).Any(b => AutomationProperties.GetAutomationId(b) == "RestoreModules"),
                "no retired modules in restore menu");
            Require(window.BrandIcon.Source != null, "application icon");
            Require(Find<TextBlock>(surface).Any(t => t.Text.StartsWith("鼠标移到屏幕顶边中央，稍作停留即可展开面板。", StringComparison.Ordinal)),
                "default opening hint describes the top edge dwell");
            snapshot(surface, "settings.png");
            var import = Control<Button>(surface, "ImportModule");
            Require(AutomationProperties.GetName(import) == "导入模块" &&
                AutomationProperties.GetAcceleratorKey(import) == "Ctrl+O", "module import is discoverable");
            Click(import);
            window.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(window),
                Environment.TickCount, Key.O) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            Require(user.Imports == 1, "one click requests the picker, plain O does not");
            var gear = Control<Button>(surface, "Configure-" + Workspace.Timer);
            Require(gear.Content is TextBlock { Text: "\uE713" }, "settings uses gear glyph");
            Click(gear);
            Require(user.Configured == Workspace.Timer, "settings button routes to one module");

            void Preview() => Click(Control<Button>(surface, "PreviewPage1"));
            FocusManager.SetFocusedElement(window, Control<Button>(surface, "PreviewPage1"));
            Preview();
            Require(user.PreviewPage == 0, "preview first page");
            Require(FocusManager.GetFocusedElement(window) == Control<Button>(surface, "PreviewPage1"),
                "preview keeps keyboard focus");
            Preview();
            Require(user.PreviewPage == null, "second click restores the panel");
            var picker = Control<Button>(surface, "PageCount");
            Click(picker);
            Settle(window);
            var pages = picker.ContextMenu.Items.OfType<MenuItem>().Take(6).ToList();
            Require(picker.ContextMenu.IsOpen && pages.Count == 6 && pages.All(p => p.IsEnabled), "page menu is usable");
            picker.ContextMenu.IsOpen = false;
            pages[2].RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
            window.UpdateLayout();
            Require(settings.Pages == 3, "add page");
            Click(Control<Button>(surface, "PageTitle2"));
            Require(user.PreviewPage == 1, "preview page by title");
            window.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(window),
                Environment.TickCount, Key.Escape) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            Require(window.IsVisible && user.PreviewPage == null, "Escape ends preview before closing settings");

            Control<ComboBox>(surface, "Page-" + Workspace.Links).SelectedIndex = 2;
            window.UpdateLayout();
            Require(user.Workspace.OnPage(2).Single().Id == Workspace.Links, "new page receives a module");
            Control<CheckBox>(surface, "Enable-" + Workspace.Links).IsChecked = false;
            window.UpdateLayout();
            Require(!user.Workspace.Active(Workspace.Links), "module switch");
            Control<CheckBox>(surface, "Enable-" + Workspace.Links).IsChecked = true;
            window.UpdateLayout();
            Require(user.Workspace.OnPage(2).Single().Id == Workspace.Links, "reactivation keeps page");

            void MenuAction(string button, string action)
            {
                var menu = Control<Button>(surface, button).ContextMenu;
                var option = menu.Items.OfType<MenuItem>().Single(i => AutomationProperties.GetName(i) == action);
                Require(option.IsEnabled, action);
                option.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
                window.UpdateLayout();
            }
            MenuAction("More-" + Workspace.Timer, "上移");
            Require(user.Workspace.OnPage(0).First().Id == Workspace.Timer, "reorder within page");
            MenuAction("More-" + Workspace.Links, "移除模块…");
            Require(user.Workspace.Find(Workspace.Links) is { Removed: true }, "remove module");
            MenuAction("RestoreModules", "重新添加 常用入口");
            Require(user.Workspace.OnPage(2).Single().Id == Workspace.Links, "restore keeps assigned page");

            double width = window.Width, height = window.Height;
            window.Width = window.MinWidth;
            window.Height = window.MinHeight;
            Settle(window);
            Require(window.Scroller.ScrollableHeight > 0 && window.Scroller.ScrollableWidth == 0,
                "narrow window keeps a single scroll direction");
            Require(Find<TextBlock>(surface).Where(t => t.Text == "常用入口").Any(t => t.ActualWidth >= 56),
                "narrow window retains module title");
            snapshot(surface, "settings-narrow.png");
            window.Width = width;
            window.Height = height;
            Click((Button)window.Navigation.Children[1]);
            Settle(window);
            Require(!window.AllowDrop && window.SectionTitle.Text == "面板与交互", "interaction page");
            bool Present(string id) => Find<Control>(surface).Any(c => AutomationProperties.GetAutomationId(c) == id);
            void SelectEdge(string label)
            {
                var choice = Control<ComboBox>(surface, "EdgeWake");
                FocusManager.SetFocusedElement(window, choice);
                choice.SelectedItem = label;
                Settle(window);
                Require(Control<ComboBox>(surface, "EdgeWake").SelectedItem as string == label &&
                    FocusManager.GetFocusedElement(window) == Control<ComboBox>(surface, "EdgeWake"), "edge choice retains focus");
            }
            Require(Control<CheckBox>(surface, "Island").IsChecked == true &&
                Control<CheckBox>(surface, "ClickThrough").IsChecked == true && !Present("Hover") &&
                Control<ComboBox>(surface, "EdgeWake").SelectedItem is "停留展开" &&
                Control<ComboBox>(surface, "OpenDelay").SelectedItem is "0.4 秒" &&
                Control<ComboBox>(surface, "CloseDelay").SelectedItem is "0.25 秒" &&
                Control<Slider>(surface, "PointerOpacity") is { Value: 15, Minimum: 0, Maximum: 70 },
                "new users can see when pointer events pass through and how to open");
            var times = Control<ComboBox>(surface, "OpenDelay");
            Require(times.Items.Contains("立即") && times.Items.Contains("0.1 秒") && times.Items.Contains("0.18 秒"),
                "users can reselect a legacy delay after trying a new one");
            var opacity = Control<Slider>(surface, "IslandOpacity");
            Require(opacity.Value == 70 && opacity.Minimum == 20 && opacity.Maximum == 100 &&
                opacity.SmallChange == 5 && opacity.IsSnapToTickEnabled, "compact opacity range and default");
            Require(Find<TextBlock>(surface).Any(item => item.Text == "70%"), "current opacity shown");
            Require(Control<ComboBox>(surface, "IslandModule1").SelectedItem is "自动" &&
                !Find<ComboBox>(surface).Any(c => AutomationProperties.GetAutomationId(c) == "IslandModule2"),
                "automatic mode needs one selector");
            if (window.Scroller.ViewportHeight >= 572 && window.ActualWidth >= 840)
                Require(opacity.TranslatePoint(new Point(0, opacity.ActualHeight), window.Scroller).Y <= window.Scroller.ViewportHeight,
                    "the default viewport includes the common wake and island controls");
            snapshot(surface, "settings-interaction.png");
            void KeyEvent(RoutedEvent type) => opacity.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,
                PresentationSource.FromVisual(opacity), Environment.TickCount, Key.Left) { RoutedEvent = type });
            KeyEvent(Keyboard.PreviewKeyDownEvent);
            opacity.Value = 65;
            opacity.Value = 60;
            Require(user.Previews == 2 && user.Saves == 0 && settings.IslandOpacity == 60 &&
                Find<TextBlock>(surface).Any(item => item.Text == "60%"), "live preview through key repeat");
            KeyEvent(Keyboard.PreviewKeyUpEvent);
            Require(user.Saves == 1 && Control<Slider>(surface, "IslandOpacity") == opacity,
                "one write at end of adjustment without rebuilding the slider");
            user.SaveAllowed = false;
            opacity.Value = 40;
            Require(user.Saves == 2 && settings.IslandOpacity == 60 && opacity.Value == 60,
                "failed opacity write rolls back the preview");
            user.SaveAllowed = true;
            var dim = Control<Slider>(surface, "PointerOpacity");
            dim.Value = 55;
            opacity.Value = 30;
            Require(dim.Maximum == 30 && dim.Value == 30 && settings.PointerOpacity == 30 && user.Saves == 4,
                "dimming stays within the base opacity and commits once");
            dim.Value = 0;
            Require(settings.PointerOpacity == 0, "the compact overlay can fade out completely");
            SelectEdge("点击展开");
            Require(settings.EdgeWake == EdgeWake.Click && !Present("OpenDelay"), "edge click needs no delay");
            SelectEdge("停留或点击展开");
            Require(settings.EdgeWake == EdgeWake.Both && Present("OpenDelay"), "combination enables both triggers");
            window.Width = window.MinWidth;
            Settle(window);
            Require(window.Scroller.ScrollableWidth == 0 && Find<ComboBox>(surface).All(c => c.ActualWidth >= 96),
                "interaction choices fit a narrow settings window");
            Rect InWindow(FrameworkElement child) => new(child.TranslatePoint(new Point(), window), child.RenderSize);
            var monitor = InWindow(Control<ComboBox>(surface, "Display"));
            Require(monitor.Width >= 135 && !monitor.IntersectsWith(InWindow(Control<CheckBox>(surface, "ReduceMotion"))),
                "monitor menu and motion switch keep separate hit targets");
            snapshot(surface, "settings-interaction-narrow.png");
            var panelWidth = Control<ComboBox>(surface, "PanelWidth");
            Require(panelWidth.SelectedItem is "标准" && panelWidth.Items.Contains("适中") &&
                panelWidth.Items.Contains("宽敞"), "the width control offers three tiers with a standard default");
            FocusManager.SetFocusedElement(window, panelWidth);
            panelWidth.SelectedItem = "宽敞";
            Settle(window);
            Require(settings.PanelWidth == PanelWidth.Wide &&
                FocusManager.GetFocusedElement(window) == Control<ComboBox>(surface, "PanelWidth"),
                "a width change preserves the keyboard focus on the selector");
            window.Width = width;
            SelectEdge("关闭");
            Control<CheckBox>(surface, "ClickThrough").IsChecked = false;
            Settle(window);
            Require(!Present("PointerOpacity") && !Present("OpenDelay") && Control<CheckBox>(surface, "Hover").IsChecked == false,
                "direct clicks are independent from edge wake and whole-island hover");
            Control<CheckBox>(surface, "Hover").IsChecked = true;
            Settle(window);
            Require(Present("OpenDelay") && settings.EdgeWake == EdgeWake.Off, "whole-island hover still has a delay");
            snapshot(surface, "settings-whole-island.png");
            Control<CheckBox>(surface, "Island").IsChecked = false;
            Settle(window);
            Require(settings.IslandOpacity == 30 && settings.Hover && !Find<Slider>(surface).Any() &&
                !Present("IslandModule1") && !Present("Hover") && !Present("ClickThrough") && !Present("OpenDelay"),
                "hidden island remembers appearance and hides unrelated controls");
            Require(Control<CheckBox>(surface, "CompactNotices").IsChecked == true &&
                Control<CheckBox>(surface, "ResultNoticeSound").IsChecked == false &&
                Control<CheckBox>(surface, "SystemNotification-" + Workspace.Timer).IsChecked == false,
                "timer reminder defaults work with the island hidden");
            Control<CheckBox>(surface, "ResultNoticeSound").IsChecked = true;
            Settle(window);
            Require(settings.ResultNoticeSound && !settings.SystemNotificationEnabled(Workspace.Timer), "result sound is independent of system notifications");
            Click(Control<Button>(surface, "NoticeSources"));
            Settle(window);
            var allow = Control<CheckBox>(surface, "Notice-" + Workspace.Timer);
            allow.BringIntoView();
            Settle(window);
            Require(allow.IsChecked == true && allow.Focusable && window.Scroller.ScrollableWidth == 0,
                "the module list is keyboard accessible");
            snapshot(surface, "settings-notice-sources.png");
            FocusManager.SetFocusedElement(window, allow);
            allow.IsChecked = false;
            Settle(window);
            Require(!settings.NoticeEnabled(Workspace.Timer) &&
                FocusManager.GetFocusedElement(window) == Control<CheckBox>(surface, "Notice-" + Workspace.Timer),
                "muting one module keeps keyboard focus");
            SelectEdge("停留展开");
            Require(Present("OpenDelay"), "top edge works without an island");
            SelectEdge("关闭");
            Require(Find<TextBlock>(surface).Any(item => item.Text == "可点击任务栏通知区域的 NotchBase 图标展开面板。"),
                "tray hint when edge and island are off");
            snapshot(surface, "settings-tray.png");
            var record = Control<Button>(surface, "RecordShortcut");
            Require(!Present("ClearShortcut") && AutomationProperties.GetName(record) == "录制面板快捷键",
                "shortcut is optional");
            Click(record);
            Settle(window);
            snapshot(surface, "settings-recording.png");
            void Press(Key key) => window.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,
                PresentationSource.FromVisual(window), Environment.TickCount, key) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            Press(Key.U);
            Require(window.RecordingShortcut && !settings.PanelShortcut.HasValue, "a plain key keeps recording");
            Press(Key.Escape);
            Require(window.IsVisible && !window.RecordingShortcut, "Escape cancels recording before closing settings");
            settings.PanelShortcut = new PanelShortcut(7, 'K');
            user.ShortcutError = "这个快捷键已被占用，请换一个。";
            window.Refresh();
            Settle(window);
            Require(Find<TextBlock>(surface).Any(item => item.Text == user.ShortcutError),
                "show a conflict found on startup");
            user.SaveAllowed = false;
            Click(Control<Button>(surface, "ClearShortcut"));
            Require(settings.PanelShortcut.HasValue, "failed write preserves the shortcut");
            user.SaveAllowed = true;
            Click(Control<Button>(surface, "ClearShortcut"));
            Settle(window);
            Require(!Present("ClearShortcut") && !settings.PanelShortcut.HasValue && user.ShortcutError == null,
                "key can be cleared even if unavailable");
            Click((Button)window.Navigation.Children[2]);
            Settle(window);
            Button? LegacyButton() => Find<Button>(surface)
                .SingleOrDefault(button => AutomationProperties.GetName(button) == "打开旧版暂存文件夹");
            Require(window.SectionTitle.Text == "通用" && LegacyButton() == null, "clean profile has no legacy entry");
            snapshot(surface, "settings-general.png");
            user.HasLegacyRecords = true;
            window.Refresh();
            Settle(window);
            Require(!user.Revealed, "entering General never opens a folder");
            Click(LegacyButton() ?? throw new InvalidOperationException("Missing legacy folder action"));
            Require(user.Revealed, "manual access to previous records");
            Click((Button)window.Navigation.Children[0]);
            window.UpdateLayout();
            Require(Find<TextBlock>(surface).Any(item => item.Text.StartsWith("可点击任务栏通知区域的 NotchBase 图标展开面板。", StringComparison.Ordinal)),
                "module list shows the tray hint when edge and island are off");
            Preview();
            Require(user.PreviewPage == 0, "return to module page");
        }
        finally { window.Close(); }
        Require(user.PreviewPage == null, "closing preferences ends preview");

        using var local = Program.LocalModules(settings);
        string? Saved(string key) => settings.ExtensionData.GetValueOrDefault(Workspace.Timer)?.GetValueOrDefault(key);
        foreach (var module in local.Bundles)
        {
            ModulePreferences? draft = null;
            local.ConfigureDraft(module.Id, (provider, current) => draft = new(user, module.Id, provider, current));
            var editor = draft ?? throw new InvalidOperationException("Missing settings draft " + module.Id);
            try
            {
                editor.Show();
                Settle(editor);
                var surface = (FrameworkElement)editor.Content;
                Require(editor.Body.ActualWidth > 0 && editor.Body.ActualHeight > 0, "module form " + module.Id);
                if (module.Id == Workspace.Timer)
                {
                    var notices = Control<CheckBox>(surface, "ModuleNotices");
                    Require(notices.IsChecked == false, "the timer dialog reflects the mute set in interaction preferences");
                    notices.IsChecked = true;
                    snapshot(surface, "settings-timer.png");
                    var controls = Find<TextBox>(surface).ToDictionary(AutomationProperties.GetName);
                    Require(controls.Count == 6, "two time editors");
                    controls["休息分"].Text = "00";
                    Require(!editor.Save.IsEnabled, "prevent zero duration");
                    controls["休息分"].Text = "60";
                    Require(!editor.Save.IsEnabled, "prevent invalid minute");
                    controls["休息时"].Text = "01";
                    controls["休息分"].Text = "02";
                    controls["休息秒"].Text = "03";
                    Require(Saved("RestSeconds") == null, "editing preserves active preferences");
                    user.SaveAllowed = false;
                    Click(editor.Save);
                    Require(editor.IsVisible && controls["休息秒"].Text == "03" && Saved("RestSeconds") == null,
                        "failed save keeps the draft open and original defaults");
                    user.SaveAllowed = true;
                    Click(editor.Save);
                    Require(!editor.IsVisible && Saved("RestSeconds") == "3723" && Saved("FocusSeconds") == "1500" &&
                        settings.NoticeEnabled(Workspace.Timer),
                        "retry saves all three units and closes the editor");
                }
                else if (module.Id == Workspace.Links)
                {
                    snapshot(surface, "settings-links.png");
                    var count = Find<ComboBox>(surface).Single(c => AutomationProperties.GetName(c) == "每页最多显示");
                    Require(count.Items.Count == 10, "entry page sizes");
                    count.SelectedIndex = 7;
                }
                else snapshot(surface, "settings-monitor.png");
            }
            finally { if (editor.IsVisible) editor.Close(); }
        }
        Require(!settings.ExtensionData.ContainsKey(Workspace.Links), "cancel discards entry settings");
        IslandModules(host.Displays, snapshot);
        Console.WriteLine("PASS Windows settings, page preview, island modules, module placement and duration fields");
    }

    private static void IslandModules(IReadOnlyDictionary<string, string> displays, Action<FrameworkElement, string> snapshot)
    {
        var personal = new ModuleInfo("local.reports", "华东地区每日项目进度与最近任务汇总", "报告", "\uE734");
        var reports = Enumerable.Range(1, 12).Select(index => personal with
        {
            Id = $"local.report{index}", Title = $"{personal.Title} · 每周构建和分发进度跟踪记录 {index}"
        }).ToArray();
        var user = new Profile(displays, [personal, .. reports]);
        var model = user.Workspace;
        var settings = model.Settings;
        settings.Island = true;
        var card = new SharedCard(1, "sample.clock", "世界时钟", "NotchBase", 1, [new("clock", "巴黎", "Europe/Paris")]);
        model.Install(model.Preview(card));
        var window = new SettingsWindow(user);
        try
        {
            window.Show();
            Click((Button)window.Navigation.Children[1]);
            Settle(window);
            var surface = (FrameworkElement)window.Content;
            ComboBox Pick(int slot) => Control<ComboBox>(surface, $"IslandModule{slot}");
            void Select(int slot, string title)
            {
                var picker = Pick(slot);
                Require(picker.Items.Contains(title) && picker.IsEnabled && picker.Focusable, "available module " + title);
                FocusManager.SetFocusedElement(window, picker);
                picker.SelectedItem = title;
                Settle(window);
            }

            Select(1, "CPU 与内存");
            Require(Pick(2).SelectedItem is "仅显示第一项" && !Pick(2).Items.Contains("CPU 与内存") &&
                settings.IslandModules.SequenceEqual([Workspace.Monitor]), "single module, no duplicate choice");
            Select(2, "专注计时");
            Require(settings.IslandModules.SequenceEqual([Workspace.Monitor, Workspace.Timer]) &&
                FocusManager.GetFocusedElement(window) == Pick(2), "ordered pair retains keyboard focus");
            snapshot(surface, "settings-island-modules.png");
            Select(1, "专注计时");
            Require(settings.IslandModules.SequenceEqual([Workspace.Timer, Workspace.Monitor]), "swap the two sides");
            user.SaveAllowed = false;
            Select(1, "自动");
            Require(Pick(1).SelectedItem is "专注计时" && Pick(2).SelectedItem is "CPU 与内存", "failed write keeps both choices");
            user.SaveAllowed = true;

            window.Width = window.MinWidth;
            Select(1, personal.Title);
            Select(2, card.Title);
            Require(settings.IslandModules.SequenceEqual([personal.Id, card.ModuleId]) &&
                Equals(Pick(1).ToolTip, personal.Title) && window.Scroller.ScrollableWidth == 0 &&
                Pick(1).TranslatePoint(new Point(), window).Y == Pick(2).TranslatePoint(new Point(), window).Y,
                "long personal title and shared card fit side by side");
            model.SetEnabled(personal.Id, false);
            model.Remove(card.ModuleId);
            model.SetEnabled(Workspace.Links, false);
            window.Refresh();
            Settle(window);
            Require(settings.IslandModules.SequenceEqual([personal.Id, card.ModuleId]) &&
                Pick(1).Text.Contains("停用") && Pick(2).Text.Contains("不可用") &&
                !Pick(1).Items.Contains("常用入口") && !Pick(2).Items.Contains(personal.Title),
                "unavailable selections are explained and other disabled modules excluded");
            Select(2, "仅显示第一项");
            Require(settings.IslandModules.SequenceEqual([personal.Id]), "clear only the second selection");
            Select(1, "自动");
            Require(settings.IslandModules.Length == 0 && !Find<ComboBox>(surface).Any(c =>
                AutomationProperties.GetAutomationId(c) == "IslandModule2"), "return to automatic");

            Click(Control<Button>(surface, "NoticeSources"));
            Settle(window);
            var last = reports[^1];
            var toggle = Control<CheckBox>(surface, "Notice-" + last.Id);
            toggle.BringIntoView();
            Settle(window);
            Require(window.Scroller.ScrollableWidth == 0 && window.Scroller.ScrollableHeight > 0 &&
                Find<CheckBox>(surface).Count(c => AutomationProperties.GetAutomationId(c).StartsWith("Notice-")) == 14 &&
                AutomationProperties.GetName(toggle) == $"允许{last.Title}提醒" &&
                Find<TextBlock>(surface).Any(t => Equals(t.ToolTip, last.Title) && t.TextTrimming == TextTrimming.CharacterEllipsis),
                "a narrow window keeps all notice sources and exposes full names to assistive technology");
            FocusManager.SetFocusedElement(window, toggle);
            toggle.IsChecked = false;
            Settle(window);
            Require(!settings.NoticeEnabled(last.Id) && settings.NoticeEnabled(personal.Id) &&
                Find<TextBlock>(Control<Button>(surface, "NoticeSources")).Any(t => t.Text == "13 个模块") &&
                FocusManager.GetFocusedElement(window) == Control<CheckBox>(surface, "Notice-" + last.Id),
                "muting a long name updates the count and keeps focus in a scrolling list");
            snapshot(surface, "settings-notice-sources-narrow.png");
        }
        finally { window.Close(); }
    }

    private static void Require(bool result, string name)
    {
        if (!result) throw new InvalidOperationException($"Settings check failed: {name}");
    }

    private static void Settle(Window window)
    {
        window.Dispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        window.UpdateLayout();
    }

    private static T Control<T>(FrameworkElement root, string id) where T : FrameworkElement =>
        Find<T>(root).Single(element => AutomationProperties.GetAutomationId(element) == id);

    private static void Click(Button button)
    {
        Require(button.IsEnabled, AutomationProperties.GetName(button));
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }

    internal static IEnumerable<T> Find<T>(DependencyObject root) where T : FrameworkElement
    {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is T control) yield return control;
            foreach (var nested in Find<T>(child)) yield return nested;
        }
    }

    private sealed class Profile(IReadOnlyDictionary<string, string> displays, IEnumerable<ModuleInfo>? personal = null) : ISettingsHost
    {
        public Workspace Workspace { get; } = Program.LocalWorkspace(new Preferences(), personal);
        public IReadOnlyDictionary<string, string> Displays => displays;
        public int? PreviewPage { get; private set; }
        public bool LaunchAtLogin { get; set; }
        public void TogglePreview(int page) => PreviewPage = page;
        public void EndPreview() => PreviewPage = null;
        public bool SaveAllowed { get; set; } = true;
        public bool Commit() => SaveAllowed;
        public string? ShortcutError { get; set; }
        public string? ChangeShortcut(PanelShortcut? shortcut)
        {
            if (!SaveAllowed) return "快捷键未保存。";
            Workspace.Settings.PanelShortcut = shortcut;
            ShortcutError = null;
            return null;
        }
        public int Previews { get; private set; }
        public int Saves { get; private set; }
        public void PreviewIslandOpacity() => Previews++;
        public bool Save() { Saves++; return SaveAllowed; }
        public bool ChangeModule(string id, bool? enabled)
        {
            if (enabled == null) Workspace.Remove(id);
            else if (enabled.Value) Workspace.Restore(id);
            else Workspace.SetEnabled(id, false);
            return true;
        }
        public bool SupportsCompactNotices(string id) => id == Core.Workspace.Timer || id.StartsWith("local.", StringComparison.Ordinal);
        public string? SystemNotificationLabel(string id) => id == Core.Workspace.Timer ? "计时结束时发送系统通知" : null;
        public bool HasCustomSettings(string id) => Workspace.HasBundle(id);
        public string? Configured { get; private set; }
        public void Configure(string id) => Configured = id;
        public void Guard(Action work) => work();
        public void Alert(string message) => throw new InvalidOperationException(message);
        public bool Ask(string title, string details) => true;
        public bool HasLegacyRecords { get; set; }
        public IReadOnlyList<PluginCopy> UnregisteredCopies => [];
        public void ReviewCopy(PluginCopy copy) => throw new NotSupportedException();
        public void ShowCopy(PluginCopy copy) => throw new NotSupportedException();
        public bool Revealed { get; private set; }
        public void ShowLegacyRecords() => Revealed = true;
        public int Imports { get; private set; }
        public void ImportModule(string? path) => Imports++;
        public bool SafeMode => false;
        public bool IsPlugin(string id) => false;
        public void InspectPlugin(string id) => throw new NotSupportedException();
        public void RevealModule(string id) => throw new NotSupportedException();
        public void ExportCard(string id) => throw new NotSupportedException();
        public void OpenActions() => throw new NotSupportedException();
        public void Quit() => throw new NotSupportedException();
    }
}
