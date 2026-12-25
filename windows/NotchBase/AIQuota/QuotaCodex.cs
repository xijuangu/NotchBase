using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace NotchBase.AIQuota;

internal static class QuotaCodex
{
    public static ProcessStartInfo? Locate()
    {
        // npm's Windows launcher is a shell script. Use its native executable
        // directly, including both current and earlier vendor layouts.
        var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        bool arm = RuntimeInformation.OSArchitecture == Architecture.Arm64;
        string target = arm ? "aarch64-pc-windows-msvc" : "x86_64-pc-windows-msvc";
        string package = arm ? "codex-win32-arm64" : "codex-win32-x64";
        var roots = new List<string>
        {
            Path.Combine(profile, ".local", "bin"), Path.Combine(appData, "npm"),
            Path.Combine(local, "Microsoft", "WinGet", "Links"), Path.Combine(local, "Microsoft", "WindowsApps")
        };
        roots.AddRange((Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'));
        foreach (var root in roots)
        {
            if (!Path.IsPathFullyQualified(root) || root.StartsWith(@"\\", StringComparison.Ordinal) ||
                root.Equals(Environment.CurrentDirectory, StringComparison.OrdinalIgnoreCase)) continue;
            string direct = Path.Combine(root, "codex.exe");
            if (File.Exists(direct)) return new(direct) { WorkingDirectory = profile };
            string scope = Path.Combine(root, "node_modules", "@openai");
            string cli = Path.Combine(scope, "codex");
            foreach (string folder in new[] { Path.Combine(cli, "node_modules", "@openai", package),
                Path.Combine(scope, package), cli })
            foreach (string bin in new[] { "bin", "codex" })
            {
                string native = Path.Combine(folder, "vendor", target, bin, "codex.exe");
                if (File.Exists(native)) return new(native) { WorkingDirectory = profile };
            }
        }
        return null;
    }

    public static async Task<QuotaResult> ReadAsync(Func<ProcessStartInfo?> command, CancellationToken token)
    {
        try
        {
            var start = command();
            if (start == null) return QuotaResult.Failed("请先安装 Codex CLI 并登录");
            return await QueryAsync(start, token).ConfigureAwait(false);
        }
        catch (Exception error) when (error is Win32Exception or UnauthorizedAccessException)
        { return QuotaResult.Failed("无法启动 Codex CLI，请检查安装"); }
        catch (Exception error) when (error is JsonException or IOException or InvalidOperationException or InvalidDataException)
        { return QuotaResult.Failed("无法读取 Codex 用量，请检查 CLI 版本"); }
    }

    private static async Task<QuotaResult> QueryAsync(ProcessStartInfo start, CancellationToken token)
    {
        start.ArgumentList.Add("app-server");
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        start.RedirectStandardInput = start.RedirectStandardOutput = start.RedirectStandardError = true;
        start.StandardInputEncoding = start.StandardOutputEncoding = new UTF8Encoding(false);
        using var process = Process.Start(start)!;
        // Some Windows pipe reads complete only when the child closes its end.
        void Stop()
        {
            try { if (!process.HasExited) process.Kill(entireProcessTree: true); }
            catch (Exception error) when (error is Win32Exception or InvalidOperationException or AggregateException) { }
        }
        using var stop = token.Register(Stop);
        try
        {
            _ = process.StandardError.BaseStream.CopyToAsync(Stream.Null, token);
            var input = process.StandardInput;
            var output = process.StandardOutput;
            await input.WriteLineAsync("""{"method":"initialize","id":1,"params":{"clientInfo":{"name":"notchbase","title":"NotchBase","version":"1.0.0"}}}""").ConfigureAwait(false);
            if ((await Reply(output, 1, token).ConfigureAwait(false)).ValueKind != JsonValueKind.Object)
                return QuotaResult.Failed("请更新 Codex CLI");
            await input.WriteLineAsync("""{"method":"initialized","params":{}}""").ConfigureAwait(false);
            await input.WriteLineAsync("""{"method":"account/rateLimits/read","id":2}""").ConfigureAwait(false);
            var result = await Reply(output, 2, token).ConfigureAwait(false);
            return result.ValueKind == JsonValueKind.Object ? Windows(result)
                : QuotaResult.Failed("请在 Codex CLI 登录 ChatGPT 账户");
        }
        finally
        {
            Stop();
        }
    }

    private static async Task<JsonElement> Reply(StreamReader output, int id, CancellationToken token)
    {
        var buffer = new char[2048];
        var line = new StringBuilder();
        for (int remaining = 256 * 1024; remaining > 0; )
        {
            int count = await output.ReadAsync(buffer.AsMemory(0, Math.Min(remaining, buffer.Length)), token)
                .ConfigureAwait(false);
            if (count == 0) throw new EndOfStreamException();
            remaining -= count;
            for (int index = 0; index < count; index++)
            {
                if (buffer[index] != '\n') { line.Append(buffer[index]); continue; }
                using var json = JsonDocument.Parse(line.ToString());
                line.Clear();
                var reply = json.RootElement;
                if (reply.Field("id") is { ValueKind: JsonValueKind.Number } key && key.TryGetInt32(out int actual) &&
                    actual == id) return reply.Field("result").Clone();
            }
        }
        throw new InvalidDataException();
    }

    private static QuotaResult Windows(JsonElement result)
    {
        const string missing = "请在 Codex 里用 /status 检查当前账户的用量窗口";
        var bucket = result.Field("rateLimitsByLimitId").Field("codex");
        if (bucket.ValueKind != JsonValueKind.Object) bucket = result.Field("rateLimits");
        if (bucket.ValueKind != JsonValueKind.Object) return QuotaResult.Failed(missing);
        List<QuotaValue> values = [];
        foreach (var name in new[] { "primary", "secondary" })
        {
            if (!bucket.TryGetProperty(name, out var window) || window.ValueKind != JsonValueKind.Object ||
                !window.TryGetProperty("usedPercent", out var usage) || usage.ValueKind != JsonValueKind.Number ||
                !usage.TryGetDecimal(out var used) || used is < 0 or > 100) continue;
            int? minutes = window.TryGetProperty("windowDurationMins", out var duration) && duration.ValueKind == JsonValueKind.Number &&
                duration.TryGetInt32(out var length) && length > 0 ? length : null;
            long? reset = window.TryGetProperty("resetsAt", out var date) && date.ValueKind == JsonValueKind.Number &&
                date.TryGetInt64(out var seconds) && seconds is > 0 and <= 253402300799 ? seconds : null;
            values.Add(new(100m - used, QuotaUnit.Percent, minutes, reset));
        }
        return values.Count == 0 ? QuotaResult.Failed(missing) : new([.. values]);
    }
}
