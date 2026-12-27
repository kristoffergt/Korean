using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace Desk;

/// Desk's menus in the site's look (17 Dec, his ask: "make the design of the
/// menus a bit more stylish, in line with our app"): a light paper or a dark
/// ground that follows Windows' app theme, the site's ink for the words, a
/// rounded celadon wash under the item the pointer is on, the tick in the
/// site's "on" green, quiet section headers, thin line icons (24-unit box,
/// 2-unit round strokes, as the site's), and rounded window corners on
/// Windows 11. Set once as ToolStripManager.Renderer, so the tray menu, the
/// widgets' and the sticky notes' menus all draw this way.
internal sealed class MenuLook : ToolStripProfessionalRenderer
{
    public MenuLook() : base(new Colors()) { RoundedEdges = true; }

    /// Windows' "app mode" (Settings > Personalisation > Colours).
    public static bool Dark
    {
        get
        {
            try
            {
                using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
                return k?.GetValue("AppsUseLightTheme") is int v && v == 0;
            }
            catch { return false; }
        }
    }

    // The site's colours (the desktop calendar's --dk-* and the brand green).
    public static Color Ground => Dark ? Color.FromArgb(0x23, 0x26, 0x24) : Color.FromArgb(0xFC, 0xFC, 0xFA);
    public static Color Ink => Dark ? Color.FromArgb(0xF2, 0xF4, 0xF3) : Color.FromArgb(0x1D, 0x23, 0x20);
    public static Color Soft => Dark ? Color.FromArgb(0xA6, 0xAB, 0xA8) : Color.FromArgb(0x6B, 0x71, 0x6E);
    public static Color Off => Dark ? Color.FromArgb(0x6E, 0x73, 0x70) : Color.FromArgb(0xA9, 0xAD, 0xAB);
    public static Color Wash => Dark ? Color.FromArgb(0x36, 0x45, 0x3F) : Color.FromArgb(0xE3, 0xEB, 0xE7);
    public static Color Line => Dark ? Color.FromArgb(0x3B, 0x40, 0x3D) : Color.FromArgb(0xE3, 0xE6, 0xE4);
    public static Color On => Dark ? Color.FromArgb(0x8F, 0xC4, 0xAA) : Color.FromArgb(0x4F, 0x75, 0x63);

    sealed class Colors : ProfessionalColorTable
    {
        public override Color ToolStripDropDownBackground => Ground;
        public override Color ImageMarginGradientBegin => Ground;
        public override Color ImageMarginGradientMiddle => Ground;
        public override Color ImageMarginGradientEnd => Ground;
        public override Color MenuBorder => Line;
        public override Color MenuItemBorder => Color.Transparent;
        public override Color MenuItemSelected => Wash;
        public override Color SeparatorDark => Line;
        public override Color SeparatorLight => Ground;
        public override Color CheckBackground => Color.Transparent;
        public override Color CheckSelectedBackground => Color.Transparent;
        public override Color CheckPressedBackground => Color.Transparent;
    }

    /// The menu's own font and room: a little taller rows than Windows' own.
    public static void Style(ToolStripDropDown menu)
    {
        menu.Font = new Font("Segoe UI", 9.5f);
        menu.Padding = new Padding(4, 6, 4, 6);
        menu.BackColor = Ground;
        if (menu is ToolStripDropDownMenu m) { m.ShowCheckMargin = true; m.ShowImageMargin = true; }
        menu.Opened -= RoundCorners;
        menu.Opened += RoundCorners;
        foreach (ToolStripItem i in menu.Items)
        {
            if (i is ToolStripMenuItem mi)
            {
                mi.Padding = new Padding(2, 4, 2, 4);
                if (mi.HasDropDownItems) Style(mi.DropDown);
            }
        }
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    /// Windows 11: the menu window gets small rounded corners (no-op before).
    static void RoundCorners(object? sender, EventArgs e)
    {
        if (sender is not Control c || !c.IsHandleCreated) return;
        var pref = 3; // DWMWCP_ROUNDSMALL
        try { DwmSetWindowAttribute(c.Handle, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, ref pref, sizeof(int)); } catch { }
    }

    /// A quiet header over a group of items ("On the desktop").
    public static ToolStripLabel Header(string text) => new(text)
    {
        Font = new Font("Segoe UI", 8.5f, FontStyle.Bold),
        ForeColor = Soft,
        Margin = new Padding(10, 6, 0, 2),
        Padding = new Padding(0),
    };

    protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
    {
        if (e.ToolStrip is ToolStripDropDown) { using var b = new SolidBrush(Ground); e.Graphics.FillRectangle(b, e.AffectedBounds); return; }
        base.OnRenderToolStripBackground(e);
    }

    protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e)
    {
        if (e.ToolStrip is not ToolStripDropDown) { base.OnRenderToolStripBorder(e); return; }
        var r = new Rectangle(0, 0, e.ToolStrip.Width - 1, e.ToolStrip.Height - 1);
        using var p = new Pen(Line);
        e.Graphics.DrawRectangle(p, r);
    }

    protected override void OnRenderImageMargin(ToolStripRenderEventArgs e)
    {
        using var b = new SolidBrush(Ground);
        e.Graphics.FillRectangle(b, e.AffectedBounds);
    }

    protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
    {
        if (e.Item.IsOnDropDown && e.Item.Selected && e.Item.Enabled)
        {
            var r = new Rectangle(3, 1, e.Item.Width - 6, e.Item.Height - 2);
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using var path = Rounded(r, 6);
            using var b = new SolidBrush(Wash);
            g.FillPath(b, path);
            return;
        }
        if (!e.Item.IsOnDropDown) base.OnRenderMenuItemBackground(e);
    }

    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
    {
        if (e.Item.IsOnDropDown)
        {
            // The shortcut is drawn by the same call, on the right: in the soft colour.
            var shortcut = e.Item is ToolStripMenuItem mi && !string.IsNullOrEmpty(mi.ShortcutKeyDisplayString) && e.Text == mi.ShortcutKeyDisplayString;
            e.TextColor = e.Item is ToolStripLabel ? Soft : !e.Item.Enabled ? Off : shortcut ? Soft : Ink;
        }
        base.OnRenderItemText(e);
    }

    protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        var r = e.ImageRectangle;
        var k = Math.Min(r.Width, r.Height) / 24f;
        var o = new PointF(r.X + (r.Width - 24 * k) / 2, r.Y + (r.Height - 24 * k) / 2);
        using var pen = new Pen(e.Item.Enabled ? On : Off, 2.2f * k) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round };
        PointF P(float x, float y) => new(o.X + x * k, o.Y + y * k);
        if (e.Item is ToolStripMenuItem { CheckState: CheckState.Indeterminate })
            g.DrawLine(pen, P(7, 12), P(17, 12));
        else
            g.DrawLines(pen, new[] { P(5, 12.5f), P(10, 17.5f), P(19, 7) });
    }

    protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
    {
        if (!e.Item.IsOnDropDown) { base.OnRenderSeparator(e); return; }
        var y = e.Item.Height / 2;
        using var p = new Pen(Line);
        e.Graphics.DrawLine(p, 10, y, e.Item.Width - 10, y);
    }

    protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        var r = e.ArrowRectangle;
        var cx = r.X + r.Width / 2f; var cy = r.Y + r.Height / 2f;
        using var pen = new Pen(e.Item?.Enabled == false ? Off : Soft, 1.6f) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round };
        g.DrawLines(pen, new[] { new PointF(cx - 2, cy - 4), new PointF(cx + 2, cy), new PointF(cx - 2, cy + 4) });
    }

    static GraphicsPath Rounded(Rectangle r, int radius)
    {
        var d = radius * 2;
        var p = new GraphicsPath();
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    // ---- line icons, drawn on the site's 24-unit grid with 2-unit round strokes

    /// A menu icon by name, in the ink colour, sized for the screen's scale.
    public static Image? Icon(string name)
    {
        var px = (int)Math.Round(16 * DesktopWindows.PrimaryScale());
        var bmp = new Bitmap(px, px, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        var k = px / 24f;
        g.ScaleTransform(k, k);
        using var pen = new Pen(Ink, 2f) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round };
        void Box(float x, float y, float w, float h, float rad) { using var path = new GraphicsPath(); var d = rad * 2; path.AddArc(x, y, d, d, 180, 90); path.AddArc(x + w - d, y, d, d, 270, 90); path.AddArc(x + w - d, y + h - d, d, d, 0, 90); path.AddArc(x, y + h - d, d, d, 90, 90); path.CloseFigure(); g.DrawPath(pen, path); }
        void Ln(float a, float b, float c, float d) => g.DrawLine(pen, a, b, c, d);
        void Ring(float cx, float cy, float r) => g.DrawEllipse(pen, cx - r, cy - r, r * 2, r * 2);
        switch (name)
        {
            case "eye":
            case "eyeOff":
                using (var path = new GraphicsPath())
                {
                    path.AddBezier(2, 12, 6, 5, 18, 5, 22, 12);
                    path.AddBezier(22, 12, 18, 19, 6, 19, 2, 12);
                    g.DrawPath(pen, path);
                }
                Ring(12, 12, 3);
                if (name == "eyeOff") Ln(3, 3, 21, 21);
                break;
            case "calendar":
                Box(3, 4, 18, 17, 2); Ln(16, 2, 16, 6); Ln(8, 2, 8, 6); Ln(3, 10, 21, 10);
                break;
            case "note":
                Box(4, 4, 16, 16, 2); Ln(8, 9, 16, 9); Ln(8, 13, 14, 13);
                break;
            case "noteAdd":
                using (var path = new GraphicsPath())
                {
                    path.AddLines(new[] { new PointF(20, 14), new PointF(20, 4), new PointF(4, 4), new PointF(4, 20), new PointF(14, 20), new PointF(20, 14) });
                    g.DrawPath(pen, path);
                }
                Ln(14, 20, 14, 14); Ln(14, 14, 20, 14); Ln(10.5f, 7.5f, 10.5f, 13.5f); Ln(7.5f, 10.5f, 13.5f, 10.5f);
                break;
            case "plus":
                Ring(12, 12, 9); Ln(12, 8, 12, 16); Ln(8, 12, 16, 12);
                break;
            case "front":
                Box(3, 8, 13, 13, 2); Box(8, 3, 13, 13, 2);
                break;
            case "widgets":
                Box(3.5f, 3.5f, 7, 7, 1.5f); Box(13.5f, 3.5f, 7, 7, 1.5f); Box(3.5f, 13.5f, 7, 7, 1.5f); Box(13.5f, 13.5f, 7, 7, 1.5f);
                break;
            case "doc":
                using (var path = new GraphicsPath())
                {
                    path.AddLines(new[] { new PointF(14, 3), new PointF(5, 3), new PointF(5, 21), new PointF(19, 21), new PointF(19, 8), new PointF(14, 3) });
                    g.DrawPath(pen, path);
                }
                Ln(14, 3, 14, 8); Ln(14, 8, 19, 8); Ln(9, 13, 15, 13); Ln(9, 17, 15, 17);
                break;
            case "user":
                Ring(12, 8, 4);
                g.DrawArc(pen, 4, 14, 16, 14, 180, 180);
                break;
            case "globe":
                Ring(12, 12, 9); g.DrawEllipse(pen, 8, 3, 8, 18); Ln(3, 12, 21, 12);
                break;
            case "gear":
                Ring(12, 12, 3); Ring(12, 12, 6.5f);
                for (var i = 0; i < 8; i++)
                {
                    var a = i * Math.PI / 4;
                    Ln((float)(12 + 6.5 * Math.Cos(a)), (float)(12 + 6.5 * Math.Sin(a)), (float)(12 + 9.5 * Math.Cos(a)), (float)(12 + 9.5 * Math.Sin(a)));
                }
                break;
            case "desktop":
                Box(3, 4, 18, 12, 2); Ln(8, 20, 16, 20); Ln(12, 16, 12, 20);
                break;
            case "power":
                g.DrawArc(pen, 4, 4, 16, 16, -50, 280); Ln(12, 2, 12, 11);
                break;
            case "update":
                Ln(12, 4, 12, 15); g.DrawLines(pen, new[] { new PointF(7, 10), new PointF(12, 15), new PointF(17, 10) }); Ln(5, 20, 19, 20);
                break;
            default:
                bmp.Dispose();
                return null;
        }
        return bmp;
    }
}
