using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;

namespace NotchKit;

/// How the Music tab looks, from Settings → General → Music.
static class MusicLook
{
    /// "cover" (the artwork's own colors), "color" (always GlowColor) or "off".
    public static string Glow { get => Prefs.Get("glow", "cover"); set => Save("glow", value); }
    public static string GlowColor { get => Prefs.Get("glowColor", "#7C5CFF"); set => Save("glowColor", value); }
    public static double GlowStrength { get => Prefs.Get("glowStrength", 0.75); set => Save("glowStrength", value); }
    public static bool GlowMoves { get => Prefs.Get("glowMoves", true); set => Save("glowMoves", value); }
    public static bool BlurLyrics { get => Prefs.Get("blurLyrics", true); set => Save("blurLyrics", value); }
    public static double LyricsSize { get => Prefs.Get("lyricsSize", 17.0); set => Save("lyricsSize", value); }

    static void Save<T>(string key, T value)
    {
        Prefs.Set(key, value);
        Ui.Changed();
    }

    public static Color Parse(string hex)
    {
        try { return (Color)ColorConverter.ConvertFromString(hex); }
        catch (FormatException) { return Colors.White; }
    }

    /// The two colors of the glow for this artwork; null when it is switched off.
    public static (Color, Color)? GlowColors(BitmapSource? artwork)
    {
        if (Glow == "off") return null;
        if (Glow == "color") return (Parse(GlowColor), Parse(GlowColor));
        return FromCover(artwork);
    }

    static BitmapSource? seen;
    static (Color, Color) seenColors;

    static (Color, Color) FromCover(BitmapSource? artwork)
    {
        if (artwork != null && artwork == seen) return seenColors;
        var pixels = Array.Empty<byte>();
        if (artwork != null)
        {
            // A thumbnail is plenty to find the main colors.
            var small = new TransformedBitmap(artwork, new ScaleTransform(32.0 / artwork.PixelWidth, 32.0 / artwork.PixelHeight));
            var bgra = new FormatConvertedBitmap(small, PixelFormats.Bgra32, null, 0);
            pixels = new byte[bgra.PixelWidth * bgra.PixelHeight * 4];
            bgra.CopyPixels(pixels, bgra.PixelWidth * 4, 0);
        }
        var (a, b) = CoverColors.Pick(pixels);
        seen = artwork;
        return seenColors = (Color.FromRgb(a.R, a.G, a.B), Color.FromRgb(b.R, b.G, b.B));
    }
}

/// Two soft lights drifting behind the Music tab. They are the backgrounds of rounded borders, so they follow the
/// notch's corners, and gradients rather than blurred shapes, which are slow in a transparent window.
sealed class GlowLayer : Grid
{
    readonly RadialGradientBrush left = Light(0.22, 0.85), right = Light(0.8, 0.95);
    (Color, Color, double)? shown;
    bool moving;

    public GlowLayer()
    {
        IsHitTestVisible = false;
        Visibility = Visibility.Collapsed;
        foreach (var light in new[] { left, right })
            Children.Add(new Border { CornerRadius = new CornerRadius(0, 0, 20, 20), Background = light });
        IsVisibleChanged += (_, _) => Move();
    }

    static RadialGradientBrush Light(double x, double y) => new()
    {
        Center = new Point(x, y), GradientOrigin = new Point(x, y), RadiusX = 0.55, RadiusY = 1.05,
        GradientStops = { new(Colors.Transparent, 0), new(Colors.Transparent, 0.5), new(Colors.Transparent, 1) },
    };

    public void Update(bool visible)
    {
        var music = MusicModel.Shared;
        var colors = visible && music.HasSession ? MusicLook.GlowColors(music.Artwork) : null;
        Visibility = colors == null ? Visibility.Collapsed : Visibility.Visible;
        Move();
        if (colors is not var (a, b)) return;
        var wanted = (a, b, MusicLook.GlowStrength);
        if (shown == wanted) return;
        shown = wanted;
        Tint(left, a, MusicLook.GlowStrength);
        Tint(right, b, MusicLook.GlowStrength);
    }

    /// A new song's colors fade in over the old ones.
    static void Tint(RadialGradientBrush light, Color color, double strength)
    {
        double[] falloff = [0.75, 0.3, 0];
        for (var i = 0; i < falloff.Length; i++)
        {
            var target = Color.FromArgb((byte)(255 * falloff[i] * strength), color.R, color.G, color.B);
            light.GradientStops[i].BeginAnimation(GradientStop.ColorProperty, new ColorAnimation(target, TimeSpan.FromSeconds(0.8)));
        }
    }

    /// Runs only while on show, and not at all when Windows is set to show no animations.
    void Move()
    {
        var wanted = IsVisible && MusicLook.GlowMoves && SystemParameters.ClientAreaAnimation;
        if (wanted == moving) return;
        moving = wanted;
        Drift(left, wanted ? new Point(0.42, 0.65) : null, 6);
        Drift(right, wanted ? new Point(0.58, 1.05) : null, 7);
    }

    static void Drift(RadialGradientBrush light, Point? to, double seconds)
    {
        PointAnimation? animation = null;
        if (to is Point point)
        {
            animation = new PointAnimation(point, TimeSpan.FromSeconds(seconds))
            {
                AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut },
            };
            Timeline.SetDesiredFrameRate(animation, 30);
        }
        light.BeginAnimation(RadialGradientBrush.CenterProperty, animation);
        light.BeginAnimation(RadialGradientBrush.GradientOriginProperty, animation);
    }
}
