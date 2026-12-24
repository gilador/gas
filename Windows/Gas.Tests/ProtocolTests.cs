using System.Text.Json.Nodes;
using Gas.Protocol;

namespace Gas.Tests;

public class ProtocolTests
{
    [Fact]
    public void EveryEngineFixtureDecodes()
    {
        var names = Fixtures.Outbound().ToList();
        Assert.Contains("state-healthy.json", names);
        foreach (var name in names)
        {
            var message = MessageDecoder.TryDecode(Fixtures.Read(name));
            Assert.True(message is not null, $"{name} did not decode");
        }
    }

    [Fact]
    public void HelloDecodes()
    {
        var hello = Assert.IsType<HelloMessage>(MessageDecoder.TryDecode(Fixtures.Line("hello.json")));
        Assert.Equal(1, hello.Protocol);
        Assert.Equal("1.0.40", hello.EngineVersion);
        Assert.Equal("windows", hello.Platform);
    }

    [Fact]
    public void NotifyDecodes()
    {
        var notify = Assert.IsType<NotifyMessage>(MessageDecoder.TryDecode(Fixtures.Line("notify.json")));
        Assert.Equal("openai#session#critical", notify.Id);
        Assert.Equal("openai", notify.Provider);
        Assert.Equal("OpenAI · Session (5h) at 91%", notify.Title);
        Assert.Equal("Critical gas limit reached (85%).", notify.Body);
        Assert.Equal("critical", notify.Level);
    }

    [Fact]
    public void DiagnosticsDecodes()
    {
        var diagnostics = Assert.IsType<DiagnosticsMessage>(MessageDecoder.TryDecode(Fixtures.Line("diagnostics.json")));
        Assert.StartsWith("gas 1.0.40 · Windows", diagnostics.Text);
        Assert.Contains("\n== State\n", diagnostics.Text);
    }

    [Fact]
    public void HealthyStateDecodes()
    {
        var state = Assert.IsType<StateMessage>(MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json")));
        Assert.Equal(DateTimeOffset.Parse("2026-12-16T12:00:00Z"), state.GeneratedAt);
        Assert.False(state.Loading);
        Assert.Equal("Updated now · Next refresh in 3 mins", state.FooterText);
        Assert.Equal(["claude", "openai"], state.Providers.Select(p => p.Id));
        Assert.Equal(["claude", "openai", "xai", "gemini"], state.AvailableProviders.Select(p => p.Id));
        Assert.False(state.AvailableProviders[2].Enabled);
        Assert.True(state.AvailableProviders[0].CanDisable);

        var claude = state.Providers[0];
        Assert.Equal("Claude", claude.Name);
        Assert.Equal("ok", claude.Status.Kind);
        Assert.Equal("normal", claude.Status.Tone);
        Assert.Equal("2m ago", claude.AgeText);
        Assert.Equal("in 3 mins", claude.NextRefreshText);
        Assert.Equal("weekly_all", claude.HeadlineLimitId);
        Assert.Equal("weekly_scoped#Opus", claude.ScopedLimitId);
        Assert.Equal(["session", "weekly_all"], claude.Panel.DoubleBarLimitIds);
        Assert.Equal("59%", claude.Panel.PercentText);
        Assert.Null(claude.Alert);

        var opus = claude.Limits[2];
        Assert.Equal("Weekly (Opus)", opus.Label);
        Assert.Equal("purple", opus.Palette);
        Assert.Equal(0.12, opus.PurpleLevel);
        Assert.Equal("88% left", opus.PercentText);
        Assert.Equal("Resets in 5d 21h", opus.ResetText);
        Assert.Equal("Resets on Tuesday at 9am", opus.ResetHint);
        Assert.Equal(DateTimeOffset.Parse("2026-12-22T09:00:00Z"), opus.ResetsAt);

        var session = state.Providers[1].Limits[0];
        Assert.Equal("empty in 1h 55m", session.ForecastText);
        Assert.Equal(0.45999999999999996, session.BarFraction);
        Assert.Equal("h", session.BarLetter);

        Assert.Equal("46", state.Tray.Text);
        Assert.Equal("openai", state.Tray.ProviderId);
        Assert.Equal("gas\nClaude: 59% left\nOpenAI: 46% left", state.Tray.Tooltip);
        Assert.False(state.Refresh.ManualAllowed);
        Assert.Equal("Try again in 60 seconds", state.Refresh.ManualWaitText);
        Assert.Equal(DateTimeOffset.Parse("2026-12-16T12:01:00Z"), state.Refresh.ManualAllowedAt);
        Assert.Equal(0.5, state.Alerts.BlinkPeriod);
        Assert.Equal(10, state.Alerts.Blinks);
        Assert.Equal(65, state.Settings["warningThreshold"].GetInt32());
        Assert.Equal(System.Text.Json.JsonValueKind.Null, state.Settings["desktopPanelOriginX"].ValueKind);
    }

    [Fact]
    public void ProblemsStateDecodes()
    {
        var state = Assert.IsType<StateMessage>(MessageDecoder.TryDecode(Fixtures.Line("state-problems.json")));
        var claude = state.Providers[0];
        Assert.Equal("needsSignIn", claude.Status.Kind);
        Assert.Equal("Not logged in. Run /login in Claude Code.", claude.Status.Message);
        Assert.True(claude.Status.OffersSignIn);
        Assert.Equal("Data from Dec 16, 11:59 AM", claude.DataFromText);
        Assert.Empty(claude.Limits);
        Assert.Equal(["Session (5h)", "Weekly"], claude.PlaceholderLabels);
        Assert.Null(claude.HeadlineLimitId);

        var openai = state.Providers[1];
        Assert.True(openai.LowFuel);
        Assert.Equal("10m", openai.LowFuelText);
        Assert.Equal("critical", openai.Alert!.Badge);
        Assert.Equal("Empty in 10m at this pace", openai.Limits[0].LowFuelHint);

        var xai = state.Providers[2];
        Assert.Equal("rateLimited", xai.Status.Kind);
        Assert.Equal(DateTimeOffset.Parse("2026-12-16T12:25:00Z"), xai.Status.Until);

        Assert.True(state.Refresh.InFlight);
        Assert.Null(state.Refresh.ManualWaitText);
        Assert.True(state.Alerts.Active);
        Assert.True(state.Tray.LowFuel);
        Assert.Equal("warning", state.Tray.Severity);
    }

    [Fact]
    public void UnknownFieldsAreIgnored()
    {
        var json = JsonNode.Parse(Fixtures.Read("state-healthy.json"))!.AsObject();
        json["updatePhase"] = new JsonObject { ["kind"] = "available", ["version"] = "9.9.9" };
        json["privacyNotice"] = new JsonArray(1, 2, 3);
        json["whatsNew"]!["items"]![0]!["accent"] = "blue";
        json["providers"]![0]!["newProviderField"] = "x";
        json["providers"]![0]!["limits"]![0]!["sparkline"] = new JsonArray(0.1, 0.2);
        json["tray"]!["badge"] = true;
        var original = (StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json"))!;

        var extended = Assert.IsType<StateMessage>(MessageDecoder.TryDecode(json.ToJsonString()));

        Assert.Equal(original.Tray, extended.Tray);
        Assert.Equal(original.Providers[0].Limits[0], extended.Providers[0].Limits[0]);
        Assert.Equal(original.FooterText, extended.FooterText);
        Assert.Equal(original.WhatsNew.Items[0], extended.WhatsNew.Items[0]);
    }

    [Fact]
    public void UnknownMessageTypeIsIgnored()
    {
        Assert.Null(MessageDecoder.TryDecode("""{"type":"setupRows","rows":[]}"""));
    }

    [Fact]
    public void MissingOptionalFieldsAreTolerated()
    {
        var state = Assert.IsType<StateMessage>(MessageDecoder.TryDecode("""
            {"type":"state","providers":[{"id":"claude","name":"Claude","limits":[{"id":"session","label":"Session (5h)"}]}]}
            """));
        Assert.Null(state.GeneratedAt);
        Assert.Null(state.FooterText);
        Assert.Equal("–", state.Tray.Text);
        Assert.Equal("ok", state.Providers[0].Status.Kind);
        Assert.Null(state.Providers[0].Alert);
        Assert.Empty(state.Providers[0].PlaceholderLabels);
        var limit = state.Providers[0].Limits[0];
        Assert.Null(limit.ForecastText);
        Assert.Null(limit.ResetText);
        Assert.Null(limit.PurpleLevel);
        Assert.Null(limit.ResetsAt);
        Assert.Empty(state.Settings);
        Assert.False(state.WhatsNew.Unseen);
        Assert.Empty(state.WhatsNew.Items);
        Assert.Equal("idle", state.Update.Phase);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("not json")]
    [InlineData("{\"type\":\"state\",")]
    [InlineData("[1,2]")]
    [InlineData("{\"type\":7}")]
    [InlineData("{\"no\":\"type\"}")]
    [InlineData("{\"type\":\"state\",\"providers\":\"oops\"}")]
    [InlineData("{\"type\":\"hello\",\"protocol\":\"one\"}")]
    public void MalformedLinesDecodeToNothing(string? line)
    {
        Assert.Null(MessageDecoder.TryDecode(line));
    }

    public static TheoryData<string, EngineCommand> Commands => new()
    {
        { "inbound/refresh.json", new RefreshCommand() },
        { "inbound/copyDiagnostics.json", new CopyDiagnosticsCommand() },
        { "inbound/menuOpened.json", new MenuOpenedCommand() },
        { "inbound/quit.json", new QuitCommand() },
        { "inbound/networkChanged.json", new NetworkChangedCommand(true) },
        { "inbound/setProviderEnabled.json", new SetProviderEnabledCommand("openai", false) },
        { "inbound/setSetting.json", new SetSettingCommand("warningThreshold", JsonValue.Create(70)) },
        { "inbound/whatsNewSeen.json", new WhatsNewSeenCommand() },
        { "inbound/update-check.json", new UpdateCommand(UpdateCommand.Check) },
        { "inbound/update-install.json", new UpdateCommand(UpdateCommand.Install) },
        { "inbound/update-later.json", new UpdateCommand(UpdateCommand.Later) },
        { "inbound/useReset.json", new UseResetCommand("openai", "5B0C6C5E-6F0B-4B59-9E43-0C1B7C1F2D3A") },
        { "inbound/resetsSeen.json", new ResetsSeenCommand("openai") },
    };

    [Fact]
    public void AStateWithoutUpdateIsIdle()
    {
        var state = (StateMessage)MessageDecoder.TryDecode("""{"type":"state"}""")!;
        Assert.Equal("idle", state.Update.Phase);
        Assert.False(state.Update.Dot);
        Assert.Null(state.Update.Banner);
        Assert.Null(state.Update.InstallLabel);
        Assert.True(state.Update.CheckEnabled);
    }

    [Fact]
    public void AvailableUpdateDecodes()
    {
        var update = Assert.IsType<StateMessage>(MessageDecoder.TryDecode(Fixtures.Line("state-update-available.json"))).Update;
        Assert.Equal("available", update.Phase);
        Assert.Equal("1.0.41", update.Version);
        Assert.True(update.Dot);
        Assert.Equal("gas 1.0.41 is available", update.Banner!.Text);
        Assert.Equal("normal", update.Banner.Tone);
        Assert.False(update.Banner.Busy);
        Assert.Equal([("later", "Later", "secondary"), ("install", "Update", "primary")], update.Banner.Buttons.Select(b => (b.Id, b.Label, b.Style)));
        Assert.Equal("gas 1.0.41 is available", update.StatusText);
        Assert.Equal("Check for updates", update.CheckLabel);
        Assert.True(update.CheckEnabled);
        Assert.Equal("Update available", update.InstallLabel);
        Assert.Equal("https://github.com/gilador/gas/releases/latest", update.ReleasePageUrl);
    }

    [Theory]
    [InlineData("state-update-check-failed.json", "checkFailed", false, null, true)]
    [InlineData("state-update-downloading.json", "downloading", true, "normal", false)]
    [InlineData("state-update-installing.json", "installing", true, "normal", false)]
    [InlineData("state-update-failed.json", "failed", true, "warning", true)]
    public void EveryUpdatePhaseDecodes(string fixture, string phase, bool dot, string? tone, bool checkEnabled)
    {
        var update = Assert.IsType<StateMessage>(MessageDecoder.TryDecode(Fixtures.Line(fixture))).Update;
        Assert.Equal(phase, update.Phase);
        Assert.Equal(dot, update.Dot);
        Assert.Equal(tone, update.Banner?.Tone);
        Assert.Equal(dot, update.Banner is not null);
        Assert.Equal(checkEnabled, update.CheckEnabled);
        Assert.Null(update.InstallLabel);
        Assert.False(string.IsNullOrEmpty(update.StatusText));
        if (update.Banner is { Busy: true } busy) Assert.Empty(busy.Buttons);
    }

    [Fact]
    public void FailedUpdateOffersTheReleasePageAndTryAgain()
    {
        var banner = ((StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-update-failed.json"))!).Update.Banner!;
        Assert.Equal("Update failed: the checksum does not match", banner.Text);
        Assert.Equal([("openReleasePage", "Open release page", "secondary"), ("install", "Try again", "primary")], banner.Buttons.Select(b => (b.Id, b.Label, b.Style)));
    }

    [Theory]
    [MemberData(nameof(Commands))]
    public void CommandsEncodeLikeTheFixtures(string fixture, EngineCommand command)
    {
        var encoded = command.Encode();
        Assert.DoesNotContain('\n', encoded);
        Assert.True(
            JsonNode.DeepEquals(JsonNode.Parse(Fixtures.Read(fixture)), JsonNode.Parse(encoded)),
            $"{fixture}: {encoded}");
    }

    [Fact]
    public void EveryCommandHasAFixture()
    {
        var fixtures = Fixtures.Inbound().ToHashSet();
        foreach (var row in Commands)
        {
            Assert.Contains(Path.Combine("inbound", Path.GetFileName((string)row[0])), fixtures);
        }
    }

    [Fact]
    public void SetSettingCarriesAnyJsonValue()
    {
        var encoded = JsonNode.Parse(new SetSettingCommand("desktopPanelOriginX", null).Encode())!;
        Assert.True(encoded.AsObject().ContainsKey("value"));
        Assert.Null(encoded["value"]);
        var text = JsonNode.Parse(new SetSettingCommand("usageDisplay", JsonValue.Create("used")).Encode())!;
        Assert.Equal("used", text["value"]!.GetValue<string>());
    }
}
