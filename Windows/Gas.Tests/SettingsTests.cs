using Gas.Core;
using Gas.Protocol;
using Gas.Settings;

namespace Gas.Tests;

public class SettingsTests
{
    private sealed class Harness
    {
        public DateTimeOffset Now = DateTimeOffset.Parse("2026-12-16T12:00:00Z");
        public readonly List<EngineCommand> Sent = new();
        public readonly List<(DateTimeOffset Due, Action Action)> Scheduled = new();

        public Harness()
        {
            Model = new SettingsModel(Sent.Add, () => Now, (delay, action) => Scheduled.Add((Now + delay, action)));
        }

        public SettingsModel Model { get; }

        public void Advance(TimeSpan by)
        {
            Now += by;
            foreach (var due in Scheduled.Where(entry => entry.Due <= Now).ToList())
            {
                Scheduled.Remove(due);
                due.Action();
            }
        }

        public IEnumerable<string> Lines => Sent.Select(command => command.Encode());
    }

    private static StateMessage State(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    [Fact]
    public void TogglesSendTypedSettings()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-healthy.json"));
        harness.Model.SetBool(SettingKeys.ShowTimeToEmpty, false);
        harness.Model.SetShowRemaining(false);
        harness.Model.SetProviderEnabled("openai", false);
        Assert.Equal(
        [
            """{"type":"setSetting","key":"showTimeToEmpty","value":false}""",
            """{"type":"setSetting","key":"usageDisplay","value":"used"}""",
            """{"type":"setProviderEnabled","provider":"openai","enabled":false}""",
        ], harness.Lines);
    }

    [Fact]
    public void DoubleBarsIsOffLimitsWhileMinimizedAndKeepsItsValue()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-healthy.json"));
        Assert.True(harness.Model.DoubleBarsEnabled);
        harness.Model.SetBool(SettingKeys.PanelExtended, true);
        harness.Model.SetBool(SettingKeys.PanelMinimized, true);
        Assert.False(harness.Model.DoubleBarsEnabled);
        Assert.True(harness.Model.Bool(SettingKeys.PanelExtended, false));
        Assert.Equal("""{"type":"setSetting","key":"panelMinimized","value":true}""", harness.Lines.Last());
    }

    [Fact]
    public void SlidersSendSnappedNumbers()
    {
        var harness = new Harness();
        harness.Model.Warning.Update(70.4);
        harness.Advance(TimeSpan.FromSeconds(1));
        harness.Model.Transparency.Update(0.33);
        harness.Advance(TimeSpan.FromSeconds(1));
        harness.Model.Critical.Complete(250);
        Assert.Equal(
        [
            """{"type":"setSetting","key":"warningThreshold","value":70}""",
            """{"type":"setSetting","key":"panelTransparency","value":0.35}""",
            """{"type":"setSetting","key":"criticalThreshold","value":100}""",
        ], harness.Lines);
    }

    [Fact]
    public void DraggingIsCoalescedToTenASecond()
    {
        var harness = new Harness();
        var slider = harness.Model.Warning;
        slider.Update(20);
        for (var i = 1; i <= 9; i++)
        {
            harness.Advance(TimeSpan.FromMilliseconds(10));
            slider.Update(20 + i);
        }
        Assert.Single(harness.Sent);
        harness.Advance(TimeSpan.FromMilliseconds(10));
        Assert.Equal(2, harness.Sent.Count);
        Assert.EndsWith("\"value\":29}", harness.Sent[1].Encode());
    }

    [Fact]
    public void TheFinalValueIsAlwaysSent()
    {
        var harness = new Harness();
        var slider = harness.Model.Critical;
        slider.Update(80);
        harness.Advance(TimeSpan.FromMilliseconds(20));
        slider.Update(81);
        slider.Complete(81);
        Assert.Equal(2, harness.Sent.Count);
        harness.Advance(TimeSpan.FromSeconds(1));
        Assert.Equal(2, harness.Sent.Count);
        slider.Complete(81);
        Assert.Equal(3, harness.Sent.Count);
        Assert.All(harness.Sent.Skip(1), command => Assert.EndsWith("\"value\":81}", command.Encode()));
    }

    [Fact]
    public void DragUpdatesWithTheSameValueAreNotResent()
    {
        var harness = new Harness();
        harness.Model.Warning.Update(70.1);
        harness.Advance(TimeSpan.FromSeconds(1));
        harness.Model.Warning.Update(69.9);
        Assert.Single(harness.Sent);
    }

    [Fact]
    public void AChangeShowsUntilTheEngineAnswers()
    {
        var harness = new Harness();
        var state = State("state-healthy.json");
        harness.Model.Accept(state);
        Assert.True(harness.Model.Bool(SettingKeys.ShowTimeToEmpty, false));
        harness.Model.SetBool(SettingKeys.ShowTimeToEmpty, false);
        Assert.False(harness.Model.Bool(SettingKeys.ShowTimeToEmpty, true));
        harness.Model.Accept(state);
        Assert.True(harness.Model.Bool(SettingKeys.ShowTimeToEmpty, false));
    }

    [Fact]
    public void ARefusedProviderChangeSpringsBack()
    {
        var harness = new Harness();
        var state = State("state-healthy.json");
        harness.Model.Accept(state);
        harness.Model.SetProviderEnabled("openai", false);
        Assert.False(harness.Model.Providers.Single(provider => provider.Id == "openai").Enabled);
        harness.Model.Accept(state);
        Assert.True(harness.Model.Providers.Single(provider => provider.Id == "openai").Enabled);
    }

    [Fact]
    public void AChangeWithNoAnswerSpringsBackAfterTheWait()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-healthy.json"));
        harness.Model.SetProviderEnabled("claude", false);
        harness.Now += TimeSpan.FromSeconds(1);
        harness.Model.ExpirePending();
        Assert.False(harness.Model.Providers.Single(provider => provider.Id == "claude").Enabled);
        harness.Now += SettingsModel.EchoWait;
        harness.Model.ExpirePending();
        Assert.True(harness.Model.Providers.Single(provider => provider.Id == "claude").Enabled);
    }

    [Fact]
    public void ProvidersComeFromTheEngine()
    {
        var harness = new Harness();
        var state = State("state-healthy.json") with
        {
            AvailableProviders =
            [
                new AvailableProvider { Id = "claude", Name = "Claude", Enabled = true, CanDisable = false },
                new AvailableProvider { Id = "openai", Name = "OpenAI", Enabled = false, CanDisable = true },
            ],
        };
        harness.Model.Accept(state);
        Assert.Equal(
        [
            new ProviderToggle("claude", "Claude", true, false),
            new ProviderToggle("openai", "OpenAI", false, true),
        ], harness.Model.Providers);
    }

    [Fact]
    public void GrokIsListedOffWithItsHelpText()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-healthy.json"));
        var providers = harness.Model.Providers;
        Assert.Equal(["claude", "openai", "xai", "gemini"], providers.Select(provider => provider.Id));
        var xai = providers[2];
        Assert.Equal("xAI (Grok)", xai.Name);
        Assert.False(xai.Enabled);
        Assert.True(xai.CanDisable);
        Assert.Equal(@"Reads the Grok CLI's sign-in from %USERPROFILE%\.grok\auth.json to show your Grok usage.", xai.HelpText);
        Assert.All(providers.Take(2), provider => Assert.Null(provider.HelpText));
    }

    [Fact]
    public void TurningGrokOnAsksTheEngine()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-healthy.json"));
        harness.Model.SetProviderEnabled("xai", true);
        Assert.Equal([@"{""type"":""setProviderEnabled"",""provider"":""xai"",""enabled"":true}"], harness.Lines);
        Assert.True(harness.Model.Providers.Single(provider => provider.Id == "xai").Enabled);
        harness.Model.Accept(State("state-grok.json"));
        Assert.Equal([true, true, true, false], harness.Model.Providers.Select(provider => provider.Enabled));
    }

    [Fact]
    public void GeminiIsListedWithItsHelpText()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-gemini.json"));
        var gemini = harness.Model.Providers.Single(provider => provider.Id == "gemini");
        Assert.Equal("Gemini", gemini.Name);
        Assert.True(gemini.CanDisable);
        Assert.Equal(@"Reads the Antigravity (agy) or Gemini CLI sign-in from %USERPROFILE%\.gemini to show your Gemini usage.", gemini.HelpText);
    }

    [Fact]
    public void TurningGeminiOnAsksTheEngine()
    {
        var harness = new Harness();
        harness.Model.Accept(State("state-healthy.json"));
        Assert.False(harness.Model.Providers.Single(provider => provider.Id == "gemini").Enabled);
        harness.Model.SetProviderEnabled("gemini", true);
        Assert.Equal([@"{""type"":""setProviderEnabled"",""provider"":""gemini"",""enabled"":true}"], harness.Lines);
        Assert.True(harness.Model.Providers.Single(provider => provider.Id == "gemini").Enabled);
    }

    [Fact]
    public void FeedbackLinksMatchTheMacApp()
    {
        Assert.Equal("https://github.com/gilador/gas", FeedbackLinks.Repo);
        Assert.Equal("https://gas.gor84.com/", FeedbackLinks.Homepage);
        Assert.Equal(
            "https://github.com/gilador/gas/issues/new?template=bug_report.yml&version=1.0.37&os=Windows%2010.0.26200",
            FeedbackLinks.Bug("1.0.37", FeedbackLinks.OsText(new Version(10, 0, 26200))));
        Assert.Equal(
            "https://github.com/gilador/gas/issues/new?template=feature_request.yml&version=1.0.37&os=Windows%2010.0.26200",
            FeedbackLinks.Feature("1.0.37", "Windows 10.0.26200"));
    }
}
