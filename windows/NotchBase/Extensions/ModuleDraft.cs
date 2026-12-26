using System;
using System.Collections.Generic;
using NotchBase.SDK;

namespace NotchBase.Desktop;

// The host and Kit preview keep the same field edits private until the user saves.
// Merge only edited keys so a background update cannot be lost while a dialog is open.
internal sealed class ModuleDraft(Func<Dictionary<string, string>?> read, Action<string> feedback,
    Action<bool> validate, bool defaults) : IModuleContext, IModuleSettingsDraft, IDisposable
{
    private readonly int thread = Environment.CurrentManagedThreadId;
    private readonly Dictionary<string, string?> changes = [];
    private bool open = true;
    private bool Current => open && thread == Environment.CurrentManagedThreadId;
    public bool RestoringDefaults => defaults;
    public bool CanSave
    {
        get => Current && field;
        set { if (Current) validate(field = value); }
    } = true;

    public string? Read(string key) => !Current ? null :
        changes.TryGetValue(key, out var value) ? value : read()?.GetValueOrDefault(key);

    public bool Write(string key, string? value)
    {
        if (!Current || string.IsNullOrWhiteSpace(key) || key.Length > 64 || value?.Length > 4096) return false;
        var existed = changes.TryGetValue(key, out var before);
        changes[key] = value;
        if (Merged().Count <= 32) return true;
        if (existed) changes[key] = before;
        else changes.Remove(key);
        return false;
    }

    internal Dictionary<string, string> Merged()
    {
        var values = new Dictionary<string, string>(read() ?? []);
        foreach (var (key, value) in changes)
        {
            if (value == null) values.Remove(key);
            else values[key] = value;
        }
        return values;
    }

    public void Notify(string message)
    {
        if (Current && !string.IsNullOrWhiteSpace(message)) feedback(message);
    }

    public void Dispose() => open = false;
}
