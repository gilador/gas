using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

namespace Gas.Settings;

public sealed record SettingsPlace(double Offset, int? Clicked, bool ByHand);

public sealed class SectionNavigator
{
    private const double Same = 0.5;
    private static readonly TimeSpan Duration = TimeSpan.FromMilliseconds(200);
    private static readonly HashSet<Key> ScrollKeys = [Key.Up, Key.Down, Key.PageUp, Key.PageDown, Key.Home, Key.End, Key.Space];

    private readonly ScrollViewer _scroll;
    private readonly SettingsView _view;
    private readonly SettingsSidebar _sidebar;
    private readonly List<double> _own = new();
    private readonly Stopwatch _clock = new();
    private int? _clicked;
    private bool _byHand;
    private bool _animating;
    private Action? _arrived;
    private double _from;
    private double _to;

    public SectionNavigator(ScrollViewer scroll, SettingsView view, SettingsSidebar sidebar)
    {
        _scroll = scroll;
        _view = view;
        _sidebar = sidebar;
        sidebar.Activated += Go;
        scroll.ScrollChanged += OnScrollChanged;
        scroll.PreviewMouseWheel += (_, _) => ByHand();
        scroll.PreviewMouseDown += OnMouseDown;
        scroll.PreviewKeyDown += OnKeyDown;
        scroll.ManipulationStarted += (_, _) => ByHand();
        Update();
    }

    public Func<bool> AnimationsOn { get; set; } = () => SystemParameters.ClientAreaAnimation;

    public int Highlighted => _sidebar.Highlighted;

    public SettingsPlace Place => new(_animating ? _to : _scroll.VerticalOffset, _clicked, _byHand);

    public void Go(int index) => Go(index, null);

    public void Go(int index, Action? arrived)
    {
        var sections = _view.Sections;
        if (index < 0 || index >= sections.Count) return;
        _clicked = index;
        _byHand = false;
        _sidebar.Highlighted = index;
        var target = index == 0 ? 0 : Math.Clamp(Top(sections[index]), 0, _scroll.ScrollableHeight);
        var from = _animating ? _own.LastOrDefault(_scroll.VerticalOffset) : _scroll.VerticalOffset;
        if (!AnimationsOn() || Math.Abs(target - from) < 1)
        {
            Stop();
            ScrollOwn(target);
            arrived?.Invoke();
            return;
        }
        _from = from;
        _to = target;
        _arrived = arrived;
        _clock.Restart();
        if (_animating) return;
        _animating = true;
        CompositionTarget.Rendering += OnFrame;
    }

    public void Restore(SettingsPlace place)
    {
        _clicked = place.Clicked;
        _byHand = place.ByHand;
        ScrollOwn(Math.Clamp(place.Offset, 0, _scroll.ScrollableHeight));
        Update();
    }

    public void Stop()
    {
        _arrived = null;
        if (!_animating) return;
        _animating = false;
        _clock.Stop();
        CompositionTarget.Rendering -= OnFrame;
    }

    private void OnFrame(object? sender, EventArgs e)
    {
        var progress = Math.Min(1, _clock.Elapsed / Duration);
        var eased = 1 - Math.Pow(1 - progress, 3);
        ScrollOwn(_from + (_to - _from) * eased);
        if (progress < 1) return;
        var arrived = _arrived;
        Stop();
        arrived?.Invoke();
    }

    private void ScrollOwn(double offset)
    {
        _own.Add(offset);
        _scroll.ScrollToVerticalOffset(offset);
    }

    private void OnScrollChanged(object sender, ScrollChangedEventArgs e)
    {
        if (e.OriginalSource != _scroll) return;
        if (e.VerticalChange != 0 && !_own.Any(offset => Math.Abs(offset - _scroll.VerticalOffset) < Same)) ByHand();
        _own.Clear();
        Update();
    }

    private void OnMouseDown(object sender, MouseButtonEventArgs e)
    {
        for (var node = e.OriginalSource as DependencyObject; node is not null && node != _scroll; node = VisualTreeHelper.GetParent(node))
        {
            if (node is not ScrollBar) continue;
            ByHand();
            return;
        }
    }

    private void OnKeyDown(object sender, KeyEventArgs e)
    {
        if (!ScrollKeys.Contains(e.Key) || e.OriginalSource is Slider) return;
        if (e.Key == Key.Space && e.OriginalSource is ButtonBase) return;
        ByHand();
    }

    private void ByHand()
    {
        Stop();
        _byHand = true;
        Update();
    }

    private void Update()
    {
        var tops = _view.Sections.Select(Top).ToList();
        var index = SectionHighlight.Pick(tops, _scroll.VerticalOffset, _scroll.ViewportHeight, _scroll.ExtentHeight, _clicked, _byHand);
        if (index >= 0) _sidebar.Highlighted = index;
    }

    private double Top(FrameworkElement section) => section.TranslatePoint(default, _view).Y;
}
