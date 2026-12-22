using System.Text.Json;
using System.Text.Json.Nodes;

namespace Gas.Protocol;

public abstract record EngineCommand(string Type)
{
    protected virtual void WriteFields(JsonObject json) { }

    public string Encode()
    {
        var json = new JsonObject { ["type"] = Type };
        WriteFields(json);
        return json.ToJsonString(new JsonSerializerOptions { WriteIndented = false });
    }
}

public sealed record RefreshCommand() : EngineCommand("refresh");

public sealed record CopyDiagnosticsCommand() : EngineCommand("copyDiagnostics");

public sealed record MenuOpenedCommand() : EngineCommand("menuOpened");

public sealed record QuitCommand() : EngineCommand("quit");

public sealed record NetworkChangedCommand(bool Connected) : EngineCommand("networkChanged")
{
    protected override void WriteFields(JsonObject json) => json["connected"] = Connected;
}

public sealed record SetProviderEnabledCommand(string Provider, bool Enabled) : EngineCommand("setProviderEnabled")
{
    protected override void WriteFields(JsonObject json)
    {
        json["provider"] = Provider;
        json["enabled"] = Enabled;
    }
}

public sealed record SetSettingCommand(string Key, JsonNode? Value) : EngineCommand("setSetting")
{
    protected override void WriteFields(JsonObject json)
    {
        json["key"] = Key;
        json["value"] = Value?.DeepClone();
    }
}

public sealed record SetupCommand(string? Provider, string Action) : EngineCommand("setup")
{
    public const string Cancel = "cancel";

    protected override void WriteFields(JsonObject json)
    {
        if (Provider is not null) json["provider"] = Provider;
        json["action"] = Action;
    }
}

public sealed record SetupInspectCommand() : EngineCommand("setupInspect");

public sealed record WhatsNewSeenCommand() : EngineCommand("whatsNewSeen");

public sealed record UpdateCommand(string Action) : EngineCommand("update")
{
    public const string Check = "check";
    public const string Install = "install";
    public const string Later = "later";

    protected override void WriteFields(JsonObject json) => json["action"] = Action;
}

public sealed record SignInCommand(string Provider) : EngineCommand("signIn")
{
    protected override void WriteFields(JsonObject json) => json["provider"] = Provider;
}

public sealed record UseResetCommand(string Provider, string Offer) : EngineCommand("useReset")
{
    protected override void WriteFields(JsonObject json)
    {
        json["provider"] = Provider;
        json["confirmed"] = true;
        json["offer"] = Offer;
    }
}

public sealed record ResetsSeenCommand(string Provider) : EngineCommand("resetsSeen")
{
    protected override void WriteFields(JsonObject json) => json["provider"] = Provider;
}
