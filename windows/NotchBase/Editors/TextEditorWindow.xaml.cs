using System;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal sealed partial class TextEditorWindow : Window
{
    private readonly string original;
    private readonly string baseline;
    private bool canClose;

    public Action<string>? SaveText { get; set; }

    public string Value
    {
        get
        {
            var text = Body.Text;
            if (text == baseline) return original;
            // WPF inserts CRLF. Preserve LF in text that originally came from a Unix editor.
            return original.Contains('\n') && !original.Contains('\r') ? text.Replace("\r\n", "\n") : text;
        }
    }

    public TextEditorWindow(string? original)
    {
        InitializeComponent();
        Heading.Text = original == null ? "新建文字" : "编辑文字";
        this.original = original ?? "";
        Body.Text = this.original;
        baseline = Body.Text;
        Body.CaretIndex = Body.Text.Length;
        Body.TextChanged += (_, _) => Refresh();
        Body.IsKeyboardFocusWithinChanged += (_, _) => Frame.SetResourceReference(Border.BorderBrushProperty,
            Body.IsKeyboardFocusWithin ? "Accent" : "Edge");
        Loaded += (_, _) => Body.Focus();
        Save.Click += (_, _) => Submit();
        Cancel.Click += (_, _) => Close();
        Resume.Click += (_, _) => Continue();
        Discard.Click += (_, _) => { canClose = true; Close(); };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape || Keyboard.Modifiers != ModifierKeys.None) return;
            if (Confirmation.IsVisible) Continue();
            else Close();
            e.Handled = true;
        };
        // TextBox handles Ctrl+Enter itself, so bind there before class-level text commands.
        Body.InputBindings.Add(new KeyBinding(ApplicationCommands.Save, Key.Enter, ModifierKeys.Control));
        CommandBindings.Add(new CommandBinding(ApplicationCommands.Save, (_, _) => Submit(),
            (_, e) => e.CanExecute = Save.IsEnabled));
        Refresh();
    }

    private void Refresh()
    {
        var value = Value;
        int bytes = Encoding.UTF8.GetByteCount(value);
        bool tooLong = bytes > Shelves.MaxText;
        Hint.Visibility = value.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        Save.IsEnabled = Shelves.ValidText(value);
        Stats.Text = bytes > 48 * 1024 ? $"{bytes / 1024.0:0.0} / 64 KiB" : $"{value.EnumerateRunes().Count()} 字";
        Stats.Foreground = tooLong ? Brushes.Firebrick : (Brush)FindResource("Muted");
        Warn(tooLong ? "每段最多 64 KiB，请缩短内容后保存。" :
            value.Contains('\0') ? "请移除空字符后保存。" : "");
        Confirmation.Visibility = Visibility.Collapsed;
        Actions.Visibility = Visibility.Visible;
    }

    private void Warn(string message)
    {
        Notice.Text = message;
        Notice.Visibility = message.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void Submit()
    {
        if (!Save.IsEnabled || canClose) return;
        try { SaveText?.Invoke(Value); }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException or
            ArgumentException or InvalidOperationException or NotSupportedException or System.Security.SecurityException)
        {
            Warn(ex is InvalidDataException ? ex.Message : "保存失败。文字已保留在此处，请重试。");
            Body.Focus();
            return;
        }
        canClose = true;
        DialogResult = true;
    }

    private void Continue()
    {
        Confirmation.Visibility = Visibility.Collapsed;
        Actions.Visibility = Visibility.Visible;
        Body.Focus();
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (!canClose && Body.Text != baseline)
        {
            e.Cancel = true;
            Actions.Visibility = Visibility.Collapsed;
            Confirmation.Visibility = Visibility.Visible;
            Resume.Focus();
        }
        base.OnClosing(e);
    }
}
