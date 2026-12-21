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
    bool ChangeModule(string id, bool? enabled);
    void ImportCard(string? path);
    void ExportCard(string id);
    void OpenActions();
    void Quit();
    void SetRestoration(string id, bool enabled);
    bool HasCustomSettings(string id);
    void Configure(string id);
    void Guard(Action work);
    void Alert(string message);
    bool Ask(string title, string details);
}
