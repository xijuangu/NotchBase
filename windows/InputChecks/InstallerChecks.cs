using System;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Windows.Automation;
using static NotchBase.InputChecks.Program;

namespace NotchBase.InputChecks;

// Exercise a normal settings save in the installed app without moving the cursor.
// The installer test owns this exact process and has already verified its payload.
internal static class InstallerChecks
{
    public static int SaveAndExit(string process, string digest)
    {
        try
        {
            var root = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var program = Path.Combine(root, "Programs", "NotchBase", "NotchBase.exe");
            var path = Path.Combine(root, "NotchBase", "settings.json");
            using var app = Process.GetProcessById(int.Parse(process));
            Require(string.Equals(app.MainModule?.FileName, program, StringComparison.OrdinalIgnoreCase) &&
                Process.GetProcessesByName("NotchBase").Length == 1 &&
                Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path))) == digest,
                "only the installer's own process and unmodified test profile");

            ExitFromSettings(program, app);
            return 0;
        }
        catch (Exception error) { Console.Error.WriteLine(error); return 1; }
    }

    internal static void ExitFromSettings(string program, Process app)
    {
        using var second = Process.Start(new ProcessStartInfo(program) { UseShellExecute = false })!;
        try
        {
            Require(second.WaitForExit(15000) && second.ExitCode == 0 && !app.HasExited,
                "the installed program opens settings in its existing instance");
        }
        finally { if (!second.HasExited) second.Kill(); }

        var owner = new AndCondition(new PropertyCondition(AutomationElement.ProcessIdProperty, app.Id),
            new PropertyCondition(AutomationElement.NameProperty, "NotchBase 设置"));
        var exit = new AndCondition(new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button),
            new PropertyCondition(AutomationElement.NameProperty, "退出 NotchBase"));
        InvokePattern? command = null;
        Require(SpinWait.SpinUntil(() =>
        {
            try
            {
                var window = AutomationElement.RootElement.FindFirst(TreeScope.Children, owner);
                var button = window?.FindFirst(TreeScope.Descendants, exit);
                if (button == null || !button.Current.IsEnabled) return false;
                command = button.GetCurrentPattern(InvokePattern.Pattern) as InvokePattern;
                return command != null;
            }
            catch (ElementNotAvailableException) { return false; }
        }, 15000), "the installed settings window has an enabled Exit action");
        command!.Invoke();
        Require(app.WaitForExit(15000), "a normal exit saves the installed profile");
    }
}
