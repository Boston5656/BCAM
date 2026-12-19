using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Text.Json;

namespace Safelight;

/// OSMK • SAFELIGHT for Windows, laid out like the draft: a grey camera body with black screens set into it,
/// the phone's 5×7 dot letters, red for what is chosen.
sealed class MainForm : Form
{
    static readonly Color BodyC = Color.FromArgb(94, 94, 94), Screen = Color.FromArgb(10, 10, 10), Rim = Color.FromArgb(26, 26, 26), Lip = Color.FromArgb(150, 150, 150);
    static readonly Color Lit = Color.FromArgb(242, 242, 242), Dim = Color.FromArgb(160, 160, 160), Off = Color.FromArgb(52, 52, 52);
    static readonly Color Red = Color.FromArgb(229, 72, 59), Green = Color.FromArgb(52, 199, 89), Led = Color.FromArgb(255, 186, 80);
    static readonly Color[] Chips = { Color.FromArgb(255, 77, 61), Color.FromArgb(255, 138, 31), Color.FromArgb(255, 209, 59), Color.FromArgb(61, 255, 122),
                                      Color.FromArgb(64, 224, 230), Color.FromArgb(70, 130, 255), Color.FromArgb(160, 95, 255), Color.FromArgb(255, 80, 200) };
    static readonly Dictionary<string, string> Short = new()
    {
        ["LIGHTING"] = "LIGHT", ["COLOR"] = "COLOR", ["CURVE"] = "CURVE", ["COLOR MIX"] = "MIX", ["GRADING"] = "GRADE", ["DETAIL"] = "DETAIL",
        ["EFFECTS"] = "EFFECT", ["LUT"] = "LUT", ["FILTER"] = "FILTER", ["FX"] = "FX", ["CROP"] = "CROP", ["PRESETS"] = "PRESET",
    };

    readonly Store store = Store.Load();
    readonly LinkServer link;
    readonly List<Look> looks = new();
    TextureBrush body;

    List<string> files = new();
    string view;
    bool folderMenu;
    int sel = -1, listScroll = 0;
    float scroll = 0;
    readonly Dictionary<string, Bitmap> thumbs = new();
    readonly HashSet<string> thumbAsked = new();
    Engine.Pix source;
    Bitmap original, shown;
    float[] hist = new float[64];
    Recipe recipe = new();
    readonly List<Recipe> undo = new(), redo = new();
    Dictionary<string, Dictionary<string, int>> saved = new();
    List<KeyValuePair<string, Dictionary<string, int>>> presets = new();
    string group = "LIGHTING";
    readonly Dictionary<string, int> mode = new();
    int point = 2;                         // chosen point of the curve
    string status = "READY";
    DateTime statusAt = DateTime.MinValue;
    bool before, showIP;
    int renderTicket;
    string info = "";

    sealed class Hit { public RectangleF R; public Action Click; public Action<PointF> Drag; public string Key; public Param P; }
    readonly List<Hit> hits = new();
    Hit dragging;

    public MainForm()
    {
        Text = "OSMK • SAFELIGHT";
        try { Icon = new Icon(Path.Combine(AppContext.BaseDirectory, "osmk.ico")); } catch { }
        BackColor = BodyC;
        DoubleBuffered = true;
        KeyPreview = true;
        MinimumSize = new Size(1000, 640);
        ClientSize = new Size(S(1280), S(800));
        StartPosition = FormStartPosition.CenterScreen;

        // the body: grey with a fine dot texture, like the phone's CAMERA body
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
        link.Status += s => Ui(() => Say(s));
        link.Arrived += p => Ui(() => { if (view == null) { var keep = Current; files.Insert(0, p); if (keep != null) sel = files.IndexOf(keep); } Invalidate(); });
        try { link.Start(); } catch (Exception e) { status = "PORT " + LinkServer.Port + " BUSY • " + e.Message.ToUpperInvariant(); }

        files = store.All();
        if (files.Count > 0) Open(0);
        AllowDrop = true;
        DragEnter += (s, e) => e.Effect = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        DragDrop += (s, e) => Import((string[])e.Data.GetData(DataFormats.FileDrop));
        Shown += (s, e) => Sound.Play("open");
    }

    string Current => sel >= 0 && sel < files.Count ? files[sel] : null;
    static string RecipeFile => Path.Combine(Store.ConfigDir, "recipes2.json");
    static string PresetFile => Path.Combine(Store.ConfigDir, "presets.json");
    float S(float x) => x * DeviceDpi / 96f;
    int S(int x) => (int)(x * DeviceDpi / 96f);
    float P(float logical) => MathF.Max(1, MathF.Round(S(logical)));               // dot pitch in whole pixels
    void Ui(Action a) { if (IsHandleCreated) BeginInvoke(a); }
    int Mode => mode.TryGetValue(group, out var m) ? m : 0;
    void Say(string s) { status = s; statusAt = DateTime.Now; Invalidate(); }

    // MARK: photos

    void Open(int i)
    {
        if (i < 0 || i >= files.Count) return;
        if (i != sel) Sound.Play("page");
        sel = i;
        var p = files[i];
        recipe = saved.TryGetValue(p, out var v) ? Recipe.From(v) : new Recipe();
        undo.Clear(); redo.Clear();
        source = null; original?.Dispose(); original = null; shown?.Dispose(); shown = null;
        info = Path.GetFileName(p).ToUpperInvariant();
        if (Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant())) { Invalidate(); return; }
        int ticket = ++renderTicket;
        Task.Run(() =>
        {
            Bitmap b = null; string size = "";
            try { b = Engine.Read(p, 1800); size = Engine.Size(p); } catch (Exception e) { Ui(() => Say("CAN'T OPEN • " + e.Message.ToUpperInvariant())); }
            var px = b == null ? null : Engine.FromBitmap(b);
            Ui(() =>
            {
                if (ticket != renderTicket) { b?.Dispose(); return; }
                original = b; source = px;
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
            catch (Exception e) { Ui(() => Say("EDIT ERROR • " + e.Message.ToUpperInvariant())); return; }
            var h = Engine.Histogram(o); var bmp = Engine.ToBitmap(o);
            Ui(() => { if (ticket != renderTicket || src != source) { bmp.Dispose(); return; } shown?.Dispose(); shown = bmp; hist = h; Invalidate(); });
        });
    }

    void Changed() { Remember(); Render(); Invalidate(); }
    void Push() { undo.Add(recipe.Copy()); if (undo.Count > 100) undo.RemoveAt(0); redo.Clear(); }
    void Set(Action a, string sound = null) { Push(); a(); if (sound != null) Sound.Play(sound); Changed(); }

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
        var r = recipe.Copy();
        Sound.Play("ask");
        Say("RENDERING FULL SIZE…");
        Task.Run(() =>
        {
            try
            {
                Engine.Pix full;
                using (var b = Engine.Read(p)) full = Engine.FromBitmap(b);
                using var o = Engine.ToBitmap(Engine.Run(full, r, looks));
                var name = Path.GetFileNameWithoutExtension(p) + "_OSMK";
                var path = Path.Combine(dir, name + ".jpg");
                for (int i = 1; File.Exists(path); i++) path = Path.Combine(dir, name + "_" + i + ".jpg");
                Engine.SaveJpeg(o, path);
                Ui(() => { Sound.Play("save"); Say(what + " • " + Path.GetFileName(path).ToUpperInvariant()); });
            }
            catch (Exception e) { Ui(() => { Sound.Play("no"); Say("NOT SAVED • " + e.Message.ToUpperInvariant()); }); }
        });
    }

    void ChooseFolder()
    {
        folderMenu = false;
        using var d = new FolderBrowserDialog { Description = "Where OSMK BACKUP keeps your photos", UseDescriptionForTitle = true, ShowNewFolderButton = true };
        if (store.Root.Length > 0) d.SelectedPath = store.Root;
        if (d.ShowDialog(this) != DialogResult.OK) return;
        store.SetRoot(d.SelectedPath);
        ShowFolder(null);
        Say("BACKUP FOLDER • " + store.Root.ToUpperInvariant());
    }

    void BrowseOther()
    {
        folderMenu = false;
        using var d = new FolderBrowserDialog { Description = "Show photos from this folder", UseDescriptionForTitle = true };
        if (d.ShowDialog(this) == DialogResult.OK) ShowFolder(d.SelectedPath);
    }

    void ShowFolder(string dir)
    {
        view = dir; folderMenu = false; scroll = 0;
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
        Say($"IMPORTED {n}");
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

    void SavePresets() { try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(PresetFile, JsonSerializer.Serialize(presets)); } catch { } }

    void ToggleIP()
    {
        showIP = !showIP; Sound.Play("tab1");
        try { var m = Path.Combine(Store.ConfigDir, "showip"); Directory.CreateDirectory(Store.ConfigDir); if (showIP) File.WriteAllText(m, "1"); else File.Delete(m); } catch { }
        Invalidate();
    }

    // MARK: drawing helpers

    /// A black screen set into the body: dark rim, light lip underneath (as in the draft).
    void ScreenBox(Graphics g, RectangleF r, float rad, Color? fill = null)
    {
        using (var p = Round(new RectangleF(r.X - S(2f), r.Y - S(2f) + S(2f), r.Width + S(4f), r.Height + S(4f)), rad + S(2f))) using (var b = new SolidBrush(Lip)) g.FillPath(b, p);
        using (var p = Round(RectangleF.Inflate(r, S(2f), S(2f)), rad + S(2f))) using (var b = new SolidBrush(Rim)) g.FillPath(b, p);
        using (var p = Round(r, rad)) using (var b = new SolidBrush(fill ?? Screen)) g.FillPath(b, p);
    }

    void Pill(Graphics g, RectangleF r, string t, bool on, Action a, float pitch = 1.5f, Color? text = null, string key = null)
    {
        using (var p = Round(r, r.Height / 2))
        {
            using (var b = new SolidBrush(on ? Color.FromArgb(10, 10, 10) : Color.FromArgb(26, 26, 26))) g.FillPath(b, p);
            using var pen = new Pen(on ? Red : Color.FromArgb(48, 48, 48), S(1.2f)); g.DrawPath(pen, p);
        }
        Dots.Center(g, t, r, P(pitch), text ?? (on ? Red : Color.FromArgb(205, 205, 205)));
        if (a != null) hits.Add(new Hit { R = r, Click = a, Key = key });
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

        float bar = S(36f), m = S(14f), stripW = S(150f), sideW = S(344f), foot = S(70f);
        DrawTitle(g, new RectangleF(0, 0, W, bar));
        var film = new RectangleF(m, bar + S(12f), stripW, H - bar - S(12f) - foot);
        var side = new RectangleF(W - m - sideW, film.Y, sideW, film.Height);
        var pic = new RectangleF(film.Right + S(18f), film.Y, side.X - S(18f) - film.Right - S(18f), film.Height);
        DrawPhoto(g, pic);
        DrawTools(g, side);
        DrawFoot(g, new RectangleF(m, H - foot + S(14f), stripW, S(40f)), new RectangleF(pic.X, H - foot + S(14f), W - m - pic.X, S(40f)));
        DrawStrip(g, film);
    }

    void DrawTitle(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(Color.FromArgb(14, 14, 14))) g.FillRectangle(b, r);
        float p = P(2), y = r.Y + (r.Height - Dots.Height(p)) / 2, x = S(18f);
        Dots.Draw(g, "OSMK", x, y, p, Lit); x += Dots.Width("OSMK", p) + S(12f);
        using (var b = new SolidBrush(Red)) g.FillEllipse(b, x, r.Y + r.Height / 2 - S(3.5f), S(7f), S(7f));
        x += S(19f);
        Dots.Draw(g, "SAFELIGHT フォトエディットシステム", x, y, p, Dim);

        float rx = r.Right - S(18f);
        var linkT = link.Phone.Length > 0 ? "● IPHONE LINK" : "○ NO LINK";
        rx -= Dots.Width(linkT, P(1.5f));
        Dots.Draw(g, linkT, rx, r.Y + (r.Height - Dots.Height(P(1.5f))) / 2, P(1.5f), link.Phone.Length > 0 ? Green : Dim);
        var sw = S(108f);
        var sr = new RectangleF(rx - S(18f) - sw, r.Y + S(7f), sw, r.Height - S(14f));
        Pill(g, sr, Sound.On ? "SOUND ON" : "SOUND OFF", Sound.On, () => { Sound.Toggle(); Invalidate(); }, 1.3f);
    }

    void DrawStrip(Graphics g, RectangleF r)
    {
        var head = new RectangleF(r.X, r.Y, r.Width, S(32f));
        var name = view == null ? "ALL PHOTOS" : Path.GetFileName(view.TrimEnd(Path.DirectorySeparatorChar)).ToUpperInvariant();
        ScreenBox(g, head, head.Height / 2);
        float p = P(1.5f);
        Dots.Draw(g, (folderMenu ? "▴ " : "▾ ") + Dots.Fit(name, head.Width - S(56f), p), head.X + S(12f), head.Y + (head.Height - Dots.Height(p)) / 2, p, folderMenu ? Red : Lit);
        var cnt = files.Count.ToString();
        Dots.Draw(g, cnt, head.Right - S(12f) - Dots.Width(cnt, p), head.Y + (head.Height - Dots.Height(p)) / 2, p, Dim);
        hits.Add(new Hit { R = head, Key = "head", Click = () => { folderMenu = !folderMenu; listScroll = 0; Sound.Play(folderMenu ? "unfold" : "fold"); Invalidate(); } });

        var list = new RectangleF(r.X, head.Bottom + S(12f), r.Width, r.Bottom - head.Bottom - S(12f));
        float th = r.Width * 0.68f, gap = S(10f);
        float maxScroll = Math.Max(0, files.Count * (th + gap) - list.Height);
        scroll = Math.Clamp(scroll, 0, maxScroll);
        var st = g.Save();
        g.SetClip(RectangleF.Inflate(list, S(4f), S(4f)));
        if (files.Count == 0)
        {
            float q = P(1.3f);
            var lines = store.Root.Length == 0 ? new[] { "PICK THE", "BACKUP FOLDER", "BELOW" } : new[] { "NO PHOTOS", "BACK UP FROM", "THE IPHONE", "OR DROP HERE" };
            for (int i = 0; i < lines.Length; i++) Dots.Draw(g, lines[i], list.X + S(4f), list.Y + i * S(16f), q, Color.FromArgb(220, 220, 220));
        }
        for (int i = 0; i < files.Count; i++)
        {
            var cr = new RectangleF(list.X, list.Y + i * (th + gap) - scroll, list.Width, th);
            if (cr.Bottom < list.Y - th || cr.Y > list.Bottom) continue;
            using (var path = Round(RectangleF.Inflate(cr, i == sel ? S(2.5f) : S(1f), i == sel ? S(2.5f) : S(1f)), S(12f))) using (var b = new SolidBrush(i == sel ? Red : Rim)) g.FillPath(b, path);
            using (var path = Round(cr, S(10f)))
            {
                using (var b = new SolidBrush(Screen)) g.FillPath(b, path);
                var t = Thumb(files[i]);
                if (t != null)
                {
                    var s2 = g.Save(); g.SetClip(path, CombineMode.Intersect);
                    float k = Math.Max(cr.Width / t.Width, cr.Height / t.Height);
                    g.DrawImage(t, cr.X + (cr.Width - t.Width * k) / 2, cr.Y + (cr.Height - t.Height * k) / 2, t.Width * k, t.Height * k);
                    g.Restore(s2);
                }
                else if (Store.Videos.Contains(Path.GetExtension(files[i]).ToLowerInvariant())) Dots.Center(g, "VIDEO", cr, P(1.3f), Dim);
            }
            if (saved.ContainsKey(files[i])) using (var b = new SolidBrush(Led)) g.FillEllipse(b, cr.Right - S(13f), cr.Y + S(6f), S(7f), S(7f));
            int k2 = i;
            hits.Add(new Hit { R = RectangleF.Intersect(cr, list), Click = () => Open(k2) });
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
        var menu = new RectangleF(head.X, head.Bottom + S(8f), S(300f), Math.Min(items.Count * row + S(12f), r.Height - S(50f)));
        ScreenBox(g, menu, S(12f));
        hits.Add(new Hit { R = menu, Key = "menu" });
        var ms = g.Save(); g.SetClip(menu);
        for (int i = 0; i < items.Count; i++)
        {
            var ir = new RectangleF(menu.X + S(6f), menu.Y + S(6f) + i * row - listScroll, menu.Width - S(12f), row - S(2f));
            if (ir.Bottom < menu.Y || ir.Y > menu.Bottom) continue;
            var (t, a, on) = items[i];
            if (on) using (var b = new SolidBrush(Color.FromArgb(50, Red))) g.FillRectangle(b, ir);
            Dots.Draw(g, Dots.Fit(t, ir.Width - S(16f), P(1.5f)), ir.X + S(8f), ir.Y + (ir.Height - Dots.Height(P(1.5f))) / 2, P(1.5f), on ? Red : Lit);
            hits.Add(new Hit { R = RectangleF.Intersect(ir, menu), Click = a, Key = "menu" });
        }
        g.Restore(ms);
    }

    void DrawPhoto(Graphics g, RectangleF r)
    {
        ScreenBox(g, r, S(18f));
        var area = RectangleF.Inflate(r, -S(16f), -S(16f));
        var img = before ? original : (shown ?? original);
        var p = Current;
        if (img != null)
        {
            float k = Math.Min(area.Width / img.Width, area.Height / img.Height);
            float w = img.Width * k, h = img.Height * k;
            g.DrawImage(img, area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h);
            if (before) Dots.Draw(g, "BEFORE", area.X + S(4f), area.Y + S(4f), P(2), Red);
            hits.Add(new Hit { R = area, Key = "photo" });
        }
        else if (p != null)
        {
            var video = Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant());
            Dots.Center(g, video ? "VIDEO • CLICK TO PLAY" : "LOADING…", area, P(2), Dim);
            if (video) hits.Add(new Hit { R = area, Click = () => { try { Process.Start(new ProcessStartInfo(p) { UseShellExecute = true }); } catch { } } });
        }
    }

    void DrawTools(Graphics g, RectangleF r)
    {
        ScreenBox(g, r, S(18f));
        float x = r.X + S(18f), w = r.Width - S(36f), y = r.Y + S(16f);

        // header: tool in red, LUT on the right
        Dots.Draw(g, group, x, y, P(2), Red);
        var lut = recipe.Look >= 0 && recipe.Look < looks.Count ? looks[recipe.Look].Name : "STD";
        Dots.Draw(g, lut, x + w - Dots.Width(lut, P(1.5f)), y + S(2f), P(1.5f), Dim);
        y += S(30f);

        // tool tabs, 4 across
        float tw = (w - S(18f)) / 4, th = S(24f);
        for (int i = 0; i < Engine.Groups.Length; i++)
        {
            var name = Engine.Groups[i]; int k = i;
            var tr = new RectangleF(x + (i % 4) * (tw + S(6f)), y + (i / 4) * (th + S(6f)), tw, th);
            Pill(g, tr, Short[name], name == group, () => { if (group != name) Sound.Play("menu" + Math.Min(13, k)); group = name; listScroll = 0; Invalidate(); }, 1.3f);
        }
        y += 3 * (th + S(6f)) + S(8f);

        var modes = Engine.Modes(group);
        if (modes.Length > 0)
        {
            float mw = (w - S(6f) * (modes.Length - 1)) / modes.Length;
            for (int i = 0; i < modes.Length; i++)
            {
                int k = i; var mr = new RectangleF(x + i * (mw + S(6f)), y, mw, th);
                Pill(g, mr, modes[i], Mode == i, () => { if (Mode != k) Sound.Play("tab" + Math.Min(3, k)); mode[group] = k; Invalidate(); }, 1.3f);
            }
            y += th + S(14f);
        }

        float keysTop = r.Bottom - S(16f) - S(34f) * 2 - S(8f);
        float histTop = keysTop - S(84f);
        var body = new RectangleF(r.X, y, r.Width, histTop - y - S(6f));
        var st = g.Save();
        g.SetClip(body);
        switch (group)
        {
            case "CURVE":
                Curve(g, new RectangleF(x, y, w, Math.Min(w * 0.82f, body.Height - S(36f))));
                break;
            case "LUT":
            {
                y = Slider(g, Engine.Params(group, 0)[0], x, y, w);
                var names = new List<string> { "STD" }; names.AddRange(looks.Select(l => l.Name));
                List(g, names, recipe.Look + 1, i => Set(() => recipe.Look = i - 1, "point"), x, y, w, body, 2);
                break;
            }
            case "FILTER":
                y = Slider(g, Engine.Params(group, 0)[0], x, y, w);
                List(g, Engine.MistNames, recipe.Mist, i => Set(() => recipe.Mist = i, "glass"), x, y, w, body);
                break;
            case "FX":
                y = Slider(g, Engine.Params(group, 0)[0], x, y, w);
                List(g, Engine.FxNames, recipe.Fx, i => Set(() => recipe.Fx = i, "bit"), x, y, w, body);
                break;
            case "CROP":
            {
                float kw = (w - S(12f)) / 3;
                Pill(g, new RectangleF(x, y, kw, th), "← 90°", false, () => Set(() => recipe.Rot = (recipe.Rot + 3) % 4, "rotate"), 1.3f);
                Pill(g, new RectangleF(x + kw + S(6f), y, kw, th), "90° →", false, () => Set(() => recipe.Rot = (recipe.Rot + 1) % 4, "rotate"), 1.3f);
                Pill(g, new RectangleF(x + 2 * (kw + S(6f)), y, kw, th), "FLIP", recipe.Flip, () => Set(() => recipe.Flip = !recipe.Flip, "flip"), 1.3f);
                y += th + S(14f);
                foreach (var p in Engine.Params(group, 0)) y = Slider(g, p, x, y, w);
                List(g, Engine.Ratios.Select(q => q.Item1).ToList(), recipe.Ratio, i => Set(() => recipe.Ratio = i, "ratio" + (i % 5)), x, y, w, body, 3);
                break;
            }
            case "PRESETS":
            {
                Pill(g, new RectangleF(x, y, w, S(28f)), "+ SAVE THIS LOOK", false, recipe.Empty ? null : () =>
                {
                    var r2 = recipe.Save();
                    foreach (var k in new[] { "ANG", "CSIZE", "CX", "CY", "#RATIO", "#ROT", "#FLIP" }) r2.Remove(k);
                    presets.Add(new KeyValuePair<string, Dictionary<string, int>>($"PRESET {presets.Count + 1}", r2)); SavePresets(); Sound.Play("stamp"); Invalidate();
                }, 1.5f, recipe.Empty ? Off : Red);
                y += S(40f);
                if (presets.Count == 0)
                {
                    Dots.Draw(g, "CLICK = USE", x, y, P(1.3f), Dim);
                    Dots.Draw(g, "RIGHT CLICK = DELETE", x, y + S(16f), P(1.3f), Dim);
                }
                List(g, presets.Select(q => q.Key).ToList(), -1, i => Set(() => ApplyPreset(i), "stamp"), x, y, w, body, 1, "preset");
                break;
            }
            default:
                foreach (var p in Engine.Params(group, Mode)) y = Slider(g, p, x, y, w);
                break;
        }
        g.Restore(st);

        // histogram
        using (var pen = new Pen(Color.FromArgb(51, 51, 51), S(1f)) { DashPattern = new[] { 1f, 2f } }) g.DrawLine(pen, x, histTop, x + w, histTop);
        Dots.Draw(g, "HISTOGRAM", x, histTop + S(10f), P(1.3f), Dim);
        float hb = histTop + S(78f), hh = S(48f), bw = w / 64;
        using (var b = new SolidBrush(Color.FromArgb(207, 207, 207)))
            for (int i = 0; i < 64; i++) { float v = hist[i] * hh; if (v >= 1) g.FillRectangle(b, x + i * bw, hb - v, Math.Max(1, bw - S(1f)), v); }

        // keys
        float kw2 = (w - S(16f)) / 3, kh = S(34f);
        Pill(g, new RectangleF(x, keysTop, kw2, kh), "UNDO", false, undo.Count > 0 ? Undo : null, 1.5f, undo.Count > 0 ? null : Off);
        Pill(g, new RectangleF(x + kw2 + S(8f), keysTop, kw2, kh), "REDO", false, redo.Count > 0 ? Redo : null, 1.5f, redo.Count > 0 ? null : Off);
        Pill(g, new RectangleF(x + 2 * (kw2 + S(8f)), keysTop, kw2, kh), "RESET", false, recipe.Empty ? null : () => Set(() => recipe = new Recipe(), "reset"), 1.5f, recipe.Empty ? Off : null);
        float hw = (w - S(8f)) / 2;
        bool can = source != null;
        Pill(g, new RectangleF(x, keysTop + kh + S(8f), hw, kh), "SAVE", false, can ? () => { if (store.Root.Length == 0) ChooseFolder(); else Export(store.Edits, "SAVED IN EDITS"); } : null, 1.5f, can ? Red : Off);
        Pill(g, new RectangleF(x + hw + S(8f), keysTop + kh + S(8f), hw, kh), "→ IPHONE", false, can ? () =>
        {
            if (store.Root.Length == 0) { ChooseFolder(); return; }
            Directory.CreateDirectory(store.Outbox); Export(store.Outbox, "IN OUTBOX • IPHONE › GET FROM PC");
        } : null, 1.5f, can ? null : Off);
    }

    /// CURVE: the five points of the phone's curve, dragged up and down on a dotted grid.
    void Curve(Graphics g, RectangleF r)
    {
        int m = Mode;
        var col = m switch { 1 => Color.FromArgb(255, 90, 80), 2 => Color.FromArgb(80, 230, 120), 3 => Color.FromArgb(90, 150, 255), _ => Lit };
        var box = new RectangleF(r.X + S(8f), r.Y + S(8f), r.Width - S(16f), r.Height - S(16f));
        using (var b = new SolidBrush(Color.FromArgb(20, 20, 20))) using (var p = Round(r, S(10f))) g.FillPath(b, p);
        // grid of dots: quarters
        using (var b = new SolidBrush(Color.FromArgb(70, 70, 70)))
            for (int i = 0; i <= 4; i++) for (int j = 0; j <= 40; j++)
            {
                float d = S(1.6f);
                g.FillEllipse(b, box.X + box.Width * i / 4 - d / 2, box.Y + box.Height * j / 40 - d / 2, d, d);
                g.FillEllipse(b, box.X + box.Width * j / 40 - d / 2, box.Y + box.Height * i / 4 - d / 2, d, d);
            }
        // the other channels, faint
        for (int c = 0; c < 4; c++)
        {
            if (c == m) continue;
            var pts = Points(c);
            if (pts.All(v => v == 0)) continue;
            using var pen = new Pen(Color.FromArgb(90, c switch { 1 => Color.Red, 2 => Color.Lime, 3 => Color.DodgerBlue, _ => Color.White }), S(1.2f));
            g.DrawLines(pen, Line(pts, box));
        }
        using (var pen = new Pen(Color.FromArgb(60, Lit), S(1f)) { DashPattern = new[] { 2f, 3f } }) g.DrawLine(pen, box.Left, box.Bottom, box.Right, box.Top);
        var mine = Points(m);
        using (var pen = new Pen(col, S(2f))) g.DrawLines(pen, Line(mine, box));
        for (int i = 0; i < 5; i++)
        {
            float px = box.X + box.Width * i / 4, py = box.Bottom - box.Height * Math.Clamp(i / 4f + mine[i] / 200f, 0, 1);
            float d = i == point ? S(14f) : S(10f);
            using (var b = new SolidBrush(i == point ? Red : Screen)) g.FillEllipse(b, px - d / 2, py - d / 2, d, d);
            using (var pen = new Pen(i == point ? Lit : col, S(1.6f))) g.DrawEllipse(pen, px - d / 2, py - d / 2, d, d);
            int k = i; string key = m + "C" + Engine.Points[i];
            hits.Add(new Hit
            {
                R = new RectangleF(px - S(16f), box.Y - S(8f), S(32f), box.Height + S(16f)), Key = key,
                P = new Param(Engine.Points[i], key),
                Drag = pt =>
                {
                    point = k;
                    int nv = (int)Math.Round(Math.Clamp(((box.Bottom - pt.Y) / box.Height - k / 4f) * 200, -100, 100));
                    if (Math.Abs(nv) <= 2) nv = 0;
                    if (nv != recipe[key]) { recipe[key] = nv; Sound.Step((nv + 100) / 200.0); Render(); Invalidate(); }
                },
            });
        }
        var t = Engine.Points[point] + "  " + (mine[point] > 0 ? "+" : mine[point] < 0 ? "−" : "") + Math.Abs(mine[point]);
        Dots.Draw(g, t, r.X, r.Bottom + S(12f), P(1.5f), mine[point] != 0 ? Led : Lit);
        Dots.Draw(g, "DOUBLE CLICK = 0", r.Right - Dots.Width("DOUBLE CLICK = 0", P(1.2f)), r.Bottom + S(13f), P(1.2f), Dim);
    }

    float[] Points(int m) => Engine.Points.Select(p => (float)recipe[m + "C" + p]).ToArray();

    PointF[] Line(float[] pts, RectangleF box)
    {
        var o = new PointF[65];
        for (int i = 0; i <= 64; i++)
        {
            float t = i / 64f, v = Core.Curve(pts, t);
            o[i] = new PointF(box.X + box.Width * t, box.Bottom - box.Height * v);
        }
        return o;
    }

    /// A preset changes the look, not the frame.
    void ApplyPreset(int i)
    {
        var keep = recipe;
        recipe = Recipe.From(presets[i].Value);
        recipe.Ratio = keep.Ratio; recipe.Rot = keep.Rot; recipe.Flip = keep.Flip;
        foreach (var k in new[] { "ANG", "CSIZE", "CX", "CY" }) recipe[k] = keep[k];
    }

    void List(Graphics g, IList<string> names, int on, Action<int> pick, float x, float y, float w, RectangleF body, int cols = 1, string key = null)
    {
        float cw = (w - S(6f) * (cols - 1)) / cols, top = y - listScroll, rh = S(28f);
        for (int i = 0; i < names.Count; i++)
        {
            var lr = new RectangleF(x + (i % cols) * (cw + S(6f)), top + (i / cols) * (rh + S(6f)), cw, rh);
            if (lr.Bottom < body.Y || lr.Y > body.Bottom) continue;
            int k = i;
            Pill(g, lr, Dots.Fit(names[i], cw - S(14f), P(1.3f)), i == on, () => pick(k), 1.3f, null, key == null ? "list" : key + ":" + k);
        }
    }

    float Slider(Graphics g, Param p, float x, float y, float w)
    {
        string k = p.Key; int v = recipe[k], def = Recipe.Def(k);
        float tp = P(1.3f), tx = x;
        if (p.Hue >= 0) { using var cb = new SolidBrush(Chips[p.Hue]); g.FillEllipse(cb, x, y, S(9f), S(9f)); tx += S(15f); }
        Dots.Draw(g, p.Name, tx, y, tp, Color.FromArgb(170, 170, 170));
        string txt = p.Div > 1
            ? (v > 0 ? "+" : v < 0 ? "−" : "") + Math.Abs(v / (double)p.Div).ToString(p.Div == 20 ? "0.00" : "0.0")
            : (p.Lo < 0 && v > 0 ? "+" : v < 0 ? "−" : "") + Math.Abs(v);
        Dots.Draw(g, txt, x + w - Dots.Width(txt, tp), y, tp, v != def ? Led : Lit);

        // the draft's dot bar: small square dots, lit between the default and the value, the value in red
        float step = S(6f); int n = (int)(w / step);
        float dy = y + S(17f), d = MathF.Max(2, MathF.Round(S(3f)));
        int at = (int)Math.Round((v - p.Lo) / (float)(p.Hi - p.Lo) * (n - 1)), mid = (int)Math.Round((def - p.Lo) / (float)(p.Hi - p.Lo) * (n - 1));
        var old = g.SmoothingMode; g.SmoothingMode = SmoothingMode.None;
        using (var lit = new SolidBrush(Lit)) using (var off = new SolidBrush(Off)) using (var red = new SolidBrush(Red))
            for (int i = 0; i < n; i++)
            {
                bool on = i >= Math.Min(at, mid) && i <= Math.Max(at, mid);
                g.FillRectangle(i == at ? red : on ? lit : off, MathF.Round(x + i * step), MathF.Round(dy) - (i == at ? S(2f) : 0), d, i == at ? d + S(4f) : d);
            }
        g.SmoothingMode = old;
        hits.Add(new Hit
        {
            R = new RectangleF(x - S(6f), y + S(10f), w + S(12f), S(20f)), Key = k, P = p,
            Drag = pt =>
            {
                float f = Math.Clamp((pt.X - x) / w, 0f, 1f);
                int nv = (int)Math.Round(p.Lo + f * (p.Hi - p.Lo));
                if (Math.Abs(nv - def) <= (p.Hi - p.Lo) / 80) nv = def;              // sticks at the default
                if (nv != recipe[k])
                {
                    if (nv == def) Sound.Play("zero"); else Sound.Step(f);
                    recipe[k] = nv; Render(); Invalidate();
                }
            },
        });
        return y + S(40f);
    }

    void DrawFoot(Graphics g, RectangleF imp, RectangleF bar)
    {
        ScreenBox(g, imp, imp.Height / 2);
        Dots.Center(g, "+ IMPORT", imp, P(1.5f), Color.FromArgb(205, 205, 205));
        hits.Add(new Hit { R = imp, Click = PickFiles });

        ScreenBox(g, bar, bar.Height / 2);
        float p = P(1.7f), y = bar.Y + (bar.Height - Dots.Height(p)) / 2, x = bar.X + S(20f);
        Dots.Draw(g, "OSMK │", x, y, p, Lit);
        x += Dots.Width("OSMK │ ", p) + S(8f);

        // right side: IP and backup folder as small pills
        float q = P(1.3f), ph = S(22f), right = bar.Right - S(14f);
        var folder = store.Root.Length == 0 ? "↓ BACKUP • PICK FOLDER" : "↓ BACKUP • " + store.Root.ToUpperInvariant();
        folder = Dots.Fit(folder, S(280f), q);
        float fw = Dots.Width(folder, q) + S(24f);
        var fr = new RectangleF(right - fw, bar.Y + (bar.Height - ph) / 2, fw, ph);
        Pill(g, fr, folder, store.Root.Length == 0, ChooseFolder, 1.3f);
        var ip = showIP ? "IP " + LinkServer.Address() : "IP ••••";
        float iw = Dots.Width(ip, q) + S(24f);
        var ir = new RectangleF(fr.X - S(8f) - iw, fr.Y, iw, ph);
        Pill(g, ir, ip, false, ToggleIP, 1.3f);

        // middle: a fresh message wins for a while, else the photo
        bool fresh = (DateTime.Now - statusAt).TotalSeconds < 8 || status.StartsWith("↓");
        var t = fresh ? status : info;
        var c = fresh ? (status.StartsWith("●") || status.StartsWith("↓") ? Led : Lit) : Color.FromArgb(189, 189, 189);
        Dots.Draw(g, Dots.Fit(t, ir.X - S(16f) - x, p), x, y, p, c);
    }

    // MARK: input

    Hit At(Point p) => hits.LastOrDefault(x => x.R.Contains(p));

    protected override void OnMouseDown(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (folderMenu && h?.Key != "menu" && h?.Key != "head") { folderMenu = false; Sound.Play("fold"); Invalidate(); return; }
        if (h == null) return;
        if (e.Button == MouseButtons.Right)
        {
            if (h.Key != null && h.Key.StartsWith("preset:")) { presets.RemoveAt(int.Parse(h.Key[7..])); SavePresets(); Sound.Play("bin"); Invalidate(); }
            return;
        }
        if (h.Key == "photo") { before = true; Sound.Play("before"); Invalidate(); return; }
        if (h.Drag != null) { Push(); dragging = h; h.Drag(e.Location); return; }
        if (h.Click != null && h.Key != "head") Sound.Play("tap");
        h.Click?.Invoke();
        Invalidate();
    }

    protected override void OnMouseMove(MouseEventArgs e) { if (dragging != null) dragging.Drag(e.Location); }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        if (before) { before = false; Sound.Play("after"); Invalidate(); }
        if (dragging != null) { dragging = null; if (undo.Count > 0 && undo[^1].Same(recipe)) undo.RemoveAt(undo.Count - 1); Remember(); Invalidate(); }
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (h?.P != null) { var k = h.P.Key; Set(() => recipe[k] = Recipe.Def(k), "zero"); }        // double click = back to default
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (h?.P != null)
        {
            var p = h.P; int step = Math.Max(1, (p.Hi - p.Lo) / 100);
            Set(() => recipe[p.Key] = Math.Clamp(recipe[p.Key] + Math.Sign(e.Delta) * step, p.Lo, p.Hi));
            Sound.Step((recipe[p.Key] - p.Lo) / (double)(p.Hi - p.Lo));
            return;
        }
        if (folderMenu || e.X > ClientSize.Width - S(360)) { listScroll = Math.Max(0, listScroll - e.Delta / 2); Invalidate(); return; }
        if (e.X < S(180)) { scroll -= e.Delta; Invalidate(); }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Down) { Open(Math.Min(files.Count - 1, sel + 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Up) { Open(Math.Max(0, sel - 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Space && !before) { before = true; Sound.Play("before"); Invalidate(); }
        else if (e.Control && e.KeyCode == Keys.Z) Undo();
        else if (e.Control && e.KeyCode == Keys.Y) Redo();
        else if (e.Control && e.KeyCode == Keys.S && store.Root.Length > 0) Export(store.Edits, "SAVED IN EDITS");
        else if (e.KeyCode == Keys.Escape && folderMenu) { folderMenu = false; Invalidate(); }
    }

    protected override void OnKeyUp(KeyEventArgs e) { if (e.KeyCode == Keys.Space && before) { before = false; Sound.Play("after"); Invalidate(); } }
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
