using System;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;
using static NotchBase.InputChecks.Program;

namespace NotchBase.InputChecks;

internal static class PluginChecks
{
    public static void Run(Pointer pointer, string exe, string profile)
    {
        var package = Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!,
            "Tests", "Compatibility", "Counter-222-Windows.notchplugin");
        var hash = Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(package)));
        var archive = Path.Combine(profile, "Plugins", hash + ".notchplugin");
        var counter = Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!,
            "build", "windows", "plugins", "DropCount.notchplugin");
        var counterHash = Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(counter)));
        var installedCounter = Path.Combine(profile, "Plugins", counterHash + ".notchplugin");
        var settings = Path.Combine(profile, "settings.json");
        try
        {
            using (var fixture = new CardSource(package))
            {
                pointer.Move(fixture.Position);
                Launch("--startup", process =>
                {
                    // A second ordinary launch asks the running host to open settings.
                    using var second = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = false })!;
                    try { Require(second.WaitForExit(15000) && second.ExitCode == 0, "settings activation forwarded"); }
                    finally { if (!second.HasExited) second.Kill(); }
                    var destination = FindControl(process, "导入模块");
                    Thread.Sleep(250);
                    fixture.DropOn(pointer, destination);
                    var trust = FindControl(process, "我信任此模块的来源", requireEnabled: true);
                    Require(!File.Exists(archive), "a drop alone cannot install a plugin");
                    pointer.Click(trust);
                    Require(!File.Exists(archive), "consent alone cannot install a plugin");
                    Click(process, "安装并启用");
                    Require(SpinWait.SpinUntil(() => File.Exists(archive), 5000), "trusted native package installed");
                    Click(process, "查看模块");
                    Thread.Sleep(550);
                    Increment(process, "1", "installed SDK module responds in standard app");
                    pointer.Move(fixture.Position);
                });
            }

            // The dragged file and its source window are gone. Reopen the published
            // binary and use the installed copy and persisted counter across processes.
            Launch("--startup", process =>
            {
                Require(SavedCount(settings) == "1", "counter value available before reopening");
                pointer.Move(pointer.Top);
                Require(SpinWait.SpinUntil(() => IslandChecks.Hit(new(pointer.Top.X, pointer.Top.Y + 95), process), 3500),
                    "top edge reopens the installed module");
                Thread.Sleep(450);
                Increment(process, "2", "plugin and data survive process restart");
            });
            Launch(counter, process =>
            {
                Click(process, "我信任此模块的来源");
                Click(process, "安装并启用");
                Require(SpinWait.SpinUntil(() => File.Exists(installedCounter), 5000), "installed the Module Kit drop example");
                Thread.Sleep(450);
                var target = FindControl(process, "拖入文件或文字");
                Require(IslandChecks.Hit(target, process), "the receiving card is visible");
                using (var file = new CardSource()) file.DropOn(pointer, target);
                target = FindControl(process, "1 个文件或文件夹");

                // Wait out the reveal hold over the result. During the next drag,
                // the unpinned panel must stay open even outside the close delay.
                Thread.Sleep(3700);
                using (var text = new CardSource(text: "合成文字")) text.DropOn(pointer, target, expandedHost: process);
                FindControl(process, "4 个字符");
                Require(SavedCount(settings) == "2" && !File.Exists(Path.Combine(profile, "file-shelf.json")) &&
                    !File.Exists(Path.Combine(profile, "text-shelf.json")),
                    "two cross-process card drops leave the installed legacy counter and retired lists untouched");
            });
            Launch("--safe-mode", process => FindControl(process, "安全模式 · 原生模块已暂停"));
        }
        finally
        {
            pointer.Release();
            if (File.Exists(archive)) File.Delete(archive);
            if (File.Exists(installedCounter)) File.Delete(installedCounter);
            File.Delete(settings);
        }

        void Launch(string option, Action<int> run)
        {
            using var app = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = false, ArgumentList = { option } })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && !app.HasExited, $"standard host started {Path.GetFileName(option)}");
                run(app.Id);
            }
            finally
            {
                if (!app.HasExited) app.Kill();
                Require(app.WaitForExit(5000), "test instance stopped");
            }
        }

        void Increment(int process, string expected, string check)
        {
            // A window hit alone can also be a different card in the same scroll viewport.
            const string name = "加一次";
            var point = FindControl(process, name, requireEnabled: true);
            pointer.Move(point);
            var target = Task.Run(() =>
            {
                var current = AutomationElement.FromPoint(new System.Windows.Point(point.X, point.Y));
                for (int i = 0; current != null && i < 6; ++i)
                {
                    if (current.Current.ProcessId != process) return "another window";
                    if (current.Current.ControlType == ControlType.Button)
                        return current.Current.Name == name ? name : "different button";
                    current = TreeWalker.ControlViewWalker.GetParent(current);
                }
                return "outside button";
            }).GetAwaiter().GetResult();
            Require(target == name, $"counter pointer target {point} ({target})");
            pointer.Click(point);
            Require(SpinWait.SpinUntil(() => SavedCount(settings) == expected, 5000), check);
        }

        void Click(int process, string name)
        {
            pointer.Click(FindControl(process, name, requireEnabled: true));
        }
    }
}
