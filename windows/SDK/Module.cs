using System.Globalization;
using System.Text;
using System.Windows;

namespace NotchBase.SDK;

/// <summary>Metadata is available before the host constructs an enabled module.</summary>
[AttributeUsage(AttributeTargets.Class, Inherited = false)]
public sealed class NotchModuleAttribute(string id, string title) : Attribute
{
    public string Id { get; } = id;
    public string Title { get; } = title;
    public string Summary { get; set; } = "原生模块";
    public string Icon { get; set; } = "\uE74C";
}

/// <summary>UI-thread access to the current module's options and feedback.</summary>
public interface IModuleContext
{
    string? Read(string key);
    /// <summary>Use null to forget a key. Returns false after deactivation or a failed save.</summary>
    bool Write(string key, string? value);
    void Notify(string message);
}

/// <summary>
/// Optional presentation capability on the context supplied to Activate.
/// Access on the UI thread until Deactivate. One instance serves all views.
/// </summary>
public interface IModulePresentation
{
    /// <summary>True while the compact indicator or any part of the card is on screen.</summary>
    bool IsVisible { get; }
    /// <summary>Start or stop rendering when visibility changes. Keep deadline timers separate.</summary>
    event Action<bool>? VisibilityChanged;
    /// <summary>Recheck absolute deadlines after Windows resumes from sleep.</summary>
    event Action? Resumed;
    /// <summary>Show a single line up to 24 UTF-16 units. Null or invalid text restores the title.</summary>
    void SetCompactText(string? text);
    /// <summary>Ask to show this card briefly without focus. The host may decline.</summary>
    bool RequestReveal();
}

/// <summary>Use a public, parameterless constructor. Each view belongs to one presentation.</summary>
public interface INotchModule
{
    void Activate(IModuleContext context) { }
    FrameworkElement CreateView(IModuleContext context);
    void Deactivate() { }
}

public interface IConfigurableModule : INotchModule
{
    /// <summary>Imported settings are available while the module is active. Commit edits through the supplied context.</summary>
    FrameworkElement CreateSettingsView(IModuleContext context);
}

/// <summary>Optional on a configurable module's active context since NotchBase 2.9.0.</summary>
public interface IModuleSettingsHost
{
    /// <summary>
    /// Call on the UI thread from a user action on the visible card to open this module's settings.
    /// Returns true if presented, including cancellation. The host can decline a request.
    /// </summary>
    bool RequestSettings();
}

/// <summary>
/// Use a stable, unique ID of up to 80 UTF-16 units and a single-line title of up to 40 units.
/// The host resolves that ID again when the user selects the action.
/// </summary>
public sealed record ModuleAction(string Id, string Title, Action Invoke)
{
    /// <summary>
    /// Keep six distinct IDs and titles (eight for IExtendedModuleActions) among the first 64 entries.
    /// Provider exceptions propagate to the caller so it can report the affected module.
    /// </summary>
    public static IReadOnlyList<ModuleAction> AvailableFrom(IModuleActionProvider provider)
    {
        var offered = provider.ModuleActions;
        if (offered == null) return [];
        int maximum = provider is IExtendedModuleActions ? 8 : 6;
        var result = new List<ModuleAction>(maximum);
        int limit = Math.Min(64, offered.Count);
        for (int i = 0; i < limit && result.Count < maximum; i++)
        {
            var item = offered[i];
            if (item?.Invoke == null || !Valid(item.Id, 80) || !Valid(item.Title, 40) ||
                result.Any(other => other.Id == item.Id || other.Title == item.Title)) continue;
            result.Add(item);
        }
        return result;
    }

    private static bool Valid(string? text, int limit)
    {
        if (text is not { Length: > 0 } || text.Length > limit || text != text.Trim()) return false;
        bool visible = false;
        foreach (var rune in text.EnumerateRunes())
        {
            var category = Rune.GetUnicodeCategory(rune);
            if (rune == Rune.ReplacementChar || category is UnicodeCategory.Control or UnicodeCategory.Format or
                UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator or UnicodeCategory.PrivateUse or
                UnicodeCategory.OtherNotAssigned || rune.Value is 0x034f or 0x115f or 0x1160 or 0x3164 or 0xffa0) return false;
            if (category is not (UnicodeCategory.NonSpacingMark or UnicodeCategory.EnclosingMark or
                UnicodeCategory.SpacingCombiningMark or UnicodeCategory.SpaceSeparator)) visible = true;
        }
        return visible;
    }
}

/// <summary>Declare actions in format 2. The host reads up to six choices on demand on the UI thread.</summary>
public interface IModuleActionProvider : INotchModule
{
    IReadOnlyList<ModuleAction> ModuleActions { get; }
}

/// <summary>Declare fileDrop in format 2. Return true when the module accepts the dropped files.</summary>
public interface IFileDropReceiver : INotchModule
{
    bool ReceiveFiles(IReadOnlyList<string> paths);
}

/// <summary>Declare textDrop in format 2. Return true when the module accepts the dropped text.</summary>
public interface ITextDropReceiver : INotchModule
{
    bool ReceiveText(string text);
}

/// <summary>Declare compactNotices to post through the context provided to Activate.</summary>
public interface ICompactNoticeProvider : INotchModule { }

public static class ModuleCapabilities
{
    /// <summary>Get the format 2 capability names in a fixed order without constructing the module.</summary>
    public static IReadOnlyList<string> ImplementedBy(Type type)
    {
        var names = new List<string>(5);
        if (typeof(IModuleActionProvider).IsAssignableFrom(type)) names.Add("actions");
        if (typeof(IFileDropReceiver).IsAssignableFrom(type)) names.Add("fileDrop");
        if (typeof(ITextDropReceiver).IsAssignableFrom(type)) names.Add("textDrop");
        if (typeof(ICompactNoticeProvider).IsAssignableFrom(type)) names.Add("compactNotices");
        if (typeof(IModuleLayoutProvider).IsAssignableFrom(type)) names.Add("moduleLayout");
        return names;
    }
}
