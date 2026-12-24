using System.Text.Json.Nodes;
using Gas.Core;
using Gas.Protocol;

namespace Gas.Tests;

public class SetupTests
{
    private static StateMessage Fixture(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static StateMessage State(int? openRequest = 0, FirstRunState? firstRun = null) => new()
    {
        Setup = openRequest is { } count ? new SetupState { OpenRequest = count } : null,
        FirstRun = firstRun,
    };

    [Fact]
    public void SetupStateDecodes()
    {
        var state = Fixture("state-setup.json");
        var setup = state.Setup!;
        Assert.Equal("Set up providers", setup.Title);
        Assert.Equal("Connect the tools gas uses to read your usage.", setup.Subtitle);
        Assert.Equal("Done", setup.DoneLabel);
        Assert.False(setup.Busy);
        Assert.True(setup.NeedsAttention);
        Assert.Equal(1, setup.OpenRequest);
        Assert.Equal(["claude", "openai", "xai", "gemini"], setup.Rows.Select(row => row.Provider));

        var claude = setup.Rows[0];
        Assert.Equal("installFailed", claude.Kind);
        Assert.Equal("Claude", claude.Title);
        Assert.Equal("Install failed: the installer stopped with an error", claude.StatusText);
        Assert.Equal("normal", claude.Tone);
        Assert.True(claude.NeedsAttention);
        Assert.Equal("https://code.claude.com/docs/en/setup", claude.InstallPageUrl);
        Assert.Equal(["tryAgain", "openInstallPage", "dontUse"], claude.Buttons.Select(button => button.Id));
        Assert.Equal(["primary", "primary", "link"], claude.Buttons.Select(button => button.Style));
        Assert.Equal("Open install page", claude.Buttons[1].Label);

        var openai = setup.Rows[1];
        Assert.Null(openai.InstallPageUrl);
        Assert.Equal("Sign in", openai.Buttons[0].Label);

        var xai = setup.Rows[2];
        Assert.Equal("cliMissing", xai.Kind);
        Assert.False(xai.NeedsAttention);
        Assert.Equal(["setUp"], xai.Buttons.Select(button => button.Id));

        var gemini = setup.Rows[3];
        Assert.Equal("cliMissing", gemini.Kind);
        Assert.False(gemini.NeedsAttention);
        Assert.Equal(["setUp"], gemini.Buttons.Select(button => button.Id));

        Assert.True(state.FirstRun!.Ready);
        Assert.True(state.FirstRun.OpenSetup);
        Assert.False(state.Settings[SettingKeys.SetupShown].GetBoolean());
    }

    [Fact]
    public void GrokSetupRowDecodes()
    {
        var setup = Fixture("state-grok.json").Setup!;
        Assert.Equal(["claude", "openai", "xai", "gemini"], setup.Rows.Select(row => row.Provider));
        var xai = setup.Rows[2];
        Assert.Equal("cliMissing", xai.Kind);
        Assert.Equal("xAI", xai.Title);
        Assert.Equal("Grok CLI is not installed. Set up downloads xAI's official installer and opens the sign-in page.", xai.StatusText);
        Assert.Equal(["setUp", "dontUse"], xai.Buttons.Select(button => button.Id));
        Assert.DoesNotContain("Terminal", xai.StatusText);
        Assert.IsType<SetupButtonAction.Send>(SetupButtons.For(xai, "setUp"));
    }

    [Fact]
    public void GeminiSetupRowDecodes()
    {
        var gemini = Fixture("state-gemini.json").Setup!.Rows.Single(row => row.Provider == "gemini");
        Assert.Equal("cliMissing", gemini.Kind);
        Assert.Equal("Gemini", gemini.Title);
        Assert.Equal("Antigravity CLI is not installed. Set up downloads Google's official installer and opens the sign-in page.", gemini.StatusText);
        Assert.Equal(["setUp", "dontUse"], gemini.Buttons.Select(button => button.Id));
        Assert.IsType<SetupButtonAction.Send>(SetupButtons.For(gemini, "setUp"));
    }

    [Fact]
    public void AFailedAntigravityInstallOffersGooglesDownloadPage()
    {
        var row = new SetupRow { Provider = "gemini", InstallPageUrl = "https://antigravity.google/download" };
        var page = Assert.IsType<SetupButtonAction.OpenPage>(SetupButtons.For(row, "openInstallPage"));
        Assert.Equal("https://antigravity.google/download", page.Url);
    }

    [Fact]
    public void BusySetupStateDecodes()
    {
        var state = Fixture("state-setup-busy.json");
        var setup = state.Setup!;
        Assert.True(setup.Busy);
        Assert.Equal(0, setup.OpenRequest);
        Assert.Null(state.FirstRun);
        var claude = setup.Rows[0];
        Assert.Equal("ready", claude.Tone);
        Assert.Equal("Claude — ready", claude.Title);
        Assert.Empty(claude.Buttons);
        var openai = setup.Rows[1];
        Assert.True(openai.Busy);
        Assert.Equal("installing", openai.Kind);
        Assert.Equal("Installing…", openai.StatusText);
        var xai = setup.Rows[2];
        Assert.Equal("muted", xai.Tone);
        Assert.Equal(["use"], xai.Buttons.Select(button => button.Id));
        Assert.Equal("turnedOff", setup.Rows[3].Kind);
    }

    [Fact]
    public void OldStatesWithoutSetupStillDecode()
    {
        var state = Fixture("state-healthy.json");
        Assert.Null(state.Setup);
        Assert.Null(state.FirstRun);
        var bare = Assert.IsType<StateMessage>(MessageDecoder.TryDecode("""
            {"type":"state","setup":{"rows":[{"provider":"claude","buttons":[{"id":"setUp"}],"future":1}],"extra":true},"firstRun":{}}
            """));
        Assert.Equal("", bare.Setup!.Title);
        Assert.Equal(0, bare.Setup.OpenRequest);
        Assert.Equal("normal", bare.Setup.Rows[0].Tone);
        Assert.Equal("primary", bare.Setup.Rows[0].Buttons[0].Style);
        Assert.False(bare.FirstRun!.Ready);
    }

    public static TheoryData<string, EngineCommand> Commands => new()
    {
        { "inbound/setup.json", new SetupCommand("claude", "setUp") },
        { "inbound/setup-cancel.json", new SetupCommand(null, SetupCommand.Cancel) },
        { "inbound/setupInspect.json", new SetupInspectCommand() },
        { "inbound/signIn.json", new SignInCommand("openai") },
        { "inbound/setSetting-setupShown.json", new SetSettingCommand(SettingKeys.SetupShown, JsonValue.Create(true)) },
    };

    [Theory]
    [MemberData(nameof(Commands))]
    public void CommandsEncodeLikeTheFixtures(string fixture, EngineCommand command)
    {
        var encoded = command.Encode();
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(Fixtures.Read(fixture)), JsonNode.Parse(encoded)), $"{fixture}: {encoded}");
    }

    [Fact]
    public void FirstRunAbsentDoesNothing()
    {
        var triggers = new SetupTriggers();
        Assert.Equal(SetupTrigger.None, triggers.Accept(State()));
        Assert.Equal(SetupTrigger.None, triggers.Accept(State(firstRun: null)));
    }

    [Fact]
    public void FirstRunNotReadyWaits()
    {
        var triggers = new SetupTriggers();
        Assert.Equal(SetupTrigger.None, triggers.Accept(State(firstRun: new FirstRunState { Ready = false, OpenSetup = true })));
        Assert.Equal(new SetupTrigger(true, true), triggers.Accept(State(firstRun: new FirstRunState { Ready = true, OpenSetup = true })));
    }

    [Fact]
    public void FirstRunReadyWithSetupOpensItAndMarksOnce()
    {
        var triggers = new SetupTriggers();
        var firstRun = new FirstRunState { Ready = true, OpenSetup = true };
        Assert.Equal(new SetupTrigger(true, true), triggers.Accept(State(firstRun: firstRun)));
        Assert.Equal(SetupTrigger.None, triggers.Accept(State(firstRun: firstRun)));
        Assert.Equal(SetupTrigger.None, triggers.Accept(State()));
    }

    [Fact]
    public void FirstRunReadyWithoutSetupOnlyMarksOnce()
    {
        var triggers = new SetupTriggers();
        var firstRun = new FirstRunState { Ready = true, OpenSetup = false };
        Assert.Equal(new SetupTrigger(false, true), triggers.Accept(State(firstRun: firstRun)));
        Assert.Equal(SetupTrigger.None, triggers.Accept(State(firstRun: firstRun)));
    }

    [Fact]
    public void FirstStateDoesNotOpenForAnOldOpenRequest()
    {
        var triggers = new SetupTriggers();
        Assert.False(triggers.Accept(State(openRequest: 3)).OpenSetup);
        Assert.False(triggers.Accept(State(openRequest: 3)).OpenSetup);
    }

    [Fact]
    public void GrowingOpenRequestOpensSetup()
    {
        var triggers = new SetupTriggers();
        triggers.Accept(State(openRequest: 0));
        Assert.True(triggers.Accept(State(openRequest: 1)).OpenSetup);
        Assert.False(triggers.Accept(State(openRequest: 1)).OpenSetup);
        Assert.True(triggers.Accept(State(openRequest: 3)).OpenSetup);
    }

    [Fact]
    public void OpenRequestSurvivesStatesWithoutSetupAndEngineRestarts()
    {
        var triggers = new SetupTriggers();
        triggers.Accept(State(openRequest: 2));
        Assert.False(triggers.Accept(State(openRequest: null)).OpenSetup);
        Assert.True(triggers.Accept(State(openRequest: 3)).OpenSetup);
        Assert.False(triggers.Accept(State(openRequest: 0)).OpenSetup);
        Assert.True(triggers.Accept(State(openRequest: 1)).OpenSetup);
    }

    [Fact]
    public void FirstRunFixtureOpensSetupAndMarks()
    {
        Assert.Equal(new SetupTrigger(true, true), new SetupTriggers().Accept(Fixture("state-setup.json")));
    }

    [Theory]
    [InlineData("setUp")]
    [InlineData("tryAgain")]
    [InlineData("use")]
    [InlineData("dontUse")]
    public void EngineButtonsSendSetup(string id)
    {
        var action = Assert.IsType<SetupButtonAction.Send>(SetupButtons.For(new SetupRow { Provider = "openai" }, id));
        Assert.Equal(new SetupCommand("openai", id), action.Command);
    }

    [Theory]
    [InlineData("cancel")]
    [InlineData("install")]
    [InlineData("")]
    [InlineData("SetUp")]
    public void UnknownButtonsAreIgnored(string id)
    {
        Assert.IsType<SetupButtonAction.Ignore>(SetupButtons.For(new SetupRow { Provider = "openai", InstallPageUrl = "https://code.claude.com/" }, id));
    }

    [Fact]
    public void ButtonsWithoutAProviderAreIgnored()
    {
        Assert.IsType<SetupButtonAction.Ignore>(SetupButtons.For(new SetupRow(), "setUp"));
    }

    [Fact]
    public void InstallPageButtonOpensTheAllowedPage()
    {
        var row = Fixture("state-setup.json").Setup!.Rows[0];
        var page = Assert.IsType<SetupButtonAction.OpenPage>(SetupButtons.For(row, "openInstallPage"));
        Assert.Equal("https://code.claude.com/docs/en/setup", page.Url);
        Assert.IsType<SetupButtonAction.Ignore>(SetupButtons.For(row with { InstallPageUrl = "https://evil.example/" }, "openInstallPage"));
        Assert.IsType<SetupButtonAction.Ignore>(SetupButtons.For(row with { InstallPageUrl = null }, "openInstallPage"));
    }

    [Theory]
    [InlineData("https://code.claude.com/docs/en/setup")]
    [InlineData("https://CODE.claude.com/docs/en/setup")]
    [InlineData("https://code.claude.com")]
    [InlineData("https://github.com/openai/codex")]
    [InlineData("https://github.com/openai/codex/blob/main/README.md")]
    [InlineData("https://x.ai/cli")]
    [InlineData("https://antigravity.google/download")]
    public void AllowedInstallPages(string url)
    {
        Assert.NotNull(InstallPages.Allowed(url));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("not a url")]
    [InlineData("code.claude.com/docs")]
    [InlineData("/docs/en/setup")]
    [InlineData("http://code.claude.com/docs/en/setup")]
    [InlineData("ftp://code.claude.com/")]
    [InlineData("file:///C:/Windows/System32/calc.exe")]
    [InlineData("javascript:alert(1)")]
    [InlineData("https://claude.ai.evil.example/")]
    [InlineData("https://code.claude.com.evil.example/docs")]
    [InlineData("https://evilcode.claude.com/")]
    [InlineData("https://notcode.claude.com/")]
    [InlineData("https://evil.example/code.claude.com")]
    [InlineData("https://code.claude.com@evil.example/")]
    [InlineData("https://user:pass@code.claude.com/docs")]
    [InlineData("https://evil.example\\@code.claude.com/")]
    [InlineData("https://code.claude.com:8443/docs")]
    [InlineData("https://github.com/evil/codex")]
    [InlineData("https://github.com/openai/codex-evil")]
    [InlineData("https://github.com/")]
    [InlineData("https://x.ai/other")]
    [InlineData("https://github.com/google-gemini/gemini-cli")]
    [InlineData("https://antigravity.google/")]
    [InlineData("https://antigravity.google/download-evil")]
    [InlineData("https://antigravity.google.evil.example/download")]
    [InlineData("https://code.claude.com/docs en/setup")]
    [InlineData("https://code.claude.com/\ndocs")]
    [InlineData("https://xn--cde-0na.claude.com/")]
    public void RejectedInstallPages(string? url)
    {
        Assert.Null(InstallPages.Allowed(url));
    }

    [Fact]
    public void CloseCancelsOnlyWhileSomethingIsBusy()
    {
        Assert.False(SetupButtons.CancelOnClose(null));
        Assert.False(SetupButtons.CancelOnClose(Fixture("state-setup.json").Setup));
        Assert.True(SetupButtons.CancelOnClose(Fixture("state-setup-busy.json").Setup));
        Assert.True(SetupButtons.CancelOnClose(new SetupState { Busy = true }));
        Assert.True(SetupButtons.CancelOnClose(new SetupState { Rows = [new SetupRow { Busy = true }] }));
    }
}
