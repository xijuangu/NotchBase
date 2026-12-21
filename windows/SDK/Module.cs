using System.Windows;

namespace NotchBase.SDK;

/// <summary>Metadata is available before the host constructs an enabled module.</summary>
[AttributeUsage(AttributeTargets.Class, Inherited = false)]
public sealed class NotchModuleAttribute(string id, string title) : Attribute
{
    public string Id { get; } = id;
    public string Title { get; } = title;
    public string Summary { get; set; } = "个人模块";
    public string Icon { get; set; } = "\uE74C";
}

/// <summary>UI-thread access to the current module's options and feedback.</summary>
public interface IModuleContext
{
    string? Read(string key);
    /// <summary>Use null to forget a key. Returns false after deactivation or a failed save.</summary>
    bool Write(string key, string? value);
    void Notify(string message);
}

/// <summary>Use a public, parameterless constructor. Each view belongs to one presentation.</summary>
public interface INotchModule
{
    void Activate(IModuleContext context) { }
    FrameworkElement CreateView(IModuleContext context);
    void Deactivate() { }
}

public interface IConfigurableModule : INotchModule
{
    /// <summary>Imported settings are available while the module is active. Commit edits through the supplied context.</summary>
    FrameworkElement CreateSettingsView(IModuleContext context);
}
