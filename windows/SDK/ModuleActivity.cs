using System.Windows;
using System.Windows.Controls;

namespace NotchBase.SDK;

/// <summary>Optional since 2.10.0. Declare actions. Offer up to eight distinct menu commands.</summary>
public interface IExtendedModuleActions : IModuleActionProvider
{
    /// <summary>Request a direct menu item when exactly one command is available.</summary>
    bool SingleAction { get; }
}

/// <summary>Optional since 2.10.0. Create fresh non-interactive content for one compact button.
/// Set Width in DIP or let WPF measure it. The host owns clipping, hit testing and navigation.</summary>
public interface ICompactViewProvider : INotchModule
{
    FrameworkElement CreateCompactView(bool paired);
}

public enum CompactPriority { None, Background, Active }

/// <summary>Optional on the active UI-thread context since 2.10.0.</summary>
public interface IModuleActivity
{
    /// <summary>Monotonic milliseconds including sleep. Do not persist this value across restarts.</summary>
    long Milliseconds { get; }
    bool ReduceMotion { get; }
    /// <summary>Suggest this module in automatic mode only. Manual selections take precedence.</summary>
    void SetCompactPriority(CompactPriority priority);
    /// <summary>Recheck deadlines before the host closes a lock or display-off interval.
    /// Also handle IModulePresentation.Resumed and deliver each result only once.</summary>
    event Action? Returning;
    /// <summary>The user saved a settings draft for this module.</summary>
    event Action? SettingsChanged;
}

/// <summary>Optional since 2.10.0. The host asks before an operation would discard pending work.</summary>
public interface IModuleWithPendingWork : INotchModule
{
    /// <summary>A short plain-language description of the loss, or null when idle.</summary>
    string? PendingWorkWarning { get; }
}

/// <summary>Opt into a separate system reminder switch, off by default, since 2.10.0.</summary>
[AttributeUsage(AttributeTargets.Class, Inherited = false)]
public sealed class SystemNotificationAttribute(string label) : Attribute
{
    public string Label { get; } = label;
}

/// <summary>Optional 2.10.0 context. Use SystemNotificationAttribute to offer the switch.</summary>
public interface ISystemNotificationHost
{
    /// <summary>True when submitted to Windows. System policy may still hide the reminder.</summary>
    bool PostSystemNotification(string message);
}

/// <summary>Optional 2.10.0 context for user-initiated UI. Operations can be declined.</summary>
public interface IModuleInteraction
{
    /// <summary>Keep the panel open until the supplied menu closes.</summary>
    bool ShowMenu(ContextMenu menu);
    /// <summary>Hide the panel while a picker or dialog is open. Run from the card or a menu action.</summary>
    bool RunModal(Action action);
    void Alert(string message);
    /// <summary>Rebuild the visible view after a structural change, never for periodic updates.</summary>
    void RefreshCard();
}

/// <summary>Optional since 2.10.0. The host edits a draft and supplies Save, Cancel and Reset.
/// Write edits through the context passed to CreateSettingsView, never the active context.</summary>
public interface IDraftSettingsModule : IConfigurableModule { }

/// <summary>Available on the draft context for IDraftSettingsModule.</summary>
public interface IModuleSettingsDraft
{
    /// <summary>Set false while a field is invalid. Defaults to true.</summary>
    bool CanSave { get; set; }
    /// <summary>True when rebuilding after Reset. Write defaults only for fields this form edits.</summary>
    bool RestoringDefaults { get; }
}

/// <summary>Optional since 2.10.0. Module-local lists are stored separately from short string preferences.</summary>
public interface IModuleListStorage
{
    /// <summary>Maximum number of nonempty lists per module, independent of the number of items.</summary>
    const int MaxLists = 32;
    /// <summary>Maximum UTF-16 code units in a key. Empty and whitespace-only keys are invalid.</summary>
    const int MaxKeyLength = 64;
    /// <summary>Maximum UTF-16 code units (string.Length) in each non-null item.
    /// A text drop can fit the 64 KiB UTF-8 limit and still exceed this length.</summary>
    const int MaxItemLength = 32_767;

    /// <summary>Get a snapshot or an empty list when no value exists.</summary>
    IReadOnlyList<string> ReadList(string key);
    /// <summary>Replace a list atomically. An empty list removes it.
    /// Supply well-formed UTF-16 for both keys and items. Avoid splitting surrogate pairs.</summary>
    /// <returns>True if the context accepted the list, including an unchanged value.
    /// Preview keeps it in memory. During installation, writes are staged until the module is accepted.
    /// False leaves the previous list intact. Check input limits first, then handle an unavailable
    /// context, a full set of keys or a failed save.</returns>
    /// <remarks>There is no separate item count or byte limit per list. All modules share the host's
    /// 8 MiB limit for the complete serialized settings file, including JSON escaping.</remarks>
    bool WriteList(string key, IReadOnlyList<string> values);
}
