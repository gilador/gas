using System.Windows;
using System.Windows.Media;
using Gas.Core;
using Gas.Engine;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Theme;
using Gas.Tray;
using Gas.WhatsNew;

namespace Gas.Tests;

public class WhatsNewTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-12-16T12:00:00Z");
    private static readonly EngineStatus Running = new(EngineStatusKind.Running);

    private static StateMessage State(string name) => (StateMessage)MessageDecoder.TryDecode(Fixtures.Line(name))!;

    private static PopupModel Popup(StateMessage? state, bool open = false) =>
        PopupModel.Build(state, Running, false, true, new UiHooks(), ThemePalette.Dark, Now, open);

    [Fact]
    public void TheStateCarriesTheEngineNotes()
    {
        var whatsNew = State("state-healthy.json").WhatsNew;
        Assert.True(whatsNew.Unseen);
        Assert.Equal("What's new in gas", whatsNew.Title);
        Assert.Equal(9, whatsNew.Revision);
        Assert.Equal(["update", "panel", "resets"], whatsNew.Items.Select(item => item.Icon));
        Assert.Equal("Update checks on busy networks", whatsNew.Items[0].Title);
        Assert.Equal("Many people on one network? gas can still check for updates when GitHub's hourly limit is used up.", whatsNew.Items[0].Detail);
        Assert.Equal("The panel lands where you drop it", whatsNew.Items[1].Title);
        Assert.Equal("After a quick drag, the floating panel no longer stops a few pixels short of the pointer.", whatsNew.Items[1].Detail);
        Assert.Equal("Who gives resets", whatsNew.Items[2].Title);
        Assert.Equal("Settings → Notifications lists the providers that can tell you about a new reset. Today that is OpenAI.", whatsNew.Items[2].Detail);
        Assert.Equal(["1.0.46", "1.0.45", "1.0.43", "1.0.42", "1.0.40"], whatsNew.History.Select(release => release.Version));
        Assert.Equal(["fixes", "login", "login", "update"], whatsNew.History[0].Items.Select(item => item.Icon));
        Assert.Equal("Codex is found right away", whatsNew.History[0].Items[0].Title);
        Assert.Equal(["gemini", "fixes", "update"], whatsNew.History[1].Items.Select(item => item.Icon));
        Assert.Equal("Gemini & Antigravity support", whatsNew.History[1].Items[0].Title);
        Assert.Equal(["resets", "heart"], whatsNew.History[2].Items.Select(item => item.Icon));
        Assert.Equal("Never miss a reset", whatsNew.History[2].Items[0].Title);
        Assert.Equal(["fixes"], whatsNew.History[3].Items.Select(item => item.Icon));
        Assert.Equal("Bug fixes", whatsNew.History[3].Items[0].Title);
        Assert.Equal(["sidebar", "panel", "login", "update"], whatsNew.History[4].Items.Select(item => item.Icon));
        Assert.False(State("state-grok.json").WhatsNew.Unseen);
        Assert.False(State("state-setup.json").WhatsNew.Unseen);
    }

    [Fact]
    public void AnOlderEngineWithoutNotesShowsNothing()
    {
        var state = Assert.IsType<StateMessage>(MessageDecoder.TryDecode("""{"type":"state","providers":[]}"""));
        Assert.False(state.WhatsNew.Unseen);
        Assert.Empty(state.WhatsNew.Items);
        Assert.Empty(state.WhatsNew.History);
        Assert.Empty(WhatsNewContent.Build(state.WhatsNew).History);
        var model = Popup(state);
        Assert.False(model.WhatsNewRow);
        Assert.Null(model.WhatsNew);
    }

    [Fact]
    public void ThePopupRowShowsOnlyWhileUnseenAndClosed()
    {
        var unseen = State("state-healthy.json");
        Assert.True(Popup(unseen).WhatsNewRow);
        Assert.False(Popup(unseen, open: true).WhatsNewRow);
        Assert.False(Popup(unseen with { WhatsNew = unseen.WhatsNew with { Unseen = false } }).WhatsNewRow);
        Assert.False(Popup(null).WhatsNewRow);
        Assert.Null(Popup(unseen).WhatsNew);
    }

    [Fact]
    public void TheOpenSectionMapsEveryItem()
    {
        var state = State("state-healthy.json");
        var seen = state with { WhatsNew = state.WhatsNew with { Unseen = false } };
        var content = Popup(seen, open: true).WhatsNew!;
        Assert.Equal("What's new in gas", content.Title);
        Assert.Equal(state.WhatsNew.Items.Select(item => item.Title), content.Items.Select(item => item.Title));
        Assert.Equal(state.WhatsNew.Items.Select(item => item.Detail), content.Items.Select(item => item.Detail));
        Assert.Equal([WhatsNewGlyphs.For("update"), WhatsNewGlyphs.For("panel"), WhatsNewGlyphs.For("resets")], content.Items.Select(item => item.Glyph));
        Assert.Equal(["1.0.46", "1.0.45", "1.0.43", "1.0.42", "1.0.40"], content.History.Select(release => release.Version));
        Assert.Equal(["Gemini & Antigravity support", "Only the tools you have", "Refresh updates everything"], content.History[1].Items.Select(item => item.Title));
        Assert.Equal([WhatsNewGlyphs.For("gemini"), WhatsNewGlyphs.For("fixes"), WhatsNewGlyphs.For("update")], content.History[1].Items.Select(item => item.Glyph));
        Assert.Equal(["Never miss a reset", "Show gas some love"], content.History[2].Items.Select(item => item.Title));
        Assert.Equal([WhatsNewGlyphs.For("resets"), WhatsNewGlyphs.For("heart")], content.History[2].Items.Select(item => item.Glyph));
        Assert.Equal(["Bug fixes"], content.History[3].Items.Select(item => item.Title));
        Assert.Equal(["Settings sidebar", "Minimized panel", "Launch at login", "Updates"], content.History[4].Items.Select(item => item.Title));
        Assert.Equal([WhatsNewGlyphs.For("sidebar"), WhatsNewGlyphs.For("panel"), WhatsNewGlyphs.For("login"), WhatsNewGlyphs.For("update")], content.History[4].Items.Select(item => item.Glyph));
    }

    [Fact]
    public void IconKeysMapToDistinctGlyphsAndUnknownKeysToTheDefault()
    {
        var known = new[] { "resets", "heart", "fixes", "sidebar", "panel", "login", "update", "gemini", "holiday-christmas", "holiday-newyear" }.Select(WhatsNewGlyphs.For).ToList();
        Assert.Equal(10, known.Distinct().Count());
        Assert.Equal(WhatsNewGlyphs.For("holiday-christmas"), WhatsNewGlyphs.For("holiday"));
        Assert.DoesNotContain(WhatsNewGlyphs.Default, known);
        Assert.All(known, glyph => Assert.Single(glyph));
        Assert.Equal(WhatsNewGlyphs.Default, WhatsNewGlyphs.For("rocket"));
        Assert.Equal(WhatsNewGlyphs.Default, WhatsNewGlyphs.For(""));
        Assert.Equal(WhatsNewGlyphs.Default, WhatsNewGlyphs.For(null));
    }

    [Fact]
    public void TheNewGlyphsAreInBothIconFonts()
    {
        var fonts = Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        foreach (var file in new[] { "SegoeIcons.ttf", "segmdl2.ttf" })
        {
            var path = Path.Combine(fonts, file);
            if (!File.Exists(path)) continue;
            var face = new System.Windows.Media.GlyphTypeface(new Uri(path));
            foreach (var key in new[] { "holiday", "holiday-christmas", "holiday-newyear", "update", "fixes", "resets", "heart", "gemini" })
            {
                var glyph = WhatsNewGlyphs.For(key)[0];
                Assert.True(face.CharacterToGlyphMap.ContainsKey(glyph), $"{file} has no U+{(int)glyph:X4}");
            }
        }
    }

    [Fact]
    public void ASeasonalItemWithAnEmojiTitleIsMapped()
    {
        var content = WhatsNewContent.Build(((StateMessage)MessageDecoder.TryDecode(Fixtures.Own("state-christmas.json"))!).WhatsNew);
        Assert.Equal("Merry Christmas 🎄", content.Items[0].Title);
        Assert.Equal(WhatsNewGlyphs.For("holiday-christmas"), content.Items[0].Glyph);
    }

    [Fact]
    public void TheEngineGreetsTheSeasonFirst()
    {
        var whatsNew = State("state-christmas.json").WhatsNew;
        Assert.True(whatsNew.Unseen);
        Assert.Equal(9, whatsNew.Revision);
        Assert.Equal(["holiday-christmas", "update", "panel", "resets"], whatsNew.Items.Select(item => item.Icon));
        Assert.Equal("Merry Christmas 🎄", whatsNew.Items[0].Title);
        Assert.Equal("A festive hat sits on the floating panel. Turn it off in Settings → Floating panel.", whatsNew.Items[0].Detail);
    }

    [Fact]
    public void OpeningTheSectionSendsSeenOnce()
    {
        var sent = new List<EngineCommand>();
        var tracker = new WhatsNewTracker(sent.Add);
        Assert.True(tracker.OpenSection());
        Assert.False(tracker.OpenSection());
        Assert.True(tracker.SectionOpen);
        Assert.Equal([new WhatsNewSeenCommand()], sent);
        tracker.CloseSection();
        Assert.False(tracker.SectionOpen);
        tracker.OpenSection();
        Assert.Equal(2, sent.Count);
    }

    [Fact]
    public void OpeningTheWindowSendsSeenOnceUntilItCloses()
    {
        var sent = new List<EngineCommand>();
        var tracker = new WhatsNewTracker(sent.Add);
        Assert.True(tracker.OpenWindow());
        Assert.False(tracker.OpenWindow());
        Assert.Single(sent);
        Assert.Equal("""{"type":"whatsNewSeen"}""", sent[0].Encode());
        tracker.WindowClosed();
        Assert.True(tracker.OpenWindow());
        Assert.Equal(2, sent.Count);
    }

    [Fact]
    public void TheDotFollowsTheEngineOnTheTrayAndThePanel()
    {
        var unseen = State("state-healthy.json");
        var seen = State("state-grok.json");
        Assert.True(TrayContent.From(unseen.Tray).Dot);
        Assert.False(TrayContent.From(seen.Tray).Dot);
        Assert.True(PanelModel.Build(unseen, ThemePalette.Dark).Dot);
        Assert.False(PanelModel.Build(seen, ThemePalette.Dark).Dot);
        Assert.False(PanelModel.Build(null, ThemePalette.Dark).Dot);
    }

    [Fact]
    public void TheTrayIconIsRedrawnWhenTheDotChanges()
    {
        var drawn = 0;
        using var cache = new TrayIconCache<Stub>(_ =>
        {
            drawn++;
            return new Stub();
        });
        var plain = new TrayIconKey(new TrayContent("46", "normal", false, false), 16, ThemeKind.Dark);
        var dotted = plain with { Content = plain.Content with { Dot = true } };
        Assert.NotEqual(plain, dotted);
        Assert.True(cache.Update(plain, out _));
        Assert.True(cache.Update(dotted, out _));
        Assert.False(cache.Update(dotted, out _));
        Assert.True(cache.Update(plain, out _));
        Assert.Equal(3, drawn);
    }

    [Fact]
    public void ThePanelDotSitsInTheCornerClearOfThePill()
    {
        var (dot, pill, visible) = TrayTests.RunOnSta(() =>
        {
            var view = new PanelView();
            view.Show(PanelModel.Build(State("state-healthy.json"), ThemePalette.Dark));
            view.ShowControls(handle: true, edgeLit: false, pillLit: true);
            view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            view.Arrange(new Rect(view.DesiredSize));
            view.UpdateLayout();
            Rect Bounds(FrameworkElement element) => element.TransformToAncestor(view).TransformBounds(new Rect(element.RenderSize));
            var handle = (FrameworkElement)((System.Windows.Controls.Border)view.Pill).Child;
            return (Bounds(view.Dot), Bounds(handle), view.Dot.Visibility == Visibility.Visible);
        });
        Assert.True(visible);
        // Layout rounding snaps to device pixels at the test machine's scale.
        Assert.Equal(PanelView.DotInset, dot.X, 0.5);
        Assert.Equal(PanelView.DotInset, dot.Y, 0.5);
        Assert.Equal(PanelView.DotSize, dot.Width, 0.5);
        Assert.Equal(PanelView.DotSize, dot.Height, 0.5);
        Assert.False(dot.IntersectsWith(pill), $"dot {dot} meets the pill {pill}");
    }

    [Fact]
    public void ThePopupShowsTheSectionInsteadOfTheUsage()
    {
        var (row, section, usage, items) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var state = State("state-healthy.json");
            view.Show(Popup(state));
            var closed = (view.WhatsNewButton.Visibility, view.WhatsNewSection.Visibility, view.UsagePart.Visibility);
            view.Show(Popup(state with { WhatsNew = state.WhatsNew with { Unseen = false } }, open: true));
            var items = view.WhatsNewSection.ItemList.Items.Count;
            return ((closed.Item1, view.WhatsNewButton.Visibility), (closed.Item2, view.WhatsNewSection.Visibility),
                (closed.Item3, view.UsagePart.Visibility), items);
        });
        Assert.Equal((Visibility.Visible, Visibility.Collapsed), row);
        Assert.Equal((Visibility.Collapsed, Visibility.Visible), section);
        Assert.Equal((Visibility.Visible, Visibility.Collapsed), usage);
        Assert.Equal(3, items);
    }

    [Fact]
    public void EarlierIsClosedAtEveryOpeningAndListsTheHistory()
    {
        var (first, clicked, again, reopened, releases, window) = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var state = State("state-healthy.json");
            var seen = state with { WhatsNew = state.WhatsNew with { Unseen = false } };
            var section = view.WhatsNewSection;
            view.Show(Popup(seen));
            view.Show(Popup(seen, open: true));
            var first = (section.EarlierPart.Visibility, section.EarlierOpen);
            section.EarlierButton.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, section.EarlierButton));
            var clicked = section.EarlierOpen;
            view.Show(Popup(seen, open: true));
            var again = section.EarlierOpen;
            view.Show(Popup(seen));
            view.Show(Popup(seen, open: true));
            var reopened = section.EarlierOpen;
            var window = new WhatsNewWindow(ThemePalette.Dark);
            window.Render(WhatsNewContent.Build(seen.WhatsNew));
            var closedInWindow = !window.View.EarlierOpen && window.View.EarlierPart.Visibility == Visibility.Visible;
            window.Close();
            return (first, clicked, again, reopened, section.EarlierList.Items.Count, closedInWindow);
        });
        Assert.Equal((Visibility.Visible, false), first);
        Assert.True(clicked);
        Assert.True(again);
        Assert.False(reopened);
        Assert.Equal(5, releases);
        Assert.True(window);
    }

    [Fact]
    public void WithoutHistoryThereIsNoEarlierRow()
    {
        var visibility = TrayTests.RunOnSta(() =>
        {
            var view = new WhatsNewView();
            var whatsNew = State("state-healthy.json").WhatsNew;
            view.Show(WhatsNewContent.Build(whatsNew with { History = [] }));
            return view.EarlierPart.Visibility;
        });
        Assert.Equal(Visibility.Collapsed, visibility);
    }

    [Fact]
    public void TheSectionButtonsReachThePopup()
    {
        var fired = TrayTests.RunOnSta(() =>
        {
            var view = new PopupView();
            var log = new List<string>();
            view.WhatsNewRequested += () => log.Add("open");
            view.StarRequested += () => log.Add("star");
            view.WhatsNewClosed += () => log.Add("gotIt");
            foreach (var button in new[] { view.WhatsNewButton, view.WhatsNewSection.StarButton, view.WhatsNewSection.DoneButton })
            {
                button.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, button));
            }
            return log;
        });
        Assert.Equal(["open", "star", "gotIt"], fired);
    }

    private sealed class Stub : IDisposable
    {
        public void Dispose() { }
    }
}
