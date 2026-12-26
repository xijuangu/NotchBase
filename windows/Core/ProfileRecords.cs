using System.Text.Json;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

// Keep unaffected modules when one record has the wrong shape. StateStore backs
// up the original before the next save, just as it does for invalid placements.
internal interface IRecoveredRecords { }

internal sealed class ProfileRecords<T> : JsonConverter<Dictionary<string, T>> where T : class
{
    private sealed class Recovered(Dictionary<string, T> valid) : Dictionary<string, T>(valid), IRecoveredRecords;

    public override Dictionary<string, T> Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
    {
        var valid = new Dictionary<string, T>();
        bool repaired = false;
        if (reader.TokenType != JsonTokenType.StartObject) { reader.Skip(); return new Recovered(valid); }
        while (reader.Read() && reader.TokenType != JsonTokenType.EndObject)
        {
            string? id;
            try { id = reader.GetString(); }
            catch (InvalidOperationException) { id = null; } // An unpaired Unicode escape in the property name.
            if (!reader.Read()) throw new JsonException();
            if (id == null || typeof(T) == typeof(PluginReceipt) && (valid.Count >= Workspace.MaxPlugins || !CardFile.ValidId(id)))
            {
                repaired = true;
                reader.Skip();
                continue;
            }
            try
            {
                var value = JsonSerializer.Deserialize<T>(ref reader, options);
                if (value == null || !valid.TryAdd(id, value)) repaired = true;
            }
            catch (JsonException)
            {
                reader.Skip();
                repaired = true;
            }
        }
        return repaired ? new Recovered(valid) : valid;
    }

    public override void Write(Utf8JsonWriter writer, Dictionary<string, T> value, JsonSerializerOptions options) =>
        JsonSerializer.Serialize(writer, value, options);
}
