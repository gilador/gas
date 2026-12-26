namespace Gas.E2E;

public class J10_Update : GasTestCase
{
    [Fact]
    public void J10_UpdateBannerShowsEachPhase() => Journey(gas =>
    {
        // Only Windows shows installing.
        foreach (var phase in new[] { "available", "downloading", "installing", "failed" })
        {
            gas.Launch(environment: new Dictionary<string, string> { ["GAS_DEBUG_UPDATE"] = $"9.9.9:{phase}" });
            gas.OpenPopup();
            gas.WaitUntilShown(Ids.PopupUpdate, Ids.Popup);
            Assert.Equal(phase, gas.DemoStatus(Ids.PopupUpdate));
            Assert.NotEmpty(gas.Text(Ids.PopupUpdate));
        }
    });
}
