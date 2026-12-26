using System.Globalization;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

public sealed partial class Workspace
{
    public const string Monitor = "dev.notchbase.system-monitor";
    public const string Timer = "dev.notchbase.focus-timer";
    public const string Links = "dev.notchbase.quick-access";
}

public sealed partial class Preferences
{
    // Read the pre-2.10 fields once. A normal upgrade stays in memory until
    // the next user save, which writes only module-scoped values.
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<int?>))]
    private int? SampleSeconds { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<bool?>))]
    private bool? ShowCores { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<int?>))]
    private int? FocusSeconds { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<int?>))]
    private int? RestSeconds { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<bool?>))]
    private bool? TimerSystemNotifications { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<int?>))]
    private int? ShortcutCount { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<bool?>))]
    private bool? ShortcutFolders { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<bool?>))]
    private bool? ShortcutActions { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<string?>))]
    private string? Terminal { get; set; }
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull), JsonConverter(typeof(InteractionValue<List<string>?>))]
    private List<string>? Shortcuts { get; set; }

    private static string ModuleId(string id) => id switch
    {
        "system-monitor" => Workspace.Monitor,
        "focus-timer" => Workspace.Timer,
        "quick-access" => Workspace.Links,
        _ => id
    };

    private bool MigrateModules()
    {
        bool repaired = Shortcuts?.RemoveAll(path => !LocalPaths.ValidPath(path)) > 0;
        bool legacy = Migrate("system-monitor",
            (nameof(SampleSeconds), SampleSeconds == null ? null : SampleSeconds is 1 or 2 or 5 or 10 ? SampleSeconds : 2),
            (nameof(ShowCores), ShowCores));
        legacy |= Migrate("focus-timer", (nameof(FocusSeconds), Clamp(FocusSeconds, 359999)),
            (nameof(RestSeconds), Clamp(RestSeconds, 359999)));
        legacy |= Migrate("quick-access", (nameof(ShortcutCount), Clamp(ShortcutCount, 10)),
            (nameof(ShortcutFolders), ShortcutFolders), (nameof(ShortcutActions), ShortcutActions),
            (nameof(Terminal), Terminal));
        // Missing original slots were implicitly enabled, unlike new add-ons.
        bool sparse = legacyBundleLayout && !Order.Exists(m =>
            m.Id is (Workspace.Monitor or Workspace.Timer or Workspace.Links) && !m.Imported && !Plugins.ContainsKey(m.Id));
        if (Order.Count != 0 && (legacy || sparse))
            foreach (string id in new[] { Workspace.Monitor, Workspace.Timer, Workspace.Links })
                if (!Order.Exists(item => item.Id == id)) Order.Add(new() { Id = id });
        SampleSeconds = FocusSeconds = RestSeconds = ShortcutCount = null;
        ShowCores = TimerSystemNotifications = ShortcutFolders = ShortcutActions = null;
        Terminal = null;
        Shortcuts = null;
        return repaired;
    }

    private static int? Clamp(int? value, int limit) => value == null ? null : Math.Clamp(value.Value, 1, limit);

    // Store the position in the layout with all originals restored. A 2.9
    // profile can have several imported copies interleaved with the originals.
    internal int ProfileIndex(Placement slot, Dictionary<string, BundleProfile> reserved)
    {
        var copies = Order.Where(m => m.Id != ModuleId(m.Id)).Select(m => ModuleId(m.Id)).ToHashSet();
        int index = Order.TakeWhile(m => m != slot)
            .Count(m => !copies.Contains(m.Id) && !reserved.ContainsKey(m.Id));
        foreach (int pending in reserved.Values.Select(b => b.Index).Order())
            if (pending <= index) index++;
        return index;
    }

    private bool Migrate(string previous, params (string Key, object? Value)[] fields)
    {
        string id = ModuleId(previous);
        var old = Order.Find(m => m.Id == previous);
        var existing = Order.Find(m => m.Id == id);
        bool muted = !NoticeEnabled(previous);
        if (old == null && !muted && fields.All(field => field.Value == null) &&
            !(id == Workspace.Timer && TimerSystemNotifications.HasValue) &&
            !(id == Workspace.Links && Shortcuts != null)) return false;
        bool imported = existing?.Imported == true || Plugins.ContainsKey(id);
        int bundleIndex = imported && old != null ? ProfileIndex(old, SavedBundles) : Order.Count;
        if (old != null)
        {
            if (existing == null)
                Order[Order.IndexOf(old)] = new() { Id = id, Page = old.Page, Enabled = old.Enabled, Removed = old.Removed };
            else Order.Remove(old);
        }

        // An already imported package keeps its own approval, position and data.
        // Never disclose old local records to it just because the IDs coincide.
        var data = imported ? new() : ExtensionData.GetValueOrDefault(id) ?? new Dictionary<string, string>();
        var lists = imported ? new() : ExtensionLists.GetValueOrDefault(id) ?? new Dictionary<string, string[]>();
        foreach (var (key, value) in fields)
            if (value != null) data.TryAdd(key, Convert.ToString(value, CultureInfo.InvariantCulture)!);
        if (id == Workspace.Links && Shortcuts != null)
            lists.TryAdd(nameof(Shortcuts), Shortcuts.Distinct(LocalPaths.PathComparer).ToArray());
        bool? system = id == Workspace.Timer ? TimerSystemNotifications : null;
        if (muted) SetNoticeEnabled(previous, true);
        if (imported)
        {
            SavedBundles.TryAdd(id, new(old?.Page ?? 0, bundleIndex, data, lists, muted, system == true));
            return true;
        }
        if (muted) SetNoticeEnabled(id, false);
        if (data.Count != 0) ExtensionData[id] = data;
        if (lists.Count != 0) ExtensionLists[id] = lists;
        if (system.HasValue) SetSystemNotification(id, system.Value);
        return true;
    }
}
