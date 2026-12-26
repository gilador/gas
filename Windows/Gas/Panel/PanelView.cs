using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Documents;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using Path = System.Windows.Shapes.Path;
using Gas.Core;
using Gas.Theme;

namespace Gas.Panel;

public sealed class PanelView : UserControl
{
    public const double EdgeThickness = 12;
    public const double PillLength = 16;
    public const double PillReach = 4;
    private const double PillThickness = 5;
    private const double PillLitThickness = 6;
    private const double HandleRestOpacity = 0.65;
    public const double DotSize = 6;
    public const double DotInset = 5;
    private const double NarrowWidth = 44;
    private const double RowHeight = 26;
    private const double MinimumTextScale = 0.7;
    public const string ResetGlyph = "\uE895";
    private static readonly Duration GlowHalfPeriod = new(TimeSpan.FromSeconds(1.2));

    // Windows 11 rounds a backdrop window's corners to 8 and allows no other radius.
    private const double GlassRadius = 8;
    private const double Radius = 12;
    private const double BarWidth = 8;
    private const double BarHeight = 84;
    private const double TickWidth = BarWidth + 6;
    private const double SlotBarWidth = 14;
    private const double SlotBarHeight = BarHeight - 8;
    // WPF draws Segoe UI Variable SemiBold as regular; 12 bold matches SF 11 semibold on screen.
    private const double PercentSize = 12;

    private static readonly FontFamily TextFont = new("Segoe UI Variable Text, Segoe UI");
    private static readonly FontFamily IconFont = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    private readonly Grid _root = new();
    private readonly Border _fill = new() { BorderThickness = new Thickness(1) };
    private readonly StackPanel _strip = new();
    private readonly Border _edgeLight = new() { BorderThickness = new Thickness(3), IsHitTestVisible = false, Opacity = 0 };
    private readonly Border _edge = new() { Background = Brushes.Transparent };
    private readonly Border _handle = new() { Opacity = 0, IsHitTestVisible = false };
    private readonly Ellipse _dot = new()
    {
        Width = DotSize,
        Height = DotSize,
        Margin = new Thickness(DotInset),
        HorizontalAlignment = HorizontalAlignment.Left,
        VerticalAlignment = VerticalAlignment.Top,
        IsHitTestVisible = false,
    };
    private readonly Border _pill = new() { Background = Brushes.Transparent, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly List<(PanelItem Item, UIElement Badge)> _badges = new();
    private readonly List<FrameworkElement> _resetBadges = new();
    private readonly Dictionary<DependencyObject, string> _resetTargets = new();
    private ThemePalette _theme = ThemePalette.Dark;
    private PanelModel _model = new();
    private bool _glass = true;
    private bool _pointerInside;

    public PanelView()
    {
        FontFamily = TextFont;
        UseLayoutRounding = true;
        SnapsToDevicePixels = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        _pill.Child = _handle;
        _edge.Child = _pill;
        _root.Children.Add(_fill);
        _root.Children.Add(_strip);
        _root.Children.Add(_edgeLight);
        _root.Children.Add(_dot);
        _root.Children.Add(_edge);
        Content = _root;
        _edge.MouseEnter += (_, _) => UpdateHover();
        _edge.MouseLeave += (_, _) => UpdateHover();
        _pill.MouseEnter += (_, _) => UpdateHover();
        _pill.MouseLeave += (_, _) => UpdateHover();
        _root.SizeChanged += (_, _) => ClipEdgeLight();
        Apply();
    }

    public FrameworkElement EdgeBand => _edge;

    public FrameworkElement Pill => _pill;

    public FrameworkElement Dot => _dot;

    public IReadOnlyList<FrameworkElement> ResetBadges => _resetBadges;

    public PanelPart PartAt(Point point)
    {
        for (var node = VisualTreeHelper.HitTest(this, point)?.VisualHit; node is not null; node = VisualTreeHelper.GetParent(node))
        {
            if (node == _pill) return PanelPart.Pill;
            if (node == _edge) return PanelPart.Edge;
            if (_resetTargets.ContainsKey(node)) return PanelPart.Resets;
        }
        return PanelPart.Body;
    }

    public string? ResetsAt(Point point)
    {
        for (var node = VisualTreeHelper.HitTest(this, point)?.VisualHit; node is not null; node = VisualTreeHelper.GetParent(node))
        {
            if (node == _pill || node == _edge) return null;
            if (_resetTargets.TryGetValue(node, out var provider)) return provider;
        }
        return null;
    }

    public void ApplyTheme(ThemePalette theme, bool glass)
    {
        _theme = theme;
        _glass = glass;
        Apply();
    }

    public void Show(PanelModel model)
    {
        _model = model;
        Apply();
    }

    public void SetPointerInside(bool inside)
    {
        _pointerInside = inside;
        UpdateHover();
    }

    public void ShowControls(bool handle, bool edgeLit, bool pillLit = false)
    {
        _handle.Opacity = !handle ? 0 : pillLit ? 1 : HandleRestOpacity;
        var thickness = pillLit ? PillLitThickness : PillThickness;
        _handle.Width = _model.Horizontal ? thickness : PillLength;
        _handle.Height = _model.Horizontal ? PillLength : thickness;
        _handle.CornerRadius = new CornerRadius(thickness / 2);
        _edgeLight.Opacity = edgeLit ? 1 : 0;
    }

    public void Tick(DateTimeOffset now)
    {
        foreach (var (item, badge) in _badges)
        {
            var on = item.AlertStartedAt is { } start && PanelVisibility.BadgeOn(start, now, _model.BlinkPeriodSeconds, _model.Blinks);
            badge.Opacity = on ? 1 : 0;
        }
    }

    public void ShowBadgesOn()
    {
        foreach (var (_, badge) in _badges) badge.Opacity = 1;
    }

    private void UpdateHover() =>
        ShowControls(_pointerInside, _pointerInside && _edge.IsMouseOver && !_pill.IsMouseOver, _pointerInside && _pill.IsMouseOver);

    private void Apply()
    {
        var model = _model;
        var horizontal = model.Horizontal;
        Foreground = _theme.PanelText;
        _root.Opacity = model.ContentOpacity;
        _fill.Background = _glass ? _theme.PanelGlassTint : _theme.PanelSolidFill;
        _fill.BorderBrush = _glass ? _theme.PanelDivider : _theme.PanelBorder;
        _fill.CornerRadius = new CornerRadius(_glass ? GlassRadius : Radius);
        _edgeLight.CornerRadius = _fill.CornerRadius;
        _edgeLight.BorderBrush = _theme.PanelEdgeLight;
        _handle.Background = _theme.PanelHandle;
        _dot.Fill = _theme.Accent;
        _dot.Visibility = model.Dot ? Visibility.Visible : Visibility.Collapsed;
        _pill.Width = horizontal ? EdgeThickness : PillLength + 2 * PillReach;
        _pill.Height = horizontal ? PillLength + 2 * PillReach : EdgeThickness;
        _pill.ToolTip = model.Minimized ? "Click to show bars" : "Click to minimize";
        _handle.HorizontalAlignment = horizontal ? HorizontalAlignment.Left : HorizontalAlignment.Center;
        _handle.VerticalAlignment = horizontal ? VerticalAlignment.Center : VerticalAlignment.Bottom;
        _edge.Width = horizontal ? EdgeThickness : double.NaN;
        _edge.Height = horizontal ? double.NaN : EdgeThickness;
        _edge.HorizontalAlignment = horizontal ? HorizontalAlignment.Right : HorizontalAlignment.Stretch;
        _edge.VerticalAlignment = horizontal ? VerticalAlignment.Stretch : VerticalAlignment.Top;
        _edge.ToolTip = horizontal ? "Click for vertical layout" : "Click for horizontal layout";
        _root.Width = horizontal ? double.NaN : (model.Extended ? 80 : NarrowWidth);

        _strip.Orientation = horizontal ? Orientation.Horizontal : Orientation.Vertical;
        _strip.Margin = horizontal ? new Thickness(6, 7, 16, 7) : new Thickness(4, 10, 4, 10);
        _strip.Children.Clear();
        _badges.Clear();
        _resetBadges.Clear();
        _resetTargets.Clear();
        if (model.Items.Count == 0)
        {
            _strip.Children.Add(Line(new TextBlock
            {
                Text = "…",
                FontSize = 10,
                Foreground = _theme.PanelSecondary,
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
            }, 13));
        }
        for (var i = 0; i < model.Items.Count; i++)
        {
            if (i > 0) _strip.Children.Add(Divider(horizontal, model.Extended));
            _strip.Children.Add(Item(model.Items[i], horizontal, model.Extended, model.Minimized));
        }
        if (model.Items.Count > 0 && model.AgeText.Length > 0)
        {
            var divided = model.Items.Count > 1;
            if (divided) _strip.Children.Add(Divider(horizontal, model.Extended));
            _strip.Children.Add(Age(model.AgeText, horizontal, divided ? 0 : 6));
        }
        UpdateHover();
        ClipEdgeLight();
    }

    private void ClipEdgeLight()
    {
        var width = _root.ActualWidth;
        var height = _root.ActualHeight;
        if (width <= 0 || height <= 0) return;
        _edgeLight.Clip = _model.Horizontal
            ? new RectangleGeometry(new Rect(width - EdgeThickness, 0, EdgeThickness, height))
            : new RectangleGeometry(new Rect(0, 0, width, EdgeThickness));
    }

    private UIElement Divider(bool horizontal, bool extended) => new Rectangle
    {
        Fill = _theme.PanelDivider,
        Width = horizontal ? 1 : (extended ? 54 : 26),
        Height = horizontal ? RowHeight : 1,
        Margin = horizontal ? new Thickness(6, 0, 6, 0) : new Thickness(0, 6, 0, 6),
        HorizontalAlignment = HorizontalAlignment.Center,
        VerticalAlignment = VerticalAlignment.Center,
    };

    private UIElement Item(PanelItem item, bool horizontal, bool extended, bool minimized)
    {
        FrameworkElement body;
        if (horizontal)
        {
            var left = new StackPanel { Width = 24, VerticalAlignment = VerticalAlignment.Center };
            left.Children.Add(Icon(item));
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(4, 0, 4, 0) };
            row.Children.Add(left);
            if (minimized)
            {
                var number = MinimizedNumber(item, double.PositiveInfinity);
                number.Margin = new Thickness(7, 0, 0, 0);
                row.Children.Add(number);
            }
            else if (extended)
            {
                var bars = HorizontalDoubleBars(item);
                bars.Margin = new Thickness(7, 0, 0, 0);
                row.Children.Add(bars);
            }
            else
            {
                var bar = Rotated(SingleBar(item));
                bar.Margin = new Thickness(7, 3, 0, 3);
                row.Children.Add(bar);
                var percent = Percent(item.PercentText);
                percent.Margin = new Thickness(7, 0, 0, 0);
                row.Children.Add(percent);
            }
            if (item.ResetsText is not null)
            {
                var resets = ResetBadge(item);
                resets.Margin = new Thickness(7, 0, 0, 0);
                row.Children.Add(resets);
            }
            body = row;
        }
        else
        {
            var column = new StackPanel { Margin = new Thickness(0, 6, 0, 6), HorizontalAlignment = HorizontalAlignment.Center };
            column.Children.Add(Icon(item));
            if (minimized)
            {
                var number = MinimizedNumber(item, NarrowWidth - _strip.Margin.Left - _strip.Margin.Right);
                number.Margin = new Thickness(0, 4, 0, 0);
                column.Children.Add(number);
            }
            else if (extended)
            {
                var bars = VerticalDoubleBars(item);
                bars.Margin = new Thickness(0, 4, 0, 0);
                column.Children.Add(bars);
            }
            else
            {
                var percent = Percent(item.PercentText);
                percent.Margin = new Thickness(0, 4, 0, 0);
                column.Children.Add(percent);
                var bar = SingleBar(item);
                bar.Margin = new Thickness(0, 4, 0, 0);
                column.Children.Add(bar);
            }
            if (item.ResetsText is not null)
            {
                var resets = ResetBadge(item);
                resets.Margin = new Thickness(0, 4, 0, 0);
                column.Children.Add(resets);
            }
            body = column;
        }

        var cell = new Grid { Background = Brushes.Transparent };
        cell.Children.Add(body);
        if (item.StatusGlyph is { } glyph)
        {
            cell.Children.Add(new Border
            {
                Background = _theme.PanelStatusVeil,
                CornerRadius = new CornerRadius(8),
                IsHitTestVisible = false,
            });
            cell.Children.Add(new Border
            {
                Background = _theme.PanelStatusBox,
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(5),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                IsHitTestVisible = false,
                Child = new TextBlock
                {
                    Text = glyph,
                    FontFamily = IconFont,
                    FontSize = 12,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = item.StatusBrush,
                },
            });
        }
        if (!string.IsNullOrEmpty(item.HelpText))
        {
            cell.ToolTip = item.HelpText;
            ToolTipService.SetInitialShowDelay(cell, 500);
        }
        var group = new AutomationGroup { Child = cell };
        AutomationProperties.SetAutomationId(group, $"panel.provider.{item.Id}");
        AutomationProperties.SetName(group, item.Name);
        return group;
    }

    private FrameworkElement Icon(PanelItem item)
    {
        var grid = new Grid { Width = 14, Height = 14, HorizontalAlignment = HorizontalAlignment.Center };
        if (item.IconMask is { } mask)
        {
            grid.Children.Add(new Rectangle
            {
                Fill = item.IconBrush,
                OpacityMask = new ImageBrush(mask) { Stretch = Stretch.Uniform },
                RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = new ScaleTransform(item.IconScale, item.IconScale),
            });
        }
        else
        {
            grid.Children.Add(new TextBlock
            {
                Text = item.IconGlyph ?? "",
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                Foreground = item.IconBrush,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
        }
        FrameworkElement? badge = null;
        if (item.AlertBadge is { } kind)
        {
            badge = kind == "lowFuel" ? Pump(item.BadgeBrush) : new TextBlock
            {
                Text = "",
                FontFamily = IconFont,
                FontSize = 10,
                Foreground = item.BadgeBrush,
            };
            _badges.Add((item, badge));
        }
        else if (item.LowFuel)
        {
            badge = Pump(_theme.Orange);
        }
        if (badge is not null)
        {
            var canvas = new Canvas { ClipToBounds = false, IsHitTestVisible = false };
            Canvas.SetLeft(badge, 12);
            Canvas.SetTop(badge, -6);
            canvas.Children.Add(badge);
            grid.Children.Add(canvas);
        }
        return grid;
    }

    private FrameworkElement ResetBadge(PanelItem item)
    {
        var icon = new TextBlock
        {
            Text = ResetGlyph,
            FontFamily = IconFont,
            FontSize = 9,
            FontWeight = FontWeights.Bold,
            Foreground = item.ResetsBrush,
            VerticalAlignment = VerticalAlignment.Center,
        };
        if (item.ResetsNew) Glow(icon, item.ResetsBrush);
        var count = Line(new TextBlock
        {
            Text = item.ResetsText ?? "",
            FontSize = 10,
            FontWeight = FontWeights.Bold,
            Foreground = item.ResetsBrush,
            Margin = new Thickness(2, 0, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
        }, 12);
        Typography.SetNumeralAlignment(count, FontNumeralAlignment.Tabular);
        var badge = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Background = Brushes.Transparent,
        };
        badge.Children.Add(icon);
        badge.Children.Add(count);
        if (!string.IsNullOrEmpty(item.ResetsHelp))
        {
            badge.ToolTip = item.ResetsHelp;
            ToolTipService.SetInitialShowDelay(badge, 500);
        }
        if (item.ResetsClickable)
        {
            badge.Cursor = System.Windows.Input.Cursors.Hand;
            _resetTargets[badge] = item.Id;
        }
        _resetBadges.Add(badge);
        return badge;
    }

    private static void Glow(UIElement icon, Brush brush)
    {
        var shadow = new DropShadowEffect
        {
            Color = brush is SolidColorBrush solid ? solid.Color : Colors.LimeGreen,
            ShadowDepth = 0,
            BlurRadius = 5,
            Opacity = 0.6,
        };
        icon.Effect = shadow;
        if (!SystemParameters.ClientAreaAnimation) return;
        AnimationTimeline Pulse(double from, double to) => new DoubleAnimation(from, to, GlowHalfPeriod)
        {
            AutoReverse = true,
            RepeatBehavior = RepeatBehavior.Forever,
            EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut },
        };
        icon.BeginAnimation(OpacityProperty, Pulse(0.55, 1));
        shadow.BeginAnimation(DropShadowEffect.OpacityProperty, Pulse(0, 0.9));
        shadow.BeginAnimation(DropShadowEffect.BlurRadiusProperty, Pulse(2, 8));
    }

    private static FrameworkElement Pump(Brush brush) => new Path
    {
        Data = PumpGeometry.Unit,
        Fill = brush,
        Stretch = Stretch.Uniform,
        Width = 9,
        Height = 9,
    };

    private FrameworkElement MinimizedNumber(PanelItem item, double width)
    {
        var percent = Percent(item.MinimizedText);
        if (item.MinimizedLowFuel) percent.Foreground = _theme.Orange;
        return new ShrinkToFit { Child = percent, MaxWidth = width, MinScale = MinimumTextScale, HorizontalAlignment = HorizontalAlignment.Center };
    }

    private TextBlock Percent(string text)
    {
        var block = Line(new TextBlock
        {
            Text = text,
            FontSize = PercentSize,
            FontWeight = FontWeights.Bold,
            Foreground = _theme.PanelText,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            TextAlignment = TextAlignment.Center,
        }, 14);
        Typography.SetNumeralAlignment(block, FontNumeralAlignment.Tabular);
        return block;
    }

    // The Mac panel shows the age at its 0.7 minimum scale.
    private FrameworkElement Age(string text, bool horizontal, double gap) => new Border
    {
        Width = horizontal ? 34 : double.NaN,
        Height = horizontal ? RowHeight : double.NaN,
        Margin = horizontal ? new Thickness(gap, 0, 0, 0) : new Thickness(0, gap, 0, 0),
        Child = Line(new TextBlock
        {
            Text = text,
            FontSize = 9 * 0.7,
            Foreground = _theme.PanelSecondary,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            TextAlignment = TextAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis,
        }, 8),
    };

    // SF lines are tighter than Segoe UI ones; a fixed line height keeps the Mac spacing.
    private static TextBlock Line(TextBlock block, double height)
    {
        block.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        block.LineHeight = height;
        return block;
    }

    private FrameworkElement SingleBar(PanelItem item)
    {
        var width = item.BarDrawWidth;
        var slot = new Grid { Width = BarWidth, Height = BarHeight, HorizontalAlignment = HorizontalAlignment.Center };
        var overhang = (BarWidth - width) / 2;
        var grid = new Grid { Width = width, Margin = new Thickness(overhang, 0, overhang, 0) };
        slot.Children.Add(grid);
        grid.Children.Add(new Border { Background = _theme.PanelTrack, CornerRadius = new CornerRadius(width / 2) });
        if (item.Back is { } back) grid.Children.Add(Fill(back, width, BarHeight));
        if (item.Front is { } front) grid.Children.Add(Fill(front, width, BarHeight));
        var marks = new Canvas { ClipToBounds = false };
        if (item.WeeklyTick is { } tick)
        {
            var line = new Rectangle { Width = TickWidth, Height = 2, Fill = tick.Brush, ToolTip = tick.HelpText };
            Canvas.SetLeft(line, (width - TickWidth) / 2);
            Canvas.SetTop(line, BarHeight - BarHeight * tick.Fraction - 1);
            marks.Children.Add(line);
        }
        if (item.Scoped is { } scoped)
        {
            var pointer = Triangle(scoped.Brush, pointsRight: true);
            pointer.ToolTip = scoped.HelpText;
            Canvas.SetLeft(pointer, width / 2 - 11);
            Canvas.SetTop(pointer, BarHeight - BarHeight * scoped.Fraction - 3.5);
            marks.Children.Add(pointer);
        }
        grid.Children.Add(marks);
        return slot;
    }

    private FrameworkElement SlotBar(PanelBar bar)
    {
        var grid = new Grid { Width = SlotBarWidth, Height = SlotBarHeight, HorizontalAlignment = HorizontalAlignment.Center };
        grid.Children.Add(new Border { Background = _theme.PanelTrack, CornerRadius = new CornerRadius(SlotBarWidth / 2) });
        if (bar.Fill is { } fill) grid.Children.Add(Fill(fill, SlotBarWidth, SlotBarHeight));
        if (bar.Scoped is { } scoped)
        {
            var marks = new Canvas { ClipToBounds = false };
            var pointer = Triangle(scoped.Brush, pointsRight: false);
            pointer.ToolTip = scoped.HelpText;
            Canvas.SetLeft(pointer, SlotBarWidth + 1);
            Canvas.SetTop(pointer, SlotBarHeight - SlotBarHeight * scoped.Fraction - 3.5);
            marks.Children.Add(pointer);
            grid.Children.Add(marks);
        }
        if (!string.IsNullOrEmpty(bar.HelpText)) grid.ToolTip = bar.HelpText;
        return grid;
    }

    private static Border Fill(BarLayer layer, double width, double height) => new()
    {
        Background = layer.Brush,
        CornerRadius = new CornerRadius(width / 2),
        VerticalAlignment = VerticalAlignment.Bottom,
        Height = height * layer.Fraction,
    };

    private static Polygon Triangle(Brush brush, bool pointsRight) => new()
    {
        Fill = brush,
        Points = pointsRight
            ? new PointCollection { new(0, 0), new(6, 3.5), new(0, 7) }
            : new PointCollection { new(6, 0), new(0, 3.5), new(6, 7) },
    };

    private static FrameworkElement Rotated(FrameworkElement element) => new Border
    {
        Child = element,
        LayoutTransform = new RotateTransform(90),
        VerticalAlignment = VerticalAlignment.Center,
    };

    private FrameworkElement VerticalDoubleBars(PanelItem item)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        for (var i = 0; i < item.DoubleBars.Count; i++)
        {
            var bar = item.DoubleBars[i];
            var slot = new StackPanel { Margin = new Thickness(i > 0 ? 4 : 0, 0, 0, 0) };
            slot.Children.Add(Percent(bar.PercentText));
            var body = SlotBar(bar);
            body.Margin = new Thickness(0, 2, 0, 0);
            slot.Children.Add(body);
            var letter = Letter(bar.Letter);
            letter.Margin = new Thickness(0, 2, 0, 0);
            slot.Children.Add(letter);
            row.Children.Add(slot);
        }
        return row;
    }

    private FrameworkElement HorizontalDoubleBars(PanelItem item)
    {
        var column = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        for (var i = 0; i < item.DoubleBars.Count; i++)
        {
            var bar = item.DoubleBars[i];
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, i > 0 ? 2 : 0, 0, 0) };
            row.Children.Add(Letter(bar.Letter));
            var body = Rotated(SlotBar(bar));
            body.Margin = new Thickness(3, 0, 3, 0);
            row.Children.Add(body);
            var percent = Percent(bar.PercentText);
            percent.HorizontalAlignment = HorizontalAlignment.Left;
            row.Children.Add(percent);
            column.Children.Add(row);
        }
        return column;
    }

    private TextBlock Letter(string letter) => Line(new TextBlock
    {
        Text = letter,
        FontSize = 9,
        FontWeight = FontWeights.Medium,
        Foreground = _theme.PanelSecondary,
        Width = SlotBarWidth,
        TextAlignment = TextAlignment.Center,
        VerticalAlignment = VerticalAlignment.Center,
    }, BarWidth);
}
