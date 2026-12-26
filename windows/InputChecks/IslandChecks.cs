using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static NotchBase.InputChecks.Program;

namespace NotchBase.InputChecks;

// Native input keeps the real pointer observer active during every press.
internal static class IslandChecks
{
    public static void FirstLaunch(Pointer pointer, string exe, string profile)
    {
        var area = Screen.PrimaryScreen!.WorkingArea;
        var away = new Point(area.Left + 20, area.Top + area.Height / 2);
        var top = pointer.Top;
        var below = new Point(top.X, top.Y + 100);
        var settings = Path.Combine(profile, "settings.json");
        pointer.Move(away);
        // A solid green strip under the black surface makes alpha observable
        // without depending on the runner wallpaper or the button's grey wash.
        WithWindow(new Rectangle(top.X - 140, top.Y, 280, 60), Color.Lime, (form, _) =>
        {
            int left = 0, right = 0, dragged = 0;
            form.Invoke(() =>
            {
                form.MouseUp += (_, e) =>
                {
                    if (e.Button == MouseButtons.Left) Interlocked.Increment(ref left);
                    if (e.Button == MouseButtons.Right) Interlocked.Increment(ref right);
                };
                form.MouseMove += (_, e) =>
                {
                    if (e.Button == MouseButtons.Left) Interlocked.Increment(ref dragged);
                };
            });
            using var app = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && !app.HasExited, "fresh install opened normally");
                var target = new Point(top.X, top.Y + 15);
                Require(SpinWait.SpinUntil(() => Green() is >= 64 and <= 90, 5000), "fresh 70% island over green");
                Thread.Sleep(500);
                int idle = Green();
                Require(idle is >= 64 and <= 90, $"70% island over green ({idle})");
                pointer.Move(target);
                Thread.Sleep(750);
                int hovered = Green();
                pointer.Press(target, 35);
                pointer.Release();
                Require(SpinWait.SpinUntil(() => left == 1, 1500), "left click reaches the other process under the island");
                Require(hovered is >= 196 and <= 232 && !Hit(below, app.Id), $"passive 15% hover ({hovered})");
                pointer.RightClick(target);
                Require(SpinWait.SpinUntil(() => right == 1, 1500), "right click belongs to the tab underneath");
                pointer.Press(target);
                try
                {
                    pointer.Slide(target, top);
                    Thread.Sleep(600);
                    Require(dragged > 0 && !Hit(below, app.Id), "the other process keeps the drag at the top");
                }
                finally { pointer.Release(); }
                Thread.Sleep(650);
                Require(left == 2 && !Hit(below, app.Id), "release at the edge leaves the panel closed");
                pointer.Move(away);
                Thread.Sleep(450);
                Require(Math.Abs(Green() - idle) <= 5, "leaving restores configured opacity");
                pointer.Press(top, 35);
                pointer.Release();
                Thread.Sleep(800);
                Require(left == 3 && !Hit(below, app.Id), "quick click on the top pixel cancels this dwell");
                pointer.Move(target);
                Thread.Sleep(240);
                var start = Stopwatch.StartNew();
                pointer.Move(top);
                Thread.Sleep(170);
                Pointer.TapShift();
                Require(SpinWait.SpinUntil(() => Hit(below, app.Id), 3000) && start.ElapsedMilliseconds >= 380,
                    $"new dwell expands after the delay ({start.ElapsedMilliseconds} ms)");
                FindControl(app.Id, "开始");
                Thread.Sleep(450);
                var watch = Stopwatch.StartNew();
                pointer.Move(away);
                Require(SpinWait.SpinUntil(() => !Hit(below, app.Id), 3000) && watch.ElapsedMilliseconds >= 220,
                    $"panel respects exit delay before shrinking ({watch.ElapsedMilliseconds} ms including animation)");
                Thread.Sleep(450);
                Require(!Hit(target, app.Id) && Math.Abs(Green() - idle) <= 5, "docked panel returns to passive opacity");
                Console.WriteLine($"PASS cross-process island clicks, right click, drag, dwell, exit and alpha ({idle}, {hovered})");
            }
            finally
            {
                pointer.Release();
                if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
                File.Delete(settings);
            }
        });

        int Green() => GreenAt(top);
    }

    private static int GreenAt(Point top)
    {
        using var pixel = new Bitmap(1, 1);
        using (var graphics = Graphics.FromImage(pixel))
        {
            nint screen = GetDC(0);
            var target = graphics.GetHdc();
            try
            {
                // SRCCOPY | CAPTUREBLT includes the layered island window.
                if (!BitBlt(target, 0, 0, 1, 1, screen, top.X - 30, top.Y + 2, 0x40CC0020))
                    throw new InvalidOperationException("Failed to read desktop test pixel.");
            }
            finally { graphics.ReleaseHdc(target); ReleaseDC(0, screen); }
        }
        var color = pixel.GetPixel(0, 0);
        return color.G - color.R;
    }

    public static void ClickEdge(Pointer pointer, string exe, string profile)
    {
        var top = pointer.Top;
        var tab = new Point(top.X, top.Y + 12);
        var body = new Point(top.X, top.Y + 120);
        var outside = new Point(top.X - 240, top.Y + 80);
        var settings = Path.Combine(profile, "settings.json");
        WithWindow(new Rectangle(top.X - 210, top.Y, 420, 60), Color.Lime, (form, _) =>
        {
            int clicks = 0;
            form.Invoke(() => form.MouseUp += (_, _) => Interlocked.Increment(ref clicks));
            const int off = 0, click = 2, both = 3;
            foreach (var (mode, island) in new[] { (click, true), (both, false), (off, true) })
            {
                pointer.Move(outside);
                File.WriteAllText(settings, JsonSerializer.Serialize(new
                {
                    Island = island, IslandOpacity = 70, ClickThrough = true, EdgeWake = mode, OpenDelay = 500,
                    PointerOpacity = 0, CloseDelay = 250, ReduceMotion = true,
                    Pages = 2, Order = new[] { new { Id = "focus-timer", Page = 1 } }
                }));
                using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
                try
                {
                    Require(app.WaitForInputIdle(15000) && !app.HasExited, "started edge modes host");
                    Thread.Sleep(600);
                    int initial = clicks;
                    pointer.Press(tab);
                    pointer.Release();
                    Require(SpinWait.SpinUntil(() => clicks == initial + 1, 2000), "island body stays transparent with edge click");
                    if (mode == click)
                    {
                        // A different process owns the tab. Check the alpha of a point away from the
                        // pointer so the result is about the whole island, not the click strip itself.
                        double scale = (int)form.Invoke(() => form.DeviceDpi) / 96d;
                        var width = (int)Math.Ceiling(120 * scale);
                        var bottom = top.Y + (int)Math.Ceiling(3 * scale);
                        var left = Screen.PrimaryScreen!.WorkingArea.Left + (Screen.PrimaryScreen!.WorkingArea.Width - width) / 2;
                        void CheckAlpha(Point target, int expected)
                        {
                            pointer.Move(target);
                            Require(SpinWait.SpinUntil(() => Math.Abs(GreenAt(top) - expected) <= 12, 1500),
                                $"alpha at {target} gives green {expected}, saw {GreenAt(top)}");
                        }

                        CheckAlpha(tab, 255);
                        CheckAlpha(top, 0);
                        CheckAlpha(new Point(left - 1, top.Y), 255);
                        CheckAlpha(new Point(left, top.Y), 0);
                        CheckAlpha(new Point(left + width - 1, bottom - 1), 0);
                        CheckAlpha(new Point(left + width, top.Y), 255);
                        CheckAlpha(new Point(top.X, bottom), 255);
                        CheckAlpha(top, 0);
                        CheckAlpha(tab, 255);
                        CheckAlpha(outside, 76);
                        pointer.Press(tab);
                        try
                        {
                            pointer.Slide(tab, top);
                            CheckAlpha(top, 255);
                            Require(!Hit(body, app.Id), "dragging over a clickable strip keeps the panel closed");
                        }
                        finally { pointer.Release(); }
                        Require(SpinWait.SpinUntil(() => clicks == initial + 2, 2000), "the tab received the drag release");
                        initial++;
                        CheckAlpha(top, 0);
                    }
                    pointer.Move(top);
                    if (mode == both)
                    {
                        pointer.Press(top, 45);
                        Thread.Sleep(1000);
                        pointer.Release();
                        Thread.Sleep(700);
                        Require(!Hit(body, app.Id), "holding the top edge is neither a click nor a dwell");
                        pointer.Move(outside);
                        Thread.Sleep(220);
                    }
                    else Thread.Sleep(850);
                    Require(!Hit(body, app.Id), "click or disabled mode ignores a stationary pointer");
                    pointer.Press(top, 45);
                    pointer.Release();
                    if (mode == off)
                    {
                        Thread.Sleep(650);
                        Require(clicks == initial + 2 && !Hit(body, app.Id), "edge off also leaves the top pixel to the tab");
                        continue;
                    }
                    Require(SpinWait.SpinUntil(() => Hit(body, app.Id), 2200) && clicks == initial + 1,
                        $"edge click belongs only to NotchBase (mode {mode})");
                    Thread.Sleep(600);
                    if (mode == click)
                    {
                        FindControl(app.Id, "CPU 与内存设置");
                        pointer.WheelDown(new Point(top.X, top.Y + 25));
                        var go = FindControl(app.Id, "开始");
                        pointer.Press(go);
                        pointer.Release();
                        FindControl(app.Id, "暂停");
                        Console.WriteLine("PASS expanded panel accepts wheel navigation and a module click");
                    }
                    var close = FindControl(app.Id, "收起面板");
                    pointer.Press(close);
                    pointer.Release();
                    pointer.Move(outside);
                    Require(SpinWait.SpinUntil(() => !Hit(body, app.Id), 1500), "manual close releases the underlying window");
                    if (mode == both)
                    {
                        Thread.Sleep(500);
                        pointer.Move(top);
                        Require(SpinWait.SpinUntil(() => Hit(body, app.Id), 2200), "combined mode also accepts a dwell");
                    }
                }
                finally
                {
                    pointer.Release();
                    if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
                    File.Delete(settings);
                }
            }
        });
        Console.WriteLine("PASS opt-in edge click, hidden combined wake and display-only island");
    }

    public static void SettingsInFront(Pointer pointer, string exe, string profile)
    {
        var area = Screen.PrimaryScreen!.WorkingArea;
        var outside = new Point(area.Left + 5, area.Top + area.Height / 2);
        var settings = Path.Combine(profile, "settings.json");
        var cover = new Rectangle(area.Left, area.Top, area.Width, area.Height - 1);
        WithWindow(cover, Color.SteelBlue, (form, handle) =>
        {
            File.WriteAllText(settings, """{"Island":true,"ClickThrough":false,"Hover":false,"ReduceMotion":true}""");
            using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000), "settings host started");
                void Cover()
                {
                    pointer.Click(outside);
                    Require(SpinWait.SpinUntil(() => GetForegroundWindow() == handle, 2000),
                        "another application takes focus normally");
                }
                void Open()
                {
                    pointer.Click(FindControl(app.Id, "查看CPU 与内存", true));
                    pointer.Click(FindControl(app.Id, "设置", true));
                }
                const uint enabledPopup = 6, owner = 4;
                const int exStyle = -20, appWindow = 0x40000, toolWindow = 0x80, topmost = 8;
                void OpenCard(nint main, bool minimized = false)
                {
                    Cover();
                    pointer.Click(FindControl(app.Id, "查看CPU 与内存", true));
                    nint editor = 0;
                    Point cancelCard;
                    bool holdFocus = main != 0 && !minimized;
                    if (holdFocus) Require((bool)form.Invoke(() => LockSetForegroundWindow(1)),
                        "the foreground application keeps keyboard focus during a panel request");
                    try
                    {
                        pointer.Click(FindControl(app.Id, "CPU 与内存设置", true));
                        Require(SpinWait.SpinUntil(() =>
                        {
                            editor = FindWindow(null, "CPU 与内存设置 · NotchBase");
                            return editor != 0 && IsWindowVisible(editor);
                        }, 3000), "card settings have a recognizable title");
                        cancelCard = FindControl(app.Id, "取消", true, within: editor);
                    }
                    finally { if (holdFocus) form.Invoke(() => LockSetForegroundWindow(2)); }
                    Require(GetWindow(editor, owner) == 0 && Hit(cancelCard, app.Id) &&
                        (GetWindowLong(editor, exStyle) & (appWindow | toolWindow | topmost)) == appWindow,
                        "the card opens an independent taskbar window above the foreground application");
                    Require(FindWindow(null, "NotchBase 设置") == main && (main == 0 || IsIconic(main) == minimized),
                        "the card never opens or restores main settings");
                    if (main == 0)
                    {
                        pointer.Click(FindControl(app.Id, "显示各核心负载", true, within: editor));
                        Require(SpinWait.SpinUntil(() => GetForegroundWindow() == editor, 2000),
                            "the module editor accepts input");
                        Cover();
                        Require(WindowFromPoint(cancelCard) == handle, "the editor yields to an ordinary window");
                        Pointer.AltTab();
                        Require(SpinWait.SpinUntil(() => GetForegroundWindow() == editor &&
                            WindowFromPoint(cancelCard) == editor, 3000), "Alt+Tab brings back the same editor");
                    }
                    pointer.Click(cancelCard);
                    Require(SpinWait.SpinUntil(() => !IsWindowVisible(editor), 2000) &&
                        (main == 0 || IsIconic(main) == minimized), "cancel preserves main settings state");
                    pointer.Click(FindControl(app.Id, "收起面板", true));
                    pointer.Move(outside);
                }
                OpenCard(0);
                Open();
                var tab = FindControl(app.Id, "面板与交互", true);
                var window = WindowFromPoint(tab);
                Require(GetForegroundWindow() == window, "the gear opens interactive settings above the foreground app");
                pointer.Click(tab);
                FindControl(app.Id, "常驻灵动岛不透明度");
                Cover();
                Require(WindowFromPoint(tab) == handle, "settings yield to an ordinary window");
                // Reproduce a foreground process declining activation. Only lock our isolated test window.
                bool locked = (bool)form.Invoke(() => LockSetForegroundWindow(1));
                try
                {
                    Require(locked, "the foreground app is holding keyboard focus");
                    Open();
                    Require(SpinWait.SpinUntil(() => WindowFromPoint(tab) == window, 2500),
                        "reopening a covered settings window makes it visible even when focus is declined");
                }
                finally { if (locked) form.Invoke(() => LockSetForegroundWindow(2)); }
                pointer.Click(tab);
                Require(SpinWait.SpinUntil(() => GetForegroundWindow() == window, 2000),
                    "visible settings accept the next click");
                ShowWindowAsync(window, 6); // SW_MINIMIZE
                Require(SpinWait.SpinUntil(() => IsIconic(window), 2000), "settings minimized");
                OpenCard(window, minimized: true);
                Open();
                var slider = FindControl(app.Id, "常驻灵动岛不透明度", true);
                Require(!IsIconic(window) && WindowFromPoint(slider) == window,
                    "the same settings window returns on the previous page");
                Cover();
                Require(WindowFromPoint(slider) == handle, "restored settings are never permanently topmost");
                pointer.RightClick(FindControl(app.Id, "查看CPU 与内存", true));
                pointer.Click(FindControl(app.Id, "模块与页面…", true));
                Require(SpinWait.SpinUntil(() => WindowFromPoint(slider) == window, 2500),
                    "the tray's quick actions menu raises the same settings window");
                OpenCard(window);
                Open();
                pointer.Click(FindControl(app.Id, "模块与页面", true, within: window));
                pointer.Click(FindControl(app.Id, "CPU 与内存设置", true, within: window));
                nint dialog = 0;
                Require(SpinWait.SpinUntil(() =>
                {
                    dialog = GetWindow(window, enabledPopup);
                    return dialog != 0 && dialog != window && IsWindowVisible(dialog) && GetWindow(dialog, owner) == window;
                }, 3000) && (GetWindowLong(dialog, exStyle) & appWindow) == 0,
                    "settings opened from the main window remain its child");
                var cancel = FindControl(app.Id, "取消", true, within: dialog);
                Require(WindowFromPoint(cancel) == dialog && Hit(cancel, app.Id),
                    "module settings receive clicks above the foreground app and their owner");
                pointer.Click(cancel);
                Require(SpinWait.SpinUntil(() => !IsWindowVisible(dialog) && GetForegroundWindow() == window, 2000),
                    "cancel returns to the same main settings window");
            }
            finally
            {
                pointer.Release();
                if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
                File.Delete(settings);
            }
        });
    }

    public static void TemporaryNotice(Pointer pointer, string exe, string profile)
    {
        var top = pointer.Top;
        var outside = new Point(top.X - 155, top.Y + 55);
        var settings = Path.Combine(profile, "settings.json");
        pointer.Move(outside);
        WithWindow(new Rectangle(top.X - 210, top.Y, 420, 80), Color.Lime, (form, handle) =>
        {
            int clicks = 0;
            form.Invoke(() => form.MouseUp += (_, _) => Interlocked.Increment(ref clicks));
            File.WriteAllText(settings, JsonSerializer.Serialize(new
            {
                Island = false, ClickThrough = true, PointerOpacity = 0, EdgeWake = 2, ReduceMotion = true,
                FocusSeconds = 3, Pages = 2, RememberPage = false,
                PanelShortcut = new { Modifiers = 6, VirtualKey = (int)'U' },
                Order = new[] { new { Id = "focus-timer", Page = 1 } }
            }));
            using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && SpinWait.SpinUntil(() => Hit(top, app.Id), 3000),
                    "clickable edge ready over the other application");
                pointer.Click(top);
                FindControl(app.Id, "CPU 与内存设置");
                pointer.Click(FindControl(app.Id, "第 2 页"));
                pointer.Click(FindControl(app.Id, "开始"));
                FindControl(app.Id, "暂停");
                pointer.Click(FindControl(app.Id, "收起面板"));
                Require(SpinWait.SpinUntil(() => GreenAt(top) > 245, 1500), "normal island hidden during the timer");
                pointer.Click(outside);
                Require(SpinWait.SpinUntil(() => GetForegroundWindow() == handle && clicks == 1, 1500),
                    "underlying application has focus");
                Require(SpinWait.SpinUntil(() => GreenAt(top) < 120, 5000), "completion temporarily shows the island");
                var notice = FindControl(app.Id, "查看专注计时，专注结束，3 秒");
                Require(GetForegroundWindow() == handle && WindowFromPoint(notice) == handle &&
                    WindowFromPoint(new Point(top.X, top.Y + 39)) == handle,
                    "the extended result preserves the foreground window and passes through both lines");
                pointer.Click(notice);
                Require(SpinWait.SpinUntil(() => clicks == 2, 1500), "ordinary notice click goes to the tab underneath");
                Require(SpinWait.SpinUntil(() => GreenAt(top) > 245, 1500), "the pointer reveals the whole tab");
                Thread.Sleep(6250);
                pointer.Move(outside);
                Require(SpinWait.SpinUntil(() => GreenAt(top) < 120, 1500), "transparent time does not consume the reminder");
                pointer.Move(top);
                Require(SpinWait.SpinUntil(() => Hit(top, app.Id) && GreenAt(top) <= 12, 1500),
                    "top edge brightens the same temporary notice");
                pointer.Click(top);
                var rest = FindControl(app.Id, "开始休息");
                Require(Hit(rest, app.Id), "edge wake opens the finished timer on its current page");

                // Stay in the pass-through area before the next reminder exists.
                pointer.Click(FindControl(app.Id, "恢复本轮时长"));
                pointer.Click(FindControl(app.Id, "开始"));
                FindControl(app.Id, "暂停");
                pointer.Click(FindControl(app.Id, "收起面板"));
                pointer.Move(new Point(top.X, top.Y + 15));
                Thread.Sleep(2800);
                var unseen = FindControl(app.Id, "查看专注计时，专注结束，3 秒");
                Require(WindowFromPoint(unseen) == handle && GreenAt(top) > 245,
                    "the new reminder exists behind a 0% pass-through area");
                Pointer.Shortcut('U');
                FindControl(app.Id, "CPU 与内存设置");
                var title = FindControl(app.Id, "查看专注计时，专注结束，3 秒");
                Require(Hit(title, app.Id) && title.Y > FindControl(app.Id, "第 1 页").Y,
                    "ordinary wake leaves an entirely unseen reminder below the page title");
                pointer.Click(title);
                Require(Hit(FindControl(app.Id, "开始休息"), app.Id), "the title still opens the timer");
                pointer.Click(FindControl(app.Id, "最近通知", true));
                pointer.Click(FindControl(app.Id, "清空", true));
                Require(Hit(FindControl(app.Id, "暂无通知"), app.Id), "physical clicks open the bell and clear read results");
            }
            finally
            {
                pointer.Release();
                if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
                File.Delete(settings);
            }
        });
    }

    public static void Shortcut(Pointer pointer, string exe, string profile)
    {
        string settings = Path.Combine(profile, "settings.json");
        using (var stream = new FileStream(settings, FileMode.CreateNew, FileAccess.Write))
            JsonSerializer.Serialize(stream, new { Island = false, EdgeWake = 0, PanelShortcut = new { Modifiers = 6, VirtualKey = (int)'U' } });
        var point = new Point(pointer.Top.X, pointer.Top.Y + 90);
        pointer.Move(point);
        using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
        try
        {
            Require(app.WaitForInputIdle(15000) && !app.HasExited, "shortcut-only host running");
            Thread.Sleep(500);
            Pointer.Shortcut('U', repeat: true);
            Thread.Sleep(700);
            Require(Hit(point, app.Id), "saved shortcut opens the hidden panel once even with key repeat");
            Pointer.Shortcut('U');
            Require(SpinWait.SpinUntil(() => !Hit(point, app.Id), 1500), "pressing again closes the panel");
            Console.WriteLine("PASS global shortcut after startup, no repeat and second press");

            using var second = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = false })!;
            Require(second.WaitForExit(15000) && second.ExitCode == 0, "open real settings to rebind");
            void Click(string label)
            {
                pointer.Press(FindControl(app.Id, label));
                pointer.Release();
                Thread.Sleep(350);
            }
            Click("面板与交互");
            Click("录制面板快捷键");
            Pointer.Shortcut('I');
            bool Persisted(int? code)
            {
                using var file = ReadSettings(settings);
                return file.RootElement.TryGetProperty("PanelShortcut", out var key)
                    ? key.GetProperty("VirtualKey").GetInt32() == code : code == null;
            }
            Require(SpinWait.SpinUntil(() => Persisted('I'), 2500), "settings recorder accepts a new combination");
            pointer.Move(point);
            Pointer.Shortcut('I');
            FindControl(app.Id, "收起面板");
            Pointer.Shortcut('I');
            Thread.Sleep(500);
            Click("清除面板快捷键");
            Require(Persisted(null), "clear shortcut from the real settings window");
        }
        finally
        {
            if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
            File.Delete(settings);
        }
    }

    public static void ShortcutConflict(Pointer pointer, string exe, string profile)
    {
        const int id = 106;
        string settings = Path.Combine(profile, "settings.json");
        Require(RegisterHotKey(0, id, 6, 'U'), "another application reserved the saved combination");
        try
        {
            using (var stream = new FileStream(settings, FileMode.CreateNew, FileAccess.Write))
                JsonSerializer.Serialize(stream, new { Island = false, EdgeWake = 0, PanelShortcut = new { Modifiers = 6, VirtualKey = (int)'U' } });
            using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && !app.HasExited, "shortcut conflict leaves the tray available");
                using var second = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = false })!;
                Require(second.WaitForExit(15000) && second.ExitCode == 0, "settings can resolve a startup collision");
                pointer.Press(FindControl(app.Id, "面板与交互"));
                pointer.Release();
                FindControl(app.Id, "这个快捷键已被占用，请换一个。");
                pointer.Press(FindControl(app.Id, "清除面板快捷键"));
                pointer.Release();
                Thread.Sleep(450);
                using var file = ReadSettings(settings);
                Require(!file.RootElement.TryGetProperty("PanelShortcut", out _), "clear a conflicted shortcut without its owner exiting");
            }
            finally
            {
                pointer.Release();
                if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
            }
        }
        finally { UnregisterHotKey(0, id); File.Delete(settings); }
    }

    [DllImport("user32.dll")] private static extern bool RegisterHotKey(nint hwnd, int id, int modifiers, int key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(nint hwnd, int id);

    // Start on a different page and place the CPU card below a full viewport.
    public static void Navigate(Pointer pointer, string exe, string profile)
    {
        var settings = Path.Combine(profile, "settings.json");
        var sample = File.ReadAllText(Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!,
            "Examples", "SharedCards", "WorldClock.notchmodule"));
        var cards = Enumerable.Range(1, 8).ToDictionary(i => "shared.example.zone" + i,
            i => sample.Replace("dev.notchbase.worldclock", "example.zone" + i, StringComparison.Ordinal));
        var order = cards.Keys.Append("system-monitor").Select(id => new { Id = id, Page = 1 });
        var options = new { Island = true, Hover = false, Pages = 2, RememberPage = true, LastPage = 0, Order = order, Cards = cards };
        using (var file = new FileStream(settings, FileMode.CreateNew, FileAccess.Write))
            JsonSerializer.Serialize(file, options);
        try
        {
            pointer.Move(new Point(pointer.Top.X, pointer.Top.Y + 150));
            using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && !app.HasExited, "long page test host starts");
                var cpu = FindControl(app.Id, "查看CPU 与内存");
                pointer.Press(cpu);
                pointer.Release();
                Thread.Sleep(550);
                var target = FindControl(app.Id, "CPU 与内存设置");
                Require(target.Y > cpu.Y && Hit(target, app.Id),
                    "automatic compact CPU click changes pages and scrolls to the visible CPU card");
            }
            finally
            {
                pointer.Release();
                if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
            }
        }
        finally { File.Delete(settings); }
    }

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
            var compact = FindControl(host.Id, "查看CPU 与内存");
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
        var panel = WindowFromPoint(compact);
        // First activate a small window away from the island. Shown alone does not guarantee
        // that the desktop will deliver the click to this process.
        WithWindow(new Rectangle(away.X - 16, away.Y - 60, 180, 120), Color.Black, (form, handle) =>
        {
            var pressed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            form.Invoke(() =>
            {
                form.MouseDown += (_, _) => pressed.TrySetResult();
                form.TopMost = true;
                form.BringToFront();
                form.Activate();
            });
            Require(SpinWait.SpinUntil(() => WindowFromPoint(away) == handle, 2000), "fullscreen fixture can receive input");
            pointer.Press(away);
            try { Require(pressed.Task.Wait(2000), "fullscreen fixture received the press"); }
            finally { pointer.Release(); }
            Require(SpinWait.SpinUntil(() => GetForegroundWindow() == handle, 2000),
                "borderless window is in the foreground");
            Require(IsWindowVisible(panel) && Hit(compact, host), "small foreground window keeps the island visible");
            form.Invoke(() =>
            {
                form.TopMost = false;
                form.Bounds = Screen.PrimaryScreen!.Bounds;
            });
            // A covered island could also fail hit testing. Check the original window itself.
            Require(SpinWait.SpinUntil(() => GetForegroundWindow() == handle && !IsWindowVisible(panel) &&
                !Hit(compact, host), 3000), "fullscreen hides the island");
        });
    }

    private static void WithWindow(Rectangle bounds, Color background, Action<Form, nint> test)
    {
        var ready = new TaskCompletionSource<(Form Window, nint Handle)>(TaskCreationOptions.RunContinuationsAsynchronously);
        var ui = new Thread(() =>
        {
            try
            {
                using var cover = new Form
                {
                    Text = "Island fixture", FormBorderStyle = FormBorderStyle.None,
                    StartPosition = FormStartPosition.Manual, Bounds = bounds, BackColor = background
                };
                cover.Shown += (_, _) => ready.SetResult((cover, cover.Handle));
                Application.Run(cover);
            }
            catch (Exception e) { ready.TrySetException(e); }
        }) { IsBackground = true };
        ui.SetApartmentState(ApartmentState.STA);
        ui.Start();
        var (form, handle) = ready.Task.WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult();
        try { test(form, handle); }
        finally
        {
            form.BeginInvoke((Action)form.Close);
            Require(ui.Join(3000), "island fixture closed");
        }
    }

    internal static bool Hit(Point point, int process)
    {
        GetWindowThreadProcessId(WindowFromPoint(point), out var id);
        return id == process;
    }

    [DllImport("user32.dll")] private static extern nint GetDC(nint window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint window, nint dc);
    [DllImport("gdi32.dll")] private static extern bool BitBlt(nint destination, int x, int y, int width, int height,
        nint source, int sourceX, int sourceY, uint operation);
    [DllImport("user32.dll")] internal static extern nint WindowFromPoint(Point point);
    [DllImport("user32.dll")] internal static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint FindWindow(string? className, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowLong(nint hwnd, int index);
    [DllImport("user32.dll")] private static extern nint GetWindow(nint window, uint command);
    [DllImport("user32.dll")] private static extern bool LockSetForegroundWindow(uint code);
    [DllImport("user32.dll")] private static extern bool ShowWindowAsync(nint hwnd, int command);
    [DllImport("user32.dll")] private static extern bool IsIconic(nint hwnd);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out uint process);
}
