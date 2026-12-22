using System.Runtime.InteropServices;
using Gas.Protocol;
using Gas.Theme;
using Forms = System.Windows.Forms;

namespace Gas.Tray;

public sealed class TrayIcon : IDisposable
{
    private const int SmallIconMetric = 49;

    private readonly Forms.NotifyIcon _notifyIcon;
    private readonly TrayIconCache<NativeIcon> _cache = new(key => NativeIcon.Create(TrayIconRenderer.Render(key)));
    private readonly Forms.ToolStripMenuItem _settingsItem;
    private readonly Func<Action?> _settingsHook;
    private TrayContent _content = new("–", "normal", false, false);

    public TrayIcon(Action refresh, Action quit, Func<Action?> settingsHook)
    {
        _settingsHook = settingsHook;
        _settingsItem = new Forms.ToolStripMenuItem("Settings…", null, (_, _) => _settingsHook()?.Invoke());
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add(new Forms.ToolStripMenuItem("Refresh", null, (_, _) => refresh()));
        menu.Items.Add(_settingsItem);
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add(new Forms.ToolStripMenuItem("Quit gas", null, (_, _) => quit()));
        menu.Opening += (_, _) => _settingsItem.Visible = _settingsHook() is not null;

        _notifyIcon = new Forms.NotifyIcon { ContextMenuStrip = menu, Text = "gas" };
        _notifyIcon.MouseClick += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Left) LeftClick?.Invoke();
        };
        Redraw();
        _notifyIcon.Visible = true;
    }

    public event Action? LeftClick;

    public void Update(TrayState tray)
    {
        _content = TrayContent.From(tray);
        var tooltip = TooltipText.Truncate(tray.Tooltip);
        if (_notifyIcon.Text != tooltip) _notifyIcon.Text = tooltip;
        Redraw();
    }

    public void Redraw()
    {
        var key = new TrayIconKey(_content, CurrentIconSize(), SystemTheme.Taskbar);
        if (!_cache.Update(key, out var replaced)) return;
        _notifyIcon.Icon = _cache.Current!.Icon;
        replaced?.Dispose();
    }

    public void ShowNotification(NotifyMessage message)
    {
        _notifyIcon.ShowBalloonTip(10_000, message.Title, message.Body, NotificationIcon(message.Level));
    }

    public static Forms.ToolTipIcon NotificationIcon(string level) => level switch
    {
        "critical" => Forms.ToolTipIcon.Error,
        "reset" => Forms.ToolTipIcon.Info,
        _ => Forms.ToolTipIcon.Warning,
    };

    public void ShowInfo(string title, string body) =>
        _notifyIcon.ShowBalloonTip(5_000, title, body, Forms.ToolTipIcon.Info);

    public void Dispose()
    {
        _notifyIcon.Visible = false;
        _notifyIcon.Icon = null;
        _notifyIcon.ContextMenuStrip?.Dispose();
        _notifyIcon.Dispose();
        _cache.Dispose();
    }

    public static int CurrentIconSize()
    {
        try
        {
            var tray = FindWindow("Shell_TrayWnd", null);
            var dpi = tray != IntPtr.Zero ? GetDpiForWindow(tray) : 0;
            if (dpi == 0) dpi = GetDpiForSystem();
            var size = GetSystemMetricsForDpi(SmallIconMetric, dpi);
            return size > 0 ? size : 16;
        }
        catch (EntryPointNotFoundException)
        {
            return 16;
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindow(string className, string? windowName);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr window);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForSystem();

    [DllImport("user32.dll")]
    private static extern int GetSystemMetricsForDpi(int index, uint dpi);
}
