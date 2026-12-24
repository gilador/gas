#if DEBUG
using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Gas.Native;
using Gas.Panel;
using Gas.Protocol;

namespace Gas.Core;

internal static class DebugSelfTest
{
    public static void MaybeRun(TrayApp tray)
    {
        var mode = Environment.GetEnvironmentVariable("GAS_UI_SELFTEST");
        if (string.IsNullOrWhiteSpace(mode)) return;
        Func<TrayApp, Task> scenario = mode switch
        {
            "setup" => RunSetup,
            "whatsnew" => RunWhatsNew,
            "holiday" => RunHoliday,
            "update" => RunUpdate,
            "installerquit" => RunInstallerQuit,
            _ => Run,
        };
        _ = RunLogged(tray, scenario);
    }

    private static async Task RunLogged(TrayApp tray, Func<TrayApp, Task> scenario)
    {
        try
        {
            await scenario(tray);
        }
        catch (Exception error)
        {
            UiLog.Write($"selftest: failed {error}");
            tray.Quit();
        }
    }

    private static async Task Run(TrayApp tray)
    {
        var session = tray.Session;
        await Until(() => session.State is { Providers.Count: > 0 }, TimeSpan.FromSeconds(30));
        await Task.Delay(1500);
        var topRight = CheckPanel(tray, "start", null);

        tray.OpenSettings();
        UiLog.Write($"selftest: settings window open={tray.SettingsWindow?.IsVisible == true}");
        tray.OpenSettings();
        UiLog.Write($"selftest: settings reopened, windows={Application.Current.Windows.OfType<Settings.SettingsWindow>().Count()}");
        await CheckSidebar(tray);

        var model = tray.Settings;
        await Flip(tray, SettingKeys.ShowTimeToEmpty);
        await Flip(tray, SettingKeys.PanelExtended, () => CheckPanel(tray, "extended", topRight));
        await Flip(tray, SettingKeys.PanelHorizontal, () => CheckPanel(tray, "horizontal", topRight));
        await Flip(tray, SettingKeys.PanelExtended, () => Flip(tray, SettingKeys.PanelHorizontal, () => CheckPanel(tray, "horizontal extended", topRight)));
        await Flip(tray, SettingKeys.PanelMinimized, () => CheckPanel(tray, "minimized", topRight));
        await Flip(tray, SettingKeys.PanelMinimized, () => Flip(tray, SettingKeys.PanelHorizontal, () => CheckPanel(tray, "minimized horizontal", topRight)));
        await Flip(tray, SettingKeys.PanelExtended, () => Flip(tray, SettingKeys.PanelMinimized, () => CheckPanel(tray, "minimized extended", topRight)));
        await Flip(tray, SettingKeys.PanelHorizontal, () => Flip(tray, SettingKeys.PanelExtended, () => Flip(tray, SettingKeys.PanelMinimized, () => CheckPanel(tray, "minimized horizontal extended", topRight))));
        await CheckClicks(tray, "vertical", topRight);
        await Flip(tray, SettingKeys.PanelMinimized, () => CheckClicks(tray, "minimized", topRight));
        await Flip(tray, SettingKeys.PanelExtended, () => CheckClicks(tray, "extended", topRight));
        await Flip(tray, SettingKeys.PanelHorizontal, () => CheckClicks(tray, "horizontal", topRight));
        await Flip(tray, SettingKeys.PanelHorizontal, () => Flip(tray, SettingKeys.PanelExtended, () => CheckClicks(tray, "horizontal extended", topRight)));
        await Flip(tray, SettingKeys.PanelHorizontal, () => Flip(tray, SettingKeys.PanelMinimized, () => CheckClicks(tray, "horizontal minimized", topRight)));
        await Flip(tray, SettingKeys.LaunchAtLogin);

        var warning = SettingValues.Number(session.State?.Settings, SettingKeys.WarningThreshold, 65);
        for (var value = 66; value <= 72; value++) model.Warning.Update(value);
        model.Warning.Complete(72);
        var echoed = await Until(() => SettingValues.Number(session.State?.Settings, SettingKeys.WarningThreshold, 0) == 72, TimeSpan.FromSeconds(5));
        UiLog.Write($"selftest: warningThreshold 72 echoed={echoed}");
        model.Warning.Complete(warning);
        await Until(() => SettingValues.Number(session.State?.Settings, SettingKeys.WarningThreshold, 0) == warning, TimeSpan.FromSeconds(5));

        var last = session.State!.AvailableProviders.Where(provider => provider.Enabled).ToList();
        foreach (var provider in last.Skip(1)) model.SetProviderEnabled(provider.Id, false);
        await Task.Delay(800);
        var only = session.State!.AvailableProviders.Single(provider => provider.Id == last[0].Id);
        UiLog.Write($"selftest: only {only.Id} enabled, canDisable={only.CanDisable}");
        model.SetProviderEnabled(only.Id, false);
        await Task.Delay(800);
        UiLog.Write($"selftest: refused disable shows enabled={model.Providers.Single(provider => provider.Id == only.Id).Enabled}");
        foreach (var provider in last.Skip(1)) model.SetProviderEnabled(provider.Id, true);
        await Task.Delay(800);

        tray.SettingsWindow?.Close();
        await Task.Delay(1500);
        CheckPanel(tray, "hold", topRight);
        await CheckSavedPosition(tray);
        await CheckPopup(tray, "tray", () => tray.Popup.Open(null));
        await CheckPopup(tray, "beside panel", () => tray.Popup.ToggleBeside(tray.Panel.WindowRectPx, below: false));
        var hold = int.TryParse(Environment.GetEnvironmentVariable("GAS_UI_SELFTEST_HOLD"), out var seconds) ? seconds : 3;
        await Task.Delay(TimeSpan.FromSeconds(hold));
        UiLog.Write("selftest: done");
        tray.Quit();
    }

    private static async Task RunSetup(TrayApp tray)
    {
        var session = tray.Session;
        session.Sent += command => UiLog.Write($"selftest: sent {command.Encode()}");
        var shown = await Until(() => SettingValues.Bool(session.State?.Settings, SettingKeys.SetupShown, false), TimeSpan.FromSeconds(60));
        UiLog.Write($"selftest: first run setupShown={shown} firstRunGone={session.State?.FirstRun is null} setupWindowOpen={tray.SetupWindow?.IsVisible == true}");
        tray.SetupWindow?.Close();
        await Task.Delay(500);

        session.Hooks.OpenSetup!.Invoke();
        UiLog.Write($"selftest: hook opened setup window={tray.SetupWindow?.IsVisible == true} windows={Application.Current.Windows.OfType<Setup.SetupWindow>().Count()}");
        var checking = await Until(() => session.State?.Setup?.Rows.Any(row => row.Kind == "checking") == true, TimeSpan.FromSeconds(3));
        UiLog.Write($"selftest: after setupInspect rows checking={checking}");
        var settled = await Until(() => session.State?.Setup is { Busy: false } setup && setup.Rows.All(row => row.Kind != "checking"), TimeSpan.FromSeconds(30));
        LogRows(tray, $"settled={settled}");

        var openai = session.State!.Setup!.Rows.Single(row => row.Provider == "openai");
        tray.HandleSetupButton(openai, "dontUse");
        var off = await Until(() => Row(tray, "openai")?.Kind is "turnedOff" or "cliMissing", TimeSpan.FromSeconds(10));
        LogRows(tray, $"dontUse turnedOff={off} enabled={SettingValues.Bool(session.State?.Settings, SettingKeys.ProviderEnabled("openai"), true)}");
        tray.HandleSetupButton(Row(tray, "openai")!, "use");
        var on = await Until(() => Row(tray, "openai")?.Kind is { } kind && kind != "turnedOff" && kind != "checking", TimeSpan.FromSeconds(30));
        LogRows(tray, $"use back={on} enabled={SettingValues.Bool(session.State?.Settings, SettingKeys.ProviderEnabled("openai"), false)}");

        tray.SetupWindow?.Close();
        await Task.Delay(500);
        UiLog.Write($"selftest: setup window closed={tray.SetupWindow is null}");
        UiLog.Write("selftest: done");
        tray.Quit();
    }

    private static async Task RunWhatsNew(TrayApp tray)
    {
        var session = tray.Session;
        var seenSent = 0;
        session.Sent += command =>
        {
            if (command is Protocol.WhatsNewSeenCommand) seenSent++;
        };
        await Until(() => session.State is { Providers.Count: > 0 }, TimeSpan.FromSeconds(30));
        var unseen = session.State!.WhatsNew.Unseen;
        UiLog.Write($"selftest: whatsnew start unseen={unseen} trayDot={session.State.Tray.Dot} panelDot={tray.Panel.Window?.View.Dot.IsVisible == true} items={session.State.WhatsNew.Items.Count}{(unseen ? "" : " FAIL")}");

        tray.Popup.Open(null);
        await Task.Delay(700);
        var before = PopupRect(tray);
        var row = tray.Popup.View.WhatsNewButton.IsVisible;
        tray.OpenWhatsNewSection();
        tray.OpenWhatsNewSection();
        var flipped = await Until(() => session.State?.WhatsNew.Unseen == false, TimeSpan.FromSeconds(5));
        await Task.Delay(700);
        var after = PopupRect(tray);
        var work = NativeMethods.MonitorAt(new Point(after.X + after.Width / 2, after.Y + after.Height / 2)).WorkArea;
        var onScreen = after.Top >= work.Top && after.Bottom <= work.Bottom + 1 && after.Left >= work.Left && after.Right <= work.Right + 1;
        var anchored = Math.Abs(before.Bottom - after.Bottom) <= 1;
        var shown = tray.Popup.View.WhatsNewSection.IsVisible && !tray.Popup.View.WhatsNewButton.IsVisible;
        var ok = row && flipped && seenSent == 1 && onScreen && anchored && shown;
        UiLog.Write($"selftest: whatsnew section rowBefore={row} sent={seenSent} unseenNow={session.State?.WhatsNew.Unseen} trayDot={session.State?.Tray.Dot} shown={shown} rect={before}->{after} anchored={anchored} onScreen={onScreen}{(ok ? "" : " FAIL")}");
        tray.CloseWhatsNewSection();
        await Task.Delay(300);
        UiLog.Write($"selftest: whatsnew got it sectionHidden={!tray.Popup.View.WhatsNewSection.IsVisible} rowHidden={!tray.Popup.View.WhatsNewButton.IsVisible}");
        tray.Popup.HidePopup();

        tray.OpenWhatsNew();
        tray.OpenWhatsNew();
        await Task.Delay(700);
        var window = tray.WhatsNewWindow;
        UiLog.Write($"selftest: whatsnew window open={window?.IsVisible == true} width={window?.ActualWidth:0.#} sent={seenSent} windows={Application.Current.Windows.OfType<WhatsNew.WhatsNewWindow>().Count()}");
        window?.View.DoneButton.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
        await Task.Delay(300);
        UiLog.Write($"selftest: whatsnew got it closed window={tray.WhatsNewWindow is null}");

        Environment.SetEnvironmentVariable("GAS_DEBUG_WHATSNEW", null);
        var restartedAt = DateTimeOffset.UtcNow;
        tray.Engine.Stop(TimeSpan.FromSeconds(2));
        tray.Engine.Start();
        var fresh = await Until(() => session.StateReceivedAt > restartedAt && session.State is { Providers.Count: > 0 }, TimeSpan.FromSeconds(30));
        var stillSeen = session.State?.WhatsNew.Unseen == false;
        UiLog.Write($"selftest: whatsnew after restart newState={fresh} unseen={session.State?.WhatsNew.Unseen} trayDot={session.State?.Tray.Dot}{(fresh && stillSeen ? "" : " FAIL")}");
        UiLog.Write("selftest: done");
        tray.Quit();
    }

    private static async Task RunHoliday(TrayApp tray)
    {
        var session = tray.Session;
        await Until(() => session.State is { Providers.Count: > 0 } && tray.Panel.IsVisible, TimeSpan.FromSeconds(30));
        await Task.Delay(1000);
        var panel = tray.Panel;
        var holiday = panel.Holiday;
        var failures = 0;
        void Report(string label, bool ok, string detail)
        {
            if (!ok) failures++;
            UiLog.Write($"selftest: holiday[{label}] {detail}{(ok ? "" : " FAIL")}");
        }
        StateMessage Variant(bool horizontal, bool extended, bool minimized, string? theme, bool shown = true, Point? saved = null)
        {
            var state = session.State!;
            var settings = state.Settings.ToDictionary(entry => entry.Key, entry => entry.Value);
            settings[SettingKeys.PanelHorizontal] = JsonSerializer.SerializeToElement(horizontal);
            settings[SettingKeys.PanelExtended] = JsonSerializer.SerializeToElement(extended);
            settings[SettingKeys.PanelMinimized] = JsonSerializer.SerializeToElement(minimized);
            settings[SettingKeys.ShowDesktopPanel] = JsonSerializer.SerializeToElement(shown);
            if (saved is { } origin)
            {
                settings[SettingKeys.PanelOriginX] = JsonSerializer.SerializeToElement((int)origin.X);
                settings[SettingKeys.PanelOriginY] = JsonSerializer.SerializeToElement((int)origin.Y);
            }
            return state with { Settings = settings, Panel = new FloatingPanelState { SeasonalTheme = theme }, Alerts = new AlertsState() };
        }
        Rect Work() => NativeMethods.MonitorAt(new Point(panel.WindowRectPx.X + panel.WindowRectPx.Width / 2, panel.WindowRectPx.Y + panel.WindowRectPx.Height / 2)).WorkArea;
        bool Inside(Rect rect, Rect work) => rect.Left >= work.Left && rect.Top >= work.Top && rect.Right <= work.Right && rect.Bottom <= work.Bottom;
        Rect Show(StateMessage state)
        {
            panel.Pin(state);
            panel.Window!.UpdateLayout();
            return panel.WindowRectPx;
        }
        Rect Expected(bool horizontal) =>
            HolidayLayout.WindowRectPx(panel.WindowRectPx, VisualTreeHelper.GetDpi(panel.Window!).DpiScaleX, horizontal);

        foreach (var theme in new[] { "christmas", "newYear" })
        {
            foreach (var horizontal in new[] { false, true })
            {
                foreach (var (extended, minimized) in new[] { (false, false), (true, false), (false, true), (true, true) })
                {
                    var label = $"{theme} {(horizontal ? "horizontal" : "vertical")}{(extended ? " double" : "")}{(minimized ? " minimized" : "")}";
                    var plain = Show(Variant(horizontal, extended, minimized, null));
                    var plainShown = holiday.Window?.IsVisible == true;
                    var themed = Show(Variant(horizontal, extended, minimized, theme));
                    await Task.Delay(150);
                    var window = holiday.Window;
                    var placed = window?.RectPx ?? Rect.Empty;
                    var expected = Expected(horizontal);
                    var scale = VisualTreeHelper.GetDpi(panel.Window!).DpiScaleX * HolidayLayout.Scale(horizontal);
                    var hat = HolidayArt.Pieces(new PanelModel { Seasonal = SeasonalThemes.Parse(theme), Horizontal = horizontal })
                        .Where(piece => piece.Kind == HolidayPieceKind.Hat).ToList();
                    var probes = from y in Enumerable.Range(1, 40) from x in Enumerable.Range(1, 60) select new Point(x / 4.0, y / 4.0);
                    var probe = probes.FirstOrDefault(point => (point - new Point(8, 8)).Length < 7.5 && hat.Any(piece => piece.Geometry.FillContains(point)));
                    var onHat = probe != default;
                    var screen = new Point(Math.Round(themed.X + probe.X * scale / HolidayLayout.Scale(horizontal)), Math.Round(themed.Y + probe.Y * scale / HolidayLayout.Scale(horizontal)));
                    var hit = NativeMethods.WindowAt(screen);
                    var clickThrough = window is not null && WindowNative.IsClickThrough(window.Handle);
                    var pushed = PanelPlacement.Place(plain.TopLeft, plain.Size, WindowNative.Screens(), HolidayLayout.Area(horizontal));
                    var inside = Inside(placed, Work());
                    var ok = themed.TopLeft == pushed && themed.Size == plain.Size && inside && !plainShown && window?.IsVisible == true && placed == expected && onHat && hit == panel.Window!.Handle && clickThrough
                        && holiday.Animating == SystemParameters.ClientAreaAnimation;
                    Report(label, ok, $"panel={plain}->{themed} expectedPanel={pushed} decorationInside={inside} shownWithoutTheme={plainShown} decoration={placed} expected={expected} probe={probe} probeOnHat={onHat} hitPanel={hit == panel.Window!.Handle} clickThrough={clickThrough} animating={holiday.Animating}");
                }
            }
        }

        var start = Show(Variant(false, false, false, "christmas"));
        await Task.Delay(150);
        var window2 = panel.Window!;
        window2.MoveTo(new Point(start.X - 60, start.Y + 40));
        await Task.Delay(150);
        var movedTo = panel.WindowRectPx;
        var followed = holiday.Window?.RectPx == Expected(false);
        Report("move", followed && movedTo.X == start.X - 60, $"panel={start}->{movedTo} decoration={holiday.Window?.RectPx} expected={Expected(false)}");
        window2.MoveTo(start.TopLeft);
        await Task.Delay(150);
        Report("move back", holiday.Window?.RectPx == Expected(false), $"panel={panel.WindowRectPx} decoration={holiday.Window?.RectPx}");

        panel.Pin(Variant(false, false, false, "christmas", shown: false));
        await Task.Delay(150);
        Report("hidden", !panel.IsVisible && holiday.Window?.IsVisible != true && !holiday.Animating, $"panelVisible={panel.IsVisible} decorationVisible={holiday.Window?.IsVisible == true} animating={holiday.Animating}");
        var back = Show(Variant(false, false, false, "christmas"));
        await Task.Delay(150);
        Report("shown again", holiday.Window?.IsVisible == true && holiday.Window?.RectPx == Expected(false) && back == start, $"panel={back} decoration={holiday.Window?.RectPx}");
        panel.Pin(Variant(false, false, false, "christmas") with { Panel = new FloatingPanelState() });
        await Task.Delay(150);
        Report("theme off", holiday.Window?.IsVisible != true && !holiday.Animating, $"decorationVisible={holiday.Window?.IsVisible == true} animating={holiday.Animating}");

        var originSaves = new List<Point>();
        var pendingX = double.NaN;
        void OnSent(EngineCommand command)
        {
            if (command is not SetSettingCommand { Value: { } value } setting) return;
            if (setting.Key == SettingKeys.PanelOriginX) pendingX = value.GetValue<int>();
            if (setting.Key == SettingKeys.PanelOriginY) originSaves.Add(new Point(pendingX, value.GetValue<int>()));
        }
        session.Sent += OnSent;
        var corner = Work().TopLeft;
        panel.Pin(Variant(false, false, false, "christmas", shown: false, saved: corner));
        var edge = Show(Variant(false, false, false, "christmas", saved: corner));
        await Task.Delay(150);
        var work = Work();
        var hatRect = holiday.Window?.RectPx ?? Rect.Empty;
        var reach = PanelPlacement.ToPx(HolidayLayout.Area(false), VisualTreeHelper.GetDpi(panel.Window!).DpiScaleX);
        Report("edge start", edge.TopLeft == new Point(corner.X - reach.X, corner.Y - reach.Y) && hatRect.TopLeft == corner && Inside(hatRect, work) && hatRect == Expected(false) && panel.AnchorPx == corner,
            $"saved={corner} panel={edge} decoration={hatRect} work={work} reach={reach} anchor={panel.AnchorPx}");
        var plainEdge = Show(Variant(false, false, false, null, saved: corner));
        await Task.Delay(150);
        Report("edge hat off", plainEdge.TopLeft == corner && holiday.Window?.IsVisible != true && originSaves.Count == 0,
            $"panel={plainEdge} saved={corner} originSaves={originSaves.Count}");
        foreach (var (horizontal, minimized) in new[] { (true, false), (false, true), (true, true), (false, false) })
        {
            var flipped = Show(Variant(horizontal, false, minimized, "christmas", saved: corner));
            await Task.Delay(150);
            var flippedHat = holiday.Window?.RectPx ?? Rect.Empty;
            var layout = $"{(horizontal ? "horizontal" : "vertical")}{(minimized ? " minimized" : "")}";
            var unpushed = originSaves.All(save => save.Y == corner.Y);
            Report($"edge {layout}", Inside(flippedHat, Work()) && Inside(flipped, Work()) && flippedHat == Expected(horizontal) && flippedHat.Top == work.Top && unpushed,
                $"panel={flipped} decoration={flippedHat} work={Work()} anchor={panel.AnchorPx} saves=[{string.Join(" ", originSaves)}]");
        }
        originSaves.Clear();
        panel.Pin(Variant(false, false, false, "christmas", shown: false, saved: corner));
        Show(Variant(false, false, false, "christmas", saved: corner));
        panel.DisplaysChanged();
        await Task.Delay(150);
        Report("edge screen change", panel.WindowRectPx.TopLeft == edge.TopLeft && holiday.Window?.RectPx.TopLeft == corner && panel.AnchorPx == corner,
            $"panel={panel.WindowRectPx} decoration={holiday.Window?.RectPx} anchor={panel.AnchorPx}");
        var back2 = Show(Variant(false, false, false, null, saved: corner));
        Report("edge hat off again", back2.TopLeft == corner && originSaves.Count == 0, $"panel={back2} originSaves={originSaves.Count}");

        var middle = new Point(work.Left + work.Width / 2, work.Top + work.Height / 2);
        panel.Pin(Variant(false, false, false, "christmas", shown: false, saved: middle));
        var dragFrom = Show(Variant(false, false, false, "christmas", saved: middle));
        await Task.Delay(150);
        var grab = new Point(dragFrom.X + 10, dragFrom.Y + 10);
        panel.Window!.SimulateDrag(grab, new Point(grab.X - 50, work.Top - 200));
        await Task.Delay(150);
        var dragged = panel.WindowRectPx;
        var draggedHat = holiday.Window?.RectPx ?? Rect.Empty;
        var savedDrag = originSaves.LastOrDefault();
        Report("edge drag", draggedHat.Top == work.Top && Inside(draggedHat, work) && dragged.X == dragFrom.X - 50 && savedDrag == dragged.TopLeft && panel.AnchorPx == dragged.TopLeft,
            $"from={dragFrom} panel={dragged} decoration={draggedHat} work={work} saved={savedDrag} saves={originSaves.Count}");
        var afterDrag = Show(Variant(false, false, false, null, saved: savedDrag));
        await Task.Delay(150);
        Report("edge drag hat off", afterDrag.TopLeft == dragged.TopLeft, $"panel={afterDrag} dragged={dragged.TopLeft}");
        var echoed = await Until(() => SettingValues.OptionalNumber(session.State?.Settings, SettingKeys.PanelOriginY) == savedDrag.Y, TimeSpan.FromSeconds(5));
        Report("edge drag saved", echoed && SettingValues.OptionalNumber(session.State?.Settings, SettingKeys.PanelOriginX) == savedDrag.X,
            $"engineSaved={SettingValues.OptionalNumber(session.State?.Settings, SettingKeys.PanelOriginX)},{SettingValues.OptionalNumber(session.State?.Settings, SettingKeys.PanelOriginY)}");
        session.Sent -= OnSent;

        if (int.TryParse(Environment.GetEnvironmentVariable("GAS_UI_SELFTEST_HOLD"), out var hold) && hold > 0)
        {
            foreach (var (theme, animate) in new[] { ("christmas", false), ((string?)null, true), ("christmas", true), ("christmas", false) })
            {
                holiday.AnimationsOn = () => animate;
                Show(Variant(false, false, false, theme));
                await Task.Delay(1000);
                var process = System.Diagnostics.Process.GetCurrentProcess();
                var before = process.TotalProcessorTime;
                var end = DateTime.UtcNow.AddSeconds(hold);
                var again = 0;
                while (DateTime.UtcNow < end)
                {
                    await Task.Delay(1000);
                    if (theme is null || holiday.Window?.IsVisible == true) continue;
                    Show(Variant(false, false, false, theme));
                    again++;
                }
                process.Refresh();
                var used = process.TotalProcessorTime - before;
                UiLog.Write($"selftest: holiday cpu theme={theme ?? "none"} animating={holiday.Animating} reshown={again} {used.TotalMilliseconds:0}ms over {hold}s = {used.TotalMilliseconds / (hold * 10.0):0.00}% of one core");
            }
        }

        panel.Pin(null);
        panel.Update(session.State);
        await Task.Delay(300);
        var forced = Environment.GetEnvironmentVariable("GAS_DEBUG_THEME");
        var engineTheme = session.State?.Panel.SeasonalTheme;
        var wanted = forced?.ToLowerInvariant() switch
        {
            "christmas" => "christmas",
            "newyear" => "newYear",
            "none" => null,
            _ => engineTheme,
        };
        var greeting = wanted switch { "christmas" => "holiday-christmas", "newYear" => "holiday-newyear", _ => "sidebar" };
        bool Decorated() => holiday.Window?.IsVisible == true;
        string FirstItem() => session.State?.WhatsNew.Items.FirstOrDefault()?.Icon ?? "-";
        Report("engine", engineTheme == wanted && Decorated() == (engineTheme is not null) && FirstItem() == greeting,
            $"forced={forced ?? "-"} engineTheme={engineTheme ?? "none"} decorationVisible={Decorated()} whatsNewFirst={FirstItem()}");
        var decoration = SettingValues.Bool(session.State?.Settings, SettingKeys.HolidayDecoration, true);
        tray.Settings.SetBool(SettingKeys.HolidayDecoration, false);
        var off = await Until(() => !SettingValues.Bool(session.State?.Settings, SettingKeys.HolidayDecoration, true), TimeSpan.FromSeconds(5));
        await Task.Delay(300);
        Report("engine switch off", off && session.State?.Panel.SeasonalTheme is null && !Decorated() && !holiday.Animating && FirstItem() == greeting,
            $"echoed={off} engineTheme={session.State?.Panel.SeasonalTheme ?? "none"} decorationVisible={Decorated()} animating={holiday.Animating} whatsNewFirst={FirstItem()}");
        tray.Settings.SetBool(SettingKeys.HolidayDecoration, decoration);
        var on = await Until(() => SettingValues.Bool(session.State?.Settings, SettingKeys.HolidayDecoration, !decoration) == decoration, TimeSpan.FromSeconds(5));
        await Task.Delay(300);
        Report("engine switch on", on && session.State?.Panel.SeasonalTheme == engineTheme && Decorated() == (engineTheme is not null),
            $"echoed={on} engineTheme={session.State?.Panel.SeasonalTheme ?? "none"} decorationVisible={Decorated()}");
        UiLog.Write($"selftest: holiday failures={failures}");
        UiLog.Write("selftest: done");
        tray.Quit();
    }

    private static async Task RunUpdate(TrayApp tray)
    {
        var session = tray.Session;
        var failures = 0;
        void Report(string label, bool ok, string detail)
        {
            if (!ok) failures++;
            UiLog.Write($"selftest: update[{label}] {detail}{(ok ? "" : " FAIL")}");
        }
        session.Sent += command =>
        {
            if (command is UpdateCommand) UiLog.Write($"selftest: sent {command.Encode()}");
        };
        var available = await Until(() => session.State is { Providers.Count: > 0, Update.Phase: "available" }, TimeSpan.FromSeconds(30));
        var view = tray.Popup.View;
        tray.Popup.Open(null);
        await Task.Delay(700);
        var before = PopupRect(tray);
        var banner = view.UpdateSection.IsVisible;
        var buttons = view.UpdateButtons.Children.OfType<System.Windows.Controls.Button>().Select(button => button.Content as string).ToList();
        Report("available", available && banner && view.SettingsDot.IsVisible && session.State!.Tray.Dot && buttons.Count == 2,
            $"phase={session.State?.Update.Phase} version={session.State?.Update.Version} banner={banner} text={view.UpdateText.Text} buttons={string.Join("|", buttons)} gearDot={view.SettingsDot.IsVisible} trayDot={session.State?.Tray.Dot} panelDot={tray.Panel.Window?.View.Dot.IsVisible == true}");

        var later = view.UpdateButtons.Children.OfType<System.Windows.Controls.Button>().First();
        later.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, later));
        var idle = await Until(() => session.State?.Update.Phase == "idle", TimeSpan.FromSeconds(5));
        await Task.Delay(700);
        var after = PopupRect(tray);
        var anchored = Math.Abs(before.Bottom - after.Bottom) <= 1 && after.Height < before.Height;
        var stored = SettingValues.Text(session.State?.Settings, "skippedUpdateVersion", "(not in state)");
        Report("later", idle && !view.UpdateSection.IsVisible && !view.SettingsDot.IsVisible && anchored,
            $"phase={session.State?.Update.Phase} bannerHidden={!view.UpdateSection.IsVisible} gearDot={view.SettingsDot.IsVisible} trayDot={session.State?.Tray.Dot} whatsNewUnseen={session.State?.WhatsNew.Unseen} rect={before}->{after} anchored={anchored} skipped={stored}");
        tray.Popup.HidePopup();

        var stateDir = Environment.GetEnvironmentVariable("GAS_STATE_DIR");
        var onDisk = Directory.Exists(stateDir) && Directory.EnumerateFiles(stateDir, "settings.json", SearchOption.AllDirectories)
            .Any(file => File.ReadAllText(file).Contains("\"skippedUpdateVersion\"", StringComparison.Ordinal));
        Report("skip stored", onDisk, $"settingsJsonHasSkip={onDisk}");

        tray.OpenSettings();
        await Task.Delay(800);
        var settings = tray.SettingsWindow!.View;
        var check = settings.CheckButton;
        Report("settings idle", check.IsEnabled && settings.UpdateStatus.IsVisible && !settings.InstallButton.IsVisible,
            $"check={check.Content} enabled={check.IsEnabled} status={settings.UpdateStatus.Text}");
        check.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent, check));
        var back = await Until(() => session.State?.Update.Phase == "available", TimeSpan.FromSeconds(10));
        await Task.Delay(500);
        Report("manual check", back && settings.InstallButton.IsVisible && !settings.UpdateStatus.IsVisible,
            $"phase={session.State?.Update.Phase} install={settings.InstallButton.Content} installShown={settings.InstallButton.IsVisible} trayDot={session.State?.Tray.Dot}");
        tray.SettingsWindow?.Close();
        tray.Popup.Open(null);
        await Task.Delay(700);
        Report("banner back", view.UpdateSection.IsVisible && view.SettingsDot.IsVisible, $"banner={view.UpdateSection.IsVisible} gearDot={view.SettingsDot.IsVisible}");
        tray.Popup.HidePopup();

        UiLog.Write($"selftest: update failures={failures}");
        UiLog.Write("selftest: done");
        tray.Quit();
    }

    private static async Task RunInstallerQuit(TrayApp tray)
    {
        var session = tray.Session;
        await Until(() => session.State is { Providers.Count: > 0 }, TimeSpan.FromSeconds(30));
        tray.OpenSettings();
        tray.Popup.Open(null);
        await Task.Delay(500);
        var quitEvent = SingleInstance.Names(Environment.GetEnvironmentVariable("GAS_STATE_DIR")).QuitEvent;
        _ = Task.Run(async () =>
        {
            await Task.Delay(1500);
            using var signal = EventWaitHandle.OpenExisting(quitEvent);
            UiLog.Write($"selftest: installerquit signalling phase={session.State?.Update.Phase} confirmOpen={Application.Current.Dispatcher.Invoke(() => Application.Current.Windows.Count)}");
            signal.Set();
        });
        tray.ConfirmQuit();
        UiLog.Write("selftest: installerquit confirmation closed");
    }

    private static Rect PopupRect(TrayApp tray)
    {
        tray.Popup.UpdateLayout();
        return WindowNative.WindowRectPx(new WindowInteropHelper(tray.Popup).Handle);
    }

    private static Protocol.SetupRow? Row(TrayApp tray, string provider) =>
        tray.Session.State?.Setup?.Rows.FirstOrDefault(row => row.Provider == provider);

    private static void LogRows(TrayApp tray, string label)
    {
        var rows = tray.Session.State?.Setup?.Rows ?? [];
        var text = string.Join("; ", rows.Select(row => $"{row.Provider}={row.Kind}[{string.Join(",", row.Buttons.Select(button => button.Id))}]"));
        UiLog.Write($"selftest: setup {label} rows {text}");
    }

    private static Task Flip(TrayApp tray, string key, Action? whileFlipped = null) =>
        Flip(tray, key, () =>
        {
            whileFlipped?.Invoke();
            return Task.CompletedTask;
        });

    private static async Task Flip(TrayApp tray, string key, Func<Task> whileFlipped)
    {
        var settings = tray.Session.State?.Settings;
        var before = SettingValues.Bool(settings, key, false);
        tray.Settings.SetBool(key, !before);
        var echoed = await Until(() => SettingValues.Bool(tray.Session.State?.Settings, key, before) == !before, TimeSpan.FromSeconds(5));
        UiLog.Write($"selftest: {key} {before}->{!before} echoed={echoed}");
        await Task.Delay(700);
        await whileFlipped();
        tray.Settings.SetBool(key, before);
        var back = await Until(() => SettingValues.Bool(tray.Session.State?.Settings, key, !before) == before, TimeSpan.FromSeconds(5));
        UiLog.Write($"selftest: {key} back to {before} echoed={back}");
        await Task.Delay(500);
    }

    private static async Task CheckClicks(TrayApp tray, string layout, Point topRight)
    {
        await CheckClick(tray, layout, "pill", tray.Panel.PillClicked, SettingKeys.PanelMinimized, SettingKeys.PanelHorizontal, topRight);
        await CheckClick(tray, layout, "strip", tray.Panel.EdgeClicked, SettingKeys.PanelHorizontal, SettingKeys.PanelMinimized, topRight);
    }

    private static async Task CheckClick(TrayApp tray, string layout, string target, Action click, string flips, string keeps, Point topRight)
    {
        var start = SettingValues.Bool(tray.Session.State?.Settings, flips, false);
        var kept = SettingValues.Bool(tray.Session.State?.Settings, keeps, false);
        foreach (var expected in new[] { !start, start })
        {
            click();
            var echoed = await Until(() => SettingValues.Bool(tray.Session.State?.Settings, flips, !expected) == expected, TimeSpan.FromSeconds(5));
            await Task.Delay(700);
            var otherKept = SettingValues.Bool(tray.Session.State?.Settings, keeps, !kept) == kept;
            UiLog.Write($"selftest: {target} click [{layout}] {flips}->{expected} echoed={echoed} {keeps}Kept={otherKept}");
            if (!echoed || !otherKept) UiLog.Write($"selftest: FAIL {target} click [{layout}]");
            CheckPanel(tray, $"{target} click {layout} {flips}={expected}", topRight);
        }
    }
    private static async Task CheckSidebar(TrayApp tray)
    {
        var count = Settings.SettingsSections.All.Count;
        await Task.Delay(500);
        Log(tray.SettingsWindow!, "opened", 0);
        foreach (var animated in new[] { true, false })
        {
            var order = Enumerable.Range(0, count).Concat(Enumerable.Range(0, count).Reverse()).Concat([3, 1, 4]);
            foreach (var index in order)
            {
                var window = tray.SettingsWindow!;
                window.Page.Navigator.AnimationsOn = () => animated;
                var items = window.Page.Sidebar.Items;
                if (items.SelectedIndex == index) window.Page.Navigator.Go(index);
                else items.SelectedIndex = index;
                await Task.Delay(60);
                var during = window.Page.Navigator.Highlighted;
                await Task.Delay(400);
                Log(window, $"{(animated ? "animated" : "instant")} item {index} during={during}", index, during == index && !window.Page.Navigator.Place.ByHand);
            }
        }
        var page = tray.SettingsWindow!.Page;
        page.Scroll.ScrollToEnd();
        await Task.Delay(300);
        Log(tray.SettingsWindow!, "hand scroll to end", count - 1, page.Navigator.Place.ByHand);
        page.Scroll.ScrollToHome();
        await Task.Delay(300);
        Log(tray.SettingsWindow!, "hand scroll to top", 0, page.Navigator.Place.ByHand);
        page.Navigator.AnimationsOn = () => true;
        page.Navigator.Go(4);
        await Task.Delay(400);
        var offset = page.Scroll.VerticalOffset;
        tray.SettingsWindow!.Close();
        await Task.Delay(300);
        tray.OpenSettings();
        await Task.Delay(600);
        var back = tray.SettingsWindow!.Page.Scroll.VerticalOffset;
        Log(tray.SettingsWindow!, $"reopened offset={offset:0.#}->{back:0.#}", 4, Math.Abs(offset - back) < 1);
    }

    private static void Log(Settings.SettingsWindow window, string label, int expected, bool ok = true)
    {
        var page = window.Page;
        var highlighted = page.Navigator.Highlighted;
        var pass = ok && highlighted == expected;
        UiLog.Write($"selftest: sidebar[{label}] highlighted={highlighted} expected={expected} byHand={page.Navigator.Place.ByHand} offset={page.Scroll.VerticalOffset:0.#}/{page.Scroll.ScrollableHeight:0.#}{(pass ? "" : " FAIL")}");
    }

    private static Point CheckPanel(TrayApp tray, string label, Point? topRight)
    {
        var panel = tray.Panel;
        var window = panel.Window;
        if (window is null)
        {
            UiLog.Write($"selftest: FAIL panel[{label}] has no window");
            return default;
        }
        window.UpdateLayout();
        var rect = panel.WindowRectPx;
        var content = window.ContentSizePx;
        var fits = Math.Abs(rect.Width - content.Width) <= 1 && Math.Abs(rect.Height - content.Height) <= 1;
        var corner = new Point(rect.Right, rect.Top);
        var kept = topRight is not { } expected || (Math.Abs(expected.X - corner.X) <= 1 && Math.Abs(expected.Y - corner.Y) <= 1);
        var settings = tray.Session.State?.Settings;
        var saved = SettingValues.OptionalNumber(settings, SettingKeys.PanelOriginX) is { } x && SettingValues.OptionalNumber(settings, SettingKeys.PanelOriginY) is { } y
            ? new Point(x, y)
            : (Point?)null;
        var screens = WindowNative.Screens();
        var placed = PanelPlacement.Place(saved ?? PanelPlacement.Default(rect.Size, screens), rect.Size, screens, panel.DecorationDip) == rect.TopLeft;
        UiLog.Write($"selftest: panel[{label}] visible={panel.IsVisible} glass={window.Glass} rect={rect.X},{rect.Y},{rect.Width},{rect.Height} content={content.Width}x{content.Height} fits={fits} topRight={corner.X},{corner.Y} kept={kept} saved={saved?.ToString() ?? "none"} placed={placed}");
        if (!fits || !kept || !placed) UiLog.Write($"selftest: FAIL panel[{label}]");
        return corner;
    }

    private static async Task CheckSavedPosition(TrayApp tray)
    {
        var session = tray.Session;
        var origin = new Point(1200, 600);
        foreach (var command in PanelDrag.SaveCommands(origin)) session.Send(command);
        await Until(() => SettingValues.OptionalNumber(session.State?.Settings, SettingKeys.PanelOriginY) == origin.Y, TimeSpan.FromSeconds(5));
        tray.Settings.SetBool(SettingKeys.ShowDesktopPanel, false);
        await Until(() => !tray.Panel.IsVisible, TimeSpan.FromSeconds(5));
        tray.Settings.SetBool(SettingKeys.ShowDesktopPanel, true);
        await Until(() => tray.Panel.IsVisible, TimeSpan.FromSeconds(5));
        await Task.Delay(700);
        var topRight = CheckPanel(tray, "saved", null);
        await Flip(tray, SettingKeys.PanelExtended, () => CheckPanel(tray, "saved extended", topRight));
        await Flip(tray, SettingKeys.PanelHorizontal, () => CheckPanel(tray, "saved horizontal", topRight));
        await Flip(tray, SettingKeys.PanelMinimized, () => CheckPanel(tray, "saved minimized", topRight));
        CheckPanel(tray, "saved back", topRight);
    }

    private static async Task CheckPopup(TrayApp tray, string label, Action open)
    {
        var popup = tray.Popup;
        await Task.Delay(400);
        open();
        await Task.Delay(700);
        popup.UpdateLayout();
        var rect = WindowNative.WindowRectPx(new WindowInteropHelper(popup).Handle);
        var dpi = VisualTreeHelper.GetDpi(popup);
        var content = new Size(Math.Round(popup.View.DesiredSize.Width * dpi.DpiScaleX), Math.Round(popup.View.DesiredSize.Height * dpi.DpiScaleY));
        var fits = popup.IsVisible && Math.Abs(rect.Width - content.Width) <= 1 && Math.Abs(rect.Height - content.Height) <= 1;
        UiLog.Write($"selftest: popup[{label}] visible={popup.IsVisible} rect={rect.X},{rect.Y},{rect.Width},{rect.Height} content={content.Width}x{content.Height} fits={fits}");
        if (!fits) UiLog.Write($"selftest: FAIL popup[{label}]");
        popup.HidePopup();
    }

    private static async Task<bool> Until(Func<bool> condition, TimeSpan timeout)
    {
        var end = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < end)
        {
            if (condition()) return true;
            await Task.Delay(50);
        }
        return condition();
    }
}
#endif
