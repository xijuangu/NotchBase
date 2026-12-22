using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;

namespace NotchBase.Desktop;

// Settings always imports exactly one module package, regardless of card receivers.
internal static class DropFiles
{
    internal static string Read(IDataObject source)
    {
        try { return ModulePath(NativeDropFiles.Read(source, 1)[0]); }
        catch (Exception e) when (e is ExternalException or InvalidOperationException or ArgumentException
                                      or IOException or NotSupportedException or UnauthorizedAccessException)
        {
            throw new InvalidDataException(ModuleFiles.Help, e);
        }
    }

    internal static string ReadPath(Func<uint, char[]?, uint> query) =>
        ModulePath(NativeDropFiles.Read(query, 1)[0]);

    private static string ModulePath(string path) =>
        ModuleFiles.Accepts(path) ? path : throw new InvalidDataException(ModuleFiles.Help);
}
