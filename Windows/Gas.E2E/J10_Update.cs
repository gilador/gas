namespace Gas.E2E;

public class J10_Update : GasTestCase
{
    [Fact]
    public void J10_UpdateBannerShowsEachPhase() => Journey(gas =>
    {
        var messages = new HashSet<string>();
        // Only Windows shows installing.
        foreach (var phase in new[] { "available", "downloading", "installing", "failed" })
        {
            gas.Launch(environment: new Dictionary<string, string> { ["GAS_DEBUG_UPDATE"] = $"9.9.9:{phase}" });
            gas.OpenPopup();
            gas.WaitUntilShown(Ids.PopupUpdate, Ids.Popup);
            Assert.Equal(phase, gas.DemoStatus(Ids.PopupUpdate));
            var message = gas.Text(Ids.PopupUpdate);
            Assert.NotEmpty(message);
            Assert.True(messages.Add(message), $"{phase} shows the message of another phase: {message}");
        }
    });
}
