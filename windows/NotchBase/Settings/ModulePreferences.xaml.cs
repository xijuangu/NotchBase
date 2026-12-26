using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.SettingsUi;
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

internal sealed partial class ModulePreferences : Window
{
    private readonly ISettingsHost host;
    private readonly string id;
    private Preferences Settings => host.Workspace.Settings;
    public bool Saved { get; private set; }

    public ModulePreferences(ISettingsHost host, string id, IDraftSettingsModule? module = null, Func<bool>? current = null)
    {
        this.host = host;
        this.id = id;
        InitializeComponent();
        Scroller.MaxHeight = Math.Clamp(SystemParameters.WorkArea.Height - 220, 150, 450);
        var info = host.Workspace.Info(id);
        var shared = host.Workspace.Cards.GetValueOrDefault(id);
        Title = info.Title + (shared == null ? "设置" : "");
        Header.Children.Add(Badge(info.Icon));
        Header.Children.Add(Label(Title, 18, strong: true));

        if (shared != null)
        {
            Reset.Visibility = Visibility.Collapsed;
            Save.Content = "导出副本…";
            Cancel.Content = "关闭";
            Save.Click += (_, _) => host.ExportCard(id);
            Body.Children.Add(Label($"{shared.Author}   ·   v{shared.Version}", 13, Tone.Muted));
            Body.Children.Add(Group(shared.Items.Select(row => Caption(row.Title, row.Value))));
            return;
        }
        EditDraft(module, current ?? (() => host.Workspace.Find(id) is { Removed: false }));
    }

    private void EditDraft(IDraftSettingsModule? module, Func<bool> current)
    {
        ModuleDraft? editor = null;
        bool compact = Settings.NoticeEnabled(id), system = Settings.SystemNotificationEnabled(id);
        void Build(bool defaults)
        {
            editor?.Dispose();
            Body.Children.Clear();
            Save.IsEnabled = true;
            editor = new ModuleDraft(() => Settings.ExtensionData.GetValueOrDefault(id), host.Alert,
                valid => Save.IsEnabled = valid, defaults);
            if (defaults) { compact = true; system = false; }
            try
            {
                if (module != null)
                {
                    var view = module.CreateSettingsView(editor);
                    if (view is not { Parent: null } || view is Window) throw new InvalidOperationException();
                    Body.Children.Add(view);
                }
            }
            catch (Exception)
            {
                editor.Dispose();
                Save.IsEnabled = false;
                Body.Children.Add(Label("暂时无法显示模块设置，请重新打开。", 13, Tone.Error));
                return;
            }

            var rows = new List<FrameworkElement>();
            void Toggle(string title, string key, bool value, Action<bool> change)
            {
                var toggle = Switch(title, value, change);
                AutomationProperties.SetAutomationId(toggle, key);
                rows.Add(Pair(Label(title), toggle));
            }
            if (host.SupportsCompactNotices(id)) Toggle("允许紧凑通知", "ModuleNotices", compact, v => compact = v);
            if (host.SystemNotificationLabel(id) is { } label)
                Toggle(label, "ModuleSystemNotifications", system, v => system = v);
            if (rows.Count > 0) Body.Children.Add(Group(rows));
            if (host.SupportsCompactNotices(id) && !Settings.CompactNotices)
                Body.Children.Add(Label("在「面板与交互」开启紧凑通知后生效。", 13, Tone.Muted));
        }

        void ApplyDraft()
        {
            if (editor?.CanSave != true || !current()) return;
            var previous = Settings.ExtensionData.GetValueOrDefault(id);
            var values = editor.Merged();
            if (values.Count > 32) { host.Alert("设置项过多，请检查后重试。"); return; }
            bool oldCompact = Settings.NoticeEnabled(id), oldSystem = Settings.SystemNotificationEnabled(id);
            try
            {
                if (values.Count == 0) Settings.ExtensionData.Remove(id);
                else Settings.ExtensionData[id] = values;
                if (host.SupportsCompactNotices(id)) Settings.SetNoticeEnabled(id, compact);
                if (host.SystemNotificationLabel(id) != null) Settings.SetSystemNotification(id, system);
                Saved = host.Commit();
            }
            finally
            {
                if (!Saved)
                {
                    if (previous == null) Settings.ExtensionData.Remove(id);
                    else Settings.ExtensionData[id] = previous;
                    Settings.SetNoticeEnabled(id, oldCompact);
                    Settings.SetSystemNotification(id, oldSystem);
                }
            }
            if (Saved) Close();
        }

        Closed += (_, _) => editor?.Dispose();
        Reset.Click += (_, _) => Build(true);
        Save.Click += (_, _) => host.Guard(ApplyDraft);
        Build(false);
    }
}
