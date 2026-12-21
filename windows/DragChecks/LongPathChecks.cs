using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Windows;
using Com = System.Runtime.InteropServices.ComTypes;
using static NotchBase.DragChecks.Program;

namespace NotchBase.DragChecks;

/// A WinForms sender, the published app across two launches, and an independent HDROP receiver.
internal static class LongPathChecks
{
    internal static void Run(Pointer pointer, string exe, string profile)
    {
        using var temp = new TempFiles();
        Directory.CreateDirectory(profile);
        var settings = Path.Combine(profile, "settings.json");
        var shelf = Path.Combine(profile, "file-shelf.json");
        var hashes = temp.Files.Select(Fingerprint).ToArray();
        using var fixture = new DropFixture(temp.Files, "", useForms: true);
        var source = fixture.Location.WaitAsync(TimeSpan.FromSeconds(10)).GetAwaiter().GetResult();
        var target = pointer.Top;
        try
        {
            // An old 260-unit name is ambiguous even when that prefix exists. Check
            // the actual row and the batch affordance with folder details turned off.
            File.WriteAllText(settings, """{"ConsumeFiles":true,"FileFolders":false}""");
            var old = JsonSerializer.SerializeToUtf8Bytes(new[] { temp.Prefix, temp.Files[1] });
            File.WriteAllBytes(shelf, old);
            foreach (bool batch in new[] { false, true })
            {
                pointer.Move(source);
                RunApp(app =>
                {
                    pointer.Move(target);
                    Thread.Sleep(950);
                    var name = Path.GetFileName(temp.Prefix);
                    var row = FindControl(app.Id, $"旧版路径，请重新选择原件 · {name}", "FileShelfItem-0");
                    var start = batch ? FindControl(app.Id, "按住这里拖出全部文件") : row;
                    pointer.Slide(target, start);
                    pointer.Press(start);
                    try { pointer.Slide(start, source); }
                    finally { pointer.Release(); }
                    FindControl(app.Id, $"旧版保存的路径可能不完整。请重新选择或拖入「{name}」的原件，再移出多余的记录。");
                    Require(!fixture.Received.IsCompleted && File.ReadAllBytes(shelf).SequenceEqual(old),
                        $"old prefix blocked before any transfer ({(batch ? "batch" : "row")})");
                });
            }
            File.Delete(shelf);
            File.WriteAllText(settings, """{"ConsumeFiles":true}""");
            pointer.Move(source);
            RunApp(app =>
            {
                DragIn(pointer, fixture, source, target, "WinForms long paths", fixture.FilesSent);
                var paths = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(shelf))!;
                Console.WriteLine("Stored path lengths: " + string.Join(", ", paths.Select(p => p.Length)));
                Require(paths.SequenceEqual(temp.Files), "full batch persisted, including the 275-character original, not its existing 260-character prefix");
                pointer.Move(source);
                Thread.Sleep(800);
                var before = File.ReadAllBytes(shelf);
                DragIn(pointer, fixture, source, target, "unreadable FileDrop", fixture.UnavailableSent, DragDropEffects.None);
                FindControl(app.Id, "读取失败，请重选");
                Require(before.SequenceEqual(File.ReadAllBytes(shelf)) && !File.Exists(Path.Combine(profile, "text-shelf.json")),
                    "failure leaves the previous batch intact, no text fallback, and offers a visible retry");
            });
            pointer.Move(source);
            RunApp(app =>
            {
                pointer.Move(target);
                Thread.Sleep(950);
                var all = FindControl(app.Id, "按住这里拖出全部文件");
                pointer.Slide(target, all);
                pointer.Press(all);
                try
                {
                    pointer.Slide(all, source);
                    Thread.Sleep(250);
                }
                finally { pointer.Release(); }
                var paths = fixture.Received.WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult();
                Require(paths.SequenceEqual(temp.Files) && hashes.SequenceEqual(paths.Select(Fingerprint)),
                    "native receiver got every original path and hash after restart (259/260/261/275/300, Unicode, directory)");
                Require(SpinWait.SpinUntil(() => !File.Exists(shelf), 5000), "successful native drag consumed only the list");
                Require(File.ReadAllText(temp.Prefix) == "different content", "the 260-character namesake is intact");
            });
        }
        finally
        {
            File.Delete(settings);
            File.Delete(shelf);
            File.Delete(Path.Combine(profile, "text-shelf.json"));
        }

        void RunApp(Action<Process> test)
        {
            using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && !app.HasExited, "long path host started");
                Thread.Sleep(700);
                test(app);
            }
            finally
            {
                if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
            }
        }
    }

    private static string Fingerprint(string path) => Directory.Exists(path) ? "folder"
        : Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path)));

    private sealed class TempFiles : IDisposable
    {
        private readonly DirectoryInfo root = Directory.CreateTempSubdirectory("nb-long-");
        internal readonly string[] Files;
        internal readonly string Prefix;

        internal TempFiles()
        {
            string folder = Directory.CreateDirectory(Path.Combine(root.FullName, "合成 🗂").PadRight(205, 'a')).FullName;
            string At(int n, char c) => Path.Combine(folder, "文件 ").PadRight(n - 4, c) + ".txt";
            Prefix = At(260, 'x');
            File.WriteAllText(Prefix, "different content");
            Files = [Prefix + "-REAL-ORIGX.txt", At(259, 'b'), At(260, 'c'), At(261, 'd'), At(300, 'e'),
                     Directory.CreateDirectory(Path.Combine(folder, "目录").PadRight(275, 'f')).FullName];
            foreach (var file in Files.SkipLast(1)) File.WriteAllText(file, Path.GetFileName(file));
        }

        public void Dispose() => root.Delete(true);
    }

    // Read the outbound clipboard format directly. A fixed MAX_PATH reader here would
    // mask a good sender or falsely report a truncation in the application under test.
    internal static string[] ReadNative(IDataObject data)
    {
        var format = new Com.FORMATETC
        {
            cfFormat = 15, dwAspect = Com.DVASPECT.DVASPECT_CONTENT, lindex = -1,
            tymed = Com.TYMED.TYMED_HGLOBAL
        };
        ((Com.IDataObject)data).GetData(ref format, out var medium);
        try
        {
            var count = DragQueryFileW(medium.unionmember, uint.MaxValue, null, 0);
            if (count is 0 or > 100) throw new InvalidDataException("Unexpected item count.");
            var paths = new string[count];
            for (uint i = 0; i < count; i++)
            {
                var path = new StringBuilder(32768);
                if (DragQueryFileW(medium.unionmember, i, path, 32768) == 0) throw new InvalidDataException();
                paths[i] = path.ToString();
            }
            return paths;
        }
        finally { ReleaseStgMedium(ref medium); }
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint DragQueryFileW(nint handle, uint index, StringBuilder? path, uint capacity);

    [DllImport("ole32.dll")]
    private static extern void ReleaseStgMedium(ref Com.STGMEDIUM medium);
}
