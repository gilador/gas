namespace Gas.E2E;

public class J08_Quit : GasTestCase
{
    [Fact]
    public void J08_QuitAsksFirst() => Journey(gas =>
    {
        gas.Launch();
        gas.OpenPopup();
        gas.Click(Ids.PopupQuit);
        gas.WaitUntilShown(Ids.Dialog);
        gas.CancelDialog();
        Assert.True(gas.Running, "gas quit after Cancel");

        // The popup opens again, so gas still answers.
        var took = gas.Quit();
        Assert.True(took <= TimeSpan.FromSeconds(5), $"gas took {took.TotalSeconds:0.0} s to quit");
    });
}
