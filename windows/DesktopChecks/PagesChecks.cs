using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class PagesChecks
{
    private const string Id = "org.example.pages";

    internal static void Run(string folder)
    {
        InstallAndFinish(folder);
        using var app = new DesktopHost(new StateStore(folder), testing: true);
        app.Start(false);
        app.Panel.Open(1);
        Pump();
        Require(Rows(app) is [{ IsChecked: true }, { IsChecked: true }, { IsChecked: true }] &&
            app.Notices.Recent.Count == 0, "saved page size and checked rows reopen without a second result");
        Toggle(app, 1);
        Toggle(app, 1);
        Require(app.Notices.Recent.Count == 0, "rechecking the same batch after restarting stays quiet");
        Click(app, "清理已完成");
        Require(Rows(app).Length == 0, "clearing completed tasks restores the empty checklist");

        void Add(bool save)
        {
            SettingsChecks.CheckEditor(app.Panel, null, "新增待办", () => Click(app, "新增待办"), dialog =>
            {
                var input = SettingsChecks.Find<TextBox>(dialog).Single();
                input.Text = "取消本次输入";
                if (!save) return;
                var button = OverlayChecks.FindButton(dialog, "保存")!;
                string batch = "检查反馈\r\n" + new string('x', 201);
                input.Text = batch;
                button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                Require(dialog.IsVisible && input.Text == batch, "rejected input remains editable");
                input.Text = "检查反馈";
                button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            });
        }
        Add(false);
        Require(Rows(app).Length == 0, "dismissing the editor discards the draft");
        app.Options.SetNoticeEnabled(Id, false);
        Add(true);
        Require(AutomationProperties.GetName(Rows(app).Single()) == "检查反馈",
            "retrying writes the corrected input exactly once");
        Toggle(app, 0);
        Require(Rows(app) is [{ IsChecked: true }] && app.Notices.Recent.Count == 0,
            "muting a module does not prevent completion");
        Console.WriteLine("PASS Pages install, paging, settings draft, save failure, completion and restart");
    }

    private static void InstallAndFinish(string folder)
    {
        var source = Path.GetFullPath($"build/windows/plugins/{Id}-1.1.0.notchplugin");
        using var app = new DesktopHost(new StateStore(folder), testing: true);
        app.Options.ReduceMotion = true;
        app.Start(false);
        app.Workspace.Resize(2);
        app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, source), page: 1);
        app.Panel.Open(1);
        Pump();
        Require(Rows(app).Length == 0 && OverlayChecks.FindButton(app.Panel.Surface, "新增待办") != null,
            "an empty checklist explains how to add tasks");
        var drop = (ITextDropReceiver)app.Extensions.LayoutProvider(Id)!;
        Require(drop.ReceiveText("整理照片\n归还书籍\n预约场地"), "accept three tasks in one drop");
        Pump();
        Require(Rows(app).Select(AutomationProperties.GetName).SequenceEqual(["整理照片", "归还书籍"]),
            "the first page has two accessible checkboxes");
        var uncheckedFill = Rows(app)[0].Background;
        Toggle(app, 0);
        Require(Rows(app)[0].Background != uncheckedFill && Rows(app)[0].IsChecked == true && AutomationProperties.GetItemStatus(Rows(app)[0]) == "已完成" &&
            app.Notices.Recent.Count == 0,
            "a checked item stays on its page without a premature completion notice");
        Snapshot(app.Panel.Surface, "pages-first.png");
        Click(app, "清单下一页");
        Require(AutomationProperties.GetName(Rows(app).Single()) == "预约场地",
            "the last page has no duplicate rows");
        Toggle(app, 0);
        Click(app, "清单上一页");
        Require(Rows(app) is [{ IsChecked: true }, { IsChecked: false }], "paging keeps each row's own state");
        using (File.Open(Path.Combine(folder, "profile.lock"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            Toggle(app, 1);
        Require(Rows(app)[1].IsChecked == false && app.Notices.Recent.Count == 0,
            "a busy profile rolls back the checkbox without announcing completion");
        Toggle(app, 1);
        Toggle(app, 1);
        Toggle(app, 1);
        Require(app.Notices.Recent is [{ Source: Id, Message: "清单已完成" }],
            "only the first successful completion of a batch reports a result");

        void Edit(bool save)
        {
            SettingsChecks.CheckEditor(app.Panel, null, "分组清单", () => app.Configure(Id), dialog =>
            {
                var picker = SettingsChecks.Find<ComboBox>(dialog)
                    .Single(box => AutomationProperties.GetName(box) == "每页项数");
                var show = SettingsChecks.Find<CheckBox>(dialog)
                    .Single(box => AutomationProperties.GetName(box) == "显示未完成数量");
                Require(picker.SelectedIndex == 0 && show.IsChecked == true, "draft starts from the saved values");
                picker.SelectedIndex = 1;
                show.IsChecked = false;
                if (save) ((ModulePreferences)dialog).Save.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            });
            app.Panel.Open(1);
            Pump();
        }
        Edit(false);
        Require(Rows(app).Length == 2, "cancelling a draft preserves the two-row layout");
        app.Options.PanelWidth = PanelWidth.Wide;
        Edit(true);
        Require(Rows(app).Length == 3, "the saved four-row layout shows all three tasks in the wide panel");
        Snapshot(app.Panel.Surface, "pages-wide.png");
        CheckKeyboard(app);
    }

    // The standard island keeps focus in the user's application. Exercise the installed
    // view in an ordinary focusable window, as in the independent developer preview.
    private static void CheckKeyboard(DesktopHost app)
    {
        app.Panel.Collapse();
        var view = app.Extensions.CreateView(Id);
        var preview = new Window
        {
            Content = view, Background = Brushes.Black, Width = 470, SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterScreen
        };
        try
        {
            preview.Show();
            preview.Activate();
            Pump();
            var rows = SettingsChecks.Find<CheckBox>(view).Where(box => box.IsVisible).ToArray();
            Require(rows.Length == 3 && rows[0].Focus() &&
                rows[0].MoveFocus(new TraversalRequest(FocusNavigationDirection.Next)), "checklist accepts keyboard traversal");
            var row = rows[1];
            Pump();
            Require(row.IsKeyboardFocused, "focus advances to the next item in the preview");
            Snapshot(view, "pages-keyboard.png");
            void Space()
            {
                var source = PresentationSource.FromVisual(row)!;
                foreach (var key in new[] { Keyboard.KeyDownEvent, Keyboard.KeyUpEvent })
                    row.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, source, 0, Key.Space) { RoutedEvent = key });
                Pump();
            }
            Space();
            Require(row.IsKeyboardFocused && row.IsChecked == false && AutomationProperties.GetItemStatus(row) == "未完成",
                "space clears just the focused item and retains keyboard focus");
            Space();
            Require(rows.All(item => item.IsChecked == true) && app.Notices.Recent.Count == 1,
                "space checks the item again without repeating the notification");
        }
        finally { preview.Close(); }
    }

    private static CheckBox[] Rows(DesktopHost app) =>
        [.. SettingsChecks.Find<CheckBox>(app.Panel.Surface).Where(box => box.IsVisible)];

    private static void Toggle(DesktopHost app, int index)
    {
        var box = Rows(app)[index];
        var peer = new CheckBoxAutomationPeer(box);
        Require(box.Focusable && peer.GetName().Length > 0, "checkbox has keyboard access and a spoken label");
        ((IToggleProvider)peer.GetPattern(PatternInterface.Toggle)!).Toggle();
        Pump();
    }

    private static void Click(DesktopHost app, string name)
    {
        var button = OverlayChecks.FindButton(app.Panel.Surface, name);
        Require(button is { IsEnabled: true, Focusable: true }, name);
        button!.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
    }
}
