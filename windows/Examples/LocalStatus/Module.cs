using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.Win32.SafeHandles;
#if WINDOWS
using Microsoft.Win32;
using NotchBase.SDK;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
#endif

internal sealed record StatusRow(string Label, int? Percent, string Value, string Status);

internal enum StatusProblem { None, Missing, Invalid, TooLarge, Unavailable, Unsupported }

// A selection owns its last good report. A hidden, replaced or cleared request cannot publish a result.
internal sealed class StatusSelection
{
    internal sealed record Request(string Path, CancellationToken Token);
    private CancellationTokenSource? pending;
    public string? Path { get; private set; }
    public StatusFile Current { get; private set; }

    public void Choose(string? path)
    {
        Cancel();
        if (Path != path) Current = default;
        Path = path;
    }

    public Request? Begin()
    {
        if (Path == null || pending != null) return null;
        pending = new CancellationTokenSource();
        return new(Path, pending.Token);
    }

    public bool Accept(Request request, StatusFile result)
    {
        if (pending == null || pending.Token != request.Token) return false;
        pending.Dispose();
        pending = null;
        Current = result.Report != null ? result : new(Current.Report, result.Problem);
        return true;
    }

    public void Cancel()
    {
        pending?.Cancel();
        pending?.Dispose();
        pending = null;
    }

    public string Compact(DateTimeOffset now)
    {
        if (Path == null) return "未选文件";
        if (Current.Problem != StatusProblem.None) return Current.Problem switch
        {
            StatusProblem.Missing => "文件缺失",
            StatusProblem.Invalid => "内容有误",
            StatusProblem.TooLarge => "文件过大",
            StatusProblem.Unsupported => "请重选文件",
            _ => "读取失败"
        };
        if (Current.Report is not { } report) return "读取中";
        if (report.Expired(now)) return "已过期";
        if (report.Rows.Any(row => row.Status == "error")) return "有异常";
        if (report.Rows.Any(row => row.Status == "warning")) return "需留意";
        return report.Rows[0].Value.Length <= 24 ? report.Rows[0].Value : "已更新";
    }
}

internal readonly record struct StatusFile(StatusReport? Report, StatusProblem Problem)
{
    private const FileAttributes Skip = FileAttributes.ReparsePoint | FileAttributes.Device | FileAttributes.Offline;
    private const FileShare Sharing = FileShare.Read | FileShare.Delete;

    public bool SameContent(StatusFile other) => Problem == other.Problem && (ReferenceEquals(Report, other.Report) ||
        Report is { } a && other.Report is { } b && a.Title == b.Title && a.UpdatedAt == b.UpdatedAt &&
        a.ExpiresAt == b.ExpiresAt && a.Rows.SequenceEqual(b.Rows));

    public TimeSpan NextDelay(DateTimeOffset now)
    {
        if (Report?.ExpiresAt is { } end && end > now)
            return TimeSpan.FromMilliseconds(Math.Clamp((end - now).TotalMilliseconds, 50, 30000));
        return TimeSpan.FromSeconds(30);
    }

    public static bool Accepts(string path) =>
        path.Length is > 0 and <= 4096 && !path.Contains('\0') && !path.StartsWith("//", StringComparison.Ordinal) &&
        Path.IsPathFullyQualified(path) && Path.GetExtension(path).Equals(".json", StringComparison.OrdinalIgnoreCase) &&
        !path.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar).Contains("..") &&
        (!OperatingSystem.IsWindows() || path.Length > 3 && char.IsAsciiLetter(path[0]) && path[1] == ':' &&
            !path.AsSpan(2).Contains(':'));

    public static StatusFile Read(string path, CancellationToken cancel = default)
    {
        try
        {
            cancel.ThrowIfCancellationRequested();
            if (!Accepts(path) || (OperatingSystem.IsWindows() && new DriveInfo(Path.GetPathRoot(path)!).DriveType is not
                (DriveType.Fixed or DriveType.Removable or DriveType.Ram)))
                return new(null, StatusProblem.Unsupported);
            path = Path.GetFullPath(path);
            // Check parents first so a redirect cannot lead the file lookup onto a remote drive.
            var parents = new Stack<string>();
            for (var parent = new FileInfo(path).Directory; parent != null; parent = parent.Parent)
                parents.Push(parent.FullName);
            foreach (var parent in parents)
                if ((File.GetAttributes(parent) & Skip) != 0) return new(null, StatusProblem.Unsupported);
            if ((File.GetAttributes(path) & (Skip | FileAttributes.Directory)) != 0)
                return new(null, StatusProblem.Unsupported);

            cancel.ThrowIfCancellationRequested();
            // FILE_FLAG_OPEN_REPARSE_POINT keeps a last-moment replacement from redirecting the open.
            using var file = OperatingSystem.IsWindows()
                ? CreateFileW(@"\\?\" + path, 0x80000000, Sharing, 0, FileMode.Open, 0x00200000, 0)
                : File.OpenHandle(path, FileMode.Open, FileAccess.Read, Sharing);
            if (file.IsInvalid) return new(null, StatusProblem.Unavailable);
            if (OperatingSystem.IsWindows() && !OriginalFile(file, path))
                return new(null, StatusProblem.Unsupported);
            long length = RandomAccess.GetLength(file);
            if (length > StatusReport.MaxBytes) return new(null, StatusProblem.TooLarge);
            if (length == 0) return new(null, StatusProblem.Invalid);
            cancel.ThrowIfCancellationRequested();
            var bytes = new byte[length];
            if (RandomAccess.Read(file, bytes, 0) != length || RandomAccess.GetLength(file) != length)
                return new(null, StatusProblem.Unavailable);
            return StatusReport.Parse(bytes) is { } report ? new(report, StatusProblem.None) : new(null, StatusProblem.Invalid);
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException)
        {
            return new(null, StatusProblem.Missing);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            return new(null, StatusProblem.Unavailable);
        }
    }

    private static bool OriginalFile(SafeFileHandle file, string path)
    {
        if (GetFileType(file) != 1 || (File.GetAttributes(file) & (Skip | FileAttributes.Directory)) != 0) return false;
        string expected = @"\\?\" + path;
        var actual = new StringBuilder(expected.Length + 1);
        return GetFinalPathNameByHandleW(file, actual, actual.Capacity, 0) == expected.Length &&
            actual.ToString().Equals(expected, StringComparison.OrdinalIgnoreCase);
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, FileShare share, nint security,
        FileMode disposition, uint flags, nint template);
    [DllImport("kernel32.dll")] private static extern uint GetFileType(SafeFileHandle file);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder result, int size, uint flags);
}

internal sealed record StatusReport(string Title, DateTimeOffset UpdatedAt, DateTimeOffset? ExpiresAt, StatusRow[] Rows)
{
    internal const int MaxBytes = 64 * 1024;
    public bool Expired(DateTimeOffset now) => ExpiresAt <= now;

    public static StatusReport? Parse(ReadOnlyMemory<byte> json)
    {
        if (json.Length is 0 or > MaxBytes) return null;
        try
        {
            using var doc = JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = 4, AllowDuplicateProperties = false });
            var root = doc.RootElement;
            if (root.EnumerateObject().Any(p => p.Name is not ("title" or "updatedAt" or "expiresAt" or "items")))
                return null;
            var updated = Time(root.GetProperty("updatedAt"));
            DateTimeOffset? expires = root.TryGetProperty("expiresAt", out var end) ? Time(end) : null;
            var items = root.GetProperty("items");
            if (expires <= updated || items.GetArrayLength() is < 1 or > 3) return null;
            var rows = new List<StatusRow>();
            foreach (var item in items.EnumerateArray())
            {
                if (item.EnumerateObject().Any(p => p.Name is not ("label" or "percent" or "value" or "status")))
                    return null;
                string? status = item.TryGetProperty("status", out var state) ? state.GetString() : "ok";
                bool numeric = item.TryGetProperty("percent", out var percent);
                if (status is not ("ok" or "warning" or "error") || numeric == item.TryGetProperty("value", out var value))
                    return null;
                int? amount = numeric ? percent.GetInt32() : null;
                if (amount is < 0 or > 100 || numeric && percent.GetRawText() != amount!.Value.ToString(CultureInfo.InvariantCulture))
                    return null;
                rows.Add(new(Text(item.GetProperty("label"), 24), amount, numeric ? $"{amount}%" : Text(value, 64), status));
            }
            return new(Text(root.GetProperty("title"), 40), updated, expires, rows.ToArray());
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException or KeyNotFoundException)
        {
            return null;
        }
    }

    private static DateTimeOffset Time(JsonElement field) => field.GetString() is { Length: 20 } text && DateTimeOffset.TryParseExact(text,
        "yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal,
        out var time) ? time : throw new FormatException();

    private static string Text(JsonElement field, int max)
    {
        string? value = field.GetString();
        if (string.IsNullOrEmpty(value) || value != value.Trim() || value.EnumerateRunes().Count() > max ||
            value.EnumerateRunes().Any(r => Rune.GetUnicodeCategory(r) is UnicodeCategory.Control or
                UnicodeCategory.Format or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator or
                UnicodeCategory.PrivateUse or UnicodeCategory.OtherNotAssigned ||
                r.Value is 0x034f or 0x115f or 0x1160 or 0x17b4 or 0x17b5 or >= 0x180b and <= 0x180f or
                    0x3164 or >= 0xfe00 and <= 0xfe0f or 0xffa0 or >= 0xe0000 and <= 0xe0fff)) throw new FormatException();
        return value;
    }
}

#if WINDOWS
[NotchModule("org.example.local-status", "本地状态", Icon = "\uE9D9", Summary = "查看所选 JSON 文件中的额度、构建或服务状态")]
public sealed class LocalStatusModule : IConfigurableModule
{
    private const string Source = "source";
    private readonly StatusSelection selection = new();
    private readonly DispatcherTimer timer = new(DispatcherPriority.Background);
    private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    private IModuleContext? active;
    private IModulePresentation? presentation;
    private event Action? Changed;
    private bool choosing;
    private bool visible;
    private bool displayedExpired;

    public void Activate(IModuleContext context)
    {
        active = context;
        selection.Choose(context.Read(Source));
        timer.Tick += Tick;
        presentation = context as IModulePresentation;
        if (presentation != null)
        {
            presentation.VisibilityChanged += Present;
            presentation.Resumed += Resume;
        }
        Present(presentation?.IsVisible == true);
    }

    public void Deactivate()
    {
        Present(false);
        timer.Tick -= Tick;
        if (presentation != null)
        {
            presentation.VisibilityChanged -= Present;
            presentation.Resumed -= Resume;
        }
        selection.Choose(null);
        active = null;
        presentation = null;
        Changed = null;
    }

    private void Present(bool show)
    {
        visible = show;
        if (show) { Publish(); Refresh(); }
        else { timer.Stop(); selection.Cancel(); }
    }

    private void Tick(object? sender, EventArgs args) => Refresh();
    private void Resume() { if (visible) Refresh(); }
    private void Refresh() => _ = ReadAsync();

    private async Task ReadAsync()
    {
        if (active == null || selection.Begin() is not { } request) return;
        timer.Stop();
        try
        {
            var next = await Task.Run(() => StatusFile.Read(request.Path, request.Token), request.Token).ConfigureAwait(false);
            if (request.Token.IsCancellationRequested || dispatcher.HasShutdownStarted) return;
            await dispatcher.InvokeAsync(() =>
            {
                var before = selection.Current;
                if (!selection.Accept(request, next)) return;
                var now = DateTimeOffset.UtcNow;
                if (!before.SameContent(selection.Current) || displayedExpired != (selection.Current.Report?.Expired(now) == true))
                    Publish();
                if (!visible) return;
                timer.Interval = selection.Current.NextDelay(now);
                timer.Start();
            });
        }
        catch (OperationCanceledException) { }
    }

    private void Publish()
    {
        var now = DateTimeOffset.UtcNow;
        displayedExpired = selection.Current.Report?.Expired(now) == true;
        presentation?.SetCompactText(selection.Compact(now));
        Changed?.Invoke();
    }

    private void Choose(IModuleContext context)
    {
        if (choosing) return;
        choosing = true;
        var session = active;
        try
        {
            var dialog = new OpenFileDialog
            {
                Title = "选择本地状态文件", Filter = "JSON 状态文件|*.json", CheckFileExists = true,
                Multiselect = false, DereferenceLinks = false, AddToRecent = false, RestoreDirectory = true
            };
            // The panel may collapse while the system dialog is open.
            if (dialog.ShowDialog() != true || active != session) return;
            if (!StatusFile.Accepts(dialog.FileName)) { context.Notify("请选择本机的普通 JSON 文件"); return; }
            Select(context, dialog.FileName);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            context.Notify("暂时无法选择文件，请重试。");
        }
        finally { choosing = false; }
    }

    private void Select(IModuleContext context, string? file)
    {
        if (!context.Write(Source, file)) { context.Notify("文件选择未保存，请重试。"); return; }
        timer.Stop();
        selection.Choose(file);
        Publish();
        // An explicit selection checks once even when the panel is hidden.
        Refresh();
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        if (active == null) selection.Choose(context.Read(Source));
        var root = new StackPanel();
        var name = new TextBlock { TextWrapping = TextWrapping.Wrap, FontWeight = FontWeights.SemiBold };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 12, 0, 12) };
        var clear = ModuleUI.ActionButton("清除选择", () => Select(context, null));
        clear.Margin = new Thickness(8, 0, 0, 0);
        buttons.Children.Add(ModuleUI.ActionButton("选择文件", () => Choose(context), primary: true));
        buttons.Children.Add(clear);
        root.Children.Add(name);
        root.Children.Add(buttons);
        root.Children.Add(new TextBlock { Text = "选择 64 KiB 以内的本机 JSON 文件。卡片或紧凑指示可见时，每 30 秒刷新。",
            TextWrapping = TextWrapping.Wrap });
        return Observe(root, () =>
        {
            name.Text = Path.GetFileName(selection.Path) ?? "尚未选择文件";
            clear.IsEnabled = selection.Path != null;
        });
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var root = new StackPanel();
        var header = new DockPanel();
        var refresh = ModuleUI.ActionButton("刷新", () => { selection.Cancel(); Refresh(); });
        var choose = ModuleUI.ActionButton("选择文件…", () => Choose(context));
        foreach (var action in new[] { refresh, choose })
        {
            DockPanel.SetDock(action, Dock.Right);
            header.Children.Add(action);
        }
        var title = ModuleUI.Metric("", "状态标题");
        title.FontSize = 16;
        title.Margin = new Thickness(0, 0, 8, 0);
        header.Children.Add(title);
        var body = new StackPanel();
        root.Children.Add(header);
        root.Children.Add(body);
        return Observe(root, () =>
        {
            var current = selection.Current;
            var report = current.Report;
            var action = selection.Path == null ? "选择文件…" : "重选…";
            choose.Content = action;
            AutomationProperties.SetName(choose, action);
            refresh.Visibility = selection.Path != null ? Visibility.Visible : Visibility.Collapsed;
            choose.Margin = new Thickness(0, 0, selection.Path != null ? 6 : 0, 0);
            title.Text = report?.Title ?? Path.GetFileName(selection.Path) ?? "选择一份 JSON 文件";
            body.Children.Clear();
            if (report != null)
                foreach (var row in report.Rows) AddRow(body, row);
            var note = Description(current);
            var status = ModuleUI.Status(note, current.Problem != StatusProblem.None || report?.Expired(DateTimeOffset.UtcNow) == true);
            status.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(status);
        });
    }

    private FrameworkElement Observe(FrameworkElement root, Action draw)
    {
        draw();
        root.Loaded += (_, _) => { Changed -= draw; Changed += draw; draw(); };
        root.Unloaded += (_, _) => Changed -= draw;
        return root;
    }

    private static void AddRow(StackPanel parent, StatusRow row)
    {
        var line = new DockPanel { Margin = new Thickness(0, 10, 0, 0) };
        string suffix = row.Status switch { "error" => " · 异常", "warning" => " · 注意", _ => "" };
        var label = ModuleUI.Status(row.Label + suffix, suffix.Length > 0);
        label.MaxWidth = 138;
        label.Margin = new Thickness(0, 0, 12, 0);
        line.Children.Add(label);
        var value = ModuleUI.Status(row.Value);
        value.Foreground = Brushes.White;
        value.FontSize = 14;
        value.TextAlignment = TextAlignment.Right;
        line.Children.Add(value);
        parent.Children.Add(line);
        if (row.Percent is not { } percent) return;
        var bar = ModuleUI.Progress(percent / 100d, row.Label);
        bar.Margin = new Thickness(0, 6, 0, 0);
        parent.Children.Add(bar);
    }

    private string Description(StatusFile data)
    {
        string? issue = data.Problem switch
        {
            StatusProblem.Missing => "找不到所选文件",
            StatusProblem.Invalid => "请检查数据格式",
            StatusProblem.TooLarge => "文件超过 64 KiB",
            StatusProblem.Unavailable => "暂时无法读取文件",
            StatusProblem.Unsupported => "请选择本机的普通 JSON 文件",
            _ => null
        };
        if (data.Report is not { } report)
            return issue ?? (selection.Path == null ? "查看额度、构建进度或服务状态" : "正在读取…");
        var age = report.Expired(DateTimeOffset.UtcNow) ? "已过期 · " : "";
        var stamp = $"{report.UpdatedAt.ToLocalTime():M月d日 HH:mm}";
        return issue == null ? $"{age}更新于 {stamp}" : $"{issue} · {age}上次有效数据 {stamp}";
    }
}
#endif
