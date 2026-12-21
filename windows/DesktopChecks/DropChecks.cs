using System;
using System.IO;
using System.Windows;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class DropChecks
{
    internal static void Run()
    {
        const string suffix = ".notchmodule";
        // Both candidates fit the per-component limit, even though the second
        // path extends a complete .notchmodule name at the old MAX_PATH boundary.
        string prefix = (@"C:\文件 🗂\" + new string('a', 120) + @"\卡片").PadRight(260 - suffix.Length, 'b') + suffix;
        string full = prefix + "-另一份.NOTCHMODULE";
        string plugin = prefix + "-独立模块.NOTCHPLUGIN";
        foreach (var path in new[] { prefix, full, plugin })
        {
            var data = new DataObject(DataFormats.FileDrop, new[] { path });
            Require(DropFiles.Read(data) == path, "native module path keeps all UTF-16 units");
        }
        Reject(() => DropFiles.Read(new DataObject(DataFormats.FileDrop, new[] { prefix, full })), "multiple cards");
        Reject(() => DropFiles.Read(new DataObject(DataFormats.FileDrop, new[] { prefix, plugin })), "mixed card and plugin");
        Reject(() => Read(plugin, prefix), "plugin truncated to a different valid card");
        Reject(() => DropFiles.ReadPath((_, _) => 0), "empty drop");
        Reject(() => DropFiles.ReadPath((_, _) => uint.MaxValue), "invalid count");
        Reject(() => DropFiles.ReadPath((i, _) => i == uint.MaxValue ? 1u : 32768u), "path length limit");
        Reject(() => Read(full, prefix), "truncation to a different valid card");
        Reject(() => Read(full, full, terminate: false), "missing final terminator");
        foreach (var invalid in new[] { "", "relative.notchmodule", @"C:\普通文件.txt", "C:\\file\0suffix.notchmodule",
                     "C:\\file\uD800.notchmodule" })
            Reject(() => Read(invalid, invalid), "invalid card path");
    }

    private static string Read(string path, string received, bool terminate = true) =>
        DropFiles.ReadPath((index, buffer) =>
        {
            if (index == uint.MaxValue) return 1;
            if (buffer == null) return (uint)path.Length;
            received.CopyTo(buffer);
            if (terminate) buffer[received.Length] = '\0';
            return (uint)received.Length;
        });

    private static void Reject(Action work, string scenario)
    {
        try { work(); }
        catch (InvalidDataException) { Console.WriteLine("PASS rejected " + scenario); return; }
        throw new InvalidOperationException("Accepted " + scenario);
    }
}
