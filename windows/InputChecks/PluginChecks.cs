using System;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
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
                    fixture.DropOnSettings(pointer, destination);
                    var trust = FindControl(process, "我信任此模块的来源");
                    Require(!File.Exists(archive), "a drop alone cannot install a plugin");
                    pointer.Press(trust);
                    pointer.Release();
                    Require(!File.Exists(archive), "consent alone cannot install a plugin");
                    Click(process, "安装并启用");
                    Require(SpinWait.SpinUntil(() => File.Exists(archive), 5000), "trusted native package installed");
                    Click(process, "查看模块");
                    Thread.Sleep(550);
                    Click(process, "加一次");
                    Require(SpinWait.SpinUntil(() => SavedCount(settings) == "1", 5000), "installed SDK module responds in standard app");
                    pointer.Move(fixture.Position);
                });
            }

            // The dragged file and its source window are gone. Reopen the published
            // binary and use the installed copy and persisted counter across processes.
            Launch("--startup", process =>
            {
                Require(SavedCount(settings) == "1", "counter value available before reopening");
                Click(process, "查看CPU 与内存");
                Thread.Sleep(450);
                Click(process, "加一次");
                Require(SpinWait.SpinUntil(() => SavedCount(settings) == "2", 5000), "plugin and data survive process restart");
            });
            Launch("--safe-mode", process => FindControl(process, "安全模式 · 原生模块已暂停"));
        }
        finally
        {
            pointer.Release();
            if (File.Exists(archive)) File.Delete(archive);
            File.Delete(settings);
        }

        void Launch(string option, Action<int> run)
        {
            using var app = Process.Start(new ProcessStartInfo(exe, option) { UseShellExecute = false })!;
            try
            {
                Require(app.WaitForInputIdle(15000) && !app.HasExited, $"standard host started {option}");
                run(app.Id);
            }
            finally
            {
                if (!app.HasExited) app.Kill();
                Require(app.WaitForExit(5000), "test instance stopped");
            }
        }

        void Click(int process, string name)
        {
            pointer.Press(FindControl(process, name));
            pointer.Release();
        }
    }
}
