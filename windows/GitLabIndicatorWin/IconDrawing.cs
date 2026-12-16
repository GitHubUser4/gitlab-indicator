using System.Drawing;
using System.Drawing.Drawing2D;

namespace GitLabIndicatorWin;

// Bead-style state circles, ported from the macOS drawing:
// vertical gradient, darker border ring, soft top highlight,
// optional symbol (checkmark / rotating arc / cross / warning / slash).
public static class IconDrawing
{
    private static (Color Top, Color Bottom, Color Border) Palette(RepoState state) => state switch
    {
        RepoState.Success => (Color.FromArgb(0x35, 0xC4, 0x6B), Color.FromArgb(0x1A, 0xAA, 0x55), Color.FromArgb(0x14, 0x7A, 0x3D)),
        RepoState.Building => (Color.FromArgb(0x4C, 0x9A, 0xE8), Color.FromArgb(0x1F, 0x75, 0xCB), Color.FromArgb(0x14, 0x4F, 0x8C)),
        RepoState.Failed => (Color.FromArgb(0xF0, 0x7D, 0x3B), Color.FromArgb(0xE8, 0x59, 0x0C), Color.FromArgb(0xC2, 0x4A, 0x08)),
        RepoState.Attention => (Color.FromArgb(0xFF, 0xC2, 0x4D), Color.FromArgb(0xFC, 0xA3, 0x26), Color.FromArgb(0xC2, 0x7A, 0x14)),
        RepoState.Unavailable => (Color.FromArgb(0x9A, 0x9A, 0xA0), Color.FromArgb(0x73, 0x72, 0x78), Color.FromArgb(0x4E, 0x4D, 0x52)),
        _ => (Color.FromArgb(0x9A, 0x9A, 0xA0), Color.FromArgb(0x73, 0x72, 0x78), Color.FromArgb(0x4E, 0x4D, 0x52))
    };

    public static void DrawStateCircle(Graphics g, RectangleF rect, RepoState? state, bool showSymbol, float rotationDegrees, float alpha = 1f)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        if (state is null)
        {
            // Empty config: hollow grey circle.
            using var pen = new Pen(Color.FromArgb(160, 0x73, 0x72, 0x78), Math.Max(1.5f, rect.Width * 0.08f));
            var inset = rect.Width * 0.08f;
            g.DrawEllipse(pen, rect.X + inset, rect.Y + inset, rect.Width - inset * 2, rect.Height - inset * 2);
            return;
        }

        var (top, bottom, border) = Palette(state.Value);
        if (alpha < 1f)
        {
            top = Color.FromArgb((int)(255 * alpha), top);
            bottom = Color.FromArgb((int)(255 * alpha), bottom);
            border = Color.FromArgb((int)(255 * alpha), border);
        }

        if (state == RepoState.Attention && showSymbol)
        {
            DrawWarningTriangle(g, rect, top, bottom, border);
            return;
        }

        using (var brush = new LinearGradientBrush(rect, top, bottom, LinearGradientMode.Vertical))
        {
            g.FillEllipse(brush, rect);
        }
        using (var pen = new Pen(border, Math.Max(1f, rect.Width * 0.06f)))
        {
            var inset = pen.Width / 2;
            g.DrawEllipse(pen, rect.X + inset, rect.Y + inset, rect.Width - pen.Width, rect.Height - pen.Width);
        }
        // Soft top highlight.
        var highlight = new RectangleF(rect.X + rect.Width * 0.18f, rect.Y + rect.Height * 0.08f, rect.Width * 0.64f, rect.Height * 0.42f);
        using (var brush = new SolidBrush(Color.FromArgb((int)(70 * alpha), Color.White)))
        {
            g.FillEllipse(brush, highlight);
        }

        if (!showSymbol) return;
        var glyphColor = Color.FromArgb((int)(255 * alpha), Color.White);
        using var glyphPen = new Pen(glyphColor, Math.Max(1.4f, rect.Width * 0.11f))
        {
            StartCap = LineCap.Round,
            EndCap = LineCap.Round
        };
        var cx = rect.X + rect.Width / 2;
        var cy = rect.Y + rect.Height / 2;
        var r = rect.Width * 0.26f;
        switch (state.Value)
        {
            case RepoState.Success:
                g.DrawLines(glyphPen, new[]
                {
                    new PointF(cx - r * 0.95f, cy + r * 0.05f),
                    new PointF(cx - r * 0.3f, cy + r * 0.7f),
                    new PointF(cx + r * 0.95f, cy - r * 0.7f)
                });
                break;
            case RepoState.Failed:
                g.DrawLine(glyphPen, cx - r * 0.7f, cy - r * 0.7f, cx + r * 0.7f, cy + r * 0.7f);
                g.DrawLine(glyphPen, cx + r * 0.7f, cy - r * 0.7f, cx - r * 0.7f, cy + r * 0.7f);
                break;
            case RepoState.Building:
                var arcRect = new RectangleF(cx - r, cy - r, r * 2, r * 2);
                g.DrawArc(glyphPen, arcRect, rotationDegrees, 270f);
                break;
            case RepoState.Unavailable:
                g.DrawLine(glyphPen, cx - r * 0.75f, cy + r * 0.75f, cx + r * 0.75f, cy - r * 0.75f);
                break;
        }
    }

    private static void DrawWarningTriangle(Graphics g, RectangleF rect, Color top, Color bottom, Color border)
    {
        var cx = rect.X + rect.Width / 2;
        var points = new[]
        {
            new PointF(cx, rect.Y + rect.Height * 0.06f),
            new PointF(rect.X + rect.Width * 0.94f, rect.Y + rect.Height * 0.88f),
            new PointF(rect.X + rect.Width * 0.06f, rect.Y + rect.Height * 0.88f)
        };
        using (var brush = new LinearGradientBrush(rect, top, bottom, LinearGradientMode.Vertical))
        {
            g.FillPolygon(brush, points);
        }
        using (var pen = new Pen(border, Math.Max(1f, rect.Width * 0.06f)) { LineJoin = LineJoin.Round })
        {
            g.DrawPolygon(pen, points);
        }
        using var font = new Font("Segoe UI", rect.Height * 0.42f, FontStyle.Bold, GraphicsUnit.Pixel);
        using var textBrush = new SolidBrush(Color.FromArgb(0x3D, 0x2A, 0x00));
        var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
        g.DrawString("!", font, textBrush, new RectangleF(rect.X, rect.Y + rect.Height * 0.28f, rect.Width, rect.Height * 0.6f), format);
    }

    /// Tray icon: one circle per project inside the square icon.
    /// Windows tray icons are square, unlike the macOS menu bar slot,
    /// so circles sit side by side and shrink as projects are added.
    public static Icon BuildTrayIcon(List<RepoState?> projectStates, bool showSymbol, float rotationDegrees, bool blinkDimmed)
    {
        const int size = 64;
        using var bitmap = new Bitmap(size, size);
        using (var g = Graphics.FromImage(bitmap))
        {
            g.Clear(Color.Transparent);
            if (projectStates.Count == 0)
            {
                DrawStateCircle(g, new RectangleF(6, 6, size - 12, size - 12), null, false, 0);
            }
            else
            {
                var diameter = Math.Min(size - 8, (size - 4) / projectStates.Count);
                var totalWidth = diameter * projectStates.Count + 2 * (projectStates.Count - 1);
                var x = (size - totalWidth) / 2f;
                var y = (size - diameter) / 2f;
                foreach (var state in projectStates)
                {
                    var alpha = blinkDimmed && state == RepoState.Building ? 0.35f : 1f;
                    DrawStateCircle(g, new RectangleF(x, y, diameter, diameter), state, showSymbol, rotationDegrees, alpha);
                    x += diameter + 2;
                }
            }
        }
        var handle = bitmap.GetHicon();
        try
        {
            using var icon = Icon.FromHandle(handle);
            return (Icon)icon.Clone();
        }
        finally
        {
            DestroyIcon(handle);
        }
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool DestroyIcon(IntPtr handle);
}
