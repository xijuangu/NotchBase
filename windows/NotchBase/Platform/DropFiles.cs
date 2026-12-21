using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using Com = System.Runtime.InteropServices.ComTypes;
using NotchBase.Core;

namespace NotchBase.Desktop;

/// Read the source's CF_HDROP only on drop. WPF's string[] can end at MAX_PATH,
/// even if that prefix happens to name a different, existing file.
internal static class DropFiles
{
    private const int MaxItems = 16384;
    private const string Unavailable = "无法读取完整路径。请点「＋」选择文件或文件夹。";

    internal static string[] Read(IDataObject source, int maxItems = MaxItems)
    {
        if (source is not Com.IDataObject data) throw new InvalidDataException(Unavailable);
        var format = new Com.FORMATETC
        {
            cfFormat = 15, dwAspect = Com.DVASPECT.DVASPECT_CONTENT, lindex = -1,
            tymed = Com.TYMED.TYMED_HGLOBAL
        };
        try
        {
            if (data.QueryGetData(ref format) != 0) throw new InvalidDataException(Unavailable);
            data.GetData(ref format, out var medium);
            try
            {
                if (medium.tymed != Com.TYMED.TYMED_HGLOBAL || medium.unionmember == 0)
                    throw new InvalidDataException(Unavailable);
                return ReadList((index, buffer) => DragQueryFileW(medium.unionmember, index, buffer,
                    (uint)(buffer?.Length ?? 0)), maxItems);
            }
            finally { ReleaseStgMedium(ref medium); }
        }
        catch (Exception e) when (e is ExternalException or InvalidOperationException or ArgumentException
                                      or IOException or NotSupportedException or UnauthorizedAccessException)
        {
            throw new InvalidDataException(Unavailable, e);
        }
    }

    internal static string[] ReadList(Func<uint, char[]?, uint> query, int maxItems = MaxItems)
    {
        uint count = query(uint.MaxValue, null);
        if (count == 0 || count > maxItems) throw new InvalidDataException(Unavailable);
        var paths = new string[count];
        long remaining = 4 * 1024 * 1024; // UTF-16 units across the entire selection
        for (uint i = 0; i < count; i++)
        {
            uint length = query(i, null);
            if (length is 0 or >= 32768 || (remaining -= length) < 0)
                throw new InvalidDataException(Unavailable);
            var buffer = new char[length + 1];
            buffer[^1] = '\uFFFF';
            if (query(i, buffer) != length || buffer[^1] != '\0')
                throw new InvalidDataException(Unavailable);
            string path = new(buffer, 0, (int)length);
            if (!Shelves.ValidPath(path)) throw new InvalidDataException(Unavailable);
            paths[i] = path;
        }
        return paths;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint DragQueryFileW(nint drop, uint index, [Out] char[]? buffer, uint capacity);

    [DllImport("ole32.dll")]
    private static extern void ReleaseStgMedium(ref Com.STGMEDIUM medium);
}
