namespace Gas.E2E;

public class J09_WhatsNew : GasTestCase
{
    [Fact]
    public void J09_WhatsNewOpensAndItsRowGoesAway() => Journey(gas =>
    {
        gas.Launch(environment: new Dictionary<string, string> { ["GAS_DEBUG_WHATSNEW"] = "1" });
        gas.OpenPopup();
        gas.WaitUntilShown(Ids.PopupWhatsNew, Ids.Popup);

        gas.Click(Ids.PopupWhatsNew);
        gas.WaitUntilShown(Ids.WhatsNew, Ids.Popup);
        gas.WaitUntilShown(Ids.WhatsNewItem(0), Ids.Popup);
        string[] latest = [];
        gas.WaitUntil("What's new has items", () => (latest = Items(gas)).Length > 0);

        gas.Click(Ids.WhatsNewEarlier);
        gas.WaitUntil("Earlier shows older items", () => Items(gas) is var items && items.Length > latest.Length && !latest.Except(items).Any());
        // Numbers go on from the latest items, so this is the first older one.
        gas.WaitUntilShown(Ids.WhatsNewItem(latest.Length), Ids.Popup);

        gas.Click(Ids.WhatsNewDone);
        gas.WaitUntilGone(Ids.WhatsNew, "What's new closes");
        // The popup is back on the usage, so the row is gone and not only covered.
        gas.WaitUntilShown(Ids.PopupProvider("claude"), Ids.Popup);
        gas.WaitUntilGone(Ids.PopupWhatsNew, "the What's new row is gone after it was read");
    });

    private static string[] Items(GasApp gas) => gas.IdsInside(Ids.Popup, Ids.WhatsNewItems);
}
