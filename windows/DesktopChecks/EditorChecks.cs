using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using NotchBase.FocusTimer;

namespace NotchBase.Desktop;

internal static class EditorChecks
{
    public static void Run(Action<FrameworkElement, string> snapshot)
    {
        long now = 0;
        var timer = new Countdown(() => now);
        var time = new TimeEditorWindow(timer);
        Check(Open(time, () =>
        {
            Check(time.Seconds == 1500 && time.Save.IsDefault && time.Cancel.IsCancel, "keyboard actions");
            time.Minutes.Text = "60";
            Check(!time.Save.IsEnabled, "invalid minutes");
            time.Minutes.Text = "00";
            Check(!time.Save.IsEnabled, "zero duration");
            time.Hours.Text = "99";
            time.Minutes.Text = "59";
            time.SecondsBox.Text = "59";
            Check(time.Save.IsEnabled && time.Seconds == Countdown.Maximum, "maximum duration");
            Click(time.Reset);
            Check(time.Seconds == 1500, "restore focus default");
            time.Hours.Text = "01";
            time.Minutes.Text = "02";
            time.SecondsBox.Text = "02";
            time.SecondsBox.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,
                PresentationSource.FromVisual(time.SecondsBox)!, 0, Key.Up) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            Check(time.Seconds == 3723 && timer.Seconds == 1500, "draft duration");
            Check(time.Content is Border { Background: System.Windows.Media.SolidColorBrush brush } &&
                brush.Color == System.Windows.Media.Colors.White, "time editor keeps its opaque reading surface");
            snapshot((FrameworkElement)time.Content, "time-editor.png");
            Click(time.Save);
        }) && time.Seconds == 3723, "time entry");
        timer.Select(true);
        timer.Start();
        CheckRejectsEditing(timer);
        timer.Pause();
        var rest = new TimeEditorWindow(timer);
        Check(!Open(rest, () =>
        {
            Click((Button)rest.Presets.Children[0]);
            Check(rest.Seconds == 30, "short rest");
            Click(rest.Reset);
            Check(rest.Seconds == 300, "restore paused remaining");
            Click(rest.Cancel);
        }) && timer.Seconds == 300, "cancel keeps remaining");
        var stale = new TimeEditorWindow(timer);
        Check(!Open(stale, () =>
        {
            timer.Start();
            Click(stale.Save);
            Check(stale.IsVisible && !stale.Save.IsEnabled, "stale draft cannot override a running timer");
            Click(stale.Cancel);
        }), "stale draft dismissed");
        now = 300_000;
        Check(timer.Tick(), "end reached");
        CheckRejectsEditing(timer);
        Console.WriteLine("PASS Windows timer editing safeguards, duration and presets");
    }

    private static void CheckRejectsEditing(Countdown timer)
    {
        try { _ = new TimeEditorWindow(timer); }
        catch (InvalidOperationException) { return; }
        throw new InvalidOperationException($"Unexpected editor while {timer.Status}");
    }

    private static bool Open(Window window, Action inspect)
    {
        Exception? error = null;
        bool visited = false;
        window.Dispatcher.InvokeAsync(() =>
        {
            try { window.UpdateLayout(); inspect(); visited = true; }
            catch (Exception ex) { error = ex; }
            finally { if (window.IsVisible) window.Close(); }
        }, DispatcherPriority.Background);
        var result = window.ShowDialog();
        if (error != null) throw new InvalidOperationException("Editor check failed", error);
        Check(visited, "editor opened");
        return result == true;
    }

    private static void Click(Button button)
    {
        Check(button.IsEnabled, button.Name);
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }

    private static void Check(bool valid, string name)
    {
        if (!valid) throw new InvalidOperationException("Editor check failed: " + name);
    }
}
