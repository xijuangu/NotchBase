using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static NotchBase.InputChecks.Program;

namespace NotchBase.InputChecks;

// Native input keeps the real pointer observer active during every press.
internal static class IslandChecks
{
    public static void Run(Pointer pointer, string exe, string profile)
    {
        var settings = Path.Combine(profile, "settings.json");
        Directory.CreateDirectory(profile);
        using (var input = new StreamWriter(new FileStream(settings, FileMode.CreateNew, FileAccess.Write)))
            input.Write("""{"Island":true,"IslandOpacity":60,"Hover":true,"OpenDelay":180,"CloseDelay":250}""");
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

            // 60% is the midpoint of the 20–100 slider. Drag the real thumb
            // past the left edge to reach its minimum at any desktop scale.
            Click("设置");
            Click("面板与交互");
            var thumb = FindControl(host.Id, "常驻灵动岛不透明度");
            pointer.Press(thumb);
            try
            {
                pointer.Slide(thumb, new Point(thumb.X - 200, thumb.Y));
                FindControl(host.Id, "20%");
                Require(SavedOpacity() == 60, "opacity previews during the drag without writing settings");
            }
            finally { pointer.Release(); }
            Require(SpinWait.SpinUntil(() => SavedOpacity() == 20, 3000),
                "opacity is committed on mouse release");

            int SavedOpacity()
            {
                using var doc = ReadSettings(settings);
                return doc.RootElement.GetProperty("IslandOpacity").GetInt32();
            }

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

    internal static bool Hit(Point point, int process)
    {
        GetWindowThreadProcessId(WindowFromPoint(point), out var id);
        return id == process;
    }

    [DllImport("user32.dll")] internal static extern nint WindowFromPoint(Point point);
    [DllImport("user32.dll")] internal static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out uint process);
}
