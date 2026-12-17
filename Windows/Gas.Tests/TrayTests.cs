using Gas.Protocol;
using Gas.Theme;
using Gas.Tray;

namespace Gas.Tests;

public class TrayTests
{
    private sealed class FakeIcon : IDisposable
    {
        public bool Disposed { get; private set; }
        public void Dispose() => Disposed = true;
    }

    private static TrayIconKey Key(string text = "46", string severity = "normal", int size = 16, ThemeKind taskbar = ThemeKind.Dark) =>
        new(new TrayContent(text, severity, false, false), size, taskbar);

    [Fact]
    public void IconIsDrawnOnlyWhenSomethingChanged()
    {
        var drawn = 0;
        using var cache = new TrayIconCache<FakeIcon>(_ =>
        {
            drawn++;
            return new FakeIcon();
        });

        Assert.True(cache.Update(Key(), out _));
        Assert.False(cache.Update(Key(), out _));
        Assert.False(cache.Update(Key(), out _));
        Assert.Equal(1, drawn);

        Assert.True(cache.Update(Key(severity: "warning"), out _));
        Assert.True(cache.Update(Key(size: 24), out _));
        Assert.True(cache.Update(Key(size: 24, taskbar: ThemeKind.Light), out _));
        Assert.True(cache.Update(Key(text: "45", size: 24, taskbar: ThemeKind.Light), out _));
        Assert.Equal(5, drawn);
    }

    [Fact]
    public void SameTrayFromANewStateIsNotRedrawn()
    {
        var drawn = 0;
        using var cache = new TrayIconCache<FakeIcon>(_ =>
        {
            drawn++;
            return new FakeIcon();
        });
        var first = (StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json"))!;
        var second = (StateMessage)MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json"))!;
        cache.Update(new TrayIconKey(TrayContent.From(first.Tray), 16, ThemeKind.Dark), out _);
        cache.Update(new TrayIconKey(TrayContent.From(second.Tray with { Tooltip = "changed" }), 16, ThemeKind.Dark), out _);
        Assert.Equal(1, drawn);
    }

    [Fact]
    public void ReplacedIconIsHandedBackForDisposal()
    {
        using var cache = new TrayIconCache<FakeIcon>(_ => new FakeIcon());
        cache.Update(Key("1"), out var none);
        var first = cache.Current!;
        cache.Update(Key("2"), out var replaced);
        Assert.Null(none);
        Assert.Same(first, replaced);
        Assert.False(first.Disposed);
        var second = cache.Current!;
        cache.Dispose();
        Assert.True(second.Disposed);
    }

    [Fact]
    public void ShortTooltipsAreKept()
    {
        Assert.Equal("gas\nClaude: 59% left", TooltipText.Truncate("gas\nClaude: 59% left"));
        Assert.Equal("gas", TooltipText.Truncate(null));
        Assert.Equal("gas", TooltipText.Truncate(""));
        var exact = new string('a', TooltipText.NotifyIconLimit);
        Assert.Equal(exact, TooltipText.Truncate(exact));
    }

    [Fact]
    public void LongTooltipsAreCutToTheLimit()
    {
        var text = "gas\n" + string.Join("\n", Enumerable.Range(1, 20).Select(i => $"Provider {i}: 50% left"));
        var cut = TooltipText.Truncate(text);
        Assert.True(cut.Length <= TooltipText.NotifyIconLimit);
        Assert.EndsWith("…", cut);
        Assert.StartsWith("gas\nProvider 1: 50% left", cut);
    }

    [Fact]
    public void TooltipCutNeverSplitsASurrogatePair()
    {
        var text = new string('a', TooltipText.NotifyIconLimit - 3) + "😀😀😀";
        var cut = TooltipText.Truncate(text);
        Assert.True(cut.Length <= TooltipText.NotifyIconLimit);
        Assert.False(char.IsHighSurrogate(cut[^2]));
    }

    [Fact]
    public void TrayDrawsAtTheRequestedSize()
    {
        foreach (var size in new[] { 16, 20, 24, 32, 40 })
        {
            var bitmap = RunOnSta(() => TrayIconRenderer.Render(Key("100", "critical", size)));
            Assert.Equal(size, bitmap.PixelWidth);
            Assert.Equal(size, bitmap.PixelHeight);
        }
    }

    internal static T RunOnSta<T>(Func<T> work)
    {
        T result = default!;
        Exception? error = null;
        var thread = new Thread(() =>
        {
            try { result = work(); }
            catch (Exception e) { error = e; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (error is not null) throw error;
        return result;
    }

    [Fact]
    public void AnInstalledRunUsesTheSharedInstanceNames()
    {
        Assert.Equal((SingleInstance.MutexName, SingleInstance.QuitEventName), SingleInstance.Names(null));
        Assert.Equal((SingleInstance.MutexName, SingleInstance.QuitEventName), SingleInstance.Names(" "));
    }

    [Fact]
    public void ARunWithItsOwnStateDirRunsBesideTheInstalledCopy()
    {
        var dev = SingleInstance.Names(@"C:\gas-build\tmp\panelfix");
        Assert.NotEqual(SingleInstance.MutexName, dev.Mutex);
        Assert.NotEqual(SingleInstance.QuitEventName, dev.QuitEvent);
        Assert.StartsWith(@"Local\", dev.Mutex);
        Assert.Equal(dev, SingleInstance.Names(@"c:\GAS-BUILD\tmp\panelfix\"));
        Assert.NotEqual(dev, SingleInstance.Names(@"C:\gas-build\tmp\other"));
    }
}
