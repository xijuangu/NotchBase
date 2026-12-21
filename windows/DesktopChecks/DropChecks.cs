using System;
using System.IO;
using System.Linq;
using System.Windows;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class DropChecks
{
    internal static void Run()
    {
        string[] valid = [@"C:\文件 🗂".PadRight(260, 'a'), @"C:\第二份".PadRight(301, 'b')];
        var data = new DataObject(DataFormats.FileDrop, valid);
        Require(DropFiles.Read(data).SequenceEqual(valid), "native paths keep all UTF-16 units");
        Reject(() => DropFiles.Read(data, 1), "a card import needs one file");
        Reject(() => DropFiles.ReadList((_, _) => 0), "empty drop");
        Reject(() => DropFiles.ReadList((_, _) => uint.MaxValue), "invalid count");
        Reject(() => DropFiles.ReadList((i, _) => i == uint.MaxValue ? 1u : 32768u), "path length limit");
        Reject(() => Read(valid, shorten: true), "second path truncated after measuring");
        Reject(() => Read(valid, terminate: false), "missing final terminator");
        Reject(() => Read([valid[0], ""]), "unreadable second path");
        Reject(() => Read([valid[0], "relative.txt"]), "relative second path");
        Reject(() => Read([valid[0], "C:\\file\0suffix"]), "embedded null");
        Reject(() => Read([valid[0], "C:\\file\uD800"]), "incomplete surrogate");
        Reject(() => Read(Enumerable.Repeat(valid[1].PadRight(32767, 'x'), 129).ToArray()), "total drop limit");
    }

    private static string[] Read(string[] paths, bool shorten = false, bool terminate = true) =>
        DropFiles.ReadList((index, buffer) =>
        {
            if (index == uint.MaxValue) return (uint)paths.Length;
            var path = paths[index];
            if (buffer == null) return (uint)path.Length;
            path.CopyTo(buffer);
            if (index == 0 || terminate) buffer[path.Length] = '\0';
            return (uint)(index == 1 && shorten ? path.Length - 1 : path.Length);
        });

    private static void Reject(Action work, string scenario)
    {
        try { work(); }
        catch (InvalidDataException) { Console.WriteLine("PASS rejected " + scenario); return; }
        throw new InvalidOperationException("Accepted " + scenario);
    }
}
