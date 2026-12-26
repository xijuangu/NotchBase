using System;
using System.Collections.Generic;
using NotchBase.Core;

namespace NotchBase.Desktop;

/// The application owns temporary previews, destructive actions, and saving state.
public interface ISettingsHost
{
    Workspace Workspace { get; }
    bool LaunchAtLogin { get; set; }
    IReadOnlyDictionary<string, string> Displays { get; }
    int? PreviewPage { get; }
    void TogglePreview(int page);
    void EndPreview();
    bool Commit();
    bool Save();
    string? ShortcutError { get; }
    string? ChangeShortcut(PanelShortcut? shortcut);
    void PreviewIslandOpacity();
    bool ChangeModule(string id, bool? enabled);
    void ImportModule(string? path);
    IReadOnlyList<PluginCopy> UnregisteredCopies { get; }
    void ReviewCopy(PluginCopy copy);
    void ShowCopy(PluginCopy copy);
    void RevealModule(string id);
    bool SafeMode { get; }
    bool IsPlugin(string id);
    void InspectPlugin(string id);
    void ExportCard(string id);
    void OpenActions();
    void Quit();
    bool HasLegacyRecords { get; }
    void ShowLegacyRecords();
    bool HasCustomSettings(string id);
    bool SupportsCompactNotices(string id) => false;
    string? SystemNotificationLabel(string id) => null;
    void Configure(string id);
    void Guard(Action work);
    void Alert(string message);
    bool Ask(string title, string details);
}
