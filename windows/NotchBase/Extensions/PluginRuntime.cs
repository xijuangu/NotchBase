using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.Loader;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed class PluginReview(ExtensionCatalog owner, PluginIdentity info, string fileName, PluginFile? snapshot,
    PluginReceipt? previous, bool installed, bool restoring = false)
{
    public string Id => info.Id;
    public string Title => info.Title;
    public string Author => info.Author;
    public string Version => info.Version;
    public string? MinimumHostVersion => info.MinimumHostVersion;
    public PluginCapabilities Capabilities => info.Capabilities;
    public string Summary => info.Summary;
    public string Platform => PluginFile.Platform;
    public string Sha256 => info.Sha256;
    public string PackageHash => info.PackageHash;
    public string FileName { get; } = fileName;
    public string? PreviousVersion => Previous?.Info.Version;
    public bool Installed { get; } = installed;
    public bool Restoring { get; } = restoring;
    internal (int Page, bool Active)? RetainedPlacement { get; init; }
    public PluginDiagnostic Diagnostic { get; private set; } = installed ? previous?.Diagnostic ?? default : default;
    internal bool InstallFailed => !Installed && Diagnostic.Stage != PluginStage.None;

    // A failed first install has no receipt. Its report lives only until this dialog closes.
    internal string? SaveHint { get; private set; }
    private bool unconfirmed;

    internal void FirstFailure(PluginStage stage, Exception? error = null)
    {
        if (Previous != null) return;
        Diagnostic = new(null, stage);
        if (stage != PluginStage.Save) return;
        unconfirmed = error is ProfileConfirmationException;
        SaveHint = error switch
        {
            ProfileConfirmationException => error.Message,
            UnauthorizedAccessException => "请检查当前账户对 NotchBase 数据文件夹的写入权限，重试导入。",
            InvalidDataException => "请核对模块列表和已保存内容的大小，调整后重试。",
            IOException => "请检查磁盘空间和文件占用。如在其他会话中改过设置，请重新打开 NotchBase 后重试。",
            _ => "无法保存当前账户的授权。请检查 Windows 账户后重试。"
        };
    }
    public string LastGood => Diagnostic.LastGood ?? "暂无记录";
    public string? Problem => Diagnostic.Stage == PluginStage.None ? null :
        $"{StageName(Diagnostic.Stage)}失败，{Recovery}";

    // An explicit allowlist keeps sender metadata, exception messages and paths out of reports.
    public string? DiagnosticText => !Installed && !InstallFailed ? null : string.Join(Environment.NewLine,
        "平台  Windows x64", $"NotchBase  {typeof(PluginReview).Assembly.GetName().Version!.ToString(3)}",
        $"模块标识  {Id}", $"模块版本  {Version}", $"最近一次正常加载  {LastGood}",
        $"失败阶段  {StageName(Diagnostic.Stage)}", $"恢复结果  {Recovery}");

    internal static string StageName(PluginStage stage) => stage switch
    {
        PluginStage.Read => "读取文件", PluginStage.Verify => "校验模块", PluginStage.Load => "加载模块",
        PluginStage.View => "创建界面", PluginStage.Save => "保存模块", _ => "暂无记录"
    };

    private string Recovery => unconfirmed ? "请重开核对" : InstallFailed ? "未安装" : Diagnostic.Recovery switch
    {
        PluginRecovery.Kept => "已保留原版", PluginRecovery.Restored => "已恢复原版",
        PluginRecovery.Paused => "已暂停加载", PluginRecovery.Reimport => "请重新导入",
        PluginRecovery.Retry => "请重新启用", _ => "暂无记录"
    };
    internal PluginFile? Snapshot { get; } = snapshot;
    internal PluginReceipt? Previous { get; } = previous;
    internal ExtensionCatalog Owner { get; } = owner;
}

internal sealed partial class ExtensionCatalog
{
    private readonly StateStore? store;
    private StateStore Store => store ?? throw new InvalidOperationException("请重新打开 NotchBase。");
    public bool SafeMode { get; }
    public bool IsPlugin(string id) => entries.GetValueOrDefault(id)?.Plugin != null;

    public PluginReview? InstalledPlugin(string id) => entries.GetValueOrDefault(id)?.Plugin is { } receipt
        ? new(this, receipt.Info, receipt.FileName, null, receipt, true) : null;

    private sealed class LoadFailure(PluginStage stage, Exception reason)
        : IOException(stage == PluginStage.Verify ? "模块功能声明与实现不符，请联系作者。" :
            $"{PluginReview.StageName(stage)}失败，请核对模块版本后重试。", reason)
    {
        public PluginStage Stage => stage;
    }

    private void RememberProblem(string id, PluginStage stage, PluginRecovery recovery)
    {
        if (!entries.TryGetValue(id, out var entry) || entry.Plugin is not { } current) return;
        // A locked profile must leave the original failure available for a retry.
        if (stage == PluginStage.Save && current is { Previous: not null, Diagnostic.Recovery: PluginRecovery.Reimport }) return;
        // A failed repair can leave an approval without a usable local copy.
        if (recovery == PluginRecovery.Kept && !HasApprovedCopy(current)) recovery = PluginRecovery.Reimport;
        var next = current with { Diagnostic = new(current.Diagnostic.LastGood, stage, recovery) };
        if (current == next) return;
        settings.Plugins[id] = entry.Plugin = next;
        // If storage is busy, retain the diagnosis in memory until the next ordinary save.
        if (stage == PluginStage.Save) return;
        try { commit(); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException) { }
    }

    private void RegisterPlugins()
    {
        foreach (var (id, receipt) in settings.Plugins)
        {
            // An explicitly compiled personal module takes precedence over an import.
            if (!entries.TryAdd(id, new Entry(null, receipt.Info.Title) { Plugin = receipt }))
            {
                notify($"「{receipt.Info.Title}」与个人模块标识重复，已跳过导入版本。");
                continue;
            }
            descriptors.Add(receipt.Descriptor);
        }
    }

    public PluginReview Preview(Workspace workspace, string path, string? copyHash = null)
    {
        RequireAvailable(workspace);
        var package = PluginFile.Read(path, copyHash);
        var info = package.Info;
        var previous = entries.GetValueOrDefault(info.Id)?.Plugin;
        if (copyHash != null && previous != null)
            throw new InvalidDataException("此模块已有安装记录。要更新，请导入作者提供的新版。");
        bool installed = false, restoring = false;
        if (previous == null)
        {
            if (workspace.HasBundle(info.Id) && !workspace.CanImportBundle(info.Id))
                throw new InvalidDataException($"「{workspace.Info(info.Id).Title}」已随应用安装。要改用独立包，请先在「模块与页面」移除随附版。");
            if (!workspace.CanImportBundle(info.Id) &&
                (settings.Order.Any(m => m.Id == info.Id && !m.Imported) || workspace.Find(info.Id) != null))
                throw new InvalidDataException("已有模块使用此标识，请联系作者。");
            if (settings.Plugins.Count >= Workspace.MaxPlugins)
                throw new InvalidDataException("最多安装 12 个原生模块，请先移除暂时不用的模块。");
        }
        else if (info.PackageHash == previous.Info.PackageHash)
        {
            // The same approved file can repair a missing or damaged local copy.
            installed = HasApprovedCopy(previous);
        }
        else
        {
            if (info.Author.Normalize() != previous.Info.Author.Normalize())
                throw new InvalidDataException("此模块的署名与已安装的版本不同，请核对来源。");
            // The sole rollback path accepts the complete previous identity, including
            // the hash of the reviewed package, after automatic recovery failed.
            int change = Version.Parse(info.Version).CompareTo(Version.Parse(previous.Info.Version));
            restoring = change < 0 && previous.Diagnostic.Recovery == PluginRecovery.Reimport &&
                previous.Previous?.Info == info && workspace.Find(info.Id) is { Enabled: false, Removed: false };
            if (change <= 0 && !restoring)
                throw new InvalidDataException("已安装相同或更高版本的模块。请向作者获取更新的版本。");
        }
        var name = Path.GetFileName(path);
        return new(this, info, name, package, previous, installed, restoring)
        {
            RetainedPlacement = workspace.RetainedImport(info.Id)
        };
    }

    // Called only by the explicit trust action. Never derive approval from a path,
    // a matching ID, a prior version or the presence of a file in the profile.
    public void Install(Workspace workspace, PluginReview review, int page = 0)
    {
        RequireAvailable(workspace);
        if (review.Owner != this || review.Installed || review.InstallFailed || review.Snapshot is not { } package ||
            review.Restoring && workspace.Find(review.Id) is not { Enabled: false, Removed: false } ||
            review.Previous != settings.Plugins.GetValueOrDefault(review.Id) ||
            review.Previous != entries.GetValueOrDefault(review.Id)?.Plugin)
            throw new InvalidDataException("模块列表已变化，请重新预览。");
        if (review.Previous == null && workspace.HasBundle(review.Id) && !workspace.CanImportBundle(review.Id))
            throw new InvalidDataException("模块列表已变化，请重新预览。");
        if (review.RetainedPlacement != workspace.RetainedImport(review.Id))
            throw new InvalidDataException("模块位置或开关已变化，请重新预览。");
        bool enabled = review.RetainedPlacement?.Active ??
            (workspace.CanImportBundle(review.Id) || (settings.Order.Find(m => m.Id == review.Id)?.Active ?? true));
        // Repairing the same disabled package renews trust without treating the
        // damaged copy as an earlier version.
        var fallback = enabled ? null : review.Previous?.Previous ?? review.Previous;
        if (fallback?.Info.PackageHash == review.PackageHash) fallback = null;
        string proof;
        try
        {
            var bytes = ProtectedData.Protect(Convert.FromHexString(review.PackageHash),
                Purpose(review.Id), DataProtectionScope.CurrentUser);
            proof = Convert.ToBase64String(bytes);
        }
        catch (CryptographicException e)
        {
            review.FirstFailure(PluginStage.Save, e);
            throw new InvalidDataException("无法为当前 Windows 账户保存授权。", e);
        }
        var prior = review.Previous?.Diagnostic ?? default;
        // A disabled install keeps the last working version. Only the recovery
        // itself reports the previous failure and its resolution.
        var receipt = new PluginReceipt(package.Info, review.FileName, proof, fallback, package.Icon)
        {
            Diagnostic = enabled ? new(review.Version) :
                review.Restoring ? prior with { Recovery = PluginRecovery.Restored } : new(prior.LastGood)
        };
        try
        {
            var entry = enabled ? Prepare(package, receipt, checkView: true) :
                new Entry(null, review.Title) { Plugin = receipt };
            CommitPlugin(workspace, entry, package, page);
        }
        catch (LoadFailure failure)
        {
            review.FirstFailure(failure.Stage);
            RememberProblem(review.Id, failure.Stage, PluginRecovery.Kept);
            throw;
        }
        catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            review.FirstFailure(PluginStage.Save, e);
            throw;
        }
    }

    public void Change(Workspace workspace, string id, bool? enabled)
    {
        RequireAvailable(workspace, allowRescue: enabled != true);
        if (!entries.TryGetValue(id, out var entry) || entry.Plugin is not { } receipt)
            throw new InvalidDataException("模块列表已变化，请重新选择。");
        if (enabled == true)
        {
            if (!entry.Active || entry.Instance == null) StartInstalled(workspace, receipt, enabling: true);
            return;
        }
        bool cleaned = workspace.SavePlugin(id, enabled == null ? null : receipt, null, false, Store);
        Stop(entry);
        if (enabled == null)
        {
            entries.Remove(id);
            descriptors.RemoveAll(d => d.Id == id);
            if (bundles.TryGetValue(id, out var bundle)) entries.Add(id, new Entry(bundle.Type, bundle.Info.Title));
        }
        if (!cleaned) NotifyCleanup();
    }

    private void RequireAvailable(Workspace workspace, bool allowRescue = false)
    {
        if (disposed || workspace.Settings != settings) throw new InvalidOperationException("请重新打开模块列表。");
        if (SafeMode && !allowRescue) throw new InvalidOperationException("安全模式下，原生模块已暂停。请正常启动 NotchBase 后再试。");
    }

    private static byte[] Purpose(string id) => Encoding.UTF8.GetBytes("NotchBase/Plugin/v1/" + id);

    private bool HasApprovedCopy(PluginReceipt receipt)
    {
        try { _ = ReadApproved(receipt); return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException) { return false; }
    }

    private PluginFile ReadApproved(PluginReceipt receipt)
    {
        try
        {
            if (receipt.Proof is not { Length: > 0 and <= 4096 }) throw new CryptographicException();
            var hash = ProtectedData.Unprotect(Convert.FromBase64String(receipt.Proof),
                Purpose(receipt.Info.Id), DataProtectionScope.CurrentUser);
            if (!hash.AsSpan().SequenceEqual(Convert.FromHexString(receipt.Info.PackageHash)))
                throw new CryptographicException();
        }
        catch (Exception e) when (e is CryptographicException or FormatException)
        {
            throw new InvalidDataException("请用当前 Windows 账户重新导入此模块，并确认来源。", e);
        }
        return Store.ReadPlugin(receipt.Info);
    }

    private void StartInstalled(Workspace workspace, PluginReceipt receipt, bool enabling)
    {
        Entry prepared;
        try
        {
            var package = ReadApproved(receipt);
            prepared = Prepare(package, receipt with
            {
                Previous = null,
                Icon = package.Icon,
                Diagnostic = receipt.Diagnostic.OnLoad(receipt.Info.Version)
            }, checkView: enabling || receipt.Previous != null);
        }
        catch (Exception e)
        {
            var stage = e switch
            {
                LoadFailure failure => failure.Stage,
                IOException or UnauthorizedAccessException => PluginStage.Read,
                _ => PluginStage.Verify
            };
            if (receipt.Previous is not { } previous)
            {
                var copy = stage is PluginStage.Read or PluginStage.Verify;
                RememberProblem(receipt.Info.Id, stage, copy ? PluginRecovery.Reimport : PluginRecovery.Paused);
                if (!copy) throw;
                throw new InvalidDataException($"{PluginReview.StageName(stage)}失败。请重新导入可信的模块包。", e);
            }
            // Verify the last approved copy without running it before replacing the pending update.
            try { _ = ReadApproved(previous); }
            catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException)
            {
                RememberProblem(receipt.Info.Id, stage, PluginRecovery.Reimport);
                throw new InvalidDataException("原版副本也无法读取。请重新导入原版安装文件。", error);
            }
            var restored = previous with { Diagnostic = new(previous.Diagnostic.LastGood, stage, PluginRecovery.Restored) };
            CommitPlugin(workspace, new Entry(null, previous.Info.Title) { Plugin = restored });
            throw new InvalidDataException($"新版{PluginReview.StageName(stage)}失败，已恢复原版。请重新启用。", e);
        }
        if (enabling || prepared.Context!.Modified || receipt.Previous != null) CommitPlugin(workspace, prepared);
        else
        {
            workspace.RefreshPluginDisplay(prepared.Plugin!);
            Attach(prepared);
        }
    }

    private void CommitPlugin(Workspace workspace, Entry candidate, PluginFile? package = null, int page = 0)
    {
        var receipt = candidate.Plugin!;
        bool cleaned;
        try
        {
            cleaned = workspace.SavePlugin(receipt.Info.Id, receipt, package, candidate.Active, Store,
                page, candidate.Context?.Draft, candidate.Context?.DraftLists);
        }
        catch
        {
            Stop(candidate);
            RememberProblem(receipt.Info.Id, PluginStage.Save, PluginRecovery.Kept);
            throw;
        }
        Attach(candidate);
        if (!cleaned) NotifyCleanup();
    }

    private void NotifyCleanup() => notify("已撤销旧版模块的授权。旧文件仍在使用，暂时无法清理。");

    private void Attach(Entry candidate)
    {
        var receipt = candidate.Plugin!;
        var id = receipt.Info.Id;
        if (entries.TryGetValue(id, out var previous)) Stop(previous);
        entries[id] = candidate;
        AttachContext(id, candidate);
        int index = descriptors.FindIndex(m => m.Id == id);
        if (index >= 0) descriptors[index] = receipt.Descriptor;
        else descriptors.Add(receipt.Descriptor);
    }

    private Entry Prepare(PluginFile package, PluginReceipt receipt, bool checkView)
    {
        var entry = new Entry(null, receipt.Info.Title) { Plugin = receipt, Loader = new ModuleLoader() };
        var stage = PluginStage.Load;
        try
        {
            using var stream = package.OpenPayload();
            var assembly = entry.Loader.LoadFromStream(stream);
            var type = assembly.ExportedTypes.Single(t => t.GetCustomAttribute<NotchModuleAttribute>() != null);
            var info = type.GetCustomAttribute<NotchModuleAttribute>()!;
            if (info.Id != receipt.Info.Id || info.Title != receipt.Info.Title ||
                type.IsAbstract || type.ContainsGenericParameters || type.GetConstructor(Type.EmptyTypes) == null ||
                !typeof(INotchModule).IsAssignableFrom(type)) throw new InvalidDataException();
            // Interface inspection belongs after trust, before any constructor or activation.
            if (!ModuleCapabilities.ImplementedBy(type).SequenceEqual(PluginFile.CapabilityNames(receipt.Info.Capabilities)))
            {
                stage = PluginStage.Verify;
                throw new InvalidDataException();
            }
            entry.Type = type;
            entry.Context = new Context(info.Id, settings, commit, notify) { Catalog = this };
            entry.Context.Stage();
            entry.Instance = entry.Construct();
            entry.Context.Activate(entry.Instance, Notices != null);
            if (checkView)
            {
                stage = PluginStage.View;
                if (entry.Instance.CreateView(entry.Context) is not ({ Parent: null } and not Window))
                    throw new InvalidDataException();
            }
            entry.Active = true;
            return entry;
        }
        catch (Exception e)
        {
            Stop(entry);
            throw new LoadFailure(stage, e);
        }
    }

    // Each revision has a distinct collectible assembly scope. SDK and WPF types
    // must keep the host's identity. No dependency discovery in a sender's folder.
    private sealed class ModuleLoader() : AssemblyLoadContext(isCollectible: true)
    {
        protected override Assembly? Load(AssemblyName name) =>
            name.Name == typeof(INotchModule).Assembly.GetName().Name ? typeof(INotchModule).Assembly : null;
    }
}
