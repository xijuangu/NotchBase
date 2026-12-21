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
    private const string Unavailable = "请拖入一份完整的 .notchmodule 文件。";

    internal static string Read(IDataObject source)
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
                return ReadPath((index, buffer) => DragQueryFileW(medium.unionmember, index, buffer,
                    (uint)(buffer?.Length ?? 0)));
            }
            finally { ReleaseStgMedium(ref medium); }
        }
        catch (Exception e) when (e is ExternalException or InvalidOperationException or ArgumentException
                                      or IOException or NotSupportedException or UnauthorizedAccessException)
        {
            throw new InvalidDataException(Unavailable, e);
        }
    }

    internal static string ReadPath(Func<uint, char[]?, uint> query)
    {
        if (query(uint.MaxValue, null) != 1) throw new InvalidDataException(Unavailable);
        uint length = query(0, null);
        if (length is 0 or >= 32768) throw new InvalidDataException(Unavailable);
        var buffer = new char[length + 1];
        buffer[^1] = '\uFFFF';
        if (query(0, buffer) != length || buffer[^1] != '\0')
            throw new InvalidDataException(Unavailable);
        string path = new(buffer, 0, (int)length);
        if (!CardFile.IsCardPath(path)) throw new InvalidDataException(Unavailable);
        return path;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint DragQueryFileW(nint drop, uint index, [Out] char[]? buffer, uint capacity);

    [DllImport("ole32.dll")]
    private static extern void ReleaseStgMedium(ref Com.STGMEDIUM medium);
}
