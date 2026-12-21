namespace NotchBase.Core;

public sealed partial class Workspace
{
    public void Install(Review request, StateStore store) =>
        PersistChange(request.Card.ModuleId, store, () => Install(request), null);

    public void Change(string id, bool? enable, StateStore store, Action? afterSave = null)
    {
        if (Find(id) == null) throw new InvalidDataException("模块列表已变化，请重新选择。");
        store.Update(() => PersistChange(id, store, () =>
        {
            if (enable == null) Remove(id);
            else if (enable.Value)
            {
                if (Find(id)?.Removed == true) store.FinishRemoval(Settings, id);
                Restore(id);
            }
            else SetEnabled(id, false);
        }, afterSave));
    }

    // Only one module changes. Keep its placement and card until the preferences and
    // optional shelf cleanup succeed. Other modules keep their existing references.
    private void PersistChange(string id, StateStore store, Action edit, Action? cleanup)
    {
        var before = Find(id);
        var index = before == null ? -1 : Settings.Order.IndexOf(before);
        bool enabled = before?.Enabled ?? false, removed = before?.Removed ?? false;
        var descriptor = catalog.GetValueOrDefault(id);
        var card = cards.GetValueOrDefault(id);
        var json = Settings.Cards.GetValueOrDefault(id);
        bool saved = false;
        try
        {
            edit();
            store.Save(Settings);
            saved = true;
            cleanup?.Invoke();
        }
        catch
        {
            if (before == null) Settings.Order.RemoveAll(m => m.Id == id);
            else
            {
                before.Enabled = enabled;
                before.Removed = removed;
                if (!Settings.Order.Contains(before)) Settings.Order.Insert(index, before);
            }
            if (descriptor != null) catalog[id] = descriptor;
            else catalog.Remove(id);
            if (card == null) cards.Remove(id);
            else cards[id] = card;
            if (json == null) Settings.Cards.Remove(id);
            else Settings.Cards[id] = json;
            if (saved) store.Save(Settings);
            throw;
        }
    }
}
