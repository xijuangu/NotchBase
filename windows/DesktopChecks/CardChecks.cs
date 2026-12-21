using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class CardChecks
{
    public static void Run(Action<FrameworkElement, string> snapshot)
    {
        var temporary = Directory.CreateTempSubdirectory("notchbase-review-");
        try
        {
            var disk = new StateStore(temporary.FullName);
            var workspace = new Workspace(disk.Load());
            var source = Path.Combine(temporary.FullName, "共享 卡片.notchmodule");
            File.Copy("Examples/SharedCards/WorldClock.notchmodule", source);
            var original = workspace.Preview(CardFile.Read(source));
            Check(!Review(original, null, snapshot) && workspace.Cards.Count == 0, "cancel installation");

            // Change the source after previewing. Only the exact snapshot can be accepted.
            var update = original.Card with
            {
                Title = "协作工具", Version = original.Card.Version + 1,
                Items =
                [
                    new("clock", "上海", "Asia/Shanghai"),
                    new("copy", "会议准备", string.Concat(Enumerable.Repeat("\t- 事项\n", 35)) + "最后一行 ☕"),
                    new("link", "手册", "https://docs.example.org/doc/%E6%96%87?a=1#read")
                ]
            };
            File.WriteAllBytes(source, CardFile.Encode(update));
            workspace.Resize(2);
            Check(Review(original, "安装并启用"), "approve initial card");
            workspace.Install(original, disk, 1);
            var id = original.Card.ModuleId;
            Check(workspace.Cards[id].Title == "世界时钟" && workspace.Active(id), "original snapshot");
            Check(workspace.Find(id)?.Page == 1, "initial card placed on chosen page");
            workspace.SetEnabled(id, false);
            var upgrade = workspace.Preview(CardFile.Read(source));
            Check(Review(upgrade, "确认更新", requireScroll: true), "approve update");
            workspace.Install(upgrade);
            disk.Save(workspace.Settings);

            var reopened = new Workspace(disk.Load());
            Check(reopened.Find(id) is { Page: 1, Enabled: false }, "upgrade preserves placement and switch");
            var same = reopened.Preview(CardFile.Read(source));
            Check(same.Installed && !Review(same, null), "installed card can only close");
            var folder = Directory.CreateDirectory("build/windows/contracts");
            var export = Path.Combine(folder.FullName, "Counterpart.notchmodule");
            File.WriteAllBytes(export, CardFile.Encode(reopened.Cards[id]));
            Check(CardFile.Read(export).Items.SequenceEqual(update.Items), "export preserves raw content");
            Console.WriteLine("PASS WPF shared card review, approval, update and portable export");
        }
        finally { temporary.Delete(true); }
    }

    private static bool Review(Workspace.Review review, string? action,
        Action<FrameworkElement, string>? snapshot = null, bool requireScroll = false)
    {
        var window = new CardReviewWindow(review, pages: 2, currentPage: 1);
        Exception? error = null;
        bool visited = false;
        window.Dispatcher.InvokeAsync(() =>
        {
            try
            {
                window.UpdateLayout();
                var body = (FrameworkElement)window.Content;
                var page = Program.Control<ComboBox>(window, "ImportPage");
                if (review.Previous == null)
                {
                    Check(page is { Items.Count: 2, SelectedIndex: 1 } && window.Page == 1, "initial card follows current page");
                    page!.SelectedIndex = 0;
                    Check(window.Page == 0, "selected page");
                }
                else Check(page == null, "card update keeps page");
                var labels = Labels(body).ToList();
                Check(labels.Contains(review.Card.Title) && labels.Any(s => s.Contains(review.Card.Author)),
                    "title and author");
                Check(labels.Any(s => s.Contains($"第 {review.Card.Version} 版")), "version");
                foreach (var row in review.Card.Items)
                    Check(labels.Contains(row.Title) && labels.Contains(row.Value), "full " + row.Kind);
                var scroll = (ScrollViewer)window.FindName("ReviewContent");
                if (requireScroll) Check(scroll.ScrollableHeight > 0, "large preview scrolls");
                var confirm = window.FindName("ConfirmCard") as Button;
                var dismiss = (Button)window.FindName("DismissCard");
                Check(dismiss.IsCancel && (confirm == null) == review.Installed, "explicit approval only");
                if (action != null) Check(confirm is { IsDefault: false } && Equals(confirm.Content, action), action);
                snapshot?.Invoke(body, "card-preview.png");
                visited = true;
                (action == null ? dismiss : confirm!).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            }
            catch (Exception ex) { error = ex; }
            finally { if (window.IsVisible) window.Close(); }
        }, DispatcherPriority.Background);
        var result = window.ShowDialog();
        if (error != null) throw new InvalidOperationException("Card review failed", error);
        Check(visited, "review opened");
        return result == true;
    }

    private static IEnumerable<string> Labels(DependencyObject root)
    {
        if (root is TextBlock text) yield return text.Text;
        foreach (var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
            foreach (var label in Labels(child)) yield return label;
    }

    private static void Check(bool result, string description)
    {
        if (!result) throw new InvalidOperationException("Shared card check failed: " + description);
    }
}
