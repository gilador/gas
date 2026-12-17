using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Gas.Core;
using Gas.Engine;
using Gas.Panel;
using Gas.Popup;
using Gas.Protocol;
using Gas.Settings;
using Gas.Setup;
using Gas.Theme;
using Gas.Tray;
using Gas.WhatsNew;

namespace Gas.Snapshot;

public static class SnapshotRunner
{
    private const double PopupScale = 2;
    private const double SettingsScale = 1.5;
    private const double SettingsWidth = 480;
    private static readonly Size WindowFrame = new(16, 39);
    private const double SetupScale = 1.5;
    private const double PanelScale = 3;
    private const int SheetZoom = 8;
    private static readonly int[] TraySizes = [16, 24, 32];
    private static readonly double[] HolidayScales = [1, 1.5, 1.75];

    public static async Task<int> Run(Application app, string outDir, string? statePath)
    {
        StateMessage? state;
        if (statePath is not null)
        {
            state = MessageDecoder.TryDecode(await File.ReadAllTextAsync(statePath)) as StateMessage;
            if (state is null) return 2;
        }
        else
        {
            state = await StateFromEngine(app, TimeSpan.FromSeconds(30));
            if (state is null) return 3;
        }

        Directory.CreateDirectory(outDir);
        var hooks = new UiHooks { OpenSettings = () => { }, OpenSetup = () => { }, SignIn = _ => { }, SetUp = _ => { }, HasFloatingPanel = true };
        var status = new EngineStatus(EngineStatusKind.Running);
        foreach (var theme in new[] { ThemePalette.Light, ThemePalette.Dark })
        {
            var model = PopupModel.Build(state, status, stale: false, engineRunning: true, hooks, theme, DateTimeOffset.UtcNow);
            Save(RenderPopup(model, theme), Path.Combine(outDir, $"popup-{Name(theme.Kind)}.png"));
            var unseen = state with { WhatsNew = state.WhatsNew with { Unseen = true } };
            var row = PopupModel.Build(unseen, status, stale: false, engineRunning: true, hooks, theme, DateTimeOffset.UtcNow);
            Save(RenderPopup(row, theme), Path.Combine(outDir, $"popup-whatsnew-row-{Name(theme.Kind)}.png"));
            var open = PopupModel.Build(unseen, status, stale: false, engineRunning: true, hooks, theme, DateTimeOffset.UtcNow, whatsNewOpen: true);
            Save(RenderPopup(open, theme), Path.Combine(outDir, $"popup-whatsnew-open-{Name(theme.Kind)}.png"));
            Save(RenderWhatsNewWindow(WhatsNewContent.Build(state.WhatsNew), theme), Path.Combine(outDir, $"whatsnew-window-{Name(theme.Kind)}.png"));
            Save(RenderSettings(state, theme), Path.Combine(outDir, $"settings-{Name(theme.Kind)}.png"));
            Save(RenderSettingsGeneral(state, theme), Path.Combine(outDir, $"settings-general-{Name(theme.Kind)}.png"));
            foreach (var (size, window) in new[] { ("default", new Size(SettingsWindow.DefaultWidth, SettingsWindow.DefaultHeight)), ("min", new Size(SettingsWindow.MinimumWidth, SettingsWindow.MinimumHeight)) })
            {
                foreach (var end in new[] { false, true })
                {
                    var name = $"settings-window-{size}-{(end ? "end" : "top")}-{Name(theme.Kind)}.png";
                    Save(RenderSettingsWindow(state, theme, window, end), Path.Combine(outDir, name));
                }
            }
            if (state.Setup is { } setup) Save(RenderSetup(setup, theme), Path.Combine(outDir, $"setup-{Name(theme.Kind)}.png"));
            var panel = PanelModel.Build(state, theme);
            foreach (var horizontal in new[] { false, true })
            {
                foreach (var extended in new[] { false, true })
                {
                    var variant = panel with { Horizontal = horizontal, Extended = extended };
                    var name = $"panel-{(horizontal ? "horizontal" : "vertical")}-{(extended ? "double" : "single")}-{Name(theme.Kind)}.png";
                    Save(RenderPanel(variant, theme, alertOn: false), Path.Combine(outDir, name));
                }
                var minimized = panel with { Horizontal = horizontal, Extended = false, Minimized = true };
                var orientation = horizontal ? "horizontal" : "vertical";
                Save(RenderPanel(minimized, theme, alertOn: false), Path.Combine(outDir, $"panel-{orientation}-minimized-{Name(theme.Kind)}.png"));
                Save(RenderPanel(panel with { Horizontal = horizontal, Dot = true }, theme, alertOn: false), Path.Combine(outDir, $"panel-dot-{orientation}-{Name(theme.Kind)}.png"));
                Save(RenderPanel(minimized with { Dot = true }, theme, alertOn: false, PanelPart.Pill), Path.Combine(outDir, $"panel-dot-hover-{orientation}-minimized-{Name(theme.Kind)}.png"));
                foreach (var target in new[] { PanelPart.Edge, PanelPart.Pill })
                {
                    var hover = target == PanelPart.Pill ? "pill" : "strip";
                    Save(RenderPanel(panel with { Horizontal = horizontal }, theme, alertOn: false, target), Path.Combine(outDir, $"panel-hover-{hover}-{orientation}-bars-{Name(theme.Kind)}.png"));
                    Save(RenderPanel(minimized, theme, alertOn: false, target), Path.Combine(outDir, $"panel-hover-{hover}-{orientation}-minimized-{Name(theme.Kind)}.png"));
                }
            }
            foreach (var season in new[] { SeasonalTheme.Christmas, SeasonalTheme.NewYear })
            {
                var layouts = new (string Name, PanelModel Model)[]
                {
                    ("vertical", panel with { Horizontal = false, Extended = false, Minimized = false }),
                    ("horizontal", panel with { Horizontal = true, Extended = false, Minimized = false }),
                    ("double", panel with { Horizontal = false, Extended = true, Minimized = false }),
                    ("horizontal-double", panel with { Horizontal = true, Extended = true, Minimized = false }),
                    ("minimized", panel with { Horizontal = false, Extended = false, Minimized = true }),
                    ("horizontal-minimized", panel with { Horizontal = true, Extended = false, Minimized = true }),
                };
                foreach (var (layout, look) in layouts)
                {
                    foreach (var scale in HolidayScales)
                    {
                        var name = $"holiday-{Name(season)}-{layout}-{Name(theme.Kind)}@{scale * 100:0}.png";
                        Save(RenderHoliday(look with { Seasonal = season, Dot = false }, theme, scale), Path.Combine(outDir, name));
                    }
                }
                foreach (var horizontal in new[] { false, true })
                {
                    var dotted = panel with { Horizontal = horizontal, Seasonal = season, Dot = true };
                    var orientation = horizontal ? "horizontal" : "vertical";
                    Save(RenderHoliday(dotted, theme, 1.5), Path.Combine(outDir, $"holiday-{Name(season)}-dot-{orientation}-{Name(theme.Kind)}@150.png"));
                    Save(RenderHoliday(dotted, theme, PanelScale), Path.Combine(outDir, $"holiday-{Name(season)}-dot-{orientation}-{Name(theme.Kind)}-zoom.png"));
                }
            }
            if (state.Providers.Any(provider => provider.Alert is not null))
            {
                Save(RenderPanel(panel, theme, alertOn: true), Path.Combine(outDir, $"panel-alert-{Name(theme.Kind)}.png"));
            }
        }

        var content = TrayContent.From(state.Tray);
        foreach (var taskbar in new[] { ThemeKind.Dark, ThemeKind.Light })
        {
            foreach (var size in TraySizes)
            {
                Save(RenderTray(content, size, taskbar, 1), Path.Combine(outDir, $"tray-{size}-{Name(taskbar)}.png"));
            }
            Save(RenderTraySheet(content, taskbar), Path.Combine(outDir, $"tray-sheet-{Name(taskbar)}.png"));
        }
        return 0;
    }

    private static async Task<StateMessage?> StateFromEngine(Application app, TimeSpan timeout)
    {
        var launch = EngineLaunch.Resolve(AppContext.BaseDirectory, AppVersion.Current, Environment.GetEnvironmentVariable);
        var client = new EngineClient(launch, action => app.Dispatcher.BeginInvoke(action));
        var found = new TaskCompletionSource<StateMessage?>();
        StateMessage? latest = null;
        client.MessageReceived += message =>
        {
            if (message is not StateMessage { Providers.Count: > 0 } state) return;
            latest = state;
            if (state.Setup is not { Busy: true }) found.TrySetResult(state);
        };
        client.StatusChanged += status =>
        {
            if (status.Kind is EngineStatusKind.Missing or EngineStatusKind.Incompatible) found.TrySetResult(null);
        };
        client.Start();
        var winner = await Task.WhenAny(found.Task, Task.Delay(timeout));
        client.Stop(TimeSpan.FromSeconds(2));
        return winner == found.Task ? found.Task.Result : latest;
    }

    private static BitmapSource RenderPopup(PopupModel model, ThemePalette theme)
    {
        var view = new PopupView();
        view.ApplyTheme(theme);
        view.Show(model);
        var host = new Border { Background = theme.Backdrop, Child = view };
        return RenderElement(host, PopupScale);
    }

    private static BitmapSource RenderSettings(StateMessage state, ThemePalette theme)
    {
        var model = new SettingsModel(_ => { }, () => DateTimeOffset.UtcNow, (_, _) => { });
        model.Accept(state);
        var view = new SettingsView { Width = SettingsWidth, ShowSetup = true };
        view.ApplyTheme(theme);
        view.Render(model);
        return RenderElement(view, SettingsScale);
    }

    private static BitmapSource RenderSettingsGeneral(StateMessage state, ThemePalette theme)
    {
        var model = new SettingsModel(_ => { }, () => DateTimeOffset.UtcNow, (_, _) => { });
        model.Accept(state);
        var view = new SettingsView { Width = SettingsWidth, ShowSetup = true };
        view.ApplyTheme(theme);
        view.Render(model);
        var full = RenderElement(view, SettingsScale);
        var section = view.Sections[0];
        var bottom = section.TranslatePoint(new Point(0, section.ActualHeight), view).Y + 16;
        var height = Math.Min(full.PixelHeight, (int)Math.Ceiling(bottom * SettingsScale));
        var cropped = new CroppedBitmap(full, new Int32Rect(0, 0, full.PixelWidth, height));
        cropped.Freeze();
        return cropped;
    }

    private static BitmapSource RenderSettingsWindow(StateMessage state, ThemePalette theme, Size window, bool end)
    {
        var model = new SettingsModel(_ => { }, () => DateTimeOffset.UtcNow, (_, _) => { });
        model.Accept(state);
        var page = new SettingsPage(theme) { Width = window.Width - WindowFrame.Width, Height = window.Height - WindowFrame.Height };
        page.View.ShowSetup = true;
        page.View.Render(model);
        var host = new Border { Background = theme.WindowBackground, Child = page };
        host.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        host.Arrange(new Rect(host.DesiredSize));
        host.UpdateLayout();
        if (end) page.Scroll.ScrollToEnd();
        host.UpdateLayout();
        return RenderElement(host, SettingsScale);
    }

    private static BitmapSource RenderSetup(SetupState setup, ThemePalette theme)
    {
        var view = new SetupView { Width = SetupWindow.ContentWidth };
        view.ApplyTheme(theme);
        view.Render(setup);
        return RenderElement(view, SetupScale);
    }

    private static BitmapSource RenderWhatsNewWindow(WhatsNewContent content, ThemePalette theme)
    {
        var view = new WhatsNewView { Width = WhatsNewWindow.ContentWidth };
        view.ApplyTheme(theme);
        view.Show(content);
        var host = new Border { Background = theme.WindowBackground, Child = view };
        return RenderElement(host, SetupScale);
    }

    private static BitmapSource RenderPanel(PanelModel model, ThemePalette theme, bool alertOn, PanelPart hover = PanelPart.Body)
    {
        var view = new PanelView();
        view.ApplyTheme(theme, glass: true);
        view.Show(model);
        if (alertOn) view.ShowBadgesOn();
        else view.Tick(DateTimeOffset.MaxValue);
        if (hover != PanelPart.Body) view.ShowControls(handle: true, edgeLit: hover == PanelPart.Edge, pillLit: hover == PanelPart.Pill);
        var host = new Border { Background = theme.StandIn, Padding = new Thickness(16), Child = view };
        return RenderElement(host, PanelScale);
    }

    private static BitmapSource RenderHoliday(PanelModel model, ThemePalette theme, double scale)
    {
        const double pad = 10;
        var view = new PanelView();
        view.ApplyTheme(theme, glass: true);
        view.Show(model);
        view.Tick(DateTimeOffset.MaxValue);
        view.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var art = new HolidayView();
        art.Show(model, theme.Kind);
        var area = HolidayLayout.Area(model.Horizontal);
        var canvas = new Canvas
        {
            Background = theme.StandIn,
            Width = Math.Ceiling(pad * 2 + Math.Max(-area.X + view.DesiredSize.Width, area.Width)),
            Height = Math.Ceiling(pad * 2 + Math.Max(-area.Y + view.DesiredSize.Height, area.Height)),
        };
        Canvas.SetLeft(view, pad - area.X);
        Canvas.SetTop(view, pad - area.Y);
        Canvas.SetLeft(art, pad);
        Canvas.SetTop(art, pad);
        canvas.Children.Add(view);
        canvas.Children.Add(art);
        return RenderElement(canvas, scale);
    }

    private static BitmapSource RenderTray(TrayContent content, int size, ThemeKind taskbar, int zoom)
    {
        var icon = TrayIconRenderer.Render(new TrayIconKey(content, size, taskbar));
        var image = new Image { Source = icon, Width = size * zoom, Height = size * zoom, Stretch = Stretch.Fill };
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.NearestNeighbor);
        var cell = new Border
        {
            Background = TaskbarBrush(taskbar),
            Padding = new Thickness(zoom == 1 ? 4 : 8),
            Child = image,
        };
        return RenderElement(cell, 1);
    }

    private static BitmapSource RenderTraySheet(TrayContent current, ThemeKind taskbar)
    {
        var variants = new[]
        {
            current,
            new TrayContent("7", "normal", false, false),
            new TrayContent("46", "normal", false, false),
            new TrayContent("72", "warning", false, false),
            new TrayContent("100", "normal", false, false),
            new TrayContent("9", "critical", true, false),
            new TrayContent("88", "critical", false, true),
            new TrayContent("–", "normal", false, false),
        };
        var grid = new StackPanel { Background = TaskbarBrush(taskbar) };
        foreach (var size in TraySizes)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(8) };
            foreach (var variant in variants)
            {
                var stack = new StackPanel { Margin = new Thickness(6, 0, 6, 0) };
                var icon = TrayIconRenderer.Render(new TrayIconKey(variant, size, taskbar));
                var big = new Image { Source = icon, Width = size * SheetZoom / 2.0, Height = size * SheetZoom / 2.0, Stretch = Stretch.Fill };
                RenderOptions.SetBitmapScalingMode(big, BitmapScalingMode.NearestNeighbor);
                var actual = new Image { Source = icon, Width = size, Height = size, Margin = new Thickness(0, 6, 0, 0), HorizontalAlignment = HorizontalAlignment.Left };
                stack.Children.Add(big);
                stack.Children.Add(actual);
                row.Children.Add(stack);
            }
            grid.Children.Add(row);
        }
        return RenderElement(grid, 1);
    }

    private static Brush TaskbarBrush(ThemeKind taskbar) =>
        new SolidColorBrush(taskbar == ThemeKind.Dark ? Color.FromRgb(0x1C, 0x1C, 0x1C) : Color.FromRgb(0xEE, 0xEE, 0xEE));

    private static BitmapSource RenderElement(FrameworkElement element, double scale)
    {
        element.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        element.Arrange(new Rect(element.DesiredSize));
        element.UpdateLayout();
        var width = (int)Math.Ceiling(element.ActualWidth * scale);
        var height = (int)Math.Ceiling(element.ActualHeight * scale);
        var bitmap = new RenderTargetBitmap(width, height, 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        bitmap.Render(element);
        bitmap.Freeze();
        return bitmap;
    }

    private static void Save(BitmapSource bitmap, string path)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var stream = File.Create(path);
        encoder.Save(stream);
    }

    private static string Name(SeasonalTheme season) => season == SeasonalTheme.Christmas ? "christmas" : "newyear";

    private static string Name(ThemeKind kind) => kind == ThemeKind.Dark ? "dark" : "light";
}
