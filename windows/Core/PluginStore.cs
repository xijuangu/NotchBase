using System.Text.Json;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

// The approval belongs to the exact package, including its manifest. A disabled
// update keeps one previously approved version until the first successful start.
public sealed record PluginReceipt(PluginIdentity Info, string FileName, string Proof, PluginReceipt? Previous = null,
    string? Icon = null)
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault), JsonConverter(typeof(DiagnosticValue))]
    public PluginDiagnostic Diagnostic { get; init; }

    [JsonIgnore] public ModuleInfo Descriptor =>
        new(Info.Id, Info.Title, Info.Summary.Length == 0 ? $"{Info.Author}  ·  v{Info.Version}" : Info.Summary,
            PluginFile.DisplayIcon(Icon));

    internal bool Valid(string id) => Info != null && Info.Id == id && PluginFile.Valid(Info) &&
        PluginFile.ValidName(FileName) && (Previous == null || Previous.Previous == null && Previous.Valid(id) &&
            Previous.Info.PackageHash != Info.PackageHash);
}

// Corruption in one approval must not reset the timer, placement or other modules.
internal sealed class PluginReceipts : JsonConverter<Dictionary<string, PluginReceipt>>
{
    public override Dictionary<string, PluginReceipt> Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
    {
        var receipts = new Dictionary<string, PluginReceipt>();
        if (reader.TokenType != JsonTokenType.StartObject) { reader.Skip(); return receipts; }
        while (reader.Read() && reader.TokenType != JsonTokenType.EndObject)
        {
            string id = reader.GetString()!;
            if (!reader.Read()) throw new JsonException();
            if (receipts.Count >= Workspace.MaxPlugins || !CardFile.ValidId(id)) { reader.Skip(); continue; }
            using var doc = JsonDocument.ParseValue(ref reader);
            try
            {
                if (doc.RootElement.Deserialize<PluginReceipt>(options) is { } receipt)
                    receipts.TryAdd(id, receipt);
            }
            catch (JsonException) { /* Skip this unreadable record. */ }
        }
        return receipts;
    }

    public override void Write(Utf8JsonWriter writer, Dictionary<string, PluginReceipt> value, JsonSerializerOptions options) =>
        JsonSerializer.Serialize(writer, value, options);
}

public sealed record BundleProfile(int Page, int Index, Dictionary<string, string>? Values,
    Dictionary<string, string[]>? Lists, bool Muted, bool SystemNotifications);

public sealed partial class Workspace
{
    public const int MaxPlugins = 12;

    // Refresh old receipts in memory after successful activation. A read-only
    // profile can continue to launch the module without a mandatory migration.
    public void RefreshPluginDisplay(PluginReceipt loaded)
    {
        string id = loaded.Info.Id;
        if (Settings.Plugins.GetValueOrDefault(id) is not { } current ||
            current == loaded || (current with { Icon = loaded.Icon, Diagnostic = loaded.Diagnostic }) != loaded) return;
        Settings.Plugins[id] = loaded;
        catalog[id] = loaded.Descriptor;
    }

    // A reviewed replacement can change both placement and settings. Keep
    // the original profile separate until the user removes the imported copy.
    private void RestoreBundle(Placement slot)
    {
        string id = slot.Id;
        if (!Settings.SavedBundles.Remove(id, out var saved)) return;
        if (saved.Values is { Count: > 0 }) Settings.ExtensionData[id] = saved.Values;
        else Settings.ExtensionData.Remove(id);
        if (saved.Lists is { Count: > 0 }) Settings.ExtensionLists[id] = saved.Lists;
        else Settings.ExtensionLists.Remove(id);
        Settings.SetNoticeEnabled(id, !saved.Muted);
        Settings.SetSystemNotification(id, saved.SystemNotifications);
        slot.Page = Math.Clamp(saved.Page, 0, Settings.Pages - 1);
        Settings.Order.Remove(slot);
        // Other replacements still occupy their own independent positions.
        int rank = Math.Clamp(saved.Index, 0, Settings.Order.Count)
            - Settings.SavedBundles.Values.Count(b => b.Index < saved.Index);
        int index = Settings.Order.FindIndex(m => !Settings.SavedBundles.ContainsKey(m.Id) && rank-- <= 0);
        Settings.Order.Insert(index < 0 ? Settings.Order.Count : index, slot);
    }

    // The caller prepares the new instance before committing. The old module
    // stays live until both its replacement and the profile have been saved.
    public bool SavePlugin(string id, PluginReceipt? next, PluginFile? package, bool enabled, StateStore store,
        int page = 0, Dictionary<string, string>? stagedData = null, Dictionary<string, string[]>? stagedLists = null)
    {
        var previous = Settings.Plugins.GetValueOrDefault(id);
        var data = Settings.ExtensionData.GetValueOrDefault(id);
        var lists = Settings.ExtensionLists.GetValueOrDefault(id);
        bool system = Settings.SystemNotificationEnabled(id);
        bool muted = !Settings.NoticeEnabled(id);
        var saved = Settings.SavedBundles.GetValueOrDefault(id);
        var slot = Settings.Order.Find(m => m.Id == id);
        bool blocked = (slot is { Imported: false } || catalog.ContainsKey(id)) && !CanImportBundle(id);
        if (previous == null && (next == null || package == null || blocked ||
                Settings.Plugins.Count >= MaxPlugins) || next != null && !next.Valid(id) ||
                package != null && package.Info != next?.Info)
            throw new InvalidDataException("模块列表已变化，请重新预览。");
        bool cleaned = true;
        try
        {
            PersistChange(id, store, () =>
            {
                if (next == null)
                {
                    Settings.ExtensionData.Remove(id);
                    Settings.ExtensionLists.Remove(id);
                    Settings.SetSystemNotification(id, false);
                    Settings.Plugins.Remove(id);
                    if (slot != null && packaged.TryGetValue(id, out var bundle))
                    {
                        slot.Imported = slot.Enabled = false;
                        slot.Removed = true;
                        catalog[id] = bundle;
                        RestoreBundle(slot);
                    }
                    else
                    {
                        Settings.Order.RemoveAll(item => item.Id == id);
                        catalog.Remove(id);
                    }
                    return;
                }

                Settings.Plugins[id] = next;
                catalog[id] = next.Descriptor;
                if (slot == null)
                {
                    Settings.Order.Add(new Placement { Id = id, Imported = true, Page = Math.Clamp(page, 0, Settings.Pages - 1) });
                }
                // A removed bundled module uses the page chosen at import.
                // An imported slot with a damaged receipt keeps its original placement.
                else if (previous == null && !slot.Imported)
                {
                    Settings.SavedBundles[id] = new(slot.Page, Settings.BundleIndex(slot),
                        data, lists, muted, system);
                    slot.Page = Math.Clamp(page, 0, Settings.Pages - 1);
                    slot.Imported = true;
                    slot.Removed = false;
                }
                SetEnabled(id, enabled);
                if (stagedData?.Count == 0) Settings.ExtensionData.Remove(id);
                else if (stagedData != null) Settings.ExtensionData[id] = stagedData;
                if (stagedLists?.Count == 0) Settings.ExtensionLists.Remove(id);
                else if (stagedLists != null) Settings.ExtensionLists[id] = stagedLists;
            }, () => cleaned = store.SavePlugin(Settings, package, previous));
        }
        catch
        {
            if (previous == null) Settings.Plugins.Remove(id);
            else Settings.Plugins[id] = previous;
            if (data == null) Settings.ExtensionData.Remove(id);
            else Settings.ExtensionData[id] = data;
            if (lists == null) Settings.ExtensionLists.Remove(id);
            else Settings.ExtensionLists[id] = lists;
            Settings.SetSystemNotification(id, system);
            Settings.SetNoticeEnabled(id, !muted);
            if (saved == null) Settings.SavedBundles.Remove(id);
            else Settings.SavedBundles[id] = saved;
            throw;
        }
        return cleaned;
    }
}

public sealed partial class StateStore
{
    private string PluginDirectory => Path.Combine(DirectoryPath, "Plugins");

    private string PluginPath(string hash)
    {
        if (!PluginFile.IsHash(hash)) throw new InvalidDataException("请重新导入模块。");
        return Path.Combine(PluginDirectory, hash + ".notchplugin");
    }

    public PluginFile ReadPlugin(PluginIdentity installed)
    {
        var file = PluginPath(installed.PackageHash);
        if (!File.Exists(file)) throw new FileNotFoundException("找不到模块副本，请重新导入。");
        var package = PluginFile.Read(file, installed.PackageHash);
        if (package.Info != installed) throw new InvalidDataException("模块信息发生变化，请重新导入。");
        return package;
    }

    internal bool SavePlugin(Preferences settings, PluginFile? package, PluginReceipt? previous)
    {
        bool cleaned = true;
        Update(() =>
        {
            CheckRevision(settings.Revision);
            bool added = package != null && StoreCopy(package);
            try { SaveSettings(settings); }
            catch
            {
                if (added) DeleteCopy(package!.Info.PackageHash);
                throw;
            }
            // Once settings are committed a stale copy can never authorize execution.
            for (var old = previous; old != null; old = old.Previous)
            {
                var hash = old.Info.PackageHash;
                if (!settings.Plugins.Values.Any(p => p.Info.PackageHash == hash || p.Previous?.Info.PackageHash == hash))
                    cleaned &= DeleteCopy(hash);
            }
        });
        return cleaned;
    }

    private bool StoreCopy(PluginFile package)
    {
        Directory.CreateDirectory(PluginDirectory);
        var target = PluginPath(package.Info.PackageHash);
        if (IsLink(PluginDirectory) || IsLink(target)) throw new IOException("模块文件夹包含链接，请使用本机的普通文件夹。");
        bool added = !File.Exists(target);
        var temp = Path.Combine(PluginDirectory, $".{Guid.NewGuid():N}.tmp");
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                package.CopyTo(file);
                file.Flush(true);
            }
            File.Move(temp, target, true);
            return added;
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    private bool DeleteCopy(string hash)
    {
        try
        {
            string file = PluginPath(hash);
            if (!Directory.Exists(PluginDirectory)) return true;
            if (IsLink(PluginDirectory) || IsLink(file)) return false;
            File.Delete(file);
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }
}
