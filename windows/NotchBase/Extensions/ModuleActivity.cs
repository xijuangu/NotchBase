using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed partial class ExtensionCatalog
{
    public Func<long> Milliseconds { get; set; } = () => Environment.TickCount64;
    public Action<string>? SystemNotification { get; set; }
    public Action<ContextMenu>? OpenMenu { get; set; }
    public Action<Action>? Modal { get; set; }
    public Action<string>? Alert { get; set; }
    public Action<string, bool>? Refresh { get; set; }

    public bool HasDraftSettings(string id) => HasSettings(id) &&
        typeof(IDraftSettingsModule).IsAssignableFrom(entries[id].Type);

    public void ConfigureDraft(string id, Action<IDraftSettingsModule, Func<bool>> show)
    {
        if (!HasDraftSettings(id)) return;
        var entry = entries[id];
        try
        {
            var module = (IDraftSettingsModule)(entry.Instance ?? entry.Construct());
            show(module, () => !disposed && entries.GetValueOrDefault(id) == entry && HasDraftSettings(id));
        }
        catch (Exception) { notify($"暂时无法打开「{entry.Title}」的设置，请重试。"); }
    }

    public void SettingsChanged(string id)
    {
        if (entries.GetValueOrDefault(id)?.Context is { } owner && CurrentOwner(id, owner))
            owner.ReloadSettings();
    }

    public string? SystemNotificationLabel(string id)
    {
        var type = entries.GetValueOrDefault(id)?.Type;
        try { return PluginFile.CompactLabel(type?.GetCustomAttribute<SystemNotificationAttribute>()?.Label); }
        catch (Exception) { return null; }
    }

    public string? PendingWork(string id)
    {
        if (entries.GetValueOrDefault(id) is not
            { Instance: IModuleWithPendingWork module, Context: { } owner } || !CurrentOwner(id, owner)) return null;
        try
        {
            var warning = module.PendingWorkWarning;
            if (string.IsNullOrWhiteSpace(warning)) return null;
            if (warning.Length <= 160 && CardFile.Plain(warning)) return warning;
        }
        catch (Exception) { /* Confirm loss conservatively when a provider fails. */ }
        return "模块可能仍有未完成的工作。";
    }

    public string? PendingWork()
    {
        var warnings = settings.Order.Where(p => p.Active).Select(p => (p.Id, Warning: PendingWork(p.Id)))
            .Where(p => p.Warning != null).ToArray();
        return warnings.Length switch
        {
            0 => null,
            1 => warnings[0].Warning,
            _ => string.Join(Environment.NewLine, warnings.Select(p => $"{entries[p.Id].Title}  ·  {p.Warning}"))
        };
    }

    public string? AutomaticIndicator()
    {
        string? background = null;
        foreach (var slot in settings.Order)
        {
            if (!slot.Active || entries.GetValueOrDefault(slot.Id)?.Context is not { } owner ||
                !CurrentOwner(slot.Id, owner)) continue;
            if (owner.Priority == CompactPriority.Active) return slot.Id;
            if (owner.Priority == CompactPriority.Background) background ??= slot.Id;
        }
        return background;
    }

    public FrameworkElement? CompactView(string id, bool paired)
    {
        if (entries.GetValueOrDefault(id) is not
            { Instance: ICompactViewProvider provider, Context: { } owner } || !CurrentOwner(id, owner)) return null;
        try
        {
            var view = provider.CreateCompactView(paired);
            if (view is { Parent: null } and not Window && CurrentOwner(id, owner)) return view;
        }
        catch (Exception) { /* Preserve the default icon and click target. */ }
        return null;
    }

    public void Returning()
    {
        foreach (var (id, entry) in entries.ToArray())
            if (entry.Context is { } owner && CurrentOwner(id, owner)) owner.Return();
    }

    private sealed partial class Context : IModuleActivity, IModuleInteraction, ISystemNotificationHost, IModuleListStorage
    {
        public ExtensionCatalog? Catalog { private get; set; }
        public bool InAction { get; set; }
        public CompactPriority Priority { get; private set; }
        private ContextMenu? menu;
        private bool OwnsSource => Current && Catalog?.CurrentOwner(id, this) == true;
        private bool CanInteract => OwnsSource && !Catalog!.presenting && (IsVisible || InAction || menu?.IsOpen == true);
        public long Milliseconds => Current ? Catalog?.Milliseconds() ?? 0 : 0;
        public bool ReduceMotion => !Current || settings.ReduceMotion || !SystemParameters.ClientAreaAnimation;
        public event Action? Returning;
        public event Action? SettingsChanged;

        public void Return()
        {
            try { Returning?.Invoke(); }
            catch (Exception) { Returning = null; notify("模块返回时更新失败，请重新启用。"); }
        }

        public void ReloadSettings()
        {
            try { SettingsChanged?.Invoke(); }
            catch (Exception) { SettingsChanged = null; notify("更新模块设置失败，请重新启用。"); }
        }

        public void SetCompactPriority(CompactPriority priority)
        {
            if (!Current || Priority == priority || !Enum.IsDefined(priority)) return;
            Priority = priority;
            if (OwnsSource && settings.IslandModules.Length == 0) Catalog!.Refresh?.Invoke(id, true);
        }

        public bool PostSystemNotification(string message)
        {
            if (!OwnsSource || !settings.SystemNotificationEnabled(id) || string.IsNullOrWhiteSpace(message) ||
                message.Length > 255 || Catalog!.SystemNotificationLabel(id) == null ||
                Catalog.SystemNotification is not { } post) return false;
            try { post(message); return true; }
            catch (Exception) { return false; }
        }

        public bool ShowMenu(ContextMenu value)
        {
            if (!CanInteract || menu != null || value == null || value.IsOpen || !value.HasItems ||
                Catalog!.OpenMenu is not { } show) return false;
            menu = value;
            void Close(object? sender, RoutedEventArgs args)
            {
                value.Closed -= Close;
                if (menu == value) menu = null;
            }
            value.Closed += Close;
            try { show(value); return value.IsOpen; }
            finally { if (!value.IsOpen) { value.Closed -= Close; menu = null; } }
        }

        public bool RunModal(Action action)
        {
            if (!CanInteract || action == null || Catalog!.Modal is not { } present) return false;
            bool entered = false;
            present(() =>
            {
                if (!OwnsSource) return;
                entered = true;
                action();
            });
            return entered;
        }

        public void Alert(string message)
        {
            if (CanInteract && !string.IsNullOrWhiteSpace(message)) Catalog!.Alert?.Invoke(message);
        }

        public void RefreshCard()
        {
            if (OwnsSource && !Catalog!.presenting && IsVisible) Catalog.Refresh?.Invoke(id, false);
        }

        public Dictionary<string, string[]>? DraftLists { get; private set; }
        private Dictionary<string, string[]>? Lists => DraftLists ?? settings.ExtensionLists.GetValueOrDefault(id);
        public IReadOnlyList<string> ReadList(string key) =>
            Current && Lists?.GetValueOrDefault(key) is { } items ? Array.AsReadOnly(items) : [];

        public bool WriteList(string key, IReadOnlyList<string> values)
        {
            if (!Current || string.IsNullOrWhiteSpace(key) || key.Length > 64 || values == null) return false;
            var source = Lists;
            var snapshot = values.ToArray();
            if (snapshot.Any(item => item == null || item.Length > 32767)) return false;
            if ((source?.GetValueOrDefault(key) ?? []).SequenceEqual(snapshot)) return true;
            var next = source == null ? new Dictionary<string, string[]>() : new(source);
            if (snapshot.Length == 0) next.Remove(key);
            else next[key] = snapshot;
            if (next.Count > 32) return false;
            if (DraftLists != null) { DraftLists = next; Modified = true; return true; }
            if (next.Count == 0) settings.ExtensionLists.Remove(id);
            else settings.ExtensionLists[id] = next;
            try { commit(); return true; }
            catch (Exception)
            {
                if (source == null) settings.ExtensionLists.Remove(id);
                else settings.ExtensionLists[id] = source;
                notify("模块列表保存失败，请重试。");
                return false;
            }
        }

        private void RetireActivity()
        {
            Catalog = null;
            Returning = null;
            SettingsChanged = null;
            if (menu != null) menu.IsOpen = false;
            menu = null;
        }
    }
}
