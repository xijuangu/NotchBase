using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static NotchBase.DragChecks.Program;

namespace NotchBase.DragChecks;

// Run on the same disposable interactive desktop as the external OLE fixture.
// A direct Button.Click never exercises the edge observer while a button is held.
internal static class IslandChecks
{
    // Sample just the glyph and heading on the disposable runner, to the left of
    // the drag cursor. Compare to the same window's pixels; no screenshots leave memory.
    internal static int[] PromptPixels(Point top)
    {
        using var image = new Bitmap(120, 40);
        using (var g = Graphics.FromImage(image))
            g.CopyFromScreen(top.X - 178, top.Y + 19, 0, 0, image.Size);
        var pixels = new int[image.Width * image.Height / 4];
        for (int y = 0, i = 0; y < image.Height; y += 2)
            for (int x = 0; x < image.Width; x += 2)
                pixels[i++] = image.GetPixel(x, y).ToArgb();
        return pixels;
    }

    internal static bool ObserveReopen(Pointer pointer, int[] prompt)
    {
        var top = pointer.Top;
        bool distinct = !PromptPixels(top).AsSpan().SequenceEqual(prompt);
        pointer.Move(top);
        var watch = Stopwatch.StartNew();
        int sampled = 0, stale = 0;
        while (watch.ElapsedMilliseconds < 1000)
        {
            if (PromptPixels(top).AsSpan().SequenceEqual(prompt)) stale++;
            sampled++;
            Thread.Sleep(6);
        }
        Console.WriteLine($"REOPEN: {sampled} samples, {stale} prompt matches, distinct from background: {distinct}");
        return distinct && sampled >= 8 && stale == 0;
    }

    public static void Run(Pointer pointer, string exe, string profile)
    {
        var settings = Path.Combine(profile, "settings.json");
        Directory.CreateDirectory(profile);
        using (var input = new StreamWriter(new FileStream(settings, FileMode.CreateNew, FileAccess.Write)))
            input.Write("""{"Island":true,"Hover":true,"OpenDelay":180,"CloseDelay":250}""");
        using var host = new Process { StartInfo = new ProcessStartInfo(exe, "--startup") { UseShellExecute = false } };
        bool started = false;
        try
        {
            var top = pointer.Top;
            var area = Screen.PrimaryScreen!.WorkingArea;
            var away = new Point(area.Left + 24, area.Top + area.Height / 2);
            pointer.Move(away);
            started = host.Start();
            Require(started && host.WaitForInputIdle(15000) && !host.HasExited, "resident island started");
            Thread.Sleep(600);
            var compact = FindControl(host.Id, "展开 NotchBase");
            Require(Hit(compact, host.Id), "compact island can receive input");

            CoverScreen(pointer, away, compact, host.Id);
            bool returned = SpinWait.SpinUntil(() => Hit(compact, host.Id), 2500);
            Console.WriteLine("Island returned on the same monitor after fullscreen: " + returned);

            pointer.Move(top);
            Thread.Sleep(1000);
            Click("第 2 页");
            Click("开始");
            FindControl(host.Id, "暂停");
            foreach (int hold in new[] { 25, 65, 165 })
            {
                pointer.Move(away);
                Thread.Sleep(1050);
                var timer = FindControl(host.Id, "查看专注计时");
                pointer.Press(timer, 35);
                try { Thread.Sleep(hold); }
                finally { pointer.Release(); }
                Thread.Sleep(500);
                FindControl(host.Id, "暂停");
                Console.WriteLine($"PASS compact timer press ({hold} ms) opened the timer page");
            }
            Require(returned, "fullscreen exit restored the island without hovering or switching monitors");

            void Click(string label)
            {
                pointer.Press(FindControl(host.Id, label));
                pointer.Release();
                Thread.Sleep(400);
            }
        }
        finally
        {
            pointer.Release();
            if (started && !host.HasExited)
            {
                host.Kill();
                host.WaitForExit(5000);
            }
            File.Delete(settings);
        }
    }

    private static void CoverScreen(Pointer pointer, Point away, Point compact, int host)
    {
        var ready = new TaskCompletionSource<(Form Window, nint Handle)>(TaskCreationOptions.RunContinuationsAsynchronously);
        var ui = new Thread(() =>
        {
            try
            {
                using var cover = new Form
                {
                    Text = "Fullscreen fixture", FormBorderStyle = FormBorderStyle.None,
                    StartPosition = FormStartPosition.Manual, Bounds = Screen.PrimaryScreen!.Bounds
                };
                cover.Shown += (_, _) => ready.SetResult((cover, cover.Handle));
                Application.Run(cover);
            }
            catch (Exception e) { ready.TrySetException(e); }
        }) { IsBackground = true };
        ui.SetApartmentState(ApartmentState.STA);
        ui.Start();
        var (form, handle) = ready.Task.WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult();
        try
        {
            pointer.Press(away);
            pointer.Release();
            Require(SpinWait.SpinUntil(() => GetForegroundWindow() == handle, 2000),
                "borderless window is in the foreground");
            Require(SpinWait.SpinUntil(() => !Hit(compact, host), 2500), "fullscreen hides the island");
        }
        finally
        {
            form.BeginInvoke((Action)form.Close);
            Require(ui.Join(3000), "fullscreen fixture closed");
        }
    }

    private static bool Hit(Point point, int process)
    {
        GetWindowThreadProcessId(WindowFromPoint(point), out var id);
        return id == process;
    }

    [DllImport("user32.dll")] private static extern nint WindowFromPoint(Point point);
    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out uint process);
}
