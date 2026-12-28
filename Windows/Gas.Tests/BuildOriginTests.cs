using System.Windows;
using System.Windows.Controls;
using Gas.Popup;
using Gas.Settings;

namespace Gas.Tests;

public class BuildOriginTests
{
    [Fact]
    public void OnlyAReleaseBuildIsOfficial() =>
        Assert.Equal(Environment.GetEnvironmentVariable("GAS_OFFICIAL_RELEASE") == "1", AppVersion.IsOfficial);

    [Fact]
    public void TheVersionTextNamesADevBuild()
    {
        Assert.Equal("gas 1.0.45 · Dev build", AppVersion.VersionText("gas 1.0.45", isOfficial: false));
        Assert.Equal("gas 1.0.45", AppVersion.VersionText("gas 1.0.45", isOfficial: true));
    }

    [Theory]
    [InlineData(true, Visibility.Visible)]
    [InlineData(false, Visibility.Collapsed)]
    public void ThePopupMarksOnlyADevBuild(bool devBuild, Visibility expected)
    {
        var (visibility, text) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            view.Show(new PopupModel { DevBuild = devBuild });
            return (view.DevBuildText.Visibility, view.DevBuildText.Text);
        });
        Assert.Equal((expected, "Dev build"), (visibility, text));
    }

    [Fact]
    public void AboutShowsWhatThisBuildIs()
    {
        var text = TrayTests.RunOnSta(() => new SettingsView().VersionText.Text);
        Assert.Equal(AppVersion.VersionText($"gas {AppVersion.Current}", AppVersion.IsOfficial), text);
    }
}
