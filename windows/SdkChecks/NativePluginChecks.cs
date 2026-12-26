using System.IO;
using System.Reflection;
using System.Text.Json.Nodes;
using System.Windows.Controls;
using NotchBase.Core;
using NotchBase.Desktop;

internal static class NativePluginChecks
{
    private const string Id = "org.example.probe";
    private const string Mode = "NOTCHBASE_TEST_PLUGIN_MODE";

    public static void Run(Action<bool, string> check)
    {
        var root = Directory.CreateTempSubdirectory("notchbase-native-");
        var disk = new StateStore(root.FullName);
        int loads = 0;
        void Loaded(object? sender, AssemblyLoadEventArgs e)
        {
            if (e.LoadedAssembly.GetName().Name == "PluginFixture") loads++;
        }

        var notices = new List<string>();
        ExtensionCatalog Open(out Workspace model, bool safe = false)
        {
            var settings = disk.Load();
            var host = new ExtensionCatalog(settings, () => disk.Save(settings), notices.Add, disk, safe);
            model = new Workspace(settings, host.Descriptors);
            foreach (var module in host.Descriptors.Where(m => !host.IsPlugin(m.Id)))
                model.SetEnabled(module.Id, false);
            host.Sync(model);
            return host;
        }

        static bool Refused(Action change)
        {
            try { change(); return false; }
            catch (Exception e) when (e is InvalidDataException or IOException or InvalidOperationException) { return true; }
        }
        string Installed(PluginIdentity info) => Path.Combine(root.FullName, "Plugins", info.PackageHash + ".notchplugin");
        static void Click(Button view) => view.RaiseEvent(new(Button.ClickEvent));

        var prior = Environment.GetEnvironmentVariable(Mode);
        AppDomain.CurrentDomain.AssemblyLoad += Loaded;
        try
        {
            Environment.SetEnvironmentVariable(Mode, null);
            var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "PluginFixture.dll"));
            string Make(string name, string author, string version)
            {
                string path = Path.Combine(root.FullName, name + ".notchplugin");
                File.WriteAllBytes(path, PluginFile.Pack(dll, author, version));
                return path;
            }
            var source = Make("v1", "Example", "1.0.0");
            var next = Make("v2", "Example", "1.1.0");
            var requirements = JsonNode.Parse(File.ReadAllBytes(next))!.AsObject();
            requirements["format"] = 2;
            requirements["minimumHostVersion"] = "2.5.0";
            requirements["capabilities"] = new JsonArray();
            File.WriteAllText(next, requirements.ToJsonString());
            var future = Path.Combine(root.FullName, "future.notchplugin");
            requirements["minimumHostVersion"] = "99.0.0";
            File.WriteAllText(future, requirements.ToJsonString());
            var different = Make("other", "Other", "1.2.0");
            var firstInfo = PluginFile.Read(source).Info;
            var nextInfo = PluginFile.Read(next).Info;
            int checkpoint;
            using (var host = Open(out var model))
            {
                model.Resize(3);
                var personal = Path.GetFullPath("build/windows/plugins/Counter-v1.notchplugin");
                if (File.Exists(personal))
                    check(Refused(() => host.Preview(model, personal)), "cannot replace a compiled personal module");
                var request = host.Preview(model, source);
                check(request.Diagnostic == default && request.DiagnosticText == null,
                    "an uninstalled package has no diagnostic or approval history");
                check(loads == 0 && request.PackageHash == firstInfo.PackageHash && !host.IsPlugin(Id) &&
                    model.Find(Id) == null && !Directory.Exists(Path.Combine(root.FullName, "Plugins")),
                    "packing and review never load the DLL, write settings or create a plugin directory");
                File.Copy(next, source, true);
                host.Install(model, request, page: 2);
                check(host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.0.0") &&
                    disk.Load().Plugins[Id].Diagnostic == new PluginDiagnostic("1.0.0"),
                    "record the first working version only after confirmation");
                check(model.Info(Id).Icon == "\uE916" && disk.Load().Plugins[Id].Descriptor.Icon == "\uE916",
                    "the approved module's declared glyph survives installation");
                check(loads == 1 && host.HasSettings(Id) && model.Find(Id) is { Page: 2, Active: true } &&
                    disk.ReadPlugin(firstInfo).Info == firstInfo, "install reviewed bytes after sender replaces file");
                Make("v1", "Example", "1.0.0");
                check(host.Preview(model, source).Installed && Refused(() => host.Install(model, request)) &&
                    Refused(() => host.Preview(model, different)), "duplicate, stale and changed-author imports");
                var button = (Button)host.CreateView(Id);
                Click(button);
                check(disk.Load().ExtensionData[Id]["count"] == "1", "real DLL view uses the shared SDK and isolated settings");
                string? upgradeMessage = null;
                try { host.Preview(model, future); }
                catch (InvalidDataException error) { upgradeMessage = error.Message; }
                check(upgradeMessage != null && upgradeMessage.Contains("99.0.0") && upgradeMessage.Contains(PluginFile.CurrentHostVersion) &&
                    loads == 1 && host.HasSettings(Id) && disk.Load().Plugins[Id].Info == firstInfo &&
                    disk.Load().ExtensionData[Id]["count"] == "1",
                    "a future host requirement leaves the active version and its data untouched without loading any code");
                foreach (string failure in new[] { "activation", "view" })
                {
                    Environment.SetEnvironmentVariable(Mode, failure);
                    var review = host.Preview(model, next);
                    check(Refused(() => host.Install(model, review)) &&
                        model.Settings.ExtensionData[Id]["count"] == "1" && disk.Load().Plugins[Id].Info == firstInfo &&
                        host.InstalledPlugin(Id)?.Version == "1.0.0" && !File.Exists(Installed(nextInfo)),
                        $"failed {failure} keeps previous version and rolls back staged writes");
                    var diagnostic = host.InstalledPlugin(Id)!;
                    var stage = failure == "activation" ? PluginStage.Load : PluginStage.View;
                    check(diagnostic.Diagnostic == new PluginDiagnostic("1.0.0", stage, PluginRecovery.Kept),
                        $"identify failed {failure} on the retained approval");
                    string line = failure == "activation" ? "加载模块" : "创建界面";
                    check(diagnostic.DiagnosticText == string.Join(Environment.NewLine,
                        "平台  Windows x64", $"NotchBase  {typeof(ExtensionCatalog).Assembly.GetName().Version!.ToString(3)}",
                        "模块标识  org.example.probe", "模块版本  1.0.0", "最近一次正常加载  1.0.0",
                        "失败阶段  " + line, "恢复结果  已保留原版"),
                        "copy only the seven permitted fields without file, author, title, error or content");
                }
                Environment.SetEnvironmentVariable(Mode, null);
                var pending = host.Preview(model, next);
                // A replace denied by an existing Windows handle can report either
                // ERROR_ACCESS_DENIED or a sharing violation. Accept only storage errors here.
                bool busy = false;
                using (File.OpenRead(Path.Combine(root.FullName, "settings.json")))
                {
                    try { host.Install(model, pending); }
                    catch (Exception error) when (error is UnauthorizedAccessException or IOException) { busy = true; }
                }
                check(busy && disk.Load().Plugins[Id].Info == firstInfo &&
                    host.InstalledPlugin(Id)?.Version == "1.0.0", "busy profile blocks publication");
                check(host.InstalledPlugin(Id)?.Diagnostic.Stage == PluginStage.Save,
                    "a failed save has a distinct diagnosis even if the file stays locked");
                Click(button);
                check(disk.Load().ExtensionData[Id]["count"] == "2" && model.Find(Id)?.Page == 2 &&
                    !File.Exists(Installed(nextInfo)), "prior instance still handles input after failed update");
                host.Change(model, Id, false);
                Click(button);
                check(!host.HasSettings(Id) && disk.Load().ExtensionData[Id]["count"] == "2",
                    "disabling retires prior views and settings access");
                checkpoint = loads;
                File.Delete(Installed(firstInfo));
                check(Refused(() => host.Change(model, Id, true)) &&
                    host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.0.0", PluginStage.Read, PluginRecovery.Reimport),
                    "enabling a missing copy requests reimport without loading code");
                host.Install(model, host.Preview(model, source));
                check(host.InstalledPlugin(Id)?.Problem == null &&
                    disk.Load().Plugins[Id].Diagnostic == new PluginDiagnostic("1.0.0"),
                    "repairing a disabled copy clears the reimport request and keeps the last working version");
                check(loads == checkpoint && disk.Load().Plugins[Id].Previous == null &&
                    disk.ReadPlugin(firstInfo).Info == firstInfo && model.Find(Id) is { Page: 2, Enabled: false },
                    "repairing a disabled module keeps it disabled and avoids a self-referencing fallback");
                host.Install(model, host.Preview(model, next), page: 0);
                check(host.InstalledPlugin(Id)?.Diagnostic.LastGood == "1.0.0",
                    "a disabled update cannot mark itself as a successful load");
                check(loads == checkpoint && model.Find(Id) is { Enabled: false, Page: 2 } &&
                    File.Exists(Installed(firstInfo)), "disabled update preserves switch and rollback package without loading code");
            }

            using (var host = Open(out var model))
            {
                host.Configure(Id, dialog => dialog.ShowDialog());
                check(loads == checkpoint && host.CreateView(Id) is TextBlock &&
                    host.InstalledPlugin(Id)?.MinimumHostVersion == "2.5.0" && disk.ReadPlugin(nextInfo).Info == nextInfo,
                    "inactive relaunch preserves the new host requirement without loading the DLL");
                Environment.SetEnvironmentVariable(Mode, "activation");
                File.Delete(Installed(firstInfo));
                check(Refused(() => host.Preview(model, source)), "pending updates still reject downgrades before a failure");
                check(Refused(() => host.Change(model, Id, true)) && disk.Load().Plugins[Id].Info == nextInfo &&
                    model.Find(Id) is { Page: 2, Enabled: false } &&
                    host.InstalledPlugin(Id)?.Diagnostic.Recovery == PluginRecovery.Reimport,
                    "a missing fallback cannot be promoted or reported as restored");
                var differentBytes = Make("repacked", "Example", "1.0.0");
                File.AppendAllText(differentBytes, "\n");
                check(PluginFile.Read(differentBytes).Info.Sha256 == firstInfo.Sha256 &&
                    Refused(() => host.Preview(model, differentBytes)) && Refused(() => host.Preview(model, different)),
                    "recovery requires the exact previous package including its manifest");
                var stale = host.Preview(model, source);
                Environment.SetEnvironmentVariable(Mode, "view");
                check(Refused(() => host.Change(model, Id, true)) && Refused(() => host.Install(model, stale)),
                    "a changed failure record requires another review");
                var original = Path.Combine(root.FullName, "v1 (1).notchplugin");
                File.Copy(source, original);
                checkpoint = loads;
                var restore = host.Preview(model, original);
                check(!restore.Installed && restore.PreviousVersion == "1.1.0" && restore.Version == "1.0.0" &&
                    disk.Load().Plugins[Id].Info == nextInfo && !File.Exists(Installed(firstInfo)),
                    "the original package needs explicit consent before restoring a missing fallback");
                using (File.Open(Path.Combine(root.FullName, "profile.lock"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                    check(Refused(() => host.Install(model, restore)), "busy profile delays recovery");
                host.Install(model, host.Preview(model, original), page: 0);
                var restored = disk.Load();
                check(loads == checkpoint && restored.Plugins[Id].Previous == null &&
                    restored.Plugins[Id].Diagnostic == new PluginDiagnostic("1.0.0", PluginStage.View, PluginRecovery.Restored) &&
                    restored.ExtensionData[Id]["count"] == "2" && disk.ReadPlugin(firstInfo).Info == firstInfo &&
                    model.Find(Id) is { Page: 2, Enabled: false } && !File.Exists(Installed(nextInfo)),
                    "reimport keeps the original disabled with its page, data and a single approved copy");
                Environment.SetEnvironmentVariable(Mode, null);
            }
            using (var host = Open(out var model))
            {
                check(loads == checkpoint && model.Find(Id) is { Page: 2, Enabled: false },
                    "recovery remains disabled on restart");
                host.Change(model, Id, true);
                check(loads == ++checkpoint && host.CreateView(Id) is Button { Content: "2" },
                    "first explicit enable after reimport uses the saved count");
                host.Change(model, Id, false);
                host.Install(model, host.Preview(model, next));
                check(host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.0.0") &&
                    disk.Load().Plugins[Id].Diagnostic == new PluginDiagnostic("1.0.0"),
                    "a pending update keeps the last working version and clears the previous restoration result");
                Environment.SetEnvironmentVariable(Mode, "activation");
                check(Refused(() => host.Change(model, Id, true)) && disk.Load().Plugins[Id].Info == firstInfo &&
                    !File.Exists(Installed(nextInfo)) && model.Find(Id) is { Page: 2, Enabled: false },
                    "first enable failure restores the prior version and its saved placement");
                check(disk.Load().Plugins[Id].Diagnostic == new PluginDiagnostic("1.0.0", PluginStage.Load, PluginRecovery.Restored),
                    "the restored receipt records the failed activation");
                Environment.SetEnvironmentVariable(Mode, null);
            }
            using (var host = Open(out var model))
            {
                host.Change(model, Id, true);
                check(host.InstalledPlugin(Id)?.Problem == "加载模块失败，已恢复原版",
                    "launching the working fallback still explains the failed upgrade");
                check(host.InstalledPlugin(Id)?.Version == "1.0.0" && host.CreateView(Id) is Button { Content: "2" },
                    "restored version remains usable across restart");
                var old = (Button)host.CreateView(Id);
                var update = host.Preview(model, next);
                host.Install(model, update);
                check(host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.1.0"),
                    "a healthy update replaces the previous failure");
                Click(old);
                check(host.CreateView(Id) is Button { Content: "2" } && model.Find(Id) is { Page: 2, Active: true } &&
                    !File.Exists(Installed(firstInfo)) && Refused(() => host.Preview(model, source)),
                    "confirmed update retires old views, preserves data and rejects downgrades");
                checkpoint = loads;
            }
            using (var host = Open(out var model, safe: true))
            {
                check(host.IsPlugin(Id) && !host.HasSettings(Id) && Refused(() => host.Preview(model, source)) &&
                    host.CreateView(Id) is TextBlock && loads == checkpoint, "safe mode leaves active plugins unloaded");
            }
            // A profile last saved in 2.2.2 has no cached icon. Resolve it from
            // the approved package on activation, without re-prompting for consent.
            var legacy = disk.Load();
            legacy.Plugins[Id] = legacy.Plugins[Id] with { Icon = null };
            disk.Save(legacy);
            using (var host = Open(out var reopened))
                check(loads == ++checkpoint && host.CreateView(Id) is Button { Content: "2" } &&
                    reopened.Info(Id).Icon == "\uE916" && host.Preview(reopened, next).Installed,
                    "approved update starts after restart and restores the old receipt's icon");

            File.Copy(source, Installed(nextInfo), true);
            using (var host = Open(out var model))
            {
                check(loads == checkpoint && !host.HasSettings(Id) && host.CreateView(Id) is TextBlock &&
                    notices.Any(m => m.Contains("启动失败")), "changed local bytes never reach the CLR");
                check(host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.1.0", PluginStage.Verify, PluginRecovery.Reimport),
                    "damaged local copies are identified without exposing a path");
                using (var rescue = Open(out _, safe: true))
                    check(rescue.InstalledPlugin(Id)?.Problem == "校验模块失败，请重新导入" && loads == checkpoint,
                        "safe mode reads the last diagnosis without loading a module");
                var repair = host.Preview(model, next);
                check(!repair.Installed && loads == checkpoint, "repair requires another explicit approval");
                Environment.SetEnvironmentVariable(Mode, "activation");
                check(Refused(() => host.Install(model, repair)) &&
                    host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.1.0", PluginStage.Load, PluginRecovery.Reimport),
                    "failed repair of a damaged copy must still request reimport");
                Environment.SetEnvironmentVariable(Mode, null);
                File.Delete(Installed(nextInfo));
                repair = host.Preview(model, next);
                using (File.Open(Path.Combine(root.FullName, "profile.lock"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                    check(Refused(() => host.Install(model, repair)) &&
                        host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.1.0", PluginStage.Save, PluginRecovery.Reimport),
                        "failed save with a missing copy must still request reimport");
                check(!File.Exists(Installed(nextInfo)) && !host.HasSettings(Id) && model.Find(Id) is { Page: 2, Active: true } &&
                    disk.Load().ExtensionData[Id]["count"] == "2", "failed repairs preserve placement and data without starting the module");
                repair = host.Preview(model, next);
                check(!repair.Installed && loads == checkpoint + 2, "only the two explicitly approved repairs ran module code");
                checkpoint = loads;
                host.Install(model, repair);
                check(host.InstalledPlugin(Id)?.Diagnostic == new PluginDiagnostic("1.1.0"),
                    "successful same-version repair clears the error");
                check(loads == ++checkpoint && host.CreateView(Id) is Button { Content: "2" },
                    "repair restores trusted module data");
            }

            var damaged = disk.Load();
            damaged.Plugins[Id] = damaged.Plugins[Id] with { Proof = "invalid" };
            disk.Save(damaged);
            using (var host = Open(out var model))
            {
                check(loads == checkpoint && !host.HasSettings(Id), "settings and package alone do not prove consent");
                host.Install(model, host.Preview(model, next));
                check(loads == ++checkpoint && model.Find(Id)?.Page == 2, "renew consent in this account without moving the module");
            }
            using (var host = Open(out var model, safe: true))
            {
                host.Change(model, Id, false);
                check(Refused(() => host.Change(model, Id, true)), "safe mode can disable but cannot start a module");
                host.Change(model, Id, null);
                var saved = disk.Load();
                check(loads == checkpoint && !host.IsPlugin(Id) && model.Find(Id) == null &&
                    !saved.Plugins.ContainsKey(Id) && !saved.ExtensionData.ContainsKey(Id) &&
                    !File.Exists(Installed(nextInfo)) && File.Exists(next), "safe removal clears trust, code and data while preserving source");
            }
            File.Copy(next, Installed(nextInfo));
            using (var host = Open(out var model))
            {
                check(!host.IsPlugin(Id) && model.Find(Id) == null && loads == checkpoint, "a loose package cannot authorize itself");
                Environment.SetEnvironmentVariable(Mode, "view");
                check(Refused(() => host.Install(model, host.Preview(model, source))) && !host.IsPlugin(Id) &&
                    model.Find(Id) == null && !disk.Load().Plugins.ContainsKey(Id) && !disk.Load().ExtensionData.ContainsKey(Id),
                    "a broken first view leaves no approval, history, staged input or module placement");
            }
        }
        finally
        {
            AppDomain.CurrentDomain.AssemblyLoad -= Loaded;
            Environment.SetEnvironmentVariable(Mode, prior);
            root.Delete(true);
        }
    }
}
