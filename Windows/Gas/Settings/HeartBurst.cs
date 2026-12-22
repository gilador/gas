using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace Gas.Settings;

public sealed class HeartBurst
{
    public const string Glyph = "\uEB52";
    public static readonly TimeSpan Duration = TimeSpan.FromSeconds(1);
    private const int Count = 14;
    private static readonly TimeSpan MaxDelay = TimeSpan.FromMilliseconds(120);
    private static readonly Color[] Tones =
    [
        Color.FromRgb(0xFF, 0x8F, 0xAB),
        Color.FromRgb(0xF2, 0x5C, 0x7E),
        Color.FromRgb(0xE5, 0x39, 0x46),
    ];

    private readonly Canvas _layer;
    private readonly FontFamily _font = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    public HeartBurst(Canvas layer)
    {
        _layer = layer;
        Schedule = (delay, action) => After(layer.Dispatcher, delay, action);
    }

    public Func<bool> AnimationsOn { get; set; } = () => SystemParameters.ClientAreaAnimation;

    public Action<TimeSpan, Action> Schedule { get; set; }

    public Random Random { get; set; } = Random.Shared;

    public bool Play(Point origin)
    {
        if (!AnimationsOn()) return false;
        var hearts = new List<UIElement>();
        for (var index = 0; index < Count; index++)
        {
            var heart = Heart(origin);
            _layer.Children.Add(heart);
            hearts.Add(heart);
        }
        Schedule(Duration, () =>
        {
            foreach (var heart in hearts) _layer.Children.Remove(heart);
        });
        return true;
    }

    private TextBlock Heart(Point origin)
    {
        var size = 8 + Random.NextDouble() * 8;
        var heart = new TextBlock
        {
            Text = Glyph,
            FontFamily = _font,
            FontSize = size,
            Foreground = new SolidColorBrush(Tones[Random.Next(Tones.Length)]),
            Opacity = 0,
            IsHitTestVisible = false,
            RenderTransformOrigin = new Point(0.5, 0.5),
        };
        heart.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        Canvas.SetLeft(heart, origin.X - heart.DesiredSize.Width / 2);
        Canvas.SetTop(heart, origin.Y - heart.DesiredSize.Height / 2);
        var scale = new ScaleTransform(0.3, 0.3);
        var move = new TranslateTransform();
        var tilt = new RotateTransform();
        heart.RenderTransform = new TransformGroup { Children = { scale, tilt, move } };

        var angle = (-90 + (Random.NextDouble() * 2 - 1) * 65) * Math.PI / 180;
        var distance = 45 + Random.NextDouble() * 50;
        var delay = TimeSpan.FromTicks((long)(MaxDelay.Ticks * Random.NextDouble()));
        var flight = Duration - delay;
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        move.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(0, Math.Cos(angle) * distance, flight) { BeginTime = delay, EasingFunction = ease });
        move.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(0, Math.Sin(angle) * distance, flight) { BeginTime = delay, EasingFunction = ease });
        tilt.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, (Random.NextDouble() * 2 - 1) * 30, flight) { BeginTime = delay });
        var grow = new DoubleAnimation(0.3, 1, TimeSpan.FromMilliseconds(250)) { BeginTime = delay, EasingFunction = new BackEase { EasingMode = EasingMode.EaseOut } };
        scale.BeginAnimation(ScaleTransform.ScaleXProperty, grow);
        scale.BeginAnimation(ScaleTransform.ScaleYProperty, grow);
        var fade = new DoubleAnimationUsingKeyFrames { BeginTime = delay };
        fade.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromTimeSpan(flight * 0.15)));
        fade.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromTimeSpan(flight * 0.5)));
        fade.KeyFrames.Add(new LinearDoubleKeyFrame(0, KeyTime.FromTimeSpan(flight)));
        heart.BeginAnimation(UIElement.OpacityProperty, fade);
        return heart;
    }

    private static void After(Dispatcher dispatcher, TimeSpan delay, Action action)
    {
        var timer = new DispatcherTimer(DispatcherPriority.Background, dispatcher) { Interval = delay };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            action();
        };
        timer.Start();
    }
}
