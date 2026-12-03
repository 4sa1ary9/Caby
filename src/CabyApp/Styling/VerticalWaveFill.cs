using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Styling;

namespace CabyApp.Styling;

public sealed class VerticalWaveFill : Control
{
    private static readonly IPen Light = new Pen(new SolidColorBrush(Color.Parse("#145283B5")));
    private static readonly IPen Dark = new Pen(new SolidColorBrush(Color.Parse("#1B85B3E6")));

    public VerticalWaveFill()
    {
        IsHitTestVisible = false;
        ClipToBounds = true;
        ActualThemeVariantChanged += (_, _) => InvalidateVisual();
    }

    public override void Render(DrawingContext context)
    {
        base.Render(context);
        if (Bounds.Height < 48 || Bounds.Width < 80)
            return;

        var pen = ActualThemeVariant == ThemeVariant.Dark ? Dark : Light;
        var geometry = new StreamGeometry();
        using (var path = geometry.Open())
        {
            for (var x = Math.Max(16, Bounds.Width - 164); x < Bounds.Width - 8; x += 14)
            {
                path.BeginFigure(new Point(x, 0), false);
                for (var y = 0d; y < Bounds.Height; y += 112)
                    path.CubicBezierTo(new Point(x + 16, y + 34), new Point(x - 16, y + 76), new Point(x, y + 112));
                path.EndFigure(false);
            }
        }
        context.DrawGeometry(null, pen, geometry);
    }
}
