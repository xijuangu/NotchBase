namespace NotchBase.Core;

public sealed partial class Workspace
{
    public void Install(Review request, StateStore store, int page = 0) =>
        PersistChange(request.Card.ModuleId, store, () =>
        {
            Install(request);
            if (request.Previous == null) Assign(request.Card.ModuleId, page);
        });

    public void Change(string id, bool? enable, StateStore store)
    {
        if (Find(id) == null) throw new InvalidDataException("模块列表已变化，请重新选择。");
        PersistChange(id, store, () =>
        {
            if (enable == null) Remove(id);
            else if (enable.Value) Restore(id);
            else SetEnabled(id, false);
        });
    }

    // Roll back this module if saving fails. Other views keep their existing references.
    private void PersistChange(string id, StateStore store, Action edit, Action? persist = null)
    {
        var before = Settings.Order.Find(item => item.Id == id);
        var index = before == null ? -1 : Settings.Order.IndexOf(before);
        int page = before?.Page ?? 0;
        bool enabled = before?.Enabled ?? false, removed = before?.Removed ?? false, imported = before?.Imported ?? false;
        var descriptor = catalog.GetValueOrDefault(id);
        var card = cards.GetValueOrDefault(id);
        var json = Settings.Cards.GetValueOrDefault(id);
        try
        {
            edit();
            if (persist == null) store.Save(Settings);
            else persist();
        }
        catch
        {
            if (before == null) Settings.Order.RemoveAll(m => m.Id == id);
            else
            {
                before.Enabled = enabled;
                before.Removed = removed;
                before.Imported = imported;
                before.Page = page;
                Settings.Order.Remove(before);
                Settings.Order.Insert(index, before);
            }
            if (descriptor != null) catalog[id] = descriptor;
            else catalog.Remove(id);
            if (card == null) cards.Remove(id);
            else cards[id] = card;
            if (json == null) Settings.Cards.Remove(id);
            else Settings.Cards[id] = json;
            throw;
        }
    }
}
