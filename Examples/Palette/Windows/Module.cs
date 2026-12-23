using System.IO;
#if WINDOWS
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using NotchBase.SDK;

// 与影片 Mac 模块配套的 Windows 练习。用 v2.5.0 开发包独立编译。
[NotchModule("org.example.tidepalette", "我的取色板", Icon = "\uE790", Summary = "从一张本机图片提取主色，点色块复制")]
public sealed class PaletteModule : IFileDropReceiver
{
    // 试着替换这两行。色数用 5 或 3，复制格式用 Hex、Rgb 或 Css。
    private const int ColorCount = 5;
    private const CopyFormat Format = CopyFormat.Hex;

    private readonly List<WeakReference<UniformGrid>> views = [];
    private IModuleContext? host;
    private CancellationTokenSource? pending;
    private Swatch[] colors = [];
    private string? status;

    public void Activate(IModuleContext context) => host = context;
    public void Deactivate()
    {
        host = null;
        pending?.Cancel();
        pending = null;
        Show([], null);
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var row = new UniformGrid { Rows = 1, MinHeight = 78 };
        views.RemoveAll(item => !item.TryGetTarget(out _));
        views.Add(new(row));
        Draw(row);
        return row;
    }

    public bool ReceiveFiles(IReadOnlyList<string> paths)
    {
        if (host == null || paths.Count != 1 || !Photo.Accepts(paths[0])) return false;
        pending?.Cancel();
        pending = new();
        Show([], "正在取色…");
        _ = LoadAsync(paths[0], pending);
        return true;
    }

    // The host calls ReceiveFiles on the UI thread. Resume there, ignoring superseded drops.
    private async Task LoadAsync(string path, CancellationTokenSource source)
    {
        try
        {
            var result = await Task.Run(() => Photo.Read(path, ColorCount, source.Token), source.Token);
            if (pending == source) Show(result, result.Length == 0 ? "没有可提取的颜色" : null);
        }
        catch (OperationCanceledException) { }
        catch (Exception e)
        {
            if (pending == source)
                Show([], e is InvalidDataException ? e.Message : "请换一张本机 PNG 或 JPEG 图片");
        }
        finally
        {
            if (pending == source) pending = null;
            source.Dispose();
        }
    }

    private void Show(Swatch[] result, string? message)
    {
        colors = result;
        status = message;
        views.RemoveAll(item => !item.TryGetTarget(out _));
        foreach (var item in views)
            if (item.TryGetTarget(out var row)) Draw(row);
    }

    private void Draw(UniformGrid row)
    {
        row.Children.Clear();
        if (colors.Length == 0)
        {
            var text = ModuleUI.Status(status ?? $"拖入 PNG 或 JPEG，提取至多 {ColorCount} 色 · {Format.ToString().ToUpperInvariant()}");
            text.HorizontalAlignment = HorizontalAlignment.Center;
            row.Children.Add(text);
            return;
        }
        for (int i = 0; i < colors.Length; i++)
        {
            var color = colors[i];
            var value = color.CopyText(i, Format);
            var cell = ModuleUI.ActionButton(color.Hex, () => Copy(value));
            cell.Height = 78;
            cell.MinWidth = 0;
            cell.Margin = new Thickness(2);
            cell.Padding = new Thickness(0);
            cell.Background = Brushes.Transparent;
            var tile = new StackPanel();
            tile.SetBinding(FrameworkElement.WidthProperty, new System.Windows.Data.Binding("ActualWidth") { Source = cell });
            tile.Children.Add(new Border
            {
                Background = new SolidColorBrush(Color.FromRgb(color.R, color.G, color.B)),
                Height = 54, CornerRadius = new CornerRadius(8),
                BorderBrush = new SolidColorBrush(Color.FromArgb(32, 255, 255, 255)), BorderThickness = new Thickness(1)
            });
            tile.Children.Add(new TextBlock
            {
                Text = color.Hex, Foreground = Brushes.White, FontSize = 10.5, TextAlignment = TextAlignment.Center,
                FontFamily = new FontFamily("Consolas"), Margin = new Thickness(1, 6, 1, 0)
            });
            cell.Content = tile;
            AutomationProperties.SetName(cell, $"复制 {value}");
            cell.ToolTip = $"复制 {value}";
            row.Children.Add(cell);
        }
    }

    private void Copy(string value)
    {
        if (host == null) return;
        try { Clipboard.SetText(value); }
        catch (System.Runtime.InteropServices.ExternalException) { host.Notify("复制失败，请再试一次"); return; }
        host.Notify("已复制 " + value);
    }
}

internal static class Photo
{
    private const int Limit = 32 * 1024 * 1024;

    public static bool Accepts(string path) =>
        path.Length is > 3 and <= 4096 && char.IsAsciiLetter(path[0]) && path[1] == ':' &&
        (path[2] is '\\' or '/') && !path.Contains('\0') && !path.AsSpan(2).Contains(':') &&
        !path.Split('\\', '/').Contains("..") && Path.GetExtension(path).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg";

    public static Swatch[] Read(string path, int count, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        // Check parents from the drive down before opening a local file, as in LocalStatus.
        if (!Accepts(path) || new DriveInfo(Path.GetPathRoot(path)!).DriveType is not
            (DriveType.Fixed or DriveType.Removable or DriveType.Ram)) throw new IOException();
        var file = new FileInfo(Path.GetFullPath(path));
        var parents = new Stack<string>();
        for (var dir = file.Directory; dir != null; dir = dir.Parent) parents.Push(dir.FullName);
        const FileAttributes skip = FileAttributes.ReparsePoint | FileAttributes.Device | FileAttributes.Offline;
        foreach (var parent in parents)
            if ((File.GetAttributes(parent) & skip) != 0) throw new IOException();
        if ((file.Attributes & (skip | FileAttributes.Directory)) != 0) throw new IOException();

        using var stream = file.OpenRead();
        if (stream.Length is <= 0 or > Limit) throw new InvalidDataException("请选择 32 MiB 以内的图片");
        var codec = BitmapDecoder.Create(stream, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
        if (codec is not (PngBitmapDecoder or JpegBitmapDecoder)) throw new IOException();
        var frame = codec.Frames[0];
        int w = frame.PixelWidth, h = frame.PixelHeight;
        if (w <= 0 || h <= 0 || w > 64_000_000 / h) throw new InvalidDataException("请选择 6400 万像素以内的图片");
        token.ThrowIfCancellationRequested();
        stream.Position = 0;
        var image = new BitmapImage();
        image.BeginInit();
        image.StreamSource = stream;
        image.CacheOption = BitmapCacheOption.OnLoad;
        if (w >= h) image.DecodePixelWidth = Math.Min(w, 192);
        else image.DecodePixelHeight = Math.Min(h, 192);
        image.EndInit();
        w = image.PixelWidth;
        h = image.PixelHeight;
        if (w is <= 0 or > 192 || h is <= 0 or > 192) throw new IOException();
        var pixels = new byte[4 * w * h];
        new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0).CopyPixels(pixels, 4 * w, 0);
        token.ThrowIfCancellationRequested();
        return Palette.Extract(pixels, count, token);
    }
}

#endif

internal enum CopyFormat { Hex, Rgb, Css }

internal readonly record struct Swatch(byte R, byte G, byte B)
{
    public string Hex => $"#{R:X2}{G:X2}{B:X2}";
    public string CopyText(int index, CopyFormat format) => format switch
    {
        CopyFormat.Rgb => $"rgb({R}, {G}, {B})",
        CopyFormat.Css => $"--tide-{index + 1}: {Hex};",
        _ => Hex
    };
}

// Pick pixels nearest to the centers in OKLab, preserving the artwork's own colors.
internal static class Palette
{
    private readonly record struct Lab(double L, double A, double B)
    {
        public static Lab From(Swatch color)
        {
            static double Linear(byte x)
            {
                var v = x / 255.0;
                return v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
            }
            double r = Linear(color.R), g = Linear(color.G), b = Linear(color.B);
            double l = Math.Cbrt(0.4122214708*r + 0.5363325363*g + 0.0514459929*b);
            double m = Math.Cbrt(0.2119034982*r + 0.6806995451*g + 0.1073969566*b);
            double s = Math.Cbrt(0.0883024619*r + 0.2817188376*g + 0.6299787005*b);
            return new(0.2104542553*l + 0.7936177850*m - 0.0040720468*s,
                       1.9779984951*l - 2.4285922050*m + 0.4505937099*s,
                       0.0259040371*l + 0.7827717662*m - 0.8086757660*s);
        }
        public double Distance(Lab p) => (L-p.L)*(L-p.L) + (A-p.A)*(A-p.A) + (B-p.B)*(B-p.B);
    }

    public static Swatch[] Extract(ReadOnlySpan<byte> bgra, int count, CancellationToken token)
    {
        if (count is < 1 or > 5) throw new InvalidDataException("色数请设为 1 到 5");
        var samples = new List<Swatch>(bgra.Length / 4);
        for (int i = 0; i < bgra.Length; i += 4)
            if (bgra[i + 3] >= 96) samples.Add(new(bgra[i + 2], bgra[i + 1], bgra[i]));
        if (samples.Count == 0) return [];

        var points = samples.Select(Lab.From).ToArray();
        var keys = samples.Select(c => ((c.R >> 4) << 8) | ((c.G >> 4) << 4) | (c.B >> 4)).ToArray();
        var bins = new int[4096];
        foreach (int k in keys) bins[k]++;
        var indices = Enumerable.Range(0, points.Length);
        var centers = new List<Lab> { points[indices.MaxBy(i => bins[keys[i]])] };
        var nearest = Enumerable.Repeat(double.PositiveInfinity, points.Length).ToArray();
        while (centers.Count < count)
        {
            token.ThrowIfCancellationRequested();
            int best = -1;
            double score = 0;
            foreach (int i in indices)
            {
                nearest[i] = Math.Min(nearest[i], points[i].Distance(centers[^1]));
                if (nearest[i] < 0.000625) continue;
                double weight = nearest[i] * Math.Sqrt(bins[keys[i]]);
                if (weight > score) { best = i; score = weight; }
            }
            if (best < 0) break;
            centers.Add(points[best]);
        }

        var labels = Enumerable.Repeat(-1, points.Length).ToArray();
        for (int pass = 0; pass < 14; pass++)
        {
            token.ThrowIfCancellationRequested();
            var sums = new Lab[centers.Count];
            var sizes = new int[centers.Count];
            bool changed = false;
            foreach (int i in indices)
            {
                int best = 0;
                double cost = double.PositiveInfinity;
                for (int j = 0; j < centers.Count; j++)
                {
                    double distance = points[i].Distance(centers[j]);
                    if (distance < cost) { best = j; cost = distance; }
                }
                if (labels[i] != best) { changed = true; labels[i] = best; }
                var p = points[i];
                var total = sums[best];
                sums[best] = new(total.L + p.L, total.A + p.A, total.B + p.B);
                sizes[best]++;
            }
            if (!changed) break;
            for (int j = 0; j < centers.Count; j++)
            {
                int n = sizes[j];
                if (n > 0) centers[j] = new(sums[j].L / n, sums[j].A / n, sums[j].B / n);
            }
        }
        return indices.GroupBy(i => labels[i])
            .Select(group => group.MinBy(i => points[i].Distance(centers[group.Key])))
            .OrderBy(i => points[i].L).Select(i => samples[i]).ToArray();
    }
}
