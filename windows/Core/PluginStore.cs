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

public sealed record BundleProfile(int Page, int Index, Dictionary<string, string>? Values,
    Dictionary<string, string[]>? Lists, bool Muted, bool SystemNotifications, bool Enabled = true);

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

    public (int Page, bool Active)? RetainedImport(string id)
    {
        if (Settings.Plugins.ContainsKey(id)) return null;
        if (CanImportBundle(id) && Settings.PendingImports.TryGetValue(id, out var pending))
            return (Math.Clamp(pending.Page, 0, Settings.Pages - 1), pending.Enabled);
        return Settings.Order.Find(slot => slot.Id == id && slot.Imported) is { } retained
            ? (retained.Page, retained.Active) : null;
    }

    private void HoldUnapprovedImport(Placement slot)
    {
        string id = slot.Id;
        Settings.PendingImports[id] = new(slot.Page, Settings.ProfileIndex(slot, Settings.PendingImports),
            Settings.ExtensionData.GetValueOrDefault(id), Settings.ExtensionLists.GetValueOrDefault(id),
            !Settings.NoticeEnabled(id), Settings.SystemNotificationEnabled(id), slot.Active);
        RestoreBundle(slot);
        slot.Imported = slot.Enabled = false;
        slot.Removed = true;
    }

    // A reviewed replacement can change both placement and settings. Keep
    // the original profile separate until the user removes the imported copy.
    private void RestoreBundle(Placement slot)
    {
        string id = slot.Id;
        if (!Settings.SavedBundles.Remove(id, out var saved))
        {
            Settings.ExtensionData.Remove(id);
            Settings.ExtensionLists.Remove(id);
            Settings.SetNoticeEnabled(id, true);
            Settings.SetSystemNotification(id, false);
            return;
        }
        if (saved.Values is { Count: > 0 }) Settings.ExtensionData[id] = saved.Values;
        else Settings.ExtensionData.Remove(id);
        if (saved.Lists is { Count: > 0 }) Settings.ExtensionLists[id] = saved.Lists;
        else Settings.ExtensionLists.Remove(id);
        Settings.SetNoticeEnabled(id, !saved.Muted);
        Settings.SetSystemNotification(id, saved.SystemNotifications);
        slot.Page = Math.Clamp(saved.Page, 0, Settings.Pages - 1);
        RestorePosition(slot, saved, Settings.SavedBundles);
    }

    // A pending replacement can currently sit elsewhere. Restore the order relative
    // to entries that have already returned to the selected source.
    private void RestorePosition(Placement slot, BundleProfile saved, Dictionary<string, BundleProfile> reserved)
    {
        Settings.Order.Remove(slot);
        int rank = Math.Clamp(saved.Index, 0, Settings.Order.Count)
            - reserved.Values.Count(b => b.Index < saved.Index);
        int index = Settings.Order.FindIndex(m => !reserved.ContainsKey(m.Id) && rank-- <= 0);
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
        var pending = Settings.PendingImports.GetValueOrDefault(id);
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
                    Settings.SavedBundles[id] = new(slot.Page, Settings.ProfileIndex(slot, Settings.SavedBundles),
                        data, lists, muted, system);
                    if (pending != null)
                    {
                        Settings.PendingImports.Remove(id);
                        RestorePosition(slot, pending, Settings.PendingImports);
                        stagedData ??= pending.Values ?? [];
                        stagedLists ??= pending.Lists ?? [];
                        Settings.SetNoticeEnabled(id, !pending.Muted);
                        Settings.SetSystemNotification(id, pending.SystemNotifications);
                    }
                    slot.Page = Math.Clamp(pending?.Page ?? page, 0, Settings.Pages - 1);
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
            if (pending != null) Settings.PendingImports[id] = pending;
            if (saved == null) Settings.SavedBundles.Remove(id);
            else Settings.SavedBundles[id] = saved;
            throw;
        }
        return cleaned;
    }
}

public sealed record PluginCopy(string Path, string Hash)
{
    public PluginIdentity Inspect() => PluginFile.Read(Path, Hash).Info;
}

public sealed partial class StateStore
{
    private string PluginDirectory => Path.Combine(DirectoryPath, "Plugins");

    private string PluginPath(string hash)
    {
        if (!PluginFile.IsHash(hash)) throw new InvalidDataException("请重新导入模块。");
        return Path.Combine(PluginDirectory, hash + ".notchplugin");
    }

    // Only enumerate names while building settings. Read the packages themselves
    // on request, and never treat an installed filename as approval.
    public IReadOnlyList<PluginCopy> UnregisteredCopies(Preferences settings)
    {
        if (!Directory.Exists(PluginDirectory) || IsLink(DirectoryPath) || IsLink(PluginDirectory)) return [];
        var known = new HashSet<string>(settings.RetiredCopies ?? []);
        foreach (var receipt in settings.Plugins.Values)
        {
            known.Add(receipt.Info.PackageHash);
            if (receipt.Previous is { } previous) known.Add(previous.Info.PackageHash);
        }
        var options = new EnumerationOptions { AttributesToSkip = FileAttributes.ReparsePoint };
        return Directory.EnumerateFiles(PluginDirectory, "*.notchplugin", options)
            .Select(path => new PluginCopy(path, Path.GetFileNameWithoutExtension(path)))
            .Where(copy => PluginFile.IsHash(copy.Hash) && !known.Contains(copy.Hash))
            .OrderBy(copy => copy.Hash, StringComparer.Ordinal).ToArray();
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
            var previousRetirements = settings.RetiredCopies;
            var retired = (previousRetirements ?? []).Where(hash =>
                PluginFile.IsHash(hash) && File.Exists(PluginPath(hash))).ToHashSet();
            var obsolete = new List<string>();
            for (var old = previous; old != null; old = old.Previous)
            {
                var hash = old.Info.PackageHash;
                if (!settings.Plugins.Values.Any(p => p.Info.PackageHash == hash || p.Previous?.Info.PackageHash == hash))
                    obsolete.Add(hash);
            }
            retired.UnionWith(obsolete);
            if (package != null) retired.Remove(package.Info.PackageHash);
            bool added = package != null && StoreCopy(package);
            settings.RetiredCopies = retired.Count == 0 ? null : [.. retired];
            try { SaveSettings(settings, confirm: true); }
            catch (ProfileConfirmationException) { throw; } // The committed profile may already refer to this copy.
            catch
            {
                settings.RetiredCopies = previousRetirements;
                if (added) DeleteCopy(package!.Info.PackageHash);
                throw;
            }
            // Revoke before deletion. A blocked copy remains inert and hidden on restart.
            foreach (string hash in obsolete) cleaned &= DeleteCopy(hash);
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
