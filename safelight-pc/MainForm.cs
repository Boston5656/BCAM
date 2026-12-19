using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace Safelight;

/// OSMK • SAFELIGHT for Windows: the iPhone's SAFELIGHT page on a PC. A grey body with one big black screen
/// (keys on the left, photo, dot panel on the right), the LED strip below as the menu, the photos on the left, our own title bar.
sealed class MainForm : Form
{
    static readonly Color BodyC = Color.FromArgb(94, 94, 94), Rim = Color.FromArgb(26, 26, 26), Lip = Color.FromArgb(150, 150, 150);
    static readonly Color Lit = Color.FromArgb(242, 242, 242), Dim = Color.FromArgb(150, 150, 150), Off = Color.FromArgb(70, 70, 70);
    static readonly Color Red = Color.FromArgb(229, 72, 59), Green = Color.FromArgb(52, 199, 89), Led = Color.FromArgb(255, 186, 80);
    static readonly Color[] Chips = { Color.FromArgb(255, 77, 61), Color.FromArgb(255, 138, 31), Color.FromArgb(255, 209, 59), Color.FromArgb(61, 255, 122),
                                      Color.FromArgb(61, 232, 224), Color.FromArgb(74, 168, 255), Color.FromArgb(168, 122, 255), Color.FromArgb(255, 94, 196) };

    readonly Store store = Store.Load();
    readonly LinkServer link;
    readonly List<Look> looks = new();
    readonly TextureBrush body;
    readonly Timer clock = new() { Interval = 42 };

    // photos
    List<string> files = new();
    string view;
    bool folderMenu;
    int sel = -1, menuScroll = 0;
    float stripScroll = 0;
    readonly Dictionary<string, Bitmap> thumbs = new();
    readonly HashSet<string> thumbAsked = new();
    Engine.Pix source, small;
    Bitmap original, shown;
    float[] hist = new float[64];
    string info = "";

    // the edit
    Recipe recipe = new();
    readonly List<Recipe> undo = new(), redo = new();
    Dictionary<string, Dictionary<string, int>> saved = new();
    List<KeyValuePair<string, Dictionary<string, int>>> presets = new();
    static Dictionary<string, int> clipboard;
    int presetSel = -1;
    string group = "LIGHTING", page = "tools";
    bool hidden;
    readonly Dictionary<string, int> mode = new();
    int point = 2;
    int ground;
    bool split, comparing, showIP;
    float zoom = 1; PointF pan;
    int glitch;
    string note = ""; DateTime noteAt = DateTime.MinValue;
    int renderTicket;
    readonly Dictionary<int, Bitmap> lutThumbs = new();
    string lutFor = "";

    // panel
    float panelScroll;
    RectangleF panelRect, photoRect;
    PanelBuild pb;

    enum Kind { Key, Slider, Curve, Wheel }
    sealed class Hit
    {
        public RectangleF R; public Action Click; public string Key; public Kind Kind = Kind.Key;
        public Param P; public float Len; public int Zone; public bool Body;          // Body: rect is in panel-body coordinates (scrolls)
    }
    readonly List<Hit> hits = new();
    // what the mouse is doing
    Hit down; Point downAt; int axis, v0, a0; float scroll0; bool kept, onPhoto, panning; PointF pan0;
    string tapKey = ""; DateTime tapAt = DateTime.MinValue;
    readonly Timer peek = new() { Interval = 70 };

    public MainForm()
    {
        Text = "OSMK • SAFELIGHT";
        FormBorderStyle = FormBorderStyle.None;
        try { Icon = new Icon(Path.Combine(AppContext.BaseDirectory, "osmk.ico")); } catch { }
        BackColor = BodyC;
        DoubleBuffered = true;
        KeyPreview = true;
        MinimumSize = new Size(1000, 640);
        ClientSize = new Size(S(1280), S(800));
        StartPosition = FormStartPosition.CenterScreen;

        var tile = new Bitmap(3, 3);
        for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) tile.SetPixel(x, y, BodyC);
        tile.SetPixel(1, 1, Color.FromArgb(84, 84, 84));
        body = new TextureBrush(tile);

        var lutDir = Path.Combine(AppContext.BaseDirectory, "LUTs");
        if (Directory.Exists(lutDir))
            foreach (var c in Directory.EnumerateFiles(lutDir, "*.cube").OrderBy(x => x))
                try { var l = Look.Load(c); if (l != null) looks.Add(l); } catch { }
        try { saved = JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, int>>>(File.ReadAllText(RecipeFile)) ?? new(); } catch { }
        try { presets = JsonSerializer.Deserialize<List<KeyValuePair<string, Dictionary<string, int>>>>(File.ReadAllText(PresetFile)) ?? new(); } catch { }
        try { showIP = File.Exists(Path.Combine(Store.ConfigDir, "showip")); } catch { }

        link = new LinkServer(store);
        link.Status += s => Ui(() => Tell(s, null));
        link.Arrived += p => Ui(() => { if (view == null) { var keep = Current; files.Insert(0, p); if (keep != null) sel = files.IndexOf(keep); } Invalidate(); });
        try { link.Start(); } catch (Exception e) { note = "PORT " + LinkServer.Port + " BUSY • " + e.Message.ToUpperInvariant(); noteAt = DateTime.Now; }

        clock.Tick += (s, e) =>
        {
            bool busy = glitch > 0 || (DateTime.Now - noteAt).TotalSeconds < 4;
            if (glitch > 0) glitch--;
            if (busy) Invalidate();
        };
        clock.Start();
        peek.Tick += (s, e) => { peek.Stop(); if (onPhoto && !panning && original != null) { comparing = true; Sound.Play("before"); Invalidate(); } };

        files = store.All();
        if (files.Count > 0) Open(0);
        AllowDrop = true;
        DragEnter += (s, e) => e.Effect = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        DragDrop += (s, e) => Import((string[])e.Data.GetData(DataFormats.FileDrop));
        Shown += (s, e) => { Sound.Play("open"); Glitch(); };
    }

    string Current => sel >= 0 && sel < files.Count ? files[sel] : null;
    static string RecipeFile => Path.Combine(Store.ConfigDir, "recipes2.json");
    static string PresetFile => Path.Combine(Store.ConfigDir, "presets.json");
    float S(float x) => x * DeviceDpi / 96f;
    int S(int x) => (int)(x * DeviceDpi / 96f);
    float P(float logical) => MathF.Max(1, MathF.Round(S(logical)));
    float Q => MathF.Max(2, MathF.Round(S(1.75f)));                     // dot pitch of the edit screen
    void Ui(Action a) { if (IsHandleCreated) BeginInvoke(a); }
    int Mode => mode.TryGetValue(group, out var m) ? m : 0;
    Skin Sk => Skin.Of(ground);
    void Glitch(string sound = null) { if (sound != null) Sound.Play(sound); glitch = EPix.RunFrames; Invalidate(); }
    void Tell(string s, string sound) { note = s; noteAt = DateTime.Now; if (sound != null) Sound.Play(sound); Invalidate(); }

    // MARK: window without the Windows title bar (like LINE): our own bar, still moves, snaps and resizes

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.Style |= 0x00020000 | 0x00010000 | 0x00080000;         // minimize, maximize, system menu: taskbar clicks and Win+arrows work
            cp.ClassStyle |= 0x00020000;                              // drop shadow
            return cp;
        }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        try { int round = 2; DwmSetWindowAttribute(Handle, 33, ref round, 4); } catch { }      // Windows 11: round corners
    }

    float TitleH => S(40f);

    protected override void WndProc(ref Message m)
    {
        const int WM_NCHITTEST = 0x84;
        if (m.Msg == WM_NCHITTEST && WindowState != FormWindowState.Maximized)
        {
            var p = PointToClient(new Point(unchecked((short)(long)m.LParam), unchecked((short)((long)m.LParam >> 16))));
            int b = S(6), W = ClientSize.Width, H = ClientSize.Height;
            bool l = p.X < b, r = p.X >= W - b, t = p.Y < b, bo = p.Y >= H - b;
            int hit = t && l ? 13 : t && r ? 14 : bo && l ? 16 : bo && r ? 17 : l ? 10 : r ? 11 : t ? 12 : bo ? 15 : 0;
            if (hit != 0) { m.Result = (IntPtr)hit; return; }
        }
        if (m.Msg == WM_NCHITTEST)
        {
            var p = PointToClient(new Point(unchecked((short)(long)m.LParam), unchecked((short)((long)m.LParam >> 16))));
            if (p.Y < TitleH && !hits.Any(h => !h.Body && h.R.Contains(p))) { m.Result = (IntPtr)2; return; }     // HTCAPTION: drag, double-click, snap
        }
        base.WndProc(ref m);
    }

    void Maximize()
    {
        if (WindowState == FormWindowState.Maximized) WindowState = FormWindowState.Normal;
        else { MaximizedBounds = Screen.FromHandle(Handle).WorkingArea; WindowState = FormWindowState.Maximized; }
        Sound.Play("tab2");
    }

    // MARK: photos

    void Open(int i)
    {
        if (i < 0 || i >= files.Count) return;
        if (i != sel) Sound.Play("page");
        sel = i;
        var p = files[i];
        recipe = saved.TryGetValue(p, out var v) ? Recipe.From(v) : new Recipe();
        undo.Clear(); redo.Clear();
        source = null; small = null; original?.Dispose(); original = null; shown?.Dispose(); shown = null;
        zoom = 1; pan = PointF.Empty; page = "tools";
        foreach (var t in lutThumbs.Values) t.Dispose();
        lutThumbs.Clear(); lutFor = "";
        info = Path.GetFileName(p).ToUpperInvariant();
        if (Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant())) { Invalidate(); return; }
        int ticket = ++renderTicket;
        Task.Run(() =>
        {
            Bitmap b = null; string size = "";
            try { b = Engine.Read(p, 1800); size = Engine.Size(p); } catch (Exception e) { Ui(() => Tell("CAN'T OPEN • " + e.Message.ToUpperInvariant(), "no")); }
            var px = b == null ? null : Engine.FromBitmap(b);
            Engine.Pix sm = null;
            if (b != null) { float k = 220f / Math.Max(b.Width, b.Height); using var t = new Bitmap(b, Math.Max(1, (int)(b.Width * k)), Math.Max(1, (int)(b.Height * k))); sm = Engine.FromBitmap(t); }
            Ui(() =>
            {
                if (ticket != renderTicket) { b?.Dispose(); return; }
                original = b; source = px; small = sm;
                if (size.Length > 0) info = Path.GetFileName(p).ToUpperInvariant() + " • " + size;
                Render();
            });
        });
        Invalidate();
    }

    void Render()
    {
        if (source == null) { Invalidate(); return; }
        int ticket = ++renderTicket;
        var r = recipe.Copy(); var src = source;
        Task.Run(() =>
        {
            Engine.Pix o;
            try { o = Engine.Run(src, r, looks); }
            catch (Exception e) { Ui(() => Tell("EDIT ERROR • " + e.Message.ToUpperInvariant(), "no")); return; }
            var h = Engine.Histogram(o); var bmp = Engine.ToBitmap(o);
            Ui(() => { if (ticket != renderTicket || src != source) { bmp.Dispose(); return; } shown?.Dispose(); shown = bmp; hist = h; Invalidate(); });
        });
        if (group == "LUT") LutThumbs();
    }

    /// LUT: the photo in every LUT (small, made once per photo and edit).
    void LutThumbs()
    {
        if (small == null) return;
        var r = recipe.Copy(); r.Look = -1;
        var key = Current + JsonSerializer.Serialize(r.Save());
        if (key == lutFor) return;
        lutFor = key;
        var sm = small; var list = looks.ToList();
        Task.Run(() =>
        {
            for (int i = -1; i < list.Count; i++)
            {
                var ri = r.Copy(); ri.Look = i; ri["LOOKA"] = 100;
                Bitmap b;
                try { b = Engine.ToBitmap(Engine.Run(sm, ri, list)); } catch { continue; }
                int k = i;
                Ui(() => { if (lutFor != key) { b.Dispose(); return; } if (lutThumbs.TryGetValue(k, out var old)) old.Dispose(); lutThumbs[k] = b; Invalidate(); });
            }
        });
    }

    void Changed() { Remember(); Render(); Invalidate(); }
    void Push() { undo.Add(recipe.Copy()); if (undo.Count > 100) undo.RemoveAt(0); redo.Clear(); }
    void Step(string sound, Action a) { Push(); a(); if (sound != null) Sound.Play(sound); Changed(); }

    void Remember()
    {
        var p = Current; if (p == null) return;
        if (recipe.Empty) saved.Remove(p); else saved[p] = recipe.Save();
        try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(RecipeFile, JsonSerializer.Serialize(saved)); } catch { }
    }

    void Undo() { if (undo.Count == 0) return; redo.Add(recipe.Copy()); recipe = undo[^1]; undo.RemoveAt(undo.Count - 1); Sound.Play("undo"); Changed(); }
    void Redo() { if (redo.Count == 0) return; undo.Add(recipe.Copy()); recipe = redo[^1]; redo.RemoveAt(redo.Count - 1); Sound.Play("redo"); Changed(); }

    void Export(string dir, string what)
    {
        var p = Current; if (p == null || source == null) return;
        if (store.Root.Length == 0) { ChooseFolder(); if (store.Root.Length == 0) return; }
        var r = recipe.Copy();
        page = "tools";
        Tell("SAVING…", "ask");
        Task.Run(() =>
        {
            try
            {
                Engine.Pix full;
                using (var b = Engine.Read(p)) full = Engine.FromBitmap(b);
                using var o = Engine.ToBitmap(Engine.Run(full, r, looks));
                var name = Path.GetFileNameWithoutExtension(p) + "_OSMK";
                Directory.CreateDirectory(dir);
                var path = Path.Combine(dir, name + ".jpg");
                for (int i = 1; File.Exists(path); i++) path = Path.Combine(dir, name + "_" + i + ".jpg");
                Engine.SaveJpeg(o, path);
                Ui(() => Tell(what, "save"));
            }
            catch (Exception e) { Ui(() => Tell("NOT SAVED • " + e.Message.ToUpperInvariant(), "no")); }
        });
    }

    void Auto()
    {
        if (small == null) return;
        var r0 = recipe.Copy(); r0.Look = -1; foreach (var k in new[] { "EXP", "HIGHLIGHT", "SHADOW", "WHITES", "BLACKS", "CONTRAST", "VIBRANCE" }) r0[k] = Recipe.Def(k);
        var p = Engine.Run(small, r0, looks);
        var y = new List<double>();
        for (int i = 0; i < p.D.Length; i += 4) y.Add((p.D[i + 2] * 0.2126 + p.D[i + 1] * 0.7152 + p.D[i] * 0.0722) / 255);
        y.Sort();
        double At(double q) => y[(int)(q * (y.Count - 1))];
        double mid = Math.Max(0.02, At(0.5)), lo = At(0.02), hi = At(0.98);
        double ev = Math.Clamp(Math.Log2(Math.Pow(0.42, 2.2) / Math.Pow(mid, 2.2)) * 0.38, -1.2, 1.6);
        double blown = y.Count(v => v > 0.94) / (double)y.Count, deep = y.Count(v => v < 0.1) / (double)y.Count;
        int C(double v, double a, double b) => (int)Math.Round(Math.Clamp(v, a, b));
        Step("auto", () =>
        {
            recipe["EXP"] = C(ev * 20, -24, 32); recipe["HIGHLIGHT"] = -C(12 + blown * 600, 0, 70); recipe["SHADOW"] = C(8 + deep * 90, 0, 60);
            recipe["WHITES"] = C((0.95 - hi) * 90, -10, 35); recipe["BLACKS"] = -C(lo * 260, 0, 30); recipe["CONTRAST"] = C((0.75 - (hi - lo)) * 60, 0, 25); recipe["VIBRANCE"] = 12;
        });
    }

    void ResetGroup()
    {
        Step("reset", () =>
        {
            void Clear(IEnumerable<string> ks) { foreach (var k in ks) recipe.V.Remove(k); }
            switch (group)
            {
                case "CURVE": for (int m = 0; m < 4; m++) Clear(Engine.Points.Select(p => m + "C" + p).ToList()); break;
                case "COLOR MIX": for (int m = 0; m < 3; m++) Clear(Engine.Hues.Select(h => m + "X" + h).ToList()); break;
                case "GRADING": for (int z = 0; z < 3; z++) Clear(new[] { z + "GH", z + "GS", z + "GL" }); Clear(new[] { "BLEND", "BALANCE" }); break;
                case "LUT": recipe.Look = -1; Clear(new[] { "LOOKA" }); break;
                case "FILTER": recipe.Mist = 0; Clear(new[] { "FILA" }); break;
                case "FX": recipe.Fx = 0; Clear(new[] { "FXA" }); break;
                case "CROP": recipe.Ratio = 0; recipe.Rot = 0; recipe.Flip = false; Clear(new[] { "ANG", "CSIZE", "CX", "CY" }); break;
                case "PRESETS": recipe = new Recipe(); break;
                default: Clear(Engine.Params(group, 0).Select(p => p.Key)); break;
            }
        });
    }

    Dictionary<string, int> Style()
    {
        var d = recipe.Save();
        foreach (var k in new[] { "ANG", "CSIZE", "CX", "CY", "#RATIO", "#ROT", "#FLIP" }) d.Remove(k);
        return d;
    }

    void Wear(Dictionary<string, int> s)
    {
        var keep = recipe;
        recipe = Recipe.From(s);
        recipe.Ratio = keep.Ratio; recipe.Rot = keep.Rot; recipe.Flip = keep.Flip;
        foreach (var k in new[] { "ANG", "CSIZE", "CX", "CY" }) recipe[k] = keep[k];
    }

    void SavePresets() { try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(PresetFile, JsonSerializer.Serialize(presets)); } catch { } }

    void ChooseFolder()
    {
        folderMenu = false;
        using var d = new FolderBrowserDialog { Description = "Where OSMK BACKUP keeps your photos", UseDescriptionForTitle = true, ShowNewFolderButton = true };
        if (store.Root.Length > 0) d.SelectedPath = store.Root;
        if (d.ShowDialog(this) != DialogResult.OK) return;
        store.SetRoot(d.SelectedPath);
        ShowFolder(null);
        Tell("BACKUP FOLDER SET", "save");
    }

    void BrowseOther()
    {
        folderMenu = false;
        using var d = new FolderBrowserDialog { Description = "Show photos from this folder", UseDescriptionForTitle = true };
        if (d.ShowDialog(this) == DialogResult.OK) ShowFolder(d.SelectedPath);
    }

    void ShowFolder(string dir)
    {
        view = dir; folderMenu = false; stripScroll = 0;
        files = store.All(dir); sel = -1;
        source = null; original?.Dispose(); original = null; shown?.Dispose(); shown = null;
        Sound.Play("fold");
        if (files.Count > 0) Open(0);
        Invalidate();
    }

    void Import(string[] paths)
    {
        if (store.Root.Length == 0) { ChooseFolder(); if (store.Root.Length == 0) return; }
        var dir = Path.Combine(store.Root, "IMPORT"); Directory.CreateDirectory(dir);
        int n = 0;
        foreach (var p in paths)
        {
            var e = Path.GetExtension(p).ToLowerInvariant();
            if (!File.Exists(p) || !(Store.Pictures.Contains(e) || Store.Videos.Contains(e))) continue;
            var to = Path.Combine(dir, Path.GetFileName(p));
            for (int i = 1; File.Exists(to); i++) to = Path.Combine(dir, Path.GetFileNameWithoutExtension(p) + "_" + i + e);
            File.Copy(p, to); n++;
        }
        ShowFolder(dir);
        Tell($"IMPORTED {n}", "save");
    }

    void PickFiles()
    {
        using var d = new OpenFileDialog { Multiselect = true, Filter = "Photos and videos|*.jpg;*.jpeg;*.png;*.heic;*.heif;*.tif;*.tiff;*.dng;*.webp;*.mov;*.mp4" };
        if (d.ShowDialog(this) == DialogResult.OK) Import(d.FileNames);
    }

    Bitmap Thumb(string p)
    {
        if (thumbs.TryGetValue(p, out var t)) return t;
        if (thumbAsked.Add(p) && !Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant()))
            Task.Run(() => { Bitmap b = null; try { b = Engine.Read(p, 300); } catch { } Ui(() => { if (b != null) { thumbs[p] = b; Invalidate(); } }); });
        return null;
    }

    void ToggleIP()
    {
        showIP = !showIP;
        try { var m = Path.Combine(Store.ConfigDir, "showip"); Directory.CreateDirectory(Store.ConfigDir); if (showIP) File.WriteAllText(m, "1"); else File.Delete(m); } catch { }
    }

    void OpenGroup(string g)
    {
        if (page == "tools" && g == group) { hidden = !hidden; if (hidden) Sound.Play("fold"); else Glitch("unfold"); }
        else
        {
            group = g; hidden = false; page = "tools"; panelScroll = 0;
            Glitch("menu" + Math.Min(13, Array.IndexOf(Engine.Groups, g)));
            if (g == "LUT") LutThumbs();
        }
        Invalidate();
    }

    // MARK: drawing helpers

    void ScreenBox(Graphics g, RectangleF r, float rad, Color fill, float lip = 2f)
    {
        using (var p = Round(new RectangleF(r.X - S(2f), r.Y - S(2f) + S(lip), r.Width + S(4f), r.Height + S(4f)), rad + S(2f))) using (var b = new SolidBrush(Lip)) g.FillPath(b, p);
        using (var p = Round(RectangleF.Inflate(r, S(2f), S(2f)), rad + S(2f))) using (var b = new SolidBrush(Rim)) g.FillPath(b, p);
        using (var p = Round(r, rad)) using (var b = new SolidBrush(fill)) g.FillPath(b, p);
    }

    /// A small dot capsule (title bar): solid when on.
    RectangleF TitlePill(Graphics g, float right, float cy, string t, bool on, Action a, Color? col = null)
    {
        float p = P(1.25f), w = Dots.Width(t, p) + S(22f), h = S(22f);
        var r = new RectangleF(right - w, cy - h / 2, w, h);
        using (var path = Round(r, h / 2))
        {
            using (var b = new SolidBrush(on ? (col ?? Red) : Color.FromArgb(10, 10, 10))) g.FillPath(b, path);
            using var pen = new Pen(on ? (col ?? Red) : Color.FromArgb(60, 60, 60), S(1.2f)); g.DrawPath(pen, path);
        }
        Dots.Center(g, t, r, p, on ? Color.Black : Color.FromArgb(205, 205, 205));
        hits.Add(new Hit { R = r, Click = () => { Sound.Play("tab1"); a(); Invalidate(); } });
        return r;
    }

    static GraphicsPath Round(RectangleF r, float rad)
    {
        var p = new GraphicsPath(); float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
        if (d < 1) { p.AddRectangle(r); return p; }
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90); p.CloseFigure();
        return p;
    }

    // MARK: the window

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        hits.Clear();
        float W = ClientSize.Width, H = ClientSize.Height;
        g.FillRectangle(body, 0, 0, W, H);

        float m = S(14f), stripW = S(150f), barH = S(42f);
        DrawTitle(g, new RectangleF(0, 0, W, TitleH));
        float top = TitleH + S(12f);
        var strip = new RectangleF(m, top, stripW, H - top - m);
        float x0 = strip.Right + S(18f);
        var bar = new RectangleF(x0, H - m - barH, W - m - x0, barH);
        var screen = new RectangleF(x0, top, W - m - x0, bar.Y - S(12f) - top);
        DrawScreen(g, screen);
        DrawBar(g, bar);
        DrawStrip(g, strip);
    }

    void DrawTitle(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(Color.FromArgb(14, 14, 14))) g.FillRectangle(b, r);
        float p = P(1.6f), y = r.Y + (r.Height - Dots.Height(p)) / 2, x = S(18f), cy = r.Y + r.Height / 2;
        Dots.Draw(g, "OSMK", x, y, p, Lit); x += Dots.Width("OSMK", p) + S(12f);
        using (var b = new SolidBrush(Red)) g.FillEllipse(b, x, cy - S(3.5f), S(7f), S(7f));
        x += S(19f);
        Dots.Draw(g, "SAFELIGHT", x, y, p, Dim); x += Dots.Width("SAFELIGHT ", p);
        Dots.Draw(g, "フォトエディットシステム", x, y, p, Lit); x += Dots.Width("フォトエディットシステム", p) + S(28f);

        // caption keys, from the right
        float kw = S(46f), right = r.Right;
        var keys = new (string[], Action, bool)[] { (EIcon.Close, Close, true), (WindowState == FormWindowState.Maximized ? EIcon.Restore : EIcon.Max, Maximize, false), (EIcon.Min, () => { WindowState = FormWindowState.Minimized; Sound.Play("fold"); }, false) };
        var mouse = PointToClient(Cursor.Position);
        foreach (var (icon, act, close) in keys)
        {
            var kr = new RectangleF(right - kw, r.Y, kw, r.Height);
            bool over = kr.Contains(mouse);
            if (over) using (var b = new SolidBrush(close ? Red : Color.FromArgb(40, 40, 40))) g.FillRectangle(b, kr);
            var ic = new EPix(9, 9, Sk); ic.Icon(icon, 0, 0, EPix.On);
            ic.Inks[1] = over && close ? Color.White : Color.FromArgb(200, 200, 200);
            float q = P(1.1f);
            ic.Draw(g, kr.X + (kr.Width - 9 * q) / 2, cy - 4.5f * q, q);
            hits.Add(new Hit { R = kr, Click = act });
            right -= kw;
        }
        right -= S(10f);
        var lt = link.Phone.Length > 0 ? "● " + link.Phone.ToUpperInvariant() : "○ NO LINK";
        float lp = P(1.25f);
        right -= Dots.Width(lt, lp);
        Dots.Draw(g, lt, right, cy - Dots.Height(lp) / 2, lp, link.Phone.Length > 0 ? Green : Dim);
        right -= S(14f);
        right = TitlePill(g, right, cy, Sound.On ? "SOUND ON" : "SOUND OFF", Sound.On, Sound.Toggle, Color.FromArgb(242, 242, 242)).X - S(8f);
        var folder = store.Root.Length == 0 ? "↓ BACKUP • PICK FOLDER" : "↓ BACKUP • " + store.Root.ToUpperInvariant();
        folder = Dots.Fit(folder, S(260f), P(1.25f));
        right = TitlePill(g, right, cy, folder, store.Root.Length == 0, ChooseFolder).X - S(8f);
        right = TitlePill(g, right, cy, showIP ? "IP " + LinkServer.Address() : "IP ••••", false, ToggleIP).X - S(14f);

        // the photo in the middle of what is left
        var t = Dots.Fit(info, right - x, P(1.25f));
        Dots.Draw(g, t, x + Math.Max(0, (right - x - Dots.Width(t, P(1.25f))) / 2), cy - Dots.Height(P(1.25f)) / 2, P(1.25f), Color.FromArgb(150, 150, 150));
    }

    // MARK: the big screen: keys · photo · panel

    void DrawScreen(Graphics g, RectangleF s)
    {
        ScreenBox(g, s, S(24f), Skin.Grounds[ground], 1.5f);
        var st = g.Save();
        using (var clip = Round(s, S(24f))) g.SetClip(clip);
        float W = s.Width, H = s.Height;
        bool curve = page == "tools" && group == "CURVE" && !hidden;
        bool showPanel = page != "tools" || !hidden;
        float pw = curve ? Math.Min(S(470f), W * 0.46f) : S(340f);
        panelRect = new RectangleF(s.X + W - S(20f) - pw, s.Y + S(14f), pw, H - S(22f));
        photoRect = new RectangleF(s.X + S(76f), s.Y + S(7f), (showPanel ? panelRect.X - S(12f) : s.Right - S(12f)) - s.X - S(76f), H - S(14f));
        DrawPhoto(g, photoRect);
        if (showPanel) DrawPanel(g, panelRect);
        DrawKeys(g, s);
        g.Restore(st);
    }

    void DrawKeys(Graphics g, RectangleF s)
    {
        float q = Q, k = S(44f);
        var spots = Enumerable.Range(0, 5).Select(i => new PointF(s.X + S(17f), s.Y + S(10f) + i * (s.Height - S(120f)) / 4.6f)).ToArray();
        void Key(int i, string[] icon, bool dim, bool lit, Action a, Action<bool> hold = null, string key = null)
        {
            var r = new RectangleF(spots[i].X, spots[i].Y, k, k);
            var px = new EPix(9, 12, Sk); px.Icon(icon, 0, 0, dim ? EPix.Low : (lit ? EPix.Hi : EPix.On));
            if (lit) for (int j = 0; j < 9; j++) px.Set(j, 11, EPix.Hi);
            px.Draw(g, r.X + (k - 9 * q) / 2, r.Y + (k - 9 * q) / 2, q);
            hits.Add(new Hit { R = r, Click = dim ? null : a, Key = key });
        }
        Key(0, EIcon.Undo, undo.Count == 0, false, Undo);
        Key(1, EIcon.Redo, redo.Count == 0, false, Redo);
        // background: black → nearly black → grey → white
        {
            var r = new RectangleF(spots[2].X, spots[2].Y, k, k);
            var px = new EPix(11, 14, Sk);
            for (int i = 1; i < 10; i++) { px.Set(i, 0, EPix.On); px.Set(i, 10, EPix.On); px.Set(0, i, EPix.On); px.Set(10, i, EPix.On); }
            var spots2 = new (double, int, int)[] { (0, 2, 2), (0.17, 6, 2), (0.5, 2, 6), (1, 6, 6) };
            foreach (var (w, x, y) in spots2) { int c = (int)(w * 255); var ink = px.Ink(Color.FromArgb(c, c, c)); for (int j = 0; j < 3; j++) for (int i = 0; i < 3; i++) px.Set(x + i, y + j, ink); }
            for (int i = 0; i < 4; i++) { var c = i == ground ? EPix.On : EPix.Low; px.Set(i * 3, 13, c); px.Set(i * 3 + 1, 13, c); }
            px.Draw(g, r.X + (k - 11 * q) / 2, r.Y + (k - 14 * q) / 2, q);
            hits.Add(new Hit { R = r, Click = () => { ground = (ground + 1) % 4; Sound.Play("bg" + ground); Invalidate(); } });
        }
        Key(3, split ? EIcon.Sides : EIcon.Compare, original == null, split || comparing, () => { split = !split; comparing = false; Sound.Play(split ? "split" : "after"); }, null, "compare");
        // SAVE
        {
            int w = EPix.W("SAVE") + 12;
            var px = new EPix(w, 15, Sk); px.Pill(0, 0, w, 15); px.Text("SAVE", 6, 4, EPix.None);
            var r = new RectangleF(s.X + S(5f), s.Bottom - S(52f), S(68f), k);
            px.Inks[EPix.Fill] = Sk.On;
            px.Draw(g, r.X + (r.Width - w * q) / 2, r.Y + (k - 15 * q) / 2, q);
            hits.Add(new Hit { R = r, Click = () => { if (source == null) return; page = "save"; hidden = false; Glitch("ask"); } });
        }
    }

    void DrawPhoto(Graphics g, RectangleF r)
    {
        var p = Current;
        var after = shown ?? original;
        if (after != null)
        {
            if (split && original != null)
            {
                float gap = S(6f), w = (r.Width - gap) / 2;
                Fit(g, original, new RectangleF(r.X, r.Y, w, r.Height), 1, PointF.Empty, "BEFORE");
                Fit(g, after, new RectangleF(r.X + w + gap, r.Y, w, r.Height), 1, PointF.Empty, "AFTER");
            }
            else Fit(g, comparing ? original : after, r, zoom, pan, comparing ? "BEFORE" : null);
            hits.Add(new Hit { R = r, Key = "photo" });
        }
        else if (p != null)
        {
            var video = Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant());
            Dots.Center(g, video ? "VIDEO • CLICK TO PLAY" : "LOADING", r, Q, Sk.Mid);
            if (video) hits.Add(new Hit { R = r, Click = () => { try { Process.Start(new ProcessStartInfo(p) { UseShellExecute = true }); } catch { } } });
        }
        else Dots.Center(g, store.Root.Length == 0 ? "PICK THE BACKUP FOLDER (TOP RIGHT)" : "NO PHOTO", r, Q, Sk.Mid);

        // messages: a small tag on the photo, like the phone
        if ((DateTime.Now - noteAt).TotalSeconds < 4 && note.Length > 0) PhotoTag(g, note, r.X + S(8f), r.Y + S(8f));
    }

    void Fit(Graphics g, Bitmap img, RectangleF box, float z, PointF off, string tag)
    {
        float k = Math.Min(box.Width / img.Width, box.Height / img.Height) * z;
        float w = img.Width * k, h = img.Height * k;
        float mx = Math.Max(0, (w - box.Width) / 2), my = Math.Max(0, (h - box.Height) / 2);
        float ox = Math.Clamp(off.X, -mx, mx), oy = Math.Clamp(off.Y, -my, my);
        var st = g.Save(); g.SetClip(box, CombineMode.Intersect);
        g.DrawImage(img, box.X + (box.Width - w) / 2 + ox, box.Y + (box.Height - h) / 2 + oy, w, h);
        g.Restore(st);
        if (tag != null) PhotoTag(g, tag, box.X + Math.Max(0, (box.Width - w) / 2) + S(8f), box.Y + Math.Max(0, (box.Height - h) / 2) + S(8f));
    }

    void PhotoTag(Graphics g, string t, float x, float y)
    {
        float q = Q; int w = EPix.W(t) + 12;
        var r = new RectangleF(x, y, w * q, 15 * q);
        using (var b = new SolidBrush(Color.FromArgb(215, 0, 0, 0))) using (var path = Round(r, r.Height / 2)) g.FillPath(b, path);
        var px = new EPix(w, 15, Skin.Of(0)); px.Text(t, 6, 4, EPix.On); px.Draw(g, x, y, q);
    }

    // MARK: the panel (ported from the phone's EPanel)

    sealed class PanelBuild
    {
        public EPix Head, Body; public int C, Y; public List<Hit> HeadHits = new(), Hits = new();
        public List<RectangleF> Plates = new(); public List<(int zone, RectangleF r)> Discs = new();
        public float ThumbsTop = -1;
    }

    const int HeadRows = 20;

    void DrawPanel(Graphics g, RectangleF r)
    {
        float q = Q;
        var b = new PanelBuild { C = (int)(r.Width / q) };
        b.Head = new EPix(b.C, HeadRows, Sk); b.Body = new EPix(b.C, 900, Sk);
        b.Head.Run = glitch; b.Body.Run = glitch;
        float room = r.Height - HeadRows * q;
        switch (page)
        {
            case "save":
                Histogram(b);
                b.Body.Text("SAVE", 0, 3, EPix.On); b.Body.Text("THE ORIGINAL IS KEPT", 0, 14, EPix.Mid); b.Y = 28;
                Flow(b, new (string, bool, Action)[]
                {
                    ("SAVE COPY", true, () => Export(store.Edits, "SAVED IN EDITS")),
                    ("→ IPHONE", false, () => Export(store.Outbox, "WAITING FOR THE IPHONE")),
                    ("+ PRESET", false, AddPreset),
                    ("CANCEL", false, () => { page = "tools"; Sound.Play("unfold"); }),
                });
                break;
            default:
                if (group != "CURVE") Histogram(b);
                Header(b);
                Tools(b, room);
                break;
        }
        pb = b;
        float maxScroll = b.ThumbsTop >= 0 ? 0 : Math.Max(0, b.Y * q - room);
        panelScroll = Math.Clamp(panelScroll, 0, maxScroll);

        b.Head.Draw(g, r.X, r.Y, q);
        foreach (var h in b.HeadHits) { h.R = new RectangleF(r.X + h.R.X, r.Y + h.R.Y, h.R.Width, h.R.Height); hits.Add(h); }

        var area = new RectangleF(r.X - S(4f), r.Y + HeadRows * q, r.Width + S(8f), r.Height - HeadRows * q);
        var st = g.Save(); g.SetClip(area, CombineMode.Intersect);
        float oy = r.Y + HeadRows * q - panelScroll;
        using (var pl = new SolidBrush(Color.FromArgb(6, 6, 6)))
            foreach (var p in b.Plates) using (var path = Round(new RectangleF(r.X + p.X, oy + p.Y, p.Width, p.Height), S(8f))) g.FillPath(pl, path);
        foreach (var (z, d) in b.Discs) { g.DrawImage(Wheel.Disc((int)d.Width), r.X + d.X, oy + d.Y); Marker(g, z, new RectangleF(r.X + d.X, oy + d.Y, d.Width, d.Height)); }
        b.Body.Draw(g, r.X, oy, q, area);
        if (b.ThumbsTop >= 0) LutGrid(g, new RectangleF(r.X, oy + b.ThumbsTop, r.Width, area.Bottom - (oy + b.ThumbsTop)), area);
        g.Restore(st);
        foreach (var h in b.Hits)
        {
            var rr = new RectangleF(r.X + h.R.X, oy + h.R.Y, h.R.Width, h.R.Height);
            if (!rr.IntersectsWith(area)) continue;
            h.R = RectangleF.Intersect(rr, area); h.Body = false;
            hits.Add(h);
        }
        hits.Add(new Hit { R = area, Key = "panel" });                                       // scrolling where nothing else is
        hits.Insert(0, new Hit { R = RectangleF.Inflate(r, S(4f), S(4f)), Key = "panelBack" });
    }

    void Histogram(PanelBuild b)
    {
        for (int i = 0; i < 48; i++)
        {
            float v = Math.Max(hist[(int)(i * 64 / 48.0)], hist[Math.Min(63, (int)(i * 64 / 48.0) + 1)]);
            int t = (int)Math.Round(v * 14);
            for (int j = 0; j < Math.Max(1, t); j++) b.Head.Set(i, 16 - j, t == 0 ? EPix.Low : (j == t - 1 ? EPix.On : EPix.Mid));
        }
    }

    void Header(PanelBuild b)
    {
        float q = Q; int right = b.C;
        void Add(string s, bool solid, Action go)
        {
            int w = EPix.W(s) + 14, x = right - w;
            if (solid) b.Head.Pill(x, 1, w, 15); else b.Head.Ring(x, 1, w, 15, EPix.Mid);
            b.Head.Text(s, x + 7, 5, solid ? EPix.None : EPix.On);
            b.HeadHits.Add(new Hit { R = new RectangleF(x * q - S(4f), -S(6f), w * q + S(8f), HeadRows * q + S(6f)), Click = go });
            right = x - 5;
        }
        Add(group == "PRESETS" ? "RESET ALL" : "RESET", false, ResetGroup);
        switch (group)
        {
            case "LIGHTING": Add("AUTO", true, Auto); break;
            case "CURVE": Add("DONE", true, () => OpenGroup("LIGHTING")); break;
            case "CROP":
                Add("FLIP", false, () => Step("flip", () => recipe.Flip = !recipe.Flip));
                Add("ROTATE", false, () => Step("rotate", () => recipe.Rot = (recipe.Rot + 1) % 4));
                break;
        }
    }

    int nameW;

    void Tools(PanelBuild b, float room)
    {
        var ps = group == "GRADING" ? Array.Empty<Param>() : Engine.Params(group, Mode);
        nameW = (ps.Length == 0 ? 0 : ps.Max(p => EPix.W(p.Name))) + (group == "COLOR MIX" ? 15 : 7);
        switch (group)
        {
            case "CURVE": Curve(b, room); break;
            case "GRADING": Grade(b); break;
            case "COLOR MIX":
                Tabs(b, Engine.Modes(group), Mode, i => { mode[group] = i; Glitch("tab" + i); });
                foreach (var p in ps) Slider(b, p);
                break;
            case "LUT":
                Slider(b, ps[0]);
                b.ThumbsTop = b.Y * Q + S(4f);
                break;
            case "FILTER":
                Slider(b, ps[0]); b.Y += 2;
                Flow(b, Engine.MistNames.Select((n, i) => (n, recipe.Mist == i, (Action)(() => Step("glass" + (i % 4), () => recipe.Mist = i)))).ToArray());
                break;
            case "FX":
                Slider(b, ps[0]); b.Y += 2;
                Flow(b, Engine.FxNames.Select((n, i) => (n, recipe.Fx == i, (Action)(() => Step("bit" + (i % 5), () => recipe.Fx = i)))).ToArray());
                break;
            case "CROP":
                foreach (var p in ps) Slider(b, p);
                b.Y += 2;
                Flow(b, Engine.Ratios.Select((r, i) => (r.Item1, recipe.Ratio == i, (Action)(() => Step("ratio" + (i % 5), () => recipe.Ratio = i)))).ToArray());
                break;
            case "PRESETS":
            {
                b.Y += 2;
                var keys = new List<(string, bool, Action)> { ("+ NEW", false, AddPreset), ("COPY", false, () => { clipboard = Style(); Tell("EDIT COPIED", "copy"); }),
                    ("PASTE", false, () => { if (clipboard != null) Step("paste", () => Wear(clipboard)); else Tell("NOTHING COPIED YET", "no"); }) };
                if (presetSel >= 0 && presetSel < presets.Count) keys.Add(("DELETE", false, () => { presets.RemoveAt(presetSel); presetSel = -1; SavePresets(); Sound.Play("bin"); }));
                Flow(b, keys.ToArray());
                if (presets.Count > 0)
                {
                    b.Y += 2;
                    Flow(b, presets.Select((p, i) => ($"MY {i + 1}", presetSel == i, (Action)(() => { presetSel = i; Step("mine" + (i % 4), () => Wear(presets[i].Value)); }))).ToArray());
                }
                break;
            }
            default:
                foreach (var p in ps) Slider(b, p);
                break;
        }
    }

    void AddPreset()
    {
        presets.Add(new KeyValuePair<string, Dictionary<string, int>>("MY", Style()));
        if (presets.Count > 12) presets.RemoveAt(0);
        presetSel = presets.Count - 1; SavePresets();
        page = "tools";
        Tell($"SAVED AS MY {presets.Count}", "keep");
    }

    static string ValueText(Param p, int v)
    {
        var sign = v > 0 && p.Lo < 0 ? "+" : "";
        if (p.Div == 1) return sign + v;
        return sign + (v / (double)p.Div).ToString(p.Div >= 20 ? "0.00" : "0.0");
    }

    void Slider(PanelBuild b, Param p, int? name = null)
    {
        const int row = 18;
        int v = recipe[p.Key], def = Recipe.Def(p.Key), o = b.Y + row / 2, x = 0;
        var tint = p.Hue >= 0 ? b.Body.Ink(Chips[p.Hue]) : EPix.On;
        if (p.Hue >= 0)
        {
            for (int j = 0; j < 5; j++) for (int i = 0; i < 5; i++) if (!((i == 0 || i == 4) && (j == 0 || j == 4))) b.Body.Set(i, o - 2 + j, tint);
            x = 8;
        }
        bool moved = v != def;
        b.Body.Text(p.Name, x, o - 3, moved ? EPix.On : EPix.Mid);
        var s = ValueText(p, v);
        b.Body.Text(s, b.C - EPix.W(s), o - 3, moved ? EPix.Hi : EPix.Mid);
        int x0 = name ?? nameW, x1 = b.C - 37;
        x1 -= (x1 - x0) % 2;
        int n = Math.Max(2, x1 - x0);
        int pos = x0 + (int)Math.Round((v - p.Lo) / (double)(p.Hi - p.Lo) * n);
        int zero = x0 + (int)Math.Round((def - p.Lo) / (double)(p.Hi - p.Lo) * n);
        if (p.Lo < 0 && def == 0) zero = x0 + n / 2;
        for (int k = x0; k <= x0 + n; k++) b.Body.Set(k, o, moved && k >= Math.Min(pos, zero) && k <= Math.Max(pos, zero) ? tint : EPix.Low);
        if (p.Lo < 0) { b.Body.Set(zero, o - 2, EPix.Low); b.Body.Set(zero, o + 2, EPix.Low); }
        foreach (var k in new[] { -2, -1, 1, 2 }) b.Body.Set(pos + k, o, EPix.None);
        for (int j = -5; j <= 5; j++) b.Body.Set(pos, o + j, EPix.Hi);
        b.Hits.Add(new Hit { R = new RectangleF(0, b.Y * Q, b.C * Q, row * Q), Kind = Kind.Slider, P = p, Len = n * Q, Key = p.Key });
        b.Y += row;
    }

    void Tabs(PanelBuild b, string[] names, int cur, Action<int> go)
    {
        var ws = names.Select(EPix.W).ToArray();
        int extra = Math.Max(4, (b.C - ws.Sum()) / names.Length), x = 0;
        for (int i = 0; i < names.Length; i++)
        {
            int w = ws[i] + extra, k = i;
            if (i == cur) b.Body.Pill(x, b.Y, w - 1, 13); else b.Body.Ring(x, b.Y, w - 1, 13, EPix.Low);
            b.Body.Text(names[i], x + (w - 1 - ws[i]) / 2, b.Y + 3, i == cur ? EPix.None : EPix.On);
            b.Hits.Add(new Hit { R = new RectangleF(x * Q, b.Y * Q - S(3f), w * Q, 13 * Q + S(6f)), Click = () => go(k) });
            x += w;
        }
        b.Y += 18;
    }

    void Flow(PanelBuild b, (string, bool, Action)[] keys)
    {
        int x = 0;
        foreach (var (n, on, go) in keys)
        {
            int w = EPix.W(n) + 11;
            if (x + w > b.C) { x = 0; b.Y += 19; }
            if (on) b.Body.Pill(x, b.Y, w, 13); else b.Body.Ring(x, b.Y, w, 13, EPix.Low);
            b.Body.Text(n, x + (w - EPix.W(n)) / 2, b.Y + 3, on ? EPix.None : EPix.On);
            b.Hits.Add(new Hit { R = new RectangleF(x * Q - S(2f), b.Y * Q - S(3f), w * Q + S(4f), 13 * Q + S(6f)), Click = go });
            x += w + 4;
        }
        b.Y += 17;
    }

    // MARK: curve

    void Curve(PanelBuild b, float room)
    {
        float Qp = Q; int md = Mode;
        Tabs(b, Engine.Modes("CURVE"), md, i => { mode["CURVE"] = i; Glitch("tab" + i); });
        int rows = Math.Max(60, (int)(room / Qp) - b.Y - 3 - 20 - 18 - 2), n = b.C, top = b.Y;
        int mx = 14, my = 9, pw = n - mx * 2, ph = rows - my * 2, left = mx, up = top + my;
        var graph = new RectangleF(0, top * Qp, n * Qp, rows * Qp);
        b.Plates.Add(graph);
        b.Hits.Add(new Hit { R = graph, Kind = Kind.Curve, Len = ph * Qp, Zone = (int)(mx * Qp) });
        byte grid = b.Body.Ink(Color.FromArgb(74, 74, 74)), haze = b.Body.Ink(Color.FromArgb(48, 48, 48)), edge = b.Body.Ink(Color.FromArgb(77, 77, 77));
        for (int x = 0; x < pw; x++)
        {
            double bb = x / (double)(pw - 1) * 63; int i = (int)bb; float z = (float)(bb - i);
            float v = hist[i] * (1 - z) + hist[Math.Min(63, i + 1)] * z; int t = (int)(v * ph * 0.8f);
            if (x % 2 == 0) for (int j = 2; j < Math.Max(2, t); j += 2) b.Body.Set(left + x, up + ph - 1 - j, haze);
            b.Body.Set(left + x, up + ph - 1 - t, edge);
        }
        for (int i = 0; i <= 4; i++)
        {
            int gx = left + i * (pw - 1) / 4, gy = up + i * (ph - 1) / 4;
            for (int j = 0; j < ph; j += 4) b.Body.Set(gx, up + j, grid);
            for (int j = 0; j < pw; j += 4) b.Body.Set(left + j, gy, grid);
        }
        var line = new[] { Sk.On, Chips[0], Chips[3], Chips[5] }[md];
        var shades = Enumerable.Range(1, 5).Select(k => b.Body.Ink(Color.FromArgb(k * 51, line))).ToArray();
        var pts = Engine.Points.Select(p => (float)recipe[md + "C" + p]).ToArray();
        double top0 = ph - 1;
        double At(double u) => (1 - Core.Curve(pts, (float)Math.Clamp(u, 0, 1))) * top0;
        double e = 1.0 / (pw - 1);
        for (int x = 0; x < pw; x++)
        {
            double u = x * e, v = At(u), slope = (At(u + e) - At(u - e)) / (Math.Min(1, u + e) - Math.Max(0, u - e)) * e;
            double k = Math.Sqrt(1 + slope * slope); int reach = (int)Math.Ceiling(2.2 * k);
            for (int rr = Math.Max(-3, (int)v - reach); rr <= Math.Min(ph + 2, (int)v + 1 + reach); rr++)
            {
                int a = (int)Math.Round(Math.Clamp(1.75 - Math.Abs(rr - v) / k, 0, 1) * 5);
                if (a > 0) b.Body.Set(left + x, up + rr, shades[a - 1]);
            }
        }
        var white = b.Body.Ink(Color.FromArgb(245, 245, 245));
        for (int i = 0; i < 5; i++)
        {
            bool on = i == point; int R = on ? 7 : 4;
            int cx = left + i * (pw - 1) / 4, cy = my + (int)Math.Round(At(i / 4.0));
            for (int dy = -(R + 2); dy <= R + 2; dy++) for (int dx = -(R + 2); dx <= R + 2; dx++)
            {
                double z = Math.Sqrt(dx * dx + dy * dy); int px = cx + dx, py = cy + dy;
                if (px < 0 || py < 0 || px >= n || py >= rows || z > R + 1.4) continue;
                byte ink = z > R + 0.4 ? EPix.None : (on ? (z > R - 1.6 || z < 2.3 ? white : EPix.None) : shades[4]);
                b.Body.Set(px, top + py, ink);
            }
        }
        b.Y += rows + 3;
        for (int i = 0; i < 5; i++)
        {
            int x = i * b.C / 5, w = (i + 1) * b.C / 5 - x - 1, v = (int)pts[i]; bool sel2 = i == point;
            string nm = Engine.Points[i], s = (v > 0 ? "+" : "") + v;
            if (sel2) b.Body.Pill(x, b.Y, w, 20);
            byte ink = sel2 ? EPix.None : (v != 0 ? EPix.On : EPix.Mid);
            b.Body.Text(nm, x + (w - EPix.W(nm)) / 2, b.Y + 2, ink); b.Body.Text(s, x + (w - EPix.W(s)) / 2, b.Y + 11, ink);
            int k = i;
            b.Hits.Add(new Hit { R = new RectangleF(x * Qp, b.Y * Qp, w * Qp, 20 * Qp), Click = () => { point = k; Sound.Play("point" + k); } });
        }
        b.Y += 20;
        Slider(b, new Param(Engine.Points[point], md + "C" + Engine.Points[point]), EPix.W("SHADOW") + 7);
    }

    // MARK: grading

    void Grade(PanelBuild b)
    {
        int cur = Mode; float W = b.C * Q, d = MathF.Floor(Math.Min(S(104f), (W - S(16f)) / 3)), gap = (W - d * 3) / 2;
        var names = new[] { "SHADOW", "MID", "HIGH" };
        for (int z = 0; z < 3; z++)
        {
            var r = new RectangleF(z * (d + gap), S(4f), d, d);
            b.Discs.Add((z, r));
            b.Hits.Add(new Hit { R = RectangleF.Inflate(r, S(4f), 0), Kind = Kind.Wheel, Zone = z, Len = d / Wheel.N * ((Wheel.N - 1) / 2f - 5) });
            int w = EPix.W(names[z]), x = Math.Clamp((int)Math.Round((r.X + r.Width / 2) / Q) - w / 2, 0, b.C - w);
            b.Body.Text(names[z], x, (int)Math.Ceiling(d / Q) + 6, z == cur ? EPix.On : EPix.Mid);
        }
        b.Y = (int)Math.Ceiling(d / Q) + 16;
        nameW = EPix.W("BALANCE") + 7;
        Slider(b, new Param("LUM", cur + "GL"));
        Slider(b, new Param("BLEND", "BLEND", 0, 100));
        Slider(b, new Param("BALANCE"));
    }

    void Marker(Graphics g, int z, RectangleF r)
    {
        float q = r.Width / Wheel.N; double R = (Wheel.N - 1) / 2.0;
        double sat = recipe[z + "GS"] / 100.0, hue = recipe[z + "GH"] / 360.0;
        int mx = (int)Math.Round(R + Math.Cos(hue * 2 * Math.PI) * (R - 5) * sat), my = (int)Math.Round(R - Math.Sin(hue * 2 * Math.PI) * (R - 5) * sat);
        void Dot(int x, int y, Color c) { float k = q * 0.5f; using var b = new SolidBrush(c); g.FillEllipse(b, r.X + (x + 0.5f) * q - k, r.Y + (y + 0.5f) * q - k, k * 2, k * 2); }
        if (Mode == z)
            for (int y = 0; y < Wheel.N; y++) for (int x = 0; x < Wheel.N; x++)
            {
                double d = Math.Sqrt((x - R) * (x - R) + (y - R) * (y - R));
                if (d <= R + 0.35 && d > R - 0.65) Dot(x, y, Color.FromArgb(245, 245, 245));
            }
        using (var b = new SolidBrush(Color.FromArgb(4, 4, 4))) g.FillEllipse(b, r.X + (mx - 4) * q, r.Y + (my - 4) * q, q * 9, q * 9);
        var inner = sat > 0 ? Wheel.Tone(hue, 1) : Color.FromArgb(18, 18, 18);
        for (int dy = -4; dy <= 4; dy++) for (int dx = -4; dx <= 4; dx++)
        {
            double d = Math.Sqrt(dx * dx + dy * dy);
            if (d <= 2) Dot(mx + dx, my + dy, inner); else if (d <= 3.2) Dot(mx + dx, my + dy, Color.White);
        }
    }

    // MARK: LUT thumbnails

    void LutGrid(Graphics g, RectangleF r, RectangleF clip)
    {
        int cols = 3; float gap = S(8f), w = (r.Width - gap * (cols - 1)) / cols, h = w * 0.66f, lab = S(18f);
        for (int i = -1; i < looks.Count; i++)
        {
            int k = i + 1;
            var cr = new RectangleF(r.X + (k % cols) * (w + gap), r.Y + (k / cols) * (h + lab + gap) - lutScroll, w, h);
            if (cr.Bottom + lab < clip.Y || cr.Y > clip.Bottom) continue;
            bool on = recipe.Look == i;
            using (var path = Round(cr, S(6f)))
            {
                if (lutThumbs.TryGetValue(i, out var t))
                {
                    var st = g.Save(); g.SetClip(path, CombineMode.Intersect);
                    float kk = Math.Max(cr.Width / t.Width, cr.Height / t.Height);
                    g.DrawImage(t, cr.X + (cr.Width - t.Width * kk) / 2, cr.Y + (cr.Height - t.Height * kk) / 2, t.Width * kk, t.Height * kk);
                    g.Restore(st);
                }
                else using (var b = new SolidBrush(Color.FromArgb(38, 38, 38))) g.FillPath(b, path);
            }
            if (on) using (var pen = new Pen(Sk.On, S(2f))) using (var path = Round(RectangleF.Inflate(cr, S(3f), S(3f)), S(8f))) g.DrawPath(pen, path);
            var name = i < 0 ? "NONE" : looks[i].Name;
            float q = Q;
            name = name.Length > (int)(w / (6 * q)) ? name[..Math.Max(1, (int)(w / (6 * q)))] : name;
            var px = new EPix((int)(w / q), 7, Sk); px.Text(name, (px.Cols - EPix.W(name)) / 2, 0, on ? EPix.On : EPix.Mid); px.Draw(g, cr.X, cr.Bottom + S(5f), q);
            int look = i;
            var hr = RectangleF.Intersect(new RectangleF(cr.X, cr.Y, w, h + lab), clip);
            if (hr.Height > 0) hits.Add(new Hit { R = hr, Click = () => Step("film" + ((look + 1) % 4), () => recipe.Look = look), Key = "lut" });
        }
        lutMax = Math.Max(0, ((looks.Count + cols) / cols) * (h + lab + gap) - r.Height);
    }
    float lutScroll, lutMax;

    // MARK: the LED strip: the menu, as on the phone

    void DrawBar(Graphics g, RectangleF r)
    {
        float q = Q;
        using (var p = Round(new RectangleF(r.X, r.Y + S(1.5f), r.Width, r.Height), r.Height / 2)) using (var b = new SolidBrush(Color.FromArgb(178, 255, 255, 255))) g.FillPath(b, p);
        using (var p = Round(r, r.Height / 2)) using (var b = new SolidBrush(Color.FromArgb(3, 3, 3))) g.FillPath(b, p);
        int cols = (int)(r.Width / q);
        // dim dot grid behind, like every LED display of the app
        var px = new EPix(cols, 28, Skin.Of(0));
        var gridInk = px.Ink(Color.FromArgb(20, 20, 20));
        for (int y = 0; y < 28; y++) for (int x = 0; x < cols; x++) px.Set(x, y, gridInk);
        var all = Engine.Groups;
        int wide = EPix.W(group) + 36, each = Math.Max(29, Math.Min(44, (cols - 4 - wide - 40) / Math.Max(1, all.Length - 1))), x0 = 2;
        foreach (var gName in all)
        {
            int w = gName == group ? wide : each;
            if (gName == group)
            {
                px.Pill(x0, 2, w, 24);
                px.Icon(EIcon.Of(gName), x0 + 10, 9, EPix.None);
                px.Run = glitch; px.Text(gName, x0 + 24, 10, EPix.None); px.Run = 0;
            }
            else
            {
                bool t = Touched(gName); int c = x0 + w / 2;
                px.Icon(EIcon.Of(gName), c - 4, 9, t ? EPix.On : EPix.Mid);
                if (t) for (int k = -1; k <= 1; k++) px.Set(c + k, 22, EPix.On);
            }
            var gg = gName;
            hits.Add(new Hit { R = new RectangleF(r.X + x0 * q, r.Y, w * q, r.Height), Click = () => OpenGroup(gg), Key = "bar" });
            x0 += w;
        }
        var st = g.Save();
        using (var clip = Round(r, r.Height / 2)) g.SetClip(clip, CombineMode.Intersect);
        px.Draw(g, r.X, r.Y + (r.Height - 28 * q) / 2, q);
        g.Restore(st);
    }

    bool Touched(string g)
    {
        bool Any(IEnumerable<string> ks) => ks.Any(k => recipe[k] != Recipe.Def(k));
        return g switch
        {
            "CURVE" => Enumerable.Range(0, 4).Any(m => Any(Engine.Points.Select(p => m + "C" + p))),
            "COLOR MIX" => Enumerable.Range(0, 3).Any(m => Any(Engine.Hues.Select(h => m + "X" + h))),
            "GRADING" => Any(new[] { "0GS", "1GS", "2GS", "0GL", "1GL", "2GL", "BLEND", "BALANCE" }),
            "LUT" => recipe.Look >= 0,
            "FILTER" => recipe.Mist > 0,
            "FX" => recipe.Fx > 0,
            "CROP" => recipe.Geometry,
            "PRESETS" => false,
            _ => Any(Engine.Params(g, 0).Select(p => p.Key)),
        };
    }

    // MARK: photos on the left

    void DrawStrip(Graphics g, RectangleF r)
    {
        float p = P(1.5f), ih = S(38f);
        var head = new RectangleF(r.X, r.Y, r.Width, S(32f));
        var imp = new RectangleF(r.X, r.Bottom - ih, r.Width, ih);
        ScreenBox(g, head, head.Height / 2, Color.FromArgb(10, 10, 10));
        var name = view == null ? "ALL PHOTOS" : Path.GetFileName(view.TrimEnd(Path.DirectorySeparatorChar)).ToUpperInvariant();
        var cnt = files.Count.ToString();
        float cw = Dots.Width(cnt, p);
        Dots.Draw(g, (folderMenu ? "▴ " : "▾ ") + Dots.Fit(name, head.Width - S(40f) - cw, p), head.X + S(12f), head.Y + (head.Height - Dots.Height(p)) / 2, p, folderMenu ? Red : Lit);
        Dots.Draw(g, cnt, head.Right - S(12f) - cw, head.Y + (head.Height - Dots.Height(p)) / 2, p, Dim);
        hits.Add(new Hit { R = head, Key = "head", Click = () => { folderMenu = !folderMenu; menuScroll = 0; Sound.Play(folderMenu ? "unfold" : "fold"); } });

        ScreenBox(g, imp, imp.Height / 2, Color.FromArgb(10, 10, 10));
        Dots.Center(g, "+ IMPORT", imp, p, Color.FromArgb(205, 205, 205));
        hits.Add(new Hit { R = imp, Click = PickFiles });

        var list = new RectangleF(r.X, head.Bottom + S(12f), r.Width, imp.Y - S(12f) - head.Bottom - S(12f));
        float th = r.Width * 0.68f, gap = S(10f);
        stripScroll = Math.Clamp(stripScroll, 0, Math.Max(0, files.Count * (th + gap) - gap - list.Height));
        var st = g.Save();
        g.SetClip(RectangleF.Inflate(list, S(4f), S(3f)));
        if (files.Count == 0)
        {
            var lines = store.Root.Length == 0 ? new[] { "PICK THE", "BACKUP FOLDER", "(TOP RIGHT)" } : new[] { "NO PHOTOS", "BACK UP FROM", "THE IPHONE", "OR DROP HERE" };
            for (int i = 0; i < lines.Length; i++) Dots.Draw(g, lines[i], list.X + S(4f), list.Y + i * S(16f), P(1.25f), Color.FromArgb(225, 225, 225));
        }
        for (int i = 0; i < files.Count; i++)
        {
            var cr = new RectangleF(list.X, list.Y + i * (th + gap) - stripScroll, list.Width, th);
            if (cr.Bottom < list.Y - th || cr.Y > list.Bottom) continue;
            using (var path = Round(RectangleF.Inflate(cr, i == sel ? S(2.5f) : S(1f), i == sel ? S(2.5f) : S(1f)), S(12f))) using (var b = new SolidBrush(i == sel ? Red : Rim)) g.FillPath(b, path);
            using (var path = Round(cr, S(10f)))
            {
                using (var b = new SolidBrush(Color.FromArgb(10, 10, 10))) g.FillPath(b, path);
                var t = Thumb(files[i]);
                if (t != null)
                {
                    var s2 = g.Save(); g.SetClip(path, CombineMode.Intersect);
                    float k = Math.Max(cr.Width / t.Width, cr.Height / t.Height);
                    g.DrawImage(t, cr.X + (cr.Width - t.Width * k) / 2, cr.Y + (cr.Height - t.Height * k) / 2, t.Width * k, t.Height * k);
                    g.Restore(s2);
                }
                else if (Store.Videos.Contains(Path.GetExtension(files[i]).ToLowerInvariant())) Dots.Center(g, "VIDEO", cr, P(1.25f), Dim);
            }
            if (saved.ContainsKey(files[i])) using (var b = new SolidBrush(Led)) g.FillEllipse(b, cr.Right - S(13f), cr.Y + S(6f), S(7f), S(7f));
            int k2 = i;
            hits.Add(new Hit { R = RectangleF.Intersect(cr, list), Click = () => Open(k2), Key = "strip" });
        }
        g.Restore(st);

        if (!folderMenu) return;
        var items = new List<(string, Action, bool)> { ("ALL PHOTOS", () => ShowFolder(null), view == null) };
        foreach (var d in store.Folders())
        {
            var dd = d;
            items.Add(("  " + Path.GetRelativePath(store.Root, d).ToUpperInvariant(), () => ShowFolder(dd), string.Equals(view, d, StringComparison.OrdinalIgnoreCase)));
        }
        bool outside = view != null && (store.Root.Length == 0 || !view.StartsWith(store.Root, StringComparison.OrdinalIgnoreCase));
        items.Add(("OTHER FOLDER…", BrowseOther, outside));
        items.Add(("BACKUP FOLDER…", ChooseFolder, false));
        float row = S(30f);
        var menu = new RectangleF(head.X, head.Bottom + S(8f), S(300f), Math.Min(items.Count * row + S(12f), r.Height - S(60f)));
        ScreenBox(g, menu, S(12f), Color.FromArgb(10, 10, 10));
        hits.Add(new Hit { R = menu, Key = "menu" });
        var ms = g.Save(); g.SetClip(menu);
        menuScroll = (int)Math.Clamp(menuScroll, 0, Math.Max(0, items.Count * row + S(12f) - menu.Height));
        for (int i = 0; i < items.Count; i++)
        {
            var ir = new RectangleF(menu.X + S(6f), menu.Y + S(6f) + i * row - menuScroll, menu.Width - S(12f), row - S(2f));
            if (ir.Bottom < menu.Y || ir.Y > menu.Bottom) continue;
            var (t, a, on) = items[i];
            if (on) using (var b = new SolidBrush(Color.FromArgb(50, Red))) g.FillRectangle(b, ir);
            Dots.Draw(g, Dots.Fit(t, ir.Width - S(16f), p), ir.X + S(8f), ir.Y + (ir.Height - Dots.Height(p)) / 2, p, on ? Red : Lit);
            hits.Add(new Hit { R = RectangleF.Intersect(ir, menu), Click = a, Key = "menu" });
        }
        g.Restore(ms);
    }

    // MARK: input

    Hit At(Point p) => hits.LastOrDefault(x => x.R.Contains(p));
    Hit Near(Point p) => At(p) is Hit h && h.Key != "panel" && h.Key != "panelBack" ? h
                       : hits.LastOrDefault(x => x.Kind == Kind.Slider && RectangleF.Inflate(x.R, S(18f), S(3f)).Contains(p)) ?? At(p);

    void Keep() { if (!kept) { kept = true; Push(); } }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        var h = Near(e.Location);
        if (folderMenu && h?.Key != "menu" && h?.Key != "head") { folderMenu = false; Sound.Play("fold"); Invalidate(); return; }
        down = h; downAt = e.Location; axis = 0; kept = false; scroll0 = panelScroll; onPhoto = false; panning = false;
        if (h == null) return;
        if (e.Button == MouseButtons.Right) { down = null; return; }
        switch (h.Kind)
        {
            case Kind.Slider: v0 = recipe[h.P.Key]; break;
            case Kind.Curve:
            {
                float side = h.Zone, wdt = h.R.Width;
                int i = Math.Clamp((int)Math.Round((e.X - h.R.X - side) / Math.Max(1, wdt - side * 2) * 4), 0, 4);
                if (point != i) { point = i; Sound.Play("point" + i); }
                v0 = recipe[Mode + "C" + Engine.Points[point]];
                Invalidate();
                break;
            }
            case Kind.Wheel:
                if (Mode != h.Zone) { mode["GRADING"] = h.Zone; Sound.Play("ball" + h.Zone); Invalidate(); }
                v0 = recipe[h.Zone + "GS"]; a0 = recipe[h.Zone + "GH"];
                break;
        }
        if (h.Key == "photo")
        {
            onPhoto = true; pan0 = pan;
            if (!split) peek.Start();
        }
        if (h.Key == "compare") { comparing = true; Sound.Play("before"); Invalidate(); }
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (down == null || e.Button == MouseButtons.None) { if (e.Y < TitleH) Invalidate(new Rectangle(0, 0, ClientSize.Width, (int)TitleH)); return; }
        float dx = e.X - downAt.X, dy = e.Y - downAt.Y;
        if (onPhoto)
        {
            if (!panning && Math.Sqrt(dx * dx + dy * dy) > 10) { panning = true; peek.Stop(); if (comparing) { comparing = false; } }
            if (panning && zoom > 1) { pan = new PointF(pan0.X + dx, pan0.Y + dy); Invalidate(); }
            return;
        }
        if (axis == 0)
        {
            if (Math.Sqrt(dx * dx + dy * dy) < 4) return;
            axis = down.Kind switch { Kind.Curve or Kind.Wheel => 1, Kind.Slider => Math.Abs(dx) >= Math.Abs(dy) ? 1 : 2, _ => 2 };
        }
        if (axis == 2)
        {
            if (down.Key == "lut") lutScroll = Math.Clamp(lutScroll - dy, 0, lutMax);
            else if (down.Key == "strip") stripScroll -= dy;
            else panelScroll = scroll0 - dy;
            Invalidate(); return;
        }
        switch (down.Kind)
        {
            case Kind.Slider:
            {
                var p = down.P;
                int n = Math.Clamp(v0 + (int)Math.Round(dx / Math.Max(1, down.Len) * (p.Hi - p.Lo)), p.Lo, p.Hi), old = recipe[p.Key], def = Recipe.Def(p.Key);
                if (n == old) return;
                Keep();
                int part = Math.Max(1, (p.Hi - p.Lo) / 50);
                if (n == def || (n > def) != (old > def) && old != def) Sound.Play("zero");
                else if (n == p.Lo || n == p.Hi) Sound.Play("end");
                else if ((n - p.Lo) / part != (old - p.Lo) / part) Sound.Step((n - p.Lo) / (double)(p.Hi - p.Lo));
                recipe[p.Key] = n; Render(); Invalidate();
                break;
            }
            case Kind.Curve:
            {
                var k = Mode + "C" + Engine.Points[point];
                int n = Math.Clamp(v0 - (int)Math.Round(dy / down.Len * 200), -100, 100), old = recipe[k];
                if (n == old) return;
                Keep();
                if (n == 0) Sound.Play("zero"); else if ((n + 100) / 5 != (old + 100) / 5) Sound.Play("line" + Math.Clamp((n + 100) * 12 / 201, 0, 11));
                recipe[k] = n; Render(); Invalidate();
                break;
            }
            case Kind.Wheel:
            {
                int z = down.Zone; double a = a0 * Math.PI / 180, rr = v0 / 100.0;
                double x = Math.Cos(a) * rr + dx / down.Len, y = Math.Sin(a) * rr - dy / down.Len;
                int sat = (int)Math.Round(Math.Min(1, Math.Sqrt(x * x + y * y)) * 100), hue = ((int)Math.Round(Math.Atan2(y, x) * 180 / Math.PI) + 360) % 360;
                int os = recipe[z + "GS"], oh = recipe[z + "GH"];
                if (sat == os && (sat == 0 ? 0 : hue) == oh) return;
                if (hue / 30 != oh / 30 || sat / 10 != os / 10) Sound.Play("hue" + Math.Clamp(hue * 12 / 360, 0, 11));
                Keep(); recipe[z + "GS"] = sat; recipe[z + "GH"] = sat == 0 ? 0 : hue; Render(); Invalidate();
                break;
            }
        }
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        peek.Stop();
        var h = down; down = null;
        if (comparing && (h?.Key == "photo" || h?.Key == "compare"))
        {
            bool wasClick = h.Key == "compare" && axis == 0 && (e.Location.X - downAt.X) * (e.Location.X - downAt.X) + (e.Location.Y - downAt.Y) * (e.Location.Y - downAt.Y) < 100;
            comparing = false; Sound.Play("after"); Invalidate();
            if (h.Key == "photo") return;
            if (wasClick) h.Click?.Invoke();
            return;
        }
        if (kept) { Remember(); kept = false; Invalidate(); return; }
        if (h == null || axis != 0 || onPhoto && panning) { onPhoto = false; return; }
        onPhoto = false;
        if (e.Button == MouseButtons.Right) return;
        switch (h.Kind)
        {
            case Kind.Key:
                if (h.Click != null) { if (h.Key != "head" && h.Key != "bar") Sound.Play("tap"); h.Click(); }
                break;
            case Kind.Slider:
                if (IsDouble(h.P.Key) && recipe[h.P.Key] != Recipe.Def(h.P.Key)) { var k = h.P.Key; Step("zero", () => recipe[k] = Recipe.Def(k)); }
                break;
            case Kind.Curve:
            {
                var k = Mode + "C" + Engine.Points[point];
                if (IsDouble(k) && recipe[k] != 0) Step("zero", () => recipe[k] = 0);
                break;
            }
            case Kind.Wheel:
                if (IsDouble("w" + h.Zone)) { int z = h.Zone; Step("zero", () => { recipe[z + "GS"] = 0; recipe[z + "GH"] = 0; }); }
                break;
        }
        Invalidate();
    }

    bool IsDouble(string k)
    {
        bool d = k == tapKey && (DateTime.Now - tapAt).TotalSeconds < 0.4;
        tapKey = d ? "" : k; tapAt = DateTime.Now;
        return d;
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (h?.Key == "photo" && !split)
        {
            comparing = false;
            Sound.Play(zoom > 1 ? "zoom0" : "zoom1");
            if (zoom > 1) { zoom = 1; pan = PointF.Empty; }
            else
            {
                zoom = 2.5f;
                pan = new PointF((photoRect.X + photoRect.Width / 2 - e.X) * 1.5f, (photoRect.Y + photoRect.Height / 2 - e.Y) * 1.5f);
            }
            Invalidate();
            return;
        }
        if (h != null && h.Kind != Kind.Key) OnMouseUp(e);           // the second click of a double click still counts as a tap
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (folderMenu) { menuScroll = Math.Max(0, menuScroll - e.Delta / 2); Invalidate(); return; }
        if (h?.Key == "photo" && !split)
        {
            float nz = Math.Clamp(zoom * (e.Delta > 0 ? 1.15f : 1 / 1.15f), 1, 6);
            if (nz < 1.03f) { nz = 1; pan = PointF.Empty; }
            zoom = nz; Invalidate(); return;
        }
        if (h?.Key == "lut") { lutScroll = Math.Clamp(lutScroll - e.Delta / 2f, 0, lutMax); Invalidate(); return; }
        if (h?.Key == "strip" || e.X < S(180)) { stripScroll -= e.Delta; Invalidate(); return; }
        if (h?.Kind == Kind.Slider && (pb == null || pb.Y * Q <= panelRect.Height - HeadRows * Q))
        {
            var p = h.P; int step = Math.Max(1, (p.Hi - p.Lo) / 100), n = Math.Clamp(recipe[p.Key] + Math.Sign(e.Delta) * step, p.Lo, p.Hi);
            if (n != recipe[p.Key]) { Step(null, () => recipe[p.Key] = n); Sound.Step((n - p.Lo) / (double)(p.Hi - p.Lo)); }
            return;
        }
        if (panelRect.Contains(e.Location)) { panelScroll -= e.Delta / 2f; Invalidate(); }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Down) { Open(Math.Min(files.Count - 1, sel + 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Up) { Open(Math.Max(0, sel - 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Space && !comparing && original != null) { comparing = true; Sound.Play("before"); Invalidate(); }
        else if (e.Control && e.KeyCode == Keys.Z) Undo();
        else if (e.Control && e.KeyCode == Keys.Y) Redo();
        else if (e.Control && e.KeyCode == Keys.S) Export(store.Edits, "SAVED IN EDITS");
        else if (e.KeyCode == Keys.Escape) { if (folderMenu) folderMenu = false; else if (page != "tools") page = "tools"; Invalidate(); }
        else if (e.KeyCode == Keys.Tab)
        {
            int i = (Array.IndexOf(Engine.Groups, group) + (e.Shift ? Engine.Groups.Length - 1 : 1)) % Engine.Groups.Length;
            OpenGroup(Engine.Groups[i]); e.Handled = true;
        }
    }

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        if (keyData == Keys.Tab || keyData == (Keys.Tab | Keys.Shift)) { OnKeyDown(new KeyEventArgs(keyData)); return true; }
        return base.ProcessCmdKey(ref msg, keyData);
    }

    protected override void OnKeyUp(KeyEventArgs e) { if (e.KeyCode == Keys.Space && comparing) { comparing = false; Sound.Play("after"); Invalidate(); } }
    protected override void OnResize(EventArgs e) { base.OnResize(e); Invalidate(); }
    protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); Invalidate(new Rectangle(0, 0, ClientSize.Width, (int)TitleH)); }
}

static class Program
{
    [STAThread]
    static void Main()
    {
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new MainForm());
    }
}
