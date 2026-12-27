namespace Gas.E2E;

public class J07_Sidebar : GasTestCase
{
    [Fact]
    public void J07_SidebarScrollsToTheSectionAndKeepsItSelected() => Journey(gas =>
    {
        gas.Launch();
        gas.OpenSettings();
        gas.WaitUntil("Settings starts at the first section", () => gas.Hittable(Ids.SettingsSection("general")));

        foreach (var section in new[] { "floatingPanel", "general", "about", "notifications" })
        {
            var header = Ids.SettingsSection(section);
            var item = Ids.SettingsSidebar(section);
            Assert.False(gas.Hittable(header), $"{section} is in view before the click");
            Assert.False(gas.Selected(item), $"{section} is selected before the click");

            gas.Click(item);
            var last = gas.Bounds(header);
            gas.WaitUntil($"the page stops with {section} in view", () =>
            {
                var before = last;
                last = gas.Bounds(header);
                return last == before && gas.Hittable(header);
            });
            // About is too short to reach the top.
            if (section != "about")
            {
                var window = gas.Bounds(Ids.Settings);
                Assert.True(last.Top - window.Top < window.Height / 5, $"{section} is not at the top of the page: {last} in {window}");
            }
            Assert.True(gas.Selected(item), $"{section} lost its selection when the scroll ended");
        }
    });
}
