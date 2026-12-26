using System;
using System.Collections.Generic;
using System.Linq;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed partial class ExtensionCatalog
{
    public event Action? ActionsRetired;
    private bool handlingActions;

    public IReadOnlyList<(string Source, IReadOnlyList<ModuleAction> Choices, bool Extended, bool Direct)> ActionGroups()
    {
        if (disposed || handlingActions || entries.Count == 0) return [];
        var groups = new List<(string, IReadOnlyList<ModuleAction>, bool, bool)>();
        handlingActions = true;
        try
        {
            foreach (var slot in settings.Order.ToArray())
            {
                if (!slot.Active || entries.GetValueOrDefault(slot.Id) is not
                    { Active: true, Instance: IModuleActionProvider provider, Context: { } owner } entry) continue;
                try
                {
                    var offered = ModuleAction.AvailableFrom(provider);
                    if (offered.Count == 0 || !CurrentOwner(slot.Id, owner)) continue;
                    string source = entries.Any(e => e.Key != slot.Id && e.Value.Title == entry.Title)
                        ? $"{entry.Title}（{slot.Id}）" : entry.Title;
                    bool direct = offered.Count == 1 && provider is IExtendedModuleActions { SingleAction: true };
                    groups.Add((source, offered.Select(a => BindAction(slot.Id, owner, a.Id, a.Title)).ToArray(),
                        provider is IExtendedModuleActions, direct));
                }
                catch (Exception) { notify($"暂时无法读取「{entry.Title}」的快捷操作。"); }
            }
            return groups;
        }
        finally { handlingActions = false; }
    }

    // A context belongs to one activation. Never retain the provider or its callback in a menu.
    private ModuleAction BindAction(string id, Context owner, string key, string title) =>
        new(key, title, () => RunAction(id, owner, key));

    private void RunAction(string id, Context owner, string key)
    {
        if (handlingActions || !CurrentOwner(id, owner)) return;
        var entry = entries[id];
        if (entry.Instance is not IModuleActionProvider provider) return;
        handlingActions = true;
        try
        {
            var choice = ModuleAction.AvailableFrom(provider).FirstOrDefault(a => a.Id == key);
            if (choice != null && CurrentOwner(id, owner))
            {
                owner.InAction = true;
                try { choice.Invoke(); }
                finally { owner.InAction = false; }
            }
        }
        catch (Exception) { notify($"「{entry.Title}」的快捷操作未能完成，请重试。"); }
        finally { handlingActions = false; }
    }
}
