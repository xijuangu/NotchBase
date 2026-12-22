using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static NotchBase.InputChecks.Program;

namespace NotchBase.InputChecks;

// A separate input window to exercise real title-bar, CF_HDROP and plain text drags.
internal sealed class CardSource : IDisposable
{
    private sealed class SourceForm : Form
    {
        public readonly TaskCompletionSource TitlePressed = new(TaskCreationOptions.RunContinuationsAsynchronously);

        protected override void WndProc(ref Message message)
        {
            // WM_NCLBUTTONDOWN with HTCAPTION. Windows enters a modal move loop in the base call.
            if (message.Msg == 0x00A1 && message.WParam == 2) TitlePressed.TrySetResult();
            base.WndProc(ref message);
        }
    }

    private readonly DirectoryInfo folder = Directory.CreateTempSubdirectory("nb-import-");
    private readonly TaskCompletionSource<Form> ready = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource moving = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource pressed = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<DragDropEffects> dropped = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Thread ui;
    // A cold WinForms desktop can take longer than an actual drag. Only allow
    // extra startup time for this helper, never for the target application.
    private Form Window => ready.Task.WaitAsync(TimeSpan.FromSeconds(30)).GetAwaiter().GetResult();
    public Point Position => (Point)Window.Invoke(() => Window.PointToScreen(new Point(60, 26)));

    public CardSource(string? plugin = null, string? text = null)
    {
        string? path = null;
        if (plugin == null && text == null)
        {
            var samples = Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!, "Examples", "SharedCards");
            const string extension = ".notchmodule";
            string prefix = Path.Combine(folder.FullName, "同名卡片 ").PadRight(260 - extension.Length, 'a') + extension;
            path = prefix + "-原件" + extension;
            File.Copy(Path.Combine(samples, "Markdown.notchmodule"), prefix);
            File.Copy(Path.Combine(samples, "WorldClock.notchmodule"), path);
        }
        else if (plugin != null)
        {
            path = Path.Combine(folder.FullName, "随手 计数.notchplugin");
            File.Copy(plugin, path);
        }
        var startup = Stopwatch.StartNew();
        ui = new Thread(() =>
        {
            try
            {
                var area = Screen.PrimaryScreen!.WorkingArea;
                using var form = new SourceForm
                {
                    Text = "Card", FormBorderStyle = FormBorderStyle.FixedSingle, ControlBox = false,
                    TopMost = true, ShowInTaskbar = false, StartPosition = FormStartPosition.Manual,
                    ClientSize = new Size(128, 58), Location = new Point(area.Left + 10, area.Bottom - 125)
                };
                form.Shown += (_, _) =>
                {
                    Console.WriteLine($"Drag source ready in {startup.Elapsed.TotalSeconds:F2} s");
                    ready.TrySetResult(form);
                };
                form.ResizeBegin += (_, _) => moving.TrySetResult();
                form.MouseDown += (_, _) =>
                {
                    var data = text == null ? new DataObject(DataFormats.FileDrop, new[] { path! }) :
                        new DataObject(DataFormats.UnicodeText, text);
                    pressed.TrySetResult();
                    dropped.TrySetResult(form.DoDragDrop(data, DragDropEffects.Copy | DragDropEffects.Move));
                };
                Application.Run(form);
            }
            catch (Exception e) { ready.TrySetException(e); dropped.TrySetException(e); }
        }) { IsBackground = true };
        ui.SetApartmentState(ApartmentState.STA);
        ui.Start();
    }

    private nint ActivateSource()
    {
        var form = Window;
        return (nint)form.Invoke(() =>
        {
            form.BringToFront();
            form.Activate();
            return form.Handle;
        });
    }

    public void MoveWindow(Pointer pointer, nint panel)
    {
        var handle = ActivateSource();
        var titlePressed = ((SourceForm)Window).TitlePressed.Task;
        var title = (Point)Window.Invoke(() =>
        {
            var client = Window.PointToScreen(Point.Empty);
            return new Point(client.X + 60, (Window.Top + client.Y) / 2);
        });
        Require(SpinWait.SpinUntil(() => IslandChecks.WindowFromPoint(title) == handle, 2000),
            "drag title bar can receive input");
        pointer.Press(title);
        try
        {
            Require(titlePressed.Wait(2000), "title bar received the press");
            pointer.Slide(title, pointer.Top);
            Require(moving.Task.Wait(2000), "Windows entered its native move loop");
            Thread.Sleep(700);
            Require(!IslandChecks.IsWindowVisible(panel), "moving a window to the top keeps the panel hidden");
            pointer.Slide(pointer.Top, title);
        }
        finally { pointer.Release(); }
    }

    public void DropOn(Pointer pointer, Point destination, nint hiddenPanel = 0, int expandedHost = 0)
    {
        // The host can still be activating its settings window after the second launch.
        // Start a real drag only after the source has received the mouse press.
        var handle = ActivateSource();
        var source = Position;
        Require(SpinWait.SpinUntil(() => IslandChecks.WindowFromPoint(source) == handle, 2000),
            "drag source can receive input");
        pointer.Press(source);
        try
        {
            Require(pressed.Task.Wait(2000), "drag source received the press");
            if (hiddenPanel != 0)
            {
                pointer.Slide(source, pointer.Top);
                Thread.Sleep(700);
                Require(!IslandChecks.IsWindowVisible(hiddenPanel), "holding a file at the edge leaves the panel hidden");
                source = pointer.Top;
            }
            if (expandedHost != 0)
            {
                Thread.Sleep(700);
                Require(IslandChecks.Hit(destination, expandedHost), "holding a drag keeps the receiving card open");
            }
            pointer.Slide(source, destination);
            Thread.Sleep(200);
        }
        finally { pointer.Release(); }
        Require(dropped.Task.WaitAsync(TimeSpan.FromSeconds(8)).GetAwaiter().GetResult() == DragDropEffects.Copy,
            "the host accepted a copy from another process");
    }

    public void Dispose()
    {
        if (ready.Task.IsCompletedSuccessfully) Window.BeginInvoke((Action)Window.Close);
        ui.Join(3000);
        folder.Delete(true);
    }
}
