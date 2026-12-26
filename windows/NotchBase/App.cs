using System;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;
using NotchBase.Core;

[assembly: System.Runtime.CompilerServices.InternalsVisibleTo("NotchBase.DesktopChecks")]

namespace NotchBase.Desktop;

internal sealed class App : Application
{
    [STAThread]
    public static int Main(string[] args)
    {
        var app = new App { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        bool startup = args is ["--startup"];
        bool safe = args is ["--safe-mode"];
        string request = "";
        if (args.Length != 0 && !startup && !safe)
        {
            if (args.Length != 1 || !ModuleFiles.Accepts(args[0]))
            {
                MessageBox.Show(ModuleFiles.Help, "NotchBase");
                return 2;
            }
            request = args[0];
        }
        using var instance = new Mutex(true, @"Local\NotchBase.Desktop.2", out var first);
        if (!first)
        {
            if (safe)
            {
                MessageBox.Show("请先右键点击任务栏通知区域的 NotchBase 图标，选择「退出 NotchBase」，再启用安全模式。", "NotchBase");
                return 1;
            }
            if (startup || LaunchBroker.Forward(request)) return 0;
            MessageBox.Show("NotchBase 正在启动，请稍后再试。", "NotchBase");
            return 1;
        }
        try
        {
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!Path.IsPathFullyQualified(local))
                throw new IOException("无法定位当前账户的本地应用数据目录。请检查账户权限后重试。");
            string root = Path.Combine(local, "NotchBase");
            var fresh = !File.Exists(Path.Combine(root, "settings.json"));
            using var host = new DesktopHost(new StateStore(root), safeMode: safe);
            using var broker = new LaunchBroker(app.Dispatcher, path =>
            {
                if (path.Length == 0) host.OpenSettings();
                else host.ImportModule(path);
            });
            app.SessionEnding += (_, e) => e.Cancel = !host.CanExit();
            app.Startup += (_, _) =>
            {
                host.Start(fresh && !startup && !safe && request.Length == 0);
                if (safe) host.OpenSettings();
                if (request.Length != 0) host.ImportModule(request);
            };
            return app.Run();
        }
        catch (Exception e)
        {
            MessageBox.Show($"无法启动 NotchBase。\n\n{e.Message}", "NotchBase", MessageBoxButton.OK, MessageBoxImage.Warning);
            return 1;
        }
        finally { instance.ReleaseMutex(); }
    }
}

/// Deliver only an import request or a request to display settings to this user's session.
internal sealed class LaunchBroker : IDisposable
{
    private const int Limit = 128 * 1024;
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private static readonly string Pipe = $"NotchBase-{System.Diagnostics.Process.GetCurrentProcess().SessionId}-2";
    private readonly CancellationTokenSource stop = new();

    public LaunchBroker(Dispatcher ui, Action<string> opened)
    {
        _ = Listen(ui, opened, stop.Token);
    }

    public static bool Forward(string path)
    {
        try
        {
            using var pipe = new NamedPipeClientStream(".", Pipe, PipeDirection.InOut, PipeOptions.CurrentUserOnly | PipeOptions.Asynchronous);
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var bytes = Utf8.GetBytes(path);
            if (bytes.Length > Limit) return false;
            pipe.Connect(3600);
            pipe.Write(BitConverter.GetBytes(bytes.Length));
            pipe.Write(bytes);
            var ack = new byte[1];
            pipe.ReadExactlyAsync(ack, timeout.Token).AsTask().GetAwaiter().GetResult();
            return ack[0] == 1;
        }
        catch (Exception e) when (e is IOException or TimeoutException or UnauthorizedAccessException or OperationCanceledException)
        {
            return false;
        }
    }

    private static async Task Listen(Dispatcher ui, Action<string> opened, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try
            {
                using var pipe = new NamedPipeServerStream(Pipe, PipeDirection.InOut, 1,
                    PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(token).ConfigureAwait(false);
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
                timeout.CancelAfter(2500);
                byte[] header = new byte[4];
                await pipe.ReadExactlyAsync(header, timeout.Token).ConfigureAwait(false);
                var size = BitConverter.ToInt32(header);
                if (size is < 0 or > Limit) continue;
                byte[] bytes = new byte[size];
                await pipe.ReadExactlyAsync(bytes, timeout.Token).ConfigureAwait(false);
                string path;
                try { path = Utf8.GetString(bytes); }
                catch (DecoderFallbackException) { continue; }
                if (path.Length != 0 && !ModuleFiles.Accepts(path)) continue;
                _ = ui.BeginInvoke(() => opened(path));
                await pipe.WriteAsync(new byte[] { 1 }, timeout.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) { if (token.IsCancellationRequested) return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                await Task.Delay(120).ConfigureAwait(false);
            }
        }
    }

    public void Dispose()
    {
        stop.Cancel();
        stop.Dispose();
    }
}
