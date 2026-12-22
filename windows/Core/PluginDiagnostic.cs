using System.Text.Json;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

// Local receipt data. Persist stable codes and a version, never exception text.
public enum PluginStage { None = 0, Read = 1, Verify = 2, Load = 3, View = 4, Save = 5 }
public enum PluginRecovery { None = 0, Kept = 1, Restored = 2, Paused = 3, Reimport = 4, Retry = 5 }
public readonly record struct PluginDiagnostic(string? LastGood, PluginStage Stage = default,
    PluginRecovery Recovery = default)
{
    public PluginDiagnostic OnLoad(string version) =>
        LastGood == version && Recovery is PluginRecovery.Kept or PluginRecovery.Restored ? this : new(version);
}

// A malformed optional diagnostic must not invalidate an otherwise valid approval.
internal sealed class DiagnosticValue : JsonConverter<PluginDiagnostic>
{
    public override PluginDiagnostic Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        try
        {
            var value = doc.RootElement.Deserialize<PluginDiagnostic>(options);
            if (!PluginFile.ValidVersion(value.LastGood)) value = value with { LastGood = null };
            return value.Stage != PluginStage.None && value.Recovery != PluginRecovery.None &&
                Enum.IsDefined(value.Stage) && Enum.IsDefined(value.Recovery) ? value : new(value.LastGood);
        }
        catch (JsonException) { return default; }
    }

    public override void Write(Utf8JsonWriter writer, PluginDiagnostic value, JsonSerializerOptions options) =>
        JsonSerializer.Serialize(writer, value, options);
}
