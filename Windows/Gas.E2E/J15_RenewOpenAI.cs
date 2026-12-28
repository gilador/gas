namespace Gas.E2E;

public class J15_RenewOpenAI : GasTestCase
{
    [Fact]
    public void J15_RenewOpenAIStaysAsChosen() => Journey(gas =>
    {
        gas.Launch();
        gas.OpenSettings();
        gas.WaitUntil("OpenAI renewal starts on", () => gas.IsOn(Ids.RenewOpenAIToken) == true && gas.Enabled(Ids.RenewOpenAIToken));
        gas.SetToggle(Ids.RenewOpenAIToken, false);

        gas.Quit();
        gas.Launch(fresh: false);
        gas.OpenSettings();
        gas.WaitUntil("OpenAI renewal is still off after a restart", () => gas.IsOn(Ids.RenewOpenAIToken) == false && gas.Enabled(Ids.RenewOpenAIToken));

        gas.SetToggle(Ids.SettingsProvider("openai"), false);
        gas.WaitUntil("OpenAI renewal cannot be switched while OpenAI is off",
            () => gas.Element(Ids.RenewOpenAIToken) is not null && !gas.Enabled(Ids.RenewOpenAIToken));
        gas.SetToggle(Ids.SettingsProvider("openai"), true);
        gas.SetToggle(Ids.RenewOpenAIToken, true);
    });
}
