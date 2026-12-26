using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;

namespace NotchBase.Core;

// Read only PE and CLI metadata. Loading the assembly or running attribute constructors
// belongs to the host after approval, never to the preview or the author's packer.
internal sealed record PluginMetadata(string Id, string Title, string Summary, string Icon)
{
    internal string TypeName { get; init; } = "";
    internal (PluginCapabilities Known, bool Complete) Capabilities { get; init; }
    internal bool NeedsIndicatorSdk { get; init; }
    internal bool NeedsHost2100 { get; init; }
    private static readonly string[] AddedIn2100 =
    [
        "IExtendedModuleActions", "ICompactViewProvider", "CompactPriority", "IModuleActivity",
        "IModuleWithPendingWork", "SystemNotificationAttribute", "ISystemNotificationHost", "IModuleInteraction",
        "IDraftSettingsModule", "IModuleSettingsDraft", "IModuleListStorage", "ModuleCardUI", "ModuleSettingsUI"
    ];
    internal bool NeedsHost290 { get; init; }
    private const string Invalid = "请选择只包含一个公开 NotchBase 模块的 Windows x64 或 Any CPU DLL。";

    public static PluginMetadata Read(byte[] dll, bool inspectCapabilities = false)
    {
        try
        {
            using var pe = new PEReader(new MemoryStream(dll, writable: false));
            var headers = pe.PEHeaders;
            if ((headers.CoffHeader.Characteristics & Characteristics.Dll) == 0 ||
                headers.CoffHeader.Machine is not (Machine.Amd64 or Machine.I386) ||
                headers.CorHeader is not { } cor || (cor.Flags & (CorFlags.ILOnly | CorFlags.Requires32Bit)) != CorFlags.ILOnly ||
                !pe.HasMetadata) throw new InvalidDataException(Invalid);
            var data = pe.GetMetadataReader();
            if (!data.IsAssembly || data.AssemblyFiles.Count > 0) throw new InvalidDataException(Invalid);
            PluginMetadata? module = null;
            foreach (var handle in data.TypeDefinitions)
            {
                var type = data.GetTypeDefinition(handle);
                foreach (var attribute in type.GetCustomAttributes())
                {
                    var declaration = data.GetCustomAttribute(attribute);
                    if (declaration.Constructor.Kind != HandleKind.MemberReference) continue;
                    var constructor = data.GetMemberReference((MemberReferenceHandle)declaration.Constructor);
                    if (!IsSdkType(data, constructor.Parent, "NotchModuleAttribute")) continue;
                    if (module != null || !IsModule(data, type)) throw new InvalidDataException(Invalid);
                    var blob = data.GetBlobReader(declaration.Value);
                    if (blob.ReadUInt16() != 1) throw new InvalidDataException(Invalid);
                    var id = blob.ReadSerializedString();
                    var title = blob.ReadSerializedString();
                    if (id == null || title == null) throw new InvalidDataException(Invalid);
                    string summary = "";
                    string? icon = null;
                    var count = blob.ReadUInt16();
                    for (int i = 0; i < count; ++i)
                    {
                        // The SDK defines two optional string properties, Icon and Summary.
                        if (blob.ReadByte() != 0x54 || blob.ReadByte() != 0x0e) throw new InvalidDataException(Invalid);
                        var name = blob.ReadSerializedString();
                        var value = blob.ReadSerializedString();
                        if (name == "Summary") summary = value ?? "";
                        else if (name == "Icon") icon = value;
                        else throw new InvalidDataException(Invalid);
                    }
                    if (blob.RemainingBytes != 0) throw new InvalidDataException(Invalid);
                    var ns = data.GetString(type.Namespace);
                    var typeName = data.GetString(type.Name);
                    module = new(id, title, summary, PluginFile.DisplayIcon(icon))
                    {
                        TypeName = ns.Length == 0 ? typeName : ns + "." + typeName,
                        Capabilities = inspectCapabilities ? ReadCapabilities(data, handle) : default
                    };
                }
            }
            if (module == null) throw new InvalidDataException(Invalid);
            return module with
            {
                NeedsIndicatorSdk = ReferencesIndicator(data),
                NeedsHost2100 = data.TypeReferences.Any(type => AddedIn2100.Any(name => IsSdkType(data, type, name))),
                NeedsHost290 = data.TypeReferences.Any(type => IsSdkType(data, type, "ICompactNoticeDelivery") ||
                    IsSdkType(data, type, "NoticeKind") || IsSdkType(data, type, "IModuleSettingsHost"))
            };
        }
        catch (Exception e) when (e is BadImageFormatException or IOException or InvalidOperationException or
            ArgumentException or IndexOutOfRangeException or OverflowException or NotSupportedException)
        {
            throw new InvalidDataException(Invalid, e);
        }
    }

    // Follow only the entry point's ancestry. A helper class or a cast to an SDK
    // interface elsewhere in the DLL does not make it a capability of the module.
    private static (PluginCapabilities Known, bool Complete) ReadCapabilities(MetadataReader data, TypeDefinitionHandle entry)
    {
        var flags = PluginCapabilities.None;
        bool complete = true;
        var pending = new Stack<EntityHandle>();
        var seen = new HashSet<EntityHandle>();
        pending.Push(entry);
        while (pending.TryPop(out var contract))
        {
            if (contract.IsNil || !seen.Add(contract)) continue;
            if (contract.Kind == HandleKind.TypeDefinition)
            {
                var type = data.GetTypeDefinition((TypeDefinitionHandle)contract);
                pending.Push(type.BaseType);
                foreach (var handle in type.GetInterfaceImplementations())
                    pending.Push(data.GetInterfaceImplementation(handle).Interface);
                continue;
            }
            if (contract.Kind == HandleKind.TypeSpecification)
            {
                // A constructed Base<T> inherits interfaces from Base, not from T.
                var signature = data.GetBlobReader(data.GetTypeSpecification((TypeSpecificationHandle)contract).Signature);
                if (signature.ReadSignatureTypeCode() == SignatureTypeCode.GenericTypeInstance &&
                    signature.ReadSignatureTypeCode() == SignatureTypeCode.TypeHandle)
                    pending.Push(signature.ReadTypeHandle());
                else complete = false;
                continue;
            }
            var reference = data.GetTypeReference((TypeReferenceHandle)contract);
            var scope = reference.ResolutionScope;
            if (scope.Kind != HandleKind.AssemblyReference) { complete = false; continue; }
            var assembly = data.GetAssemblyReference((AssemblyReferenceHandle)scope);
            var name = data.GetString(assembly.Name);
            if (name != "NotchBase.SDK")
            {
                // Never load dependencies. Only known framework references can be
                // discounted. An external base may provide additional capabilities.
                if (assembly.PublicKeyOrToken.IsNil || name is not ("mscorlib" or "netstandard" or "System" or
                    "System.Runtime" or "System.ObjectModel" or "WindowsBase" or "PresentationCore" or "PresentationFramework"))
                    complete = false;
                continue;
            }
            if (!data.StringComparer.Equals(reference.Namespace, "NotchBase.SDK")) continue;
            flags |= data.GetString(reference.Name) switch
            {
                "IModuleActionProvider" or "IExtendedModuleActions" => PluginCapabilities.Actions,
                "IFileDropReceiver" => PluginCapabilities.FileDrop,
                "ITextDropReceiver" => PluginCapabilities.TextDrop,
                "ICompactNoticeProvider" => PluginCapabilities.CompactNotices,
                "IModuleLayoutProvider" => PluginCapabilities.ModuleLayout,
                _ => PluginCapabilities.None
            };
        }
        return (flags, complete);
    }

    private static bool IsModule(MetadataReader data, TypeDefinition type) =>
        (type.Attributes & (TypeAttributes.VisibilityMask | TypeAttributes.Abstract)) == TypeAttributes.Public &&
        type.GetGenericParameters().Count == 0 && type.GetInterfaceImplementations().Any(handle =>
        {
            var contract = data.GetInterfaceImplementation(handle).Interface;
            return IsSdkType(data, contract, "INotchModule") || IsSdkType(data, contract, "IConfigurableModule");
        }) && type.GetMethods().Any(handle =>
        {
            var method = data.GetMethodDefinition(handle);
            if (!data.StringComparer.Equals(method.Name, ".ctor") ||
                (method.Attributes & MethodAttributes.MemberAccessMask) != MethodAttributes.Public) return false;
            var signature = data.GetBlobReader(method.Signature);
            return signature.ReadSignatureHeader().IsInstance && signature.ReadCompressedInteger() == 0;
        });

    // Pattern-matching an optional context still references its interface in the DLL.
    // Check the public API references without loading the module or executing an initializer.
    private static bool ReferencesIndicator(MetadataReader data) =>
        data.TypeReferences.Any(type => IsSdkType(data, type, "ICompactIndicatorHost") ||
            IsSdkType(data, type, "CompactIndicator") || IsSdkType(data, type, "CompactWidth") ||
            IsSdkType(data, type, "CompactAlignment") || IsSdkType(data, type, "IndicatorMeasurement")) ||
        data.MemberReferences.Any(handle =>
        {
            var member = data.GetMemberReference(handle);
            return IsSdkType(data, member.Parent, "ModuleSpace") &&
                (data.StringComparer.Equals(member.Name, "get_NaturalSize") ||
                 data.StringComparer.Equals(member.Name, "set_NaturalSize"));
        });

    private static bool IsSdkType(MetadataReader data, EntityHandle handle, string name)
    {
        if (handle.Kind != HandleKind.TypeReference) return false;
        var type = data.GetTypeReference((TypeReferenceHandle)handle);
        return data.StringComparer.Equals(type.Name, name) && data.StringComparer.Equals(type.Namespace, "NotchBase.SDK") &&
            type.ResolutionScope.Kind == HandleKind.AssemblyReference && data.StringComparer.Equals(
                data.GetAssemblyReference((AssemblyReferenceHandle)type.ResolutionScope).Name, "NotchBase.SDK");
    }
}
