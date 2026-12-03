using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Imaging;

namespace CabyApp.Styling;

internal static class AppIconFactory
{
    private static Bitmap? _bitmap;
    private static WindowIcon? _icon;

    public static Bitmap Bitmap => _bitmap ??= Draw();
    public static WindowIcon Icon => _icon ??= new WindowIcon(Bitmap);

    private static Bitmap Draw()
    {
        var bitmap = new RenderTargetBitmap(new PixelSize(64, 64));
        using var drawing = bitmap.CreateDrawingContext();
        var tile = new LinearGradientBrush
        {
            StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative),
            EndPoint = new RelativePoint(1, 1, RelativeUnit.Relative),
            GradientStops =
            [
                new GradientStop(Color.Parse("#286CD3"), 0),
                new GradientStop(Color.Parse("#19488A"), 1)
            ]
        };
        drawing.DrawRectangle(tile, new Pen(new SolidColorBrush(Color.Parse("#87B7FB")), 1),
            new Rect(2, 2, 60, 60), 15, 15);
        var bracket = new Pen(Brushes.White, 4, lineCap: PenLineCap.Round, lineJoin: PenLineJoin.Round);
        drawing.DrawGeometry(null, bracket, Geometry.Parse("M 23,22 L 13,32 L 23,42 M 41,22 L 51,32 L 41,42"));
        drawing.DrawLine(new Pen(new SolidColorBrush(Color.Parse("#B1D9FF")), 4, lineCap: PenLineCap.Round),
            new Point(36, 22), new Point(28, 42));
        return bitmap;
    }
}
