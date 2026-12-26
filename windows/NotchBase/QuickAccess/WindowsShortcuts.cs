using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using Microsoft.Win32;

namespace NotchBase.QuickAccess;

internal static class WindowsShortcuts
{
    public static IReadOnlyList<string>? Pick(bool folder)
    {
        if (folder)
        {
            var selector = new OpenFolderDialog { Title = "选择文件夹", Multiselect = true };
            return selector.ShowDialog() == true ? selector.FolderNames : null;
        }
        var files = new OpenFileDialog
        {
            Multiselect = true, CheckFileExists = true, DereferenceLinks = false,
            Title = "添加应用或文件"
        };
        return files.ShowDialog() == true ? files.FileNames : null;
    }

    internal static void Launch(string path, bool reveal = false)
    {
        if (!File.Exists(path) && !Directory.Exists(path)) throw new FileNotFoundException("找不到此入口指向的文件或文件夹，请检查路径。");
        if (reveal)
        {
            var args = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"))
            {
                UseShellExecute = false
            };
            args.ArgumentList.Add("/select,");
            args.ArgumentList.Add(path);
            Process.Start(args)?.Dispose();
        }
        else Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
    }

    public static void Terminal(string path, string preferred)
    {
        var folder = Directory.Exists(path) ? path : File.Exists(path) ? Path.GetDirectoryName(path) : null;
        if (folder == null || !Directory.Exists(folder)) throw new DirectoryNotFoundException("找不到文件夹，请检查入口指向的路径。");
        string wt = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "WindowsApps", "wt.exe");
        string shell = preferred == "auto" ? File.Exists(wt) ? "wt" : "powershell" : preferred;
        string exe = shell switch
        {
            "wt" when File.Exists(wt) => wt,
            "wt" => throw new FileNotFoundException("找不到 Windows Terminal。请在「常用入口」设置中选择其他终端。"),
            "cmd" => Path.Combine(Environment.SystemDirectory, "cmd.exe"),
            _ => Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe")
        };
        var start = new ProcessStartInfo(exe) { UseShellExecute = false, WorkingDirectory = folder };
        // No shell command strings. Even project names with semicolons and spaces are just the working directory.
        if (shell == "wt") { start.ArgumentList.Add("-d"); start.ArgumentList.Add("."); }
        Process.Start(start)?.Dispose();
    }
}
