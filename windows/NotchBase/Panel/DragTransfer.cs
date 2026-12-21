using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private long lastDrag;

    private string? Route(DragEventArgs e)
    {
        if (outgoing || host.Busy || !e.AllowedEffects.HasFlag(DragDropEffects.Copy)) return null;
        // A shell object can also advertise its display name. Always prefer the file representation.
        bool files = e.Data.GetDataPresent(DataFormats.FileDrop);
        return Session.Target(files, !files && e.Data.GetDataPresent(DataFormats.UnicodeText));
    }

    private void DragUpdate(object sender, DragEventArgs e)
    {
        e.Handled = true;
        e.Effects = DragDropEffects.None;
        try
        {
            var id = Route(e);
            if (id == null || recipient != null && recipient != id) return;
            lastDrag = Native.Now;
            leaveDragAt = 0;
            if (recipient == null) PreviewTransfer(id);
            e.Effects = DragDropEffects.Copy;
        }
        catch (Exception ex) when (ex is ExternalException or InvalidOperationException) { Disarm(); }
    }

    private void Accept(object sender, DragEventArgs e)
    {
        e.Handled = true;
        e.Effects = DragDropEffects.None;
        bool received = false;
        bool pathUnavailable = false;
        var id = recipient;
        try
        {
            if (id == null) return;
            pathUnavailable = id == Workspace.Files && e.AllowedEffects.HasFlag(DragDropEffects.Copy);
            if (id != Route(e)) return;
            if (id == Workspace.Files)
            {
                var list = DropFiles.Read(e.Data);
                pathUnavailable = false;
                Shelf.AddFiles(list);
            }
            else if (id == Workspace.Text && e.Data.GetData(DataFormats.UnicodeText) is string text)
                Shelf.PutText(text);
            else return;
            pages[id] = 0;
            e.Effects = DragDropEffects.Copy;
            received = true;
        }
        catch (Exception ex) when (ex is InvalidDataException or IOException or ExternalException or UnauthorizedAccessException or
                                      ArgumentException or InvalidOperationException or NotSupportedException)
        {
            if (!pathUnavailable) host.Notify(ex.Message);
        }
        finally
        {
            if (received && !Session.Expanded) WaitOutside();
            if (pathUnavailable && !Session.Expanded)
                Session.Open(Model.Find(Workspace.Files)?.Page, Native.Now, 2600);
            Disarm();
            if (pathUnavailable)
            {
                Feedback("读取失败，请重选");
                host.Notify("无法读取完整路径。请在「文件中转」点「选择文件」或「＋」重新选择。");
            }
            else if (received && Session.Expanded) Feedback("已暂存");
        }
    }

    internal void PreviewTransfer(string id)
    {
        recipient = id;
        Refresh();
    }

    internal void Disarm()
    {
        recipient = null;
        armed = false;
        leaveDragAt = 0;
        hoverAt = null;
        if (Session.Expanded) Session.ProtectResize(Native.Now);
        Refresh();
    }

    private FrameworkElement DropPrompt()
    {
        var files = recipient == Workspace.Files;
        var prompt = Line(Stack(Caption(files ? "松开，暂存文件" : "松开，暂存文字", 15, Ink, true),
                Caption(files ? "文件中转  ·  原件保留在原处" : "文字暂存  ·  保留换行和缩进", 12, Soft).Gap(0, 3)),
            Glyph(files ? "\uE896" : "\uE8C8", 25, Accent).Gap(6, 0, 14));
        prompt.VerticalAlignment = VerticalAlignment.Center;
        var frame = Block(Faint, 12, prompt);
        frame.BorderBrush = Paint(0x235D53);
        frame.BorderThickness = new Thickness(1);
        frame.Padding = new Thickness(12, 10, 12, 10);
        var outer = new Border { Padding = new Thickness(10), MinHeight = 80, Child = frame };
        return outer;
    }

    private void DragHandle(Button sourceButton, Func<string[]> snapshot)
    {
        Point? origin = null;
        sourceButton.PreviewMouseLeftButtonDown += (_, e) => origin = e.GetPosition(sourceButton);
        sourceButton.PreviewMouseLeftButtonUp += (_, _) => origin = null;
        sourceButton.LostMouseCapture += (_, _) => origin = null;
        sourceButton.PreviewMouseMove += (_, e) =>
        {
            if (origin is not { } start || e.LeftButton != MouseButtonState.Pressed || outgoing) return;
            Point cursor = e.GetPosition(sourceButton);
            if (Math.Abs(cursor.X - start.X) < SystemParameters.MinimumHorizontalDragDistance &&
                Math.Abs(cursor.Y - start.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            origin = null;
            e.Handled = true;
            sourceButton.ReleaseMouseCapture();
            var files = snapshot();
            if (files.Length == 0) return;
            var ambiguous = files.FirstOrDefault(Shelf.NeedsReselection);
            if (ambiguous != null)
            {
                host.Alert($"旧版保存的路径可能不完整。请重新选择或拖入「{FileName(ambiguous)}」的原件，再移出多余的记录。");
                return;
            }
            var missing = files.FirstOrDefault(p => !File.Exists(p) && !Directory.Exists(p));
            if (missing != null) { host.Alert($"找不到「{FileName(missing)}」。请检查原件位置。"); return; }
            outgoing = true;
            try
            {
                host.Guard(() =>
                {
                    var transfer = new DataObject();
                    transfer.SetData(DataFormats.FileDrop, files, false);
                    var effect = DragDrop.DoDragDrop(sourceButton, transfer, DragDropEffects.Copy);
                    Shelf.EndDrag(files, effect.HasFlag(DragDropEffects.Copy));
                });
            }
            finally
            {
                outgoing = false;
                Session.ProtectResize(Native.Now);
                Refresh();
            }
        };
    }
}
