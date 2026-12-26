using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using NotchBase.SDK;
using Tone = NotchBase.SDK.ModuleSettingsUI.Tone;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.FocusTimer;

internal sealed class TimeEditorWindow : Window
{
    private readonly DurationFields duration;
    internal TextBox Hours => duration.Hours;
    internal TextBox Minutes => duration.Minutes;
    internal TextBox SecondsBox => duration.SecondsBox;
    internal Button Reset { get; }
    internal Button Save { get; }
    internal Button Cancel { get; }
    internal UniformGrid Presets { get; } = new() { Rows = 1, Margin = new(-3, 14, -3, 18) };
    public int Seconds => duration.Seconds ?? 0;

    public TimeEditorWindow(Countdown timer)
    {
        var status = timer.Status;
        bool rest = timer.Rest;
        if (status is not (TimerStatus.Ready or TimerStatus.Paused))
            throw new InvalidOperationException("请先暂停计时，再调整时长。");

        Title = "专注计时";
        Width = 448;
        SizeToContent = SizeToContent.Height;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ResizeMode = ResizeMode.NoResize;
        Background = Brushes.White;
        FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI");
        FontSize = 14;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);

        int initial = timer.Seconds;
        bool paused = status == TimerStatus.Paused;
        duration = new(initial);
        var heading = ModuleSettingsUI.Label(timer.Phase + (paused ? "剩余时间" : "时长"), 18, strong: true);
        Reset = ModuleSettingsUI.ButtonFor(paused ? "还原剩余时间" : "恢复默认",
            () => duration.Show(paused ? initial : timer.Default), style: ModuleSettingsUI.ButtonStyle.Quiet);
        var badge = ModuleSettingsUI.Badge("\uE916");
        badge.Width = badge.Height = 34;
        badge.Margin = new(0, 0, 11, 0);
        var header = Line(heading, badge, Reset);
        int[] presets = rest ? [30, 60, 300, 600] : [300, 900, 1500, 2700];
        foreach (int preset in presets)
        {
            string name = preset < 60 ? $"{preset} 秒" : $"{preset / 60} 分钟";
            var button = ModuleSettingsUI.ButtonFor(name, () => duration.Show(preset));
            button.Margin = new Thickness(3, 0, 3, 0);
            button.Padding = new Thickness(7, 5, 7, 5);
            button.FontSize = 13;
            Presets.Children.Add(button);
        }
        var hint = ModuleSettingsUI.Label("", 12.5, Tone.Muted);
        AutomationProperties.SetLiveSetting(hint, AutomationLiveSetting.Polite);
        Cancel = ModuleSettingsUI.ButtonFor("取消", Close, style: ModuleSettingsUI.ButtonStyle.Quiet);
        Cancel.IsCancel = true;
        Save = ModuleSettingsUI.ButtonFor("确定", style: ModuleSettingsUI.ButtonStyle.Primary);
        Save.IsDefault = true;
        Save.Click += (_, _) => Confirm();
        Save.MinWidth = 68;
        var footer = Line(hint, right: Inline(Cancel, Gap(Save, 8)));
        Content = new Border
        {
            Background = Background, Padding = new(22, 20, 22, 20),
            Child = Stack(Gap(header, 0, 0, 0, 17), duration.View, Presets, footer)
        };
        duration.Changed += Validate;
        Validate();
        Loaded += (_, _) => Minutes.Focus();

        void Confirm()
        {
            Validate();
            if (Save.IsEnabled) DialogResult = true;
        }

        void Validate()
        {
            bool current = timer.Status == status && timer.Rest == rest;
            Save.IsEnabled = current && Seconds > 0;
            hint.Text = !current ? "计时状态已改变，请重新打开时间设置。" :
                duration.Seconds == null ? "小时范围为 0–99，分钟和秒为 0–59。" :
                Seconds == 0 ? "最短时长为 1 秒。" : "用 ↑ ↓ 微调，按 Tab 切换";
            hint.Foreground = Save.IsEnabled ? ModuleSettingsUI.Color(Tone.Muted) : Brushes.Firebrick;
            for (int i = 0; i < presets.Length; i++)
            {
                var item = (Button)Presets.Children[i];
                item.Background = ModuleSettingsUI.Color(Seconds == presets[i] ? Tone.Mint : Tone.Wash);
                item.FontWeight = Seconds == presets[i] ? FontWeights.SemiBold : FontWeights.Normal;
            }
        }
    }
}
