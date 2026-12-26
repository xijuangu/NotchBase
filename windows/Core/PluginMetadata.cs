using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;

namespace NotchBase.Core;

// Read only PE and CLI metadata. Loading the assembly or running attribute constructors
// belongs to the host after approval, never to the preview or the author's packer.
internal sealed record PluginMetadata(string Id, string Title, string Summary, string Icon)
{
    internal string TypeName { get; init; } = "";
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

    public static PluginMetadata Read(byte[] dll)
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
                        TypeName = ns.Length == 0 ? typeName : ns + "." + typeName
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
