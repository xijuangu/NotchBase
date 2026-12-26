using NotchBase.Core;

internal static class ModuleFixtures
{
    public static readonly ModuleInfo[] Local =
    [
        new(Workspace.Monitor, "CPU 与内存", "", ""),
        new(Workspace.Timer, "专注计时", "", ""),
        new(Workspace.Links, "常用入口", "", "")
    ];

    public static Workspace Open(Preferences options, IEnumerable<ModuleInfo>? extensions = null) =>
        new(options, extensions, Local);

    public static Func<string, int> Priorities(bool busy) =>
        id => id == Workspace.Monitor ? 1 : busy && id == Workspace.Timer ? 2 : 0;
}
