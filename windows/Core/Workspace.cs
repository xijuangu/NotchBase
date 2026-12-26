using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

public sealed record ModuleInfo(string Id, string Title, string Description, string Icon);

public sealed class Placement
{
    public required string Id { get; init; }
    public int Page { get; set; }
    public bool Enabled { get; set; } = true;
    public bool Removed { get; set; }
    // Retain a recoverable slot if the matching approval record is damaged.
    // A slot alone never authorizes loading any code.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public bool Imported { get; set; }
    [JsonIgnore] public bool Active => Enabled && !Removed;
}

[Flags]
public enum EdgeWake { Off = 0, Dwell = 1, Click = 2, Both = Dwell | Click }

// Modifier bits and virtual keys have the same values in WPF and RegisterHotKey.
public readonly record struct PanelShortcut(int Modifiers, int VirtualKey)
{
    private const int Alt = 1, Ctrl = 2, Shift = 4;

    [JsonIgnore]
    public bool Valid => Modifiers is (Ctrl | Alt) or (Shift | Alt) or (Ctrl | Shift) or (Ctrl | Alt | Shift)
        && VirtualKey is >= 'A' and <= 'Z' or >= '0' and <= '9' or ' ';

    [JsonIgnore]
    public string Label => ((Modifiers & Ctrl) != 0 ? "Ctrl + " : "") +
        ((Modifiers & Alt) != 0 ? "Alt + " : "") + ((Modifiers & Shift) != 0 ? "Shift + " : "") +
        (VirtualKey == ' ' ? "Space" : ((char)VirtualKey).ToString());
}

public sealed partial class Preferences : IJsonOnDeserializing
{
    // Files written before these options were introduced inherited the hidden
    // panel and hover defaults. Explicit saved values replace these on read.
    void IJsonOnDeserializing.OnDeserializing()
    {
        Island = false;
        ClickThrough = false;
        edgeWake = null;
        legacyBundleLayout = true;
        IslandOpacity = 80;
        Hover = true;
        OpenDelay = 180;
        CloseDelay = 500;
    }

    internal string? Revision { get; set; }
    public int Schema { get; init; } = 1;
    public int Pages { get; set; } = 1;
    public int LastPage { get; set; }
    public bool RememberPage { get; set; }
    public bool Island { get; set; } = true;
    [JsonConverter(typeof(InteractionValue<bool>))]
    public bool CompactNotices { get; set; } = true;
    [JsonConverter(typeof(InteractionValue<bool>))]
    public bool ResultNoticeSound { get; set; }
    [JsonConverter(typeof(MutedSelection))]
    public string[] MutedNoticeModules
    {
        get;
        // Keep old and canonical mute choices separate until the source is known.
        set => field = value is null or [] ? [] : value.Where(id => IslandId(ModuleId(id))).Distinct().ToArray();
    } = [];

    [JsonConverter(typeof(MutedSelection))]
    public string[] SystemNotificationModules
    {
        get;
        set => field = value is null or [] ? [] : value.Select(ModuleId).Where(IslandId).Distinct().ToArray();
    } = [];

    public bool SystemNotificationEnabled(string id) => SystemNotificationModules.Contains(id);

    public void SetSystemNotification(string id, bool enabled)
    {
        if (SystemNotificationEnabled(id) == enabled) return;
        SystemNotificationModules = enabled ? [.. SystemNotificationModules, id] :
            SystemNotificationModules.Where(item => item != id).ToArray();
    }

    public bool NoticeEnabled(string id) => !MutedNoticeModules.Contains(id);

    public void SetNoticeEnabled(string id, bool enabled)
    {
        if (NoticeEnabled(id) == enabled) return;
        MutedNoticeModules = enabled ? MutedNoticeModules.Where(item => item != id).ToArray() : [.. MutedNoticeModules, id];
    }

    public int IslandOpacity { get; set; } = 70;
    [JsonConverter(typeof(IslandSelection))]
    public string[] IslandModules
    {
        get;
        set => field = value is null or [] ? [] : value.Select(ModuleId).Where(IslandId).Distinct().Take(2).ToArray();
    } = [];
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    [JsonConverter(typeof(InteractionValue<PanelShortcut?>))]
    public PanelShortcut? PanelShortcut { get; set; }
    [JsonConverter(typeof(InteractionValue<bool>))]
    public bool ClickThrough { get; set; } = true;
    [JsonConverter(typeof(InteractionValue<int>))]
    public int PointerOpacity { get; set; } = 15;
    public bool Hover { get; set; }
    private EdgeWake? edgeWake = EdgeWake.Dwell;
    [JsonConverter(typeof(InteractionValue<EdgeWake>))]
    public EdgeWake EdgeWake { get => edgeWake ?? EdgeWake.Off; set => edgeWake = value; }
    public int OpenDelay { get; set; } = 400;
    public int CloseDelay { get; set; } = 250;
    public string Display { get; set; } = "pointer";
    [JsonConverter(typeof(InteractionValue<PanelWidth>))]
    public PanelWidth PanelWidth { get; set; }
    public bool ReduceMotion { get; set; }
    public List<Placement> Order { get; set; } = [];
    [JsonConverter(typeof(ProfileRecords<PluginReceipt>))]
    public Dictionary<string, PluginReceipt> Plugins { get; set; } = [];
    // Keep a revoked copy out of recovery even when another program prevents deletion.
    [JsonInclude, JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    [JsonConverter(typeof(InteractionValue<string[]?>))]
    internal string[]? RetiredCopies { get; set; }
    [JsonConverter(typeof(ProfileRecords<string>))]
    public Dictionary<string, string> Cards { get; set; } = [];
    [JsonConverter(typeof(ProfileRecords<Dictionary<string, string>>))]
    public Dictionary<string, Dictionary<string, string>> ExtensionData { get; set; } = [];
    [JsonConverter(typeof(ProfileRecords<Dictionary<string, string[]>>))]
    public Dictionary<string, Dictionary<string, string[]>> ExtensionLists { get; set; } = [];
    // Since 2.10 even a profile with no bundled slots writes an empty SavedBundles object.
    private bool legacyBundleLayout;
    [JsonConverter(typeof(ProfileRecords<BundleProfile>))]
    public Dictionary<string, BundleProfile> SavedBundles
    {
        get;
        set { field = value; legacyBundleLayout = false; }
    } = [];

    // A namesake with a missing receipt waits separately while the bundled card is available.
    [JsonConverter(typeof(ProfileRecords<BundleProfile>))]
    public Dictionary<string, BundleProfile> PendingImports { get; set; } = [];

    // Validate IDs independently of the installed catalog. A personal build or a
    // reinstalled shared card can make a saved choice available again.
    private const int MaxIslandId = 80 + 7; // Card identifier plus the "shared." prefix.
    private static bool IslandId(string? id) =>
        id is { Length: <= MaxIslandId } && CardFile.ValidId(id.StartsWith("shared.", StringComparison.Ordinal) ? id[7..] : id);

    // One damaged interaction setting should not reset layout or module data.
    // This converter belongs to the property, so reading T uses its normal codec.
    private sealed class InteractionValue<T> : JsonConverter<T>
    {
        public override T? Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
        {
            try { return JsonSerializer.Deserialize<T>(ref reader, options); }
            catch (JsonException)
            {
                reader.Skip();
                return default;
            }
        }

        public override void Write(Utf8JsonWriter writer, T value, JsonSerializerOptions options) =>
            JsonSerializer.Serialize(writer, value, options);
    }

    // A malformed selection should not reset unrelated preferences.
    private sealed class IslandSelection() : ModuleSelection(2) { }
    private sealed class MutedSelection() : ModuleSelection(int.MaxValue, retainSource: true) { }
    private abstract class ModuleSelection(int limit, bool retainSource = false) : JsonConverter<string[]>
    {
        public override string[] Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
        {
            if (reader.TokenType != JsonTokenType.StartArray) { reader.Skip(); return []; }
            var ids = new List<string>(2);
            var seen = new HashSet<string>();
            while (reader.Read() && reader.TokenType != JsonTokenType.EndArray)
            {
                // A valid ASCII character can occupy six bytes in an escaped JSON string.
                if (ids.Count == limit || reader.TokenType != JsonTokenType.String || reader.ValueSpan.Length > MaxIslandId * 6)
                {
                    reader.Skip();
                    continue;
                }
                try
                {
                    string source = reader.GetString()!, id = ModuleId(source);
                    string choice = retainSource ? source : id;
                    if (IslandId(id) && seen.Add(choice)) ids.Add(choice);
                }
                catch (InvalidOperationException) { /* Ignore an unpaired UTF-16 escape. */ }
            }
            return [.. ids];
        }

        public override void Write(Utf8JsonWriter writer, string[] value, JsonSerializerOptions options) =>
            JsonSerializer.Serialize(writer, value, options);
    }

    internal bool Normalize()
    {
        if (Schema != 1) throw new InvalidDataException("请使用兼容此配置的 NotchBase 版本。");
        bool repaired = Order == null || Cards is null or IRecoveredRecords || Plugins is null or IRecoveredRecords ||
            ExtensionData is null or IRecoveredRecords || ExtensionLists is null or IRecoveredRecords ||
            SavedBundles is null or IRecoveredRecords || PendingImports is null or IRecoveredRecords;
        Order ??= [];
        Cards ??= [];
        ExtensionData ??= [];
        Plugins ??= [];
        ExtensionLists ??= [];
        SavedBundles ??= [];
        PendingImports ??= [];
        void RemoveInvalidLists(Dictionary<string, string[]> lists)
        {
            foreach (var (key, values) in lists.ToArray())
                if (values == null || values.Any(v => v == null)) repaired |= lists.Remove(key);
        }

        foreach (var profiles in new[] { SavedBundles, PendingImports })
        foreach (var (id, profile) in profiles.ToArray())
        {
            if (profile == null || !CardFile.ValidId(id)) repaired |= profiles.Remove(id);
            else
            {
                if (profile.Values != null)
                    foreach (var (key, value) in profile.Values.ToArray())
                        if (value == null) repaired |= profile.Values.Remove(key);
                if (profile.Lists != null) RemoveInvalidLists(profile.Lists);
            }
        }
        foreach (var (id, lists) in ExtensionLists.ToArray())
        {
            if (lists == null) repaired |= ExtensionLists.Remove(id);
            else RemoveInvalidLists(lists);
        }
        // Fold only the original untouched two-page layout. Page indices
        // of custom layouts (including intentionally empty pages) stay as assigned.
        if (!repaired && Pages == 2 && LastPage == 0 && !RememberPage && Cards.Count == 0 && ExtensionData.Count == 0 &&
            IslandModules.Length == 0 && ExtensionLists.Count == 0 && Plugins.Count == 0 && SavedBundles.Count == 0 &&
            Order is [
                { Id: "system-monitor", Page: 0, Active: true },
                { Id: "file-shelf", Page: 0, Active: true },
                { Id: "text-shelf", Page: 0, Active: true },
                { Id: "focus-timer", Page: 1, Active: true },
                { Id: "quick-access", Page: 1, Active: true }
            ]) Pages = 1;
        var ids = new HashSet<string>();
        repaired |= Order.RemoveAll(m => m == null || string.IsNullOrWhiteSpace(m.Id) || !ids.Add(m.Id)) > 0;
        Order.RemoveAll(m => m.Id is "file-shelf" or "text-shelf");
        foreach (var (id, receipt) in Plugins.ToArray())
        {
            if (!receipt.Valid(id)) repaired |= Plugins.Remove(id);
            else if (!ids.Contains(id)) Order.Add(new() { Id = id, Enabled = false, Imported = true });
        }
        foreach (string id in PendingImports.Keys.ToArray())
            if (Plugins.ContainsKey(id) || !ids.Contains(id)) repaired |= PendingImports.Remove(id);
        foreach (var (id, data) in ExtensionData.ToArray())
        {
            if (data == null) repaired |= ExtensionData.Remove(id);
            else foreach (var key in data.Where(kv => kv.Value == null).Select(kv => kv.Key).ToList())
                repaired |= data.Remove(key);
        }
        Pages = Math.Clamp(Pages, 1, 6);
        LastPage = Math.Clamp(LastPage, 0, Pages - 1);
        foreach (var p in Order) p.Page = Math.Clamp(p.Page, 0, Pages - 1);
        repaired |= MigrateModules();
        // In old profiles Hover meant either whole-island hover or a hidden top edge.
        edgeWake ??= !Island && Hover ? EdgeWake.Dwell : EdgeWake.Off;
        if (PanelShortcut is { Valid: false }) PanelShortcut = null;
        if (!Enum.IsDefined(EdgeWake)) EdgeWake = EdgeWake.Off;
        if (!Enum.IsDefined(PanelWidth)) PanelWidth = PanelWidth.Standard;
        IslandOpacity = Math.Clamp(IslandOpacity, 20, 100);
        PointerOpacity = Math.Clamp(PointerOpacity, 0, IslandOpacity);
        OpenDelay = Math.Clamp(OpenDelay, 0, 1500);
        CloseDelay = Math.Clamp(CloseDelay, 100, 3000);
        Display ??= "pointer";
        return repaired;
    }
}

public sealed partial class Workspace
{
    public Preferences Settings { get; }
    public IReadOnlyList<Placement> Modules => Settings.Order.Where(m => catalog.ContainsKey(m.Id)).ToList();
    public IReadOnlyDictionary<string, SharedCard> Cards => cards;
    private readonly Dictionary<string, SharedCard> cards = [];
    private readonly Dictionary<string, ModuleInfo> catalog = [];
    // Only modules explicitly distributed both ways can yield a removed slot to an import.
    private readonly Dictionary<string, ModuleInfo> packaged = [];

    public Workspace(Preferences settings, IEnumerable<ModuleInfo>? extensions = null,
        IEnumerable<ModuleInfo>? bundled = null)
    {
        settings.Normalize();
        Settings = settings;
        bool fresh = settings.Order.Count == 0;
        foreach (var module in extensions ?? [])
        {
            if (!CardFile.ValidId(module.Id) || module.Id.StartsWith("shared.", StringComparison.Ordinal) ||
                !catalog.TryAdd(module.Id, module)) throw new InvalidDataException("无法添加此模块。请检查模块标识是否有效且唯一。");
            Place(module.Id);
        }
        foreach (var module in bundled ?? [])
        {
            packaged.Add(module.Id, module);
            if (settings.Plugins.ContainsKey(module.Id) && catalog.ContainsKey(module.Id)) continue;
            bool missing = !settings.Order.Exists(p => p.Id == module.Id);
            Register(module);
            var slot = Find(module.Id)!;
            if (slot.Imported) HoldUnapprovedImport(slot);
            else if (missing && !fresh) slot.Enabled = false;
        }
        foreach (var (id, json) in settings.Cards)
        {
            var card = CardFile.Parse(Encoding.UTF8.GetBytes(json));
            if (id != card.ModuleId) throw new InvalidDataException("卡片标识与记录不符。");
            Register(Info(card));
            cards.Add(id, card);
        }
    }

    private static ModuleInfo Info(SharedCard card) => new(card.ModuleId, card.Title, $"{card.Author}  ·  v{card.Version}", "\uE8A9");
    private void Register(ModuleInfo module)
    {
        catalog.Add(module.Id, module);
        Place(module.Id);
    }

    private void Place(string id)
    {
        if (Find(id) == null) Settings.Order.Add(new Placement { Id = id });
    }

    public ModuleInfo Info(string id) => catalog[id];
    public bool HasBundle(string id) => packaged.ContainsKey(id);
    public bool CanImportBundle(string id) => HasBundle(id) && Find(id) is { Removed: true, Imported: false };
    public Placement? Find(string id) => Settings.Order.Find(m => m.Id == id && catalog.ContainsKey(id));
    public bool Active(string id) => Find(id)?.Active == true;
    public IEnumerable<Placement> OnPage(int page) => Settings.Order.Where(m => m.Active && m.Page == page && catalog.ContainsKey(m.Id));

    public (string? First, string? Second) IslandContent(Func<string, int> priority)
    {
        if (Settings.IslandModules.Length == 0)
        {
            int best = 0;
            string? selected = null;
            foreach (var item in Settings.Order)
            {
                if (!item.Active || !catalog.ContainsKey(item.Id)) continue;
                int value = priority(item.Id);
                if (value <= best) continue;
                best = value;
                selected = item.Id;
            }
            return (selected, null);
        }
        string? first = null;
        foreach (var id in Settings.IslandModules)
        {
            if (id == first || !Active(id)) continue;
            if (first != null) return (first, id);
            first = id;
        }
        return (first, null);
    }

    public void Resize(int count)
    {
        Settings.Pages = Math.Clamp(count, 1, 6);
        Settings.LastPage = Math.Min(Settings.LastPage, Settings.Pages - 1);
        foreach (var p in Settings.Order) p.Page = Math.Min(p.Page, Settings.Pages - 1);
    }

    public void Assign(string id, int page)
    {
        var entry = Find(id);
        if (entry == null || page == entry.Page || page < 0 || page >= Settings.Pages) return;
        entry.Page = page;
        Settings.Order.Remove(entry);
        Settings.Order.Add(entry);
    }

    public void Move(string id, int direction)
    {
        if (Find(id) is not { Active: true } item) return;
        var group = OnPage(item.Page).ToList();
        int index = group.IndexOf(item) + Math.Sign(direction);
        if (index < 0 || index >= group.Count) return;
        var list = Settings.Order;
        int a = list.IndexOf(item), b = list.IndexOf(group[index]);
        (list[a], list[b]) = (list[b], list[a]);
    }

    public void SetEnabled(string id, bool enabled)
    {
        if (Find(id) is { Removed: false } item) item.Enabled = enabled;
    }

    public void Restore(string id)
    {
        if (Find(id) is not { } item) return;
        item.Removed = false;
        item.Enabled = true;
    }

    public void Remove(string id)
    {
        if (Find(id) is not { } item) return;
        if (cards.Remove(id))
        {
            Settings.Cards.Remove(id);
            Settings.Order.Remove(item);
            catalog.Remove(id);
            return;
        }
        item.Removed = true;
        item.Enabled = false;
    }

    public sealed record Review(SharedCard Card, string? Previous, bool Installed);
    public Review Preview(SharedCard card)
    {
        // Normalize before the dialog so confirmation cannot change what was shown.
        var frozen = CardFile.Parse(CardFile.Encode(card));
        if (cards.TryGetValue(frozen.ModuleId, out var old))
        {
            if (old.Author.Normalize() != frozen.Author.Normalize())
                throw new InvalidDataException("此卡片的署名与已安装的版本不同，请核对来源。");
            bool same = frozen.Version == old.Version && frozen.Title == old.Title && frozen.Items.SequenceEqual(old.Items);
            if (!same && frozen.Version <= old.Version) throw new InvalidDataException("已安装相同或更高版本的卡片。请选择更新的版本。");
            return new(frozen, Settings.Cards[frozen.ModuleId], same);
        }
        if (cards.Count >= 24) throw new InvalidDataException("最多安装 24 张共享卡片，请先移除暂时不用的卡片。");
        return new(frozen, null, false);
    }

    public void Install(Review review)
    {
        var card = review.Card;
        var id = card.ModuleId;
        if (review.Installed || review.Previous != Settings.Cards.GetValueOrDefault(id) || Preview(card).Installed)
            throw new InvalidDataException("模块列表已变化，请重新预览。");
        var json = Encoding.UTF8.GetString(CardFile.Encode(card));
        if (review.Previous == null) Register(Info(card));
        else catalog[id] = Info(card);
        cards[id] = card;
        Settings.Cards[id] = json;
    }
}
