using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.Core;
using NotchBase.SDK;
using Com = System.Runtime.InteropServices.ComTypes;

namespace NotchBase.Desktop;

// Shared with the standalone preview. A receiver is valid only for the card
// and activation that created it, including after a delayed data transfer.
internal static class ModuleDrop
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);

    internal static void Attach(Border card, Func<INotchModule?> current, Action<string> feedback)
    {
        var normal = card.Background;
        var highlight = new SolidColorBrush(Color.FromRgb(25, 48, 45));
        highlight.Freeze();
        card.AllowDrop = true;
        card.PreviewDragEnter += Drag;
        card.PreviewDragOver += Drag;
        card.PreviewDragLeave += Drag;
        card.PreviewDrop += Drag;

        INotchModule? Target() => card.IsLoaded && card.IsVisible && card.IsEnabled && card.IsHitTestVisible
            ? current() : null;

        void Drag(object sender, DragEventArgs e)
        {
            e.Handled = true;
            e.Effects = DragDropEffects.None;
            bool drop = e.RoutedEvent == DragDrop.PreviewDropEvent;
            bool leave = e.RoutedEvent == DragDrop.PreviewDragLeaveEvent;
            if (leave || drop) card.Background = normal;
            if (leave || Target() is not { } module) return;
            bool accepted = false;
            try
            {
                if (e.AllowedEffects.HasFlag(DragDropEffects.Copy) && Format(module, e.Data) is { } format &&
                    ReferenceEquals(module, Target()))
                    accepted = !drop || Deliver(module, e.Data, format);
            }
            catch (Exception) { /* A broken source or receiver cancels only this drop. */ }
            if (accepted) e.Effects = DragDropEffects.Copy;
            if (!drop) card.Background = accepted ? highlight : normal;
            else if (ReferenceEquals(module, Target())) feedback(accepted ? "已接收" : "未接收");
        }

        bool Deliver(INotchModule module, IDataObject data, string format)
        {
            if (format == DataFormats.FileDrop)
            {
                var paths = LocalPaths.DroppedFiles(NativeDropFiles.Read(data, LocalPaths.MaxDropItems));
                return ReferenceEquals(module, Target()) && ((IFileDropReceiver)module).ReceiveFiles(paths);
            }
            const int maxBytes = 64 * 1024;
            if (data.GetData(format, false) is not string text || text.Length > maxBytes ||
                string.IsNullOrWhiteSpace(text) || StrictUtf8.GetByteCount(text) > maxBytes) return false;
            foreach (char ch in text)
                if (char.IsControl(ch) && ch is not ('\r' or '\n' or '\t')) return false;
            return ReferenceEquals(module, Target()) && ((ITextDropReceiver)module).ReceiveText(text);
        }
    }

    private static string? Format(INotchModule module, IDataObject data)
    {
        // A file source may also advertise its names as text. Never retry a rejected file as text.
        if (data.GetDataPresent(DataFormats.FileDrop, false))
            return module is IFileDropReceiver ? DataFormats.FileDrop : null;
        if (module is not ITextDropReceiver) return null;
        if (data.GetDataPresent(DataFormats.UnicodeText, false)) return DataFormats.UnicodeText;
        return data.GetDataPresent(DataFormats.Text, false) ? DataFormats.Text : null;
    }
}

/// Read the source's CF_HDROP only on drop. WPF's string[] can end at MAX_PATH,
/// even if that prefix happens to name a different, existing file.
internal static class NativeDropFiles
{
    internal static string[] Read(IDataObject source, int limit)
    {
        if (source is not Com.IDataObject data) throw new InvalidDataException();
        var format = new Com.FORMATETC
        {
            cfFormat = 15, dwAspect = Com.DVASPECT.DVASPECT_CONTENT, lindex = -1,
            tymed = Com.TYMED.TYMED_HGLOBAL
        };
        if (data.QueryGetData(ref format) != 0) throw new InvalidDataException();
        data.GetData(ref format, out var medium);
        try
        {
            if (medium.tymed != Com.TYMED.TYMED_HGLOBAL || medium.unionmember == 0)
                throw new InvalidDataException();
            return Read((index, buffer) => DragQueryFileW(medium.unionmember, index, buffer,
                (uint)(buffer?.Length ?? 0)), limit);
        }
        finally { ReleaseStgMedium(ref medium); }
    }

    internal static string[] Read(Func<uint, char[]?, uint> query, int limit)
    {
        uint count = query(uint.MaxValue, null);
        if (count == 0 || count > limit) throw new InvalidDataException();
        var paths = new string[count];
        for (uint index = 0; index < count; index++)
        {
            uint length = query(index, null);
            if (length is 0 or >= 32768) throw new InvalidDataException();
            var buffer = new char[length + 1];
            buffer[^1] = '\uFFFF';
            if (query(index, buffer) != length || buffer[^1] != '\0')
                throw new InvalidDataException();
            paths[index] = new string(buffer, 0, (int)length);
        }
        return paths;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint DragQueryFileW(nint drop, uint index, [Out] char[]? buffer, uint capacity);

    [DllImport("ole32.dll")]
    private static extern void ReleaseStgMedium(ref Com.STGMEDIUM medium);
}
