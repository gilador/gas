using System.Text.Json;

namespace Gas.Protocol;

public static class MessageDecoder
{
    internal static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web)
    {
        PropertyNameCaseInsensitive = false,
        NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.AllowReadingFromString,
    };

    public static EngineMessage? TryDecode(string? line)
    {
        if (string.IsNullOrWhiteSpace(line)) return null;
        try
        {
            using var document = JsonDocument.Parse(line);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return null;
            if (!root.TryGetProperty("type", out var type) || type.ValueKind != JsonValueKind.String) return null;
            return type.GetString() switch
            {
                "hello" => root.Deserialize<HelloMessage>(Options),
                "state" => root.Deserialize<StateMessage>(Options),
                "notify" => root.Deserialize<NotifyMessage>(Options),
                "diagnostics" => root.Deserialize<DiagnosticsMessage>(Options),
                _ => null,
            };
        }
        catch (JsonException)
        {
            return null;
        }
        catch (NotSupportedException)
        {
            return null;
        }
        catch (InvalidOperationException)
        {
            return null;
        }
    }
}
