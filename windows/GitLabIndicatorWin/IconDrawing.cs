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
        using (var pen = new Pen(border, Math.Max(1f, rect.Width * 0.07f)))
        {
            var inset = pen.Width / 2;
            g.DrawEllipse(pen, rect.X + inset, rect.Y + inset, rect.Width - pen.Width, rect.Height - pen.Width);
        }
        // Soft top highlight; skipped at tray sizes, where it only
        // washes the color out.
        if (rect.Width >= 28)
        {
            var highlight = new RectangleF(rect.X + rect.Width * 0.18f, rect.Y + rect.Height * 0.08f, rect.Width * 0.64f, rect.Height * 0.42f);
            using var brush = new SolidBrush(Color.FromArgb((int)(70 * alpha), Color.White));
            g.FillEllipse(brush, highlight);
        }

        if (!showSymbol) return;
        var glyphColor = Color.FromArgb((int)(255 * alpha), Color.White);
        using var glyphPen = new Pen(glyphColor, Math.Max(1.6f, rect.Width * 0.14f))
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

    /// Tray icon for one project: a single circle filling the icon.
    /// Windows tray icons are small squares; several circles inside
    /// one icon shrink to unreadable dots, so every project gets its
    /// own tray icon at full size (0.1.3).
    public static Icon BuildProjectIcon(RepoState? state, bool showSymbol, float rotationDegrees, bool blinkDimmed)
    {
        // Multi-resolution ICO: Windows picks the frame matching the
        // display DPI instead of downscaling one big bitmap, and the
        // circle runs edge to edge so it reads as large as the tray
        // slot allows.
        var sizes = new[] { 16, 20, 24, 32, 48, 64 };
        var frames = new List<byte[]>();
        foreach (var size in sizes)
        {
            using var bitmap = new Bitmap(size, size);
            using (var g = Graphics.FromImage(bitmap))
            {
                g.Clear(Color.Transparent);
                var alpha = blinkDimmed && state == RepoState.Building ? 0.35f : 1f;
                DrawStateCircle(g, new RectangleF(0.5f, 0.5f, size - 1, size - 1), state, showSymbol, rotationDegrees, alpha);
            }
            using var png = new MemoryStream();
            bitmap.Save(png, System.Drawing.Imaging.ImageFormat.Png);
            frames.Add(png.ToArray());
        }

        using var ico = new MemoryStream();
        using var writer = new BinaryWriter(ico);
        writer.Write((ushort)0); // reserved
        writer.Write((ushort)1); // icon type
        writer.Write((ushort)frames.Count);
        var offset = 6 + 16 * frames.Count;
        for (var i = 0; i < frames.Count; i++)
        {
            writer.Write((byte)sizes[i]); // width
            writer.Write((byte)sizes[i]); // height
            writer.Write((byte)0);        // palette colors
            writer.Write((byte)0);        // reserved
            writer.Write((ushort)1);      // planes
            writer.Write((ushort)32);     // bits per pixel
            writer.Write(frames[i].Length);
            writer.Write(offset);
            offset += frames[i].Length;
        }
        foreach (var frame in frames) writer.Write(frame);
        writer.Flush();
        ico.Position = 0;
        return new Icon(ico);
    }
}
