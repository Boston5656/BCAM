using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Text.Json;

namespace Safelight;

/// OSMK • SAFELIGHT for Windows. One window drawn by hand in the phone's style: dark body, dot-matrix type, red signal.
sealed class MainForm : Form
{
    // colours from the phone
    static readonly Color Body = Color.FromArgb(10, 10, 10), Panel = Color.FromArgb(18, 18, 18), Line = Color.FromArgb(42, 42, 42);
    static readonly Color Lit = Color.FromArgb(236, 230, 214), Dim = Color.FromArgb(120, 118, 112), Red = Color.FromArgb(255, 59, 48), Led = Color.FromArgb(255, 176, 64);

    readonly Store store = Store.Load();
    readonly LinkServer link;
    readonly List<Look> looks = new();
    readonly PrivateFontCollection fonts = new();
    FontFamily dot;

    List<string> files = new();
    int sel = -1, scroll = 0;
    readonly Dictionary<string, Bitmap> thumbs = new();
    readonly HashSet<string> thumbAsked = new();
    Bitmap source, shown;               // preview size
    float[] hist = new float[64];
    Recipe recipe = new();
    readonly List<Recipe> undo = new(), redo = new();
    Dictionary<string, Dictionary<string, int>> saved = new();
    string tab = "LIGHT";
    string status = "READY";
    bool before;
    int renderTicket;

    // hit areas rebuilt every paint
    sealed class Hit { public RectangleF R; public Action Click; public Action<float> Drag; public string Key; }
    readonly List<Hit> hits = new();
    Hit dragging;

    public MainForm()
    {
        Text = "OSMK • SAFELIGHT";
        try { Icon = new Icon(Path.Combine(AppContext.BaseDirectory, "osmk.ico")); } catch { }
        BackColor = Body;
        DoubleBuffered = true;
        KeyPreview = true;
        MinimumSize = new Size(960, 600);
        ClientSize = new Size(S(1280), S(800));
        StartPosition = FormStartPosition.CenterScreen;

        var f = Path.Combine(AppContext.BaseDirectory, "Doto.ttf");
        if (File.Exists(f)) { try { fonts.AddFontFile(f); dot = fonts.Families[0]; } catch { } }
        dot ??= new FontFamily("Consolas");

        var lutDir = Path.Combine(AppContext.BaseDirectory, "LUTs");
        if (Directory.Exists(lutDir))
            foreach (var c in Directory.EnumerateFiles(lutDir, "*.cube").OrderBy(x => x))
                try { var l = Look.Load(c); if (l != null) looks.Add(l); } catch { }
        try { saved = JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, int>>>(File.ReadAllText(RecipeFile)) ?? new(); } catch { }

        link = new LinkServer(store);
        link.Status += s => Ui(() => { status = s; Invalidate(); });
        link.Arrived += p => Ui(() => { var keep = Current; files.Insert(0, p); if (keep != null) sel = files.IndexOf(keep); Invalidate(); });
        try { link.Start(); } catch (Exception e) { status = "PORT " + LinkServer.Port + " BUSY • " + e.Message.ToUpperInvariant(); }

        files = store.All();
        if (files.Count > 0) Open(0);
        AllowDrop = true;
        DragEnter += (s, e) => e.Effect = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        DragDrop += (s, e) => Import((string[])e.Data.GetData(DataFormats.FileDrop));
    }

    string Current => sel >= 0 && sel < files.Count ? files[sel] : null;
    string RecipeFile => Path.Combine(Store.ConfigDir, "recipes.json");
    float S(float x) => x * DeviceDpi / 96f;
    int S(int x) => (int)(x * DeviceDpi / 96f);
    void Ui(Action a) { if (IsHandleCreated) BeginInvoke(a); }
    Font F(float px) => new(dot, S(px), FontStyle.Bold, GraphicsUnit.Pixel);

    // MARK: photos

    void Open(int i)
    {
        if (i < 0 || i >= files.Count) return;
        sel = i;
        var p = files[i];
        recipe = new Recipe();
        if (saved.TryGetValue(p, out var v)) { foreach (var kv in v) if (kv.Key == "LOOK") recipe.Look = kv.Value; else recipe[kv.Key] = kv.Value; }
        undo.Clear(); redo.Clear();
        source?.Dispose(); source = null; shown?.Dispose(); shown = null;
        if (Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant())) { Invalidate(); return; }
        int ticket = ++renderTicket;
        Task.Run(() =>
        {
            Bitmap b = null;
            try { b = Engine.Read(p, 1800); } catch (Exception e) { Ui(() => { status = "CAN'T OPEN • " + (p.EndsWith(".heic", StringComparison.OrdinalIgnoreCase) ? "INSTALL HEIF IMAGE EXTENSIONS" : e.Message.ToUpperInvariant()); Invalidate(); }); }
            Ui(() => { if (ticket != renderTicket) { b?.Dispose(); return; } source = b; Render(); });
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
            Bitmap o; float[] h;
            lock (src) { o = Engine.Apply(src, Engine.Table(r, looks)); }
            h = Engine.Histogram(o);
            Ui(() => { if (ticket != renderTicket || src != source) { o.Dispose(); return; } shown?.Dispose(); shown = o; hist = h; Invalidate(); });
        });
    }

    void Changed(bool keep)
    {
        if (keep) Remember();
        Render();
    }

    void Push() { undo.Add(recipe.Copy()); if (undo.Count > 100) undo.RemoveAt(0); redo.Clear(); }

    void Remember()
    {
        var p = Current; if (p == null) return;
        var d = new Dictionary<string, int>(recipe.V); if (recipe.Look >= 0) d["LOOK"] = recipe.Look;
        if (d.Count == 0) saved.Remove(p); else saved[p] = d;
        try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(RecipeFile, JsonSerializer.Serialize(saved)); } catch { }
    }

    /// Full size render to a folder.
    void Export(string dir, string what)
    {
        var p = Current; if (p == null || source == null) return;
        var r = recipe.Copy();
        status = "RENDERING…"; Invalidate();
        Task.Run(() =>
        {
            try
            {
                using var full = Engine.Read(p);
                using var o = Engine.Apply(full, Engine.Table(r, looks));
                var name = Path.GetFileNameWithoutExtension(p) + "_OSMK.jpg";
                var path = Path.Combine(dir, name);
                for (int i = 1; File.Exists(path); i++) path = Path.Combine(dir, Path.GetFileNameWithoutExtension(p) + "_OSMK_" + i + ".jpg");
                Engine.SaveJpeg(o, path);
                Ui(() => { status = what + " • " + Path.GetFileName(path); if (dir == store.Edits) { files.Insert(0, path); sel++; } Invalidate(); });
            }
            catch (Exception e) { Ui(() => { status = "NOT SAVED • " + e.Message.ToUpperInvariant(); Invalidate(); }); }
        });
    }

    void ChooseFolder()
    {
        using var d = new FolderBrowserDialog { Description = "Where OSMK BACKUP keeps your photos", UseDescriptionForTitle = true, ShowNewFolderButton = true };
        if (store.Root.Length > 0) d.SelectedPath = store.Root;
        if (d.ShowDialog(this) != DialogResult.OK) return;
        store.SetRoot(d.SelectedPath);
        files = store.All(); sel = -1; scroll = 0;
        if (files.Count > 0) Open(0);
        status = "FOLDER • " + store.Root;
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
        files = store.All(); sel = -1;
        if (files.Count > 0) Open(0);
        status = $"IMPORTED {n}";
        Invalidate();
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
            Task.Run(() => { Bitmap b = null; try { b = Engine.Read(p, 220); } catch { } Ui(() => { if (b != null) { thumbs[p] = b; Invalidate(); } }); });
        return null;
    }

    // MARK: drawing

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        hits.Clear();
        float W = ClientSize.Width, H = ClientSize.Height, top = S(46f), bottom = S(40f), left = S(208f), right = S(340f);

        // top bar
        using (var b = new SolidBrush(Panel)) g.FillRectangle(b, 0, 0, W, top);
        using (var f = F(17)) using (var b = new SolidBrush(Lit)) g.DrawString("OSMK • SAFELIGHT", f, b, S(16f), S(13f));
        using (var f = new Font("Yu Gothic UI", S(12f), FontStyle.Bold, GraphicsUnit.Pixel)) using (var b = new SolidBrush(Dim)) g.DrawString("フォトエディットシステム", f, b, S(226f), S(15f));
        var linked = status.StartsWith("●") || status.StartsWith("↓");
        using (var f = F(13)) using (var b = new SolidBrush(linked ? Led : Dim))
        {
            var t = link.Phone.Length > 0 ? "● LINK • " + link.Phone.ToUpperInvariant() : "○ NO IPHONE";
            var sz = g.MeasureString(t, f);
            g.DrawString(t, f, b, W - sz.Width - S(16f), S(15f));
        }

        DrawStrip(g, new RectangleF(0, top, left, H - top - bottom));
        DrawPhoto(g, new RectangleF(left, top, W - left - right, H - top - bottom));
        DrawTools(g, new RectangleF(W - right, top, right, H - top - bottom));
        DrawBottom(g, new RectangleF(0, H - bottom, W, bottom));
    }

    void DrawStrip(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(Panel)) g.FillRectangle(b, r);
        float cell = (r.Width - S(24f)) / 2, gap = S(8f), y0 = r.Y + S(10f) - scroll;
        g.SetClip(r);
        using var lineP = new Pen(Line, S(1f)); using var redP = new Pen(Red, S(2f));
        using var f = F(10); using var dim = new SolidBrush(Dim);
        if (files.Count == 0)
            g.DrawString(store.Root.Length == 0 ? "PICK A FOLDER\n(BOTTOM LEFT)" : "EMPTY\nBACK UP FROM\nTHE IPHONE", f, dim, r.X + S(14f), r.Y + S(16f));
        for (int i = 0; i < files.Count; i++)
        {
            float x = r.X + S(8f) + (i % 2) * (cell + gap), y = y0 + (i / 2) * (cell + gap);
            if (y + cell < r.Y || y > r.Bottom) continue;
            var cr = new RectangleF(x, y, cell, cell);
            var t = Thumb(files[i]);
            if (t != null)
            {
                float k = Math.Max(cell / t.Width, cell / t.Height);
                var st = g.Save(); g.SetClip(cr, CombineMode.Intersect);
                g.DrawImage(t, x + (cell - t.Width * k) / 2, y + (cell - t.Height * k) / 2, t.Width * k, t.Height * k);
                g.Restore(st);
            }
            else
            {
                g.DrawRectangle(lineP, x, y, cell, cell);
                if (Store.Videos.Contains(Path.GetExtension(files[i]).ToLowerInvariant())) g.DrawString("VIDEO", f, dim, x + S(6f), y + S(6f));
            }
            if (saved.ContainsKey(files[i])) using (var b = new SolidBrush(Led)) g.FillEllipse(b, x + cell - S(10f), y + S(4f), S(6f), S(6f));
            if (i == sel) g.DrawRectangle(redP, x + 1, y + 1, cell - 2, cell - 2);
            int k2 = i;
            hits.Add(new Hit { R = Rectangle.Round(cr), Click = () => Open(k2) });
        }
        g.ResetClip();
    }

    void DrawPhoto(Graphics g, RectangleF r)
    {
        var area = RectangleF.Inflate(r, -S(18f), -S(18f));
        var img = before ? source : (shown ?? source);
        var p = Current;
        using var f = F(12);
        if (img != null)
        {
            float k = Math.Min(area.Width / img.Width, area.Height / img.Height);
            float w = img.Width * k, h = img.Height * k;
            lock (img) g.DrawImage(img, area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h);
            if (before) using (var b = new SolidBrush(Red)) g.DrawString("BEFORE", f, b, area.X, area.Y);
        }
        else if (p != null)
        {
            using var b = new SolidBrush(Dim);
            var video = Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant());
            g.DrawString(video ? "VIDEO • CLICK TO PLAY" : "LOADING…", f, b, area.X + area.Width / 2 - S(80f), area.Y + area.Height / 2);
            if (video) hits.Add(new Hit { R = area, Click = () => { try { Process.Start(new ProcessStartInfo(p) { UseShellExecute = true }); } catch { } } });
        }
        if (img != null) hits.Add(new Hit { R = area, Key = "photo" });
    }

    void DrawTools(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(Panel)) g.FillRectangle(b, r);
        float x = r.X + S(18f), w = r.Width - S(36f), y = r.Y + S(14f);

        // tabs
        string[] tabs = { "LIGHT", "COLOR", "LUT" };
        float tw = w / tabs.Length;
        using (var f = F(12))
            for (int i = 0; i < tabs.Length; i++)
            {
                var on = tabs[i] == tab; var tr = new RectangleF(x + i * tw, y, tw - S(6f), S(28f));
                using (var pen = new Pen(on ? Lit : Line, S(1.2f))) using (var path = Round(tr, S(14f))) { if (on) using (var b = new SolidBrush(Lit)) g.FillPath(b, path); g.DrawPath(pen, path); }
                using (var b = new SolidBrush(on ? Color.Black : Lit)) { var sz = g.MeasureString(tabs[i], f); g.DrawString(tabs[i], f, b, tr.X + (tr.Width - sz.Width) / 2, tr.Y + (tr.Height - sz.Height) / 2); }
                var t = tabs[i]; hits.Add(new Hit { R = tr, Click = () => { tab = t; Invalidate(); } });
            }
        y += S(44f);

        if (tab == "LUT")
        {
            var names = new List<string> { "STD" }; names.AddRange(looks.Select(l => l.Name));
            using var f = F(13);
            for (int i = 0; i < names.Count; i++)
            {
                var on = recipe.Look == i - 1; var lr = new RectangleF(x, y, w, S(30f));
                if (on) using (var b = new SolidBrush(Color.FromArgb(40, Red))) g.FillRectangle(b, lr);
                using (var b = new SolidBrush(on ? Red : Lit)) g.DrawString((on ? "● " : "  ") + names[i], f, b, lr.X + S(6f), lr.Y + S(7f));
                int k = i - 1; hits.Add(new Hit { R = lr, Click = () => { if (recipe.Look == k) return; Push(); recipe.Look = k; Changed(true); Invalidate(); } });
                y += S(32f);
                if (y > r.Bottom - S(230f)) break;
            }
        }
        else
        {
            foreach (var k in tab == "LIGHT" ? Engine.Light : Engine.Colour) { Slider(g, k, x, y, w); y += S(52f); }
        }

        // histogram
        var hr = new RectangleF(x, r.Bottom - S(200f), w, S(64f));
        using (var pen = new Pen(Line, S(1f))) g.DrawRectangle(pen, hr.X, hr.Y, hr.Width, hr.Height);
        using (var b = new SolidBrush(Lit))
        {
            float bw = hr.Width / 64;
            for (int i = 0; i < 64; i++)
            {
                int dots = (int)(hist[i] * 10);
                for (int d = 0; d < dots; d++) g.FillEllipse(b, hr.X + i * bw + bw * 0.15f, hr.Bottom - S(4f) - d * S(6f) - bw * 0.7f, bw * 0.7f, bw * 0.7f);
            }
        }

        // keys
        float ky = r.Bottom - S(122f), kw = (w - S(12f)) / 3;
        Key(g, new RectangleF(x, ky, kw, S(34f)), "UNDO", undo.Count > 0, () => { if (undo.Count == 0) return; redo.Add(recipe.Copy()); recipe = undo[^1]; undo.RemoveAt(undo.Count - 1); Changed(true); });
        Key(g, new RectangleF(x + kw + S(6f), ky, kw, S(34f)), "REDO", redo.Count > 0, () => { if (redo.Count == 0) return; undo.Add(recipe.Copy()); recipe = redo[^1]; redo.RemoveAt(redo.Count - 1); Changed(true); });
        Key(g, new RectangleF(x + 2 * (kw + S(6f)), ky, kw, S(34f)), "RESET", recipe.V.Count > 0 || recipe.Look >= 0, () => { Push(); recipe = new Recipe(); Changed(true); });
        Key(g, new RectangleF(x, ky + S(44f), (w - S(6f)) / 2, S(38f)), "SAVE", source != null, () => { if (store.Root.Length == 0) ChooseFolder(); else Export(store.Edits, "SAVED"); }, true);
        Key(g, new RectangleF(x + (w + S(6f)) / 2, ky + S(44f), (w - S(6f)) / 2, S(38f)), "→ IPHONE", source != null, () => { if (store.Root.Length == 0) ChooseFolder(); else { Directory.CreateDirectory(store.Outbox); Export(store.Outbox, "WAITING IN OUTBOX • IPHONE › GET FROM PC"); } });
    }

    void Slider(Graphics g, string k, float x, float y, float w)
    {
        int v = recipe[k];
        using (var f = F(11)) using (var b = new SolidBrush(Dim)) g.DrawString(Engine.Title[k], f, b, x, y);
        var txt = k == "EXP" ? (v >= 0 ? "+" : "−") + Math.Abs(v / 20.0).ToString("0.00") : (v > 0 ? "+" : v < 0 ? "−" : "") + Math.Abs(v);
        using (var f = F(12)) using (var b = new SolidBrush(v != 0 ? Led : Lit)) { var sz = g.MeasureString(txt, f); g.DrawString(txt, f, b, x + w - sz.Width, y - S(1f)); }
        // dot track: 41 dots, lit from the middle to the value
        float ty = y + S(26f), step = w / 40, rad = S(2.2f);
        int min = k == "EXP" ? -60 : -100, max = k == "EXP" ? 60 : 100;
        int at = (int)Math.Round((v - min) / (float)(max - min) * 40), mid = (int)Math.Round((0f - min) / (max - min) * 40);
        for (int i = 0; i <= 40; i++)
        {
            bool on = i >= Math.Min(at, mid) && i <= Math.Max(at, mid);
            var c = i == at ? Red : on ? Lit : Line;
            float rr = i == at ? rad * 1.8f : (i == mid ? rad * 1.3f : rad);
            using var b = new SolidBrush(c); g.FillEllipse(b, x + i * step - rr, ty - rr, rr * 2, rr * 2);
        }
        var hr = new RectangleF(x - S(6f), y + S(14f), w + S(12f), S(26f));
        hits.Add(new Hit
        {
            R = hr, Key = k,
            Drag = px =>
            {
                int nv = (int)Math.Round(min + Math.Clamp((px - x) / w, 0, 1) * (max - min));
                if (Math.Abs(nv) <= (max - min) / 80) nv = 0;               // sticks at the middle
                if (nv != recipe[k]) { recipe[k] = nv; Render(); Invalidate(); }
            },
            Click = () => { }
        });
    }

    void Key(Graphics g, RectangleF r, string t, bool on, Action a, bool red = false)
    {
        using var path = Round(r, r.Height / 2);
        using (var pen = new Pen(on ? (red ? Red : Lit) : Line, S(1.2f))) { if (on && red) using (var b = new SolidBrush(Red)) g.FillPath(b, path); g.DrawPath(pen, path); }
        using var f = F(12); using var br = new SolidBrush(on ? (red ? Color.Black : Lit) : Dim);
        var sz = g.MeasureString(t, f); g.DrawString(t, f, br, r.X + (r.Width - sz.Width) / 2, r.Y + (r.Height - sz.Height) / 2);
        if (on) hits.Add(new Hit { R = r, Click = () => { a(); Invalidate(); } });
    }

    void DrawBottom(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(Panel)) g.FillRectangle(b, r);
        using (var pen = new Pen(Line, S(1f))) g.DrawLine(pen, r.X, r.Y, r.Right, r.Y);
        using var f = F(12); using var lit = new SolidBrush(Lit); using var dim = new SolidBrush(Dim); using var red = new SolidBrush(Red);
        float x = S(16f), y = r.Y + S(12f);
        var folder = store.Root.Length == 0 ? "↓ BACKUP • PICK FOLDER" : "↓ BACKUP • " + store.Root.ToUpperInvariant();
        var sz = g.MeasureString(folder, f);
        g.DrawString(folder, f, store.Root.Length == 0 ? red : lit, x, y);
        hits.Add(new Hit { R = new RectangleF(x, r.Y, sz.Width, r.Height), Click = ChooseFolder });
        x += sz.Width + S(24f);
        var imp = "+ IMPORT"; sz = g.MeasureString(imp, f);
        g.DrawString(imp, f, lit, x, y);
        hits.Add(new Hit { R = new RectangleF(x, r.Y, sz.Width, r.Height), Click = PickFiles });
        x += sz.Width + S(24f);
        var ip = "IP " + LinkServer.Address() + (Bonjour.Ok ? "" : " • TYPE IT ON THE IPHONE");
        g.DrawString(ip, f, dim, x, y);
        x += g.MeasureString(ip, f).Width + S(24f);
        var st = status.Length > 90 ? status[..90] + "…" : status;
        var sw = g.MeasureString(st, f).Width;
        using var led = new SolidBrush(Led);
        g.DrawString(st, f, status.StartsWith("●") || status.StartsWith("↓") ? led : lit, Math.Max(x, r.Right - sw - S(16f)), y);
    }

    static GraphicsPath Round(RectangleF r, float rad)
    {
        var p = new GraphicsPath(); float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90); p.CloseFigure();
        return p;
    }

    // MARK: input

    protected override void OnMouseDown(MouseEventArgs e)
    {
        var h = hits.LastOrDefault(x => x.R.Contains(e.Location));
        if (h == null) return;
        if (h.Key == "photo") { before = true; Invalidate(); return; }
        if (h.Drag != null) { Push(); dragging = h; h.Drag(e.X); return; }
        h.Click?.Invoke();
    }

    protected override void OnMouseMove(MouseEventArgs e) { if (dragging != null) dragging.Drag(e.X); }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        if (before) { before = false; Invalidate(); }
        if (dragging != null) { dragging = null; if (undo.Count > 0 && undo[^1].Same(recipe)) undo.RemoveAt(undo.Count - 1); Remember(); Invalidate(); }
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        var h = hits.LastOrDefault(x => x.R.Contains(e.Location));
        if (h?.Drag != null && h.Key != null) { Push(); recipe[h.Key] = 0; Changed(true); Invalidate(); }       // double click = back to 0
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var h = hits.LastOrDefault(x => x.R.Contains(e.Location));
        if (h?.Drag != null && h.Key != null)
        {
            Push();
            int step = h.Key == "EXP" ? 2 : 2;
            recipe[h.Key] = Math.Clamp(recipe[h.Key] + Math.Sign(e.Delta) * step, h.Key == "EXP" ? -60 : -100, h.Key == "EXP" ? 60 : 100);
            Changed(true); Invalidate(); return;
        }
        if (e.X < S(208))
        {
            float cell = (S(208f) - S(24f)) / 2 + S(8f);
            int rows = (files.Count + 1) / 2;
            scroll = (int)Math.Clamp(scroll - e.Delta, 0, Math.Max(0, rows * cell - (ClientSize.Height - S(86f))));
            Invalidate();
        }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Down) { Open(Math.Min(files.Count - 1, sel + 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Up) { Open(Math.Max(0, sel - 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Space && !before) { before = true; Invalidate(); }
        else if (e.Control && e.KeyCode == Keys.Z && undo.Count > 0) { redo.Add(recipe.Copy()); recipe = undo[^1]; undo.RemoveAt(undo.Count - 1); Changed(true); }
        else if (e.Control && e.KeyCode == Keys.Y && redo.Count > 0) { undo.Add(recipe.Copy()); recipe = redo[^1]; redo.RemoveAt(redo.Count - 1); Changed(true); }
        else if (e.Control && e.KeyCode == Keys.S && store.Root.Length > 0) Export(store.Edits, "SAVED");
    }

    protected override void OnKeyUp(KeyEventArgs e) { if (e.KeyCode == Keys.Space && before) { before = false; Invalidate(); } }
    protected override void OnResize(EventArgs e) { base.OnResize(e); Invalidate(); }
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
