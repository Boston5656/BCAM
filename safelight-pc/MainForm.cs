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
    static readonly Color Body = Color.FromArgb(12, 12, 12), PanelC = Color.FromArgb(24, 24, 24), LineC = Color.FromArgb(82, 82, 82);
    static readonly Color Lit = Color.FromArgb(250, 246, 236), Dim = Color.FromArgb(188, 184, 174), Red = Color.FromArgb(255, 69, 58), Led = Color.FromArgb(255, 186, 80);
    static readonly Color[] Chips = { Color.FromArgb(255, 77, 61), Color.FromArgb(255, 138, 31), Color.FromArgb(255, 209, 59), Color.FromArgb(61, 255, 122),
                                      Color.FromArgb(64, 224, 230), Color.FromArgb(70, 130, 255), Color.FromArgb(160, 95, 255), Color.FromArgb(255, 80, 200) };

    readonly Store store = Store.Load();
    readonly LinkServer link;
    readonly List<Look> looks = new();
    readonly PrivateFontCollection fonts = new();
    FontFamily dot;

    List<string> files = new();
    string view;                         // folder shown on the left (null = the whole backup folder)
    bool folderMenu;
    int sel = -1, scroll = 0, listScroll = 0;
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
    string status = "READY";
    bool before, showIP;
    int renderTicket;

    sealed class Hit { public RectangleF R; public Action Click; public Action<float> Drag; public string Key; public Param P; }
    readonly List<Hit> hits = new();
    Hit dragging;

    public MainForm()
    {
        Text = "OSMK • SAFELIGHT";
        try { Icon = new Icon(Path.Combine(AppContext.BaseDirectory, "osmk.ico")); } catch { }
        BackColor = Body;
        DoubleBuffered = true;
        KeyPreview = true;
        MinimumSize = new Size(1000, 640);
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
        try { presets = JsonSerializer.Deserialize<List<KeyValuePair<string, Dictionary<string, int>>>>(File.ReadAllText(PresetFile)) ?? new(); } catch { }
        try { showIP = File.Exists(Path.Combine(Store.ConfigDir, "showip")); } catch { }

        link = new LinkServer(store);
        link.Status += s => Ui(() => { status = s; Invalidate(); });
        link.Arrived += p => Ui(() => { if (view == null) { var keep = Current; files.Insert(0, p); if (keep != null) sel = files.IndexOf(keep); } Invalidate(); });
        try { link.Start(); } catch (Exception e) { status = "PORT " + LinkServer.Port + " BUSY • " + e.Message.ToUpperInvariant(); }

        files = store.All();
        if (files.Count > 0) Open(0);
        AllowDrop = true;
        DragEnter += (s, e) => e.Effect = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        DragDrop += (s, e) => Import((string[])e.Data.GetData(DataFormats.FileDrop));
    }

    string Current => sel >= 0 && sel < files.Count ? files[sel] : null;
    static string RecipeFile => Path.Combine(Store.ConfigDir, "recipes2.json");
    static string PresetFile => Path.Combine(Store.ConfigDir, "presets.json");
    float S(float x) => x * DeviceDpi / 96f;
    int S(int x) => (int)(x * DeviceDpi / 96f);
    void Ui(Action a) { if (IsHandleCreated) BeginInvoke(a); }
    Font F(float px) => new(dot, S(px), FontStyle.Bold, GraphicsUnit.Pixel);                          // dot matrix
    Font T(float px) => new("Bahnschrift SemiBold", S(px), FontStyle.Regular, GraphicsUnit.Pixel);     // long text that must be read
    int Mode => mode.TryGetValue(group, out var m) ? m : 0;

    // MARK: photos

    void Open(int i)
    {
        if (i < 0 || i >= files.Count) return;
        sel = i;
        var p = files[i];
        recipe = saved.TryGetValue(p, out var v) ? Recipe.From(v) : new Recipe();
        undo.Clear(); redo.Clear();
        source = null; original?.Dispose(); original = null; shown?.Dispose(); shown = null;
        if (Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant())) { Invalidate(); return; }
        int ticket = ++renderTicket;
        Task.Run(() =>
        {
            Bitmap b = null;
            try { b = Engine.Read(p, 1800); } catch (Exception e) { Ui(() => { status = "CAN'T OPEN • " + e.Message.ToUpperInvariant(); Invalidate(); }); }
            var px = b == null ? null : Engine.FromBitmap(b);
            Ui(() => { if (ticket != renderTicket) { b?.Dispose(); return; } original = b; source = px; Render(); });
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
            catch (Exception e) { Ui(() => { status = "EDIT ERROR • " + e.Message.ToUpperInvariant(); Invalidate(); }); return; }
            var h = Engine.Histogram(o); var bmp = Engine.ToBitmap(o);
            Ui(() => { if (ticket != renderTicket || src != source) { bmp.Dispose(); return; } shown?.Dispose(); shown = bmp; hist = h; Invalidate(); });
        });
    }

    void Changed() { Remember(); Render(); Invalidate(); }
    void Push() { undo.Add(recipe.Copy()); if (undo.Count > 100) undo.RemoveAt(0); redo.Clear(); }
    void Set(Action a) { Push(); a(); Changed(); }

    void Remember()
    {
        var p = Current; if (p == null) return;
        if (recipe.Empty) saved.Remove(p); else saved[p] = recipe.Save();
        try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(RecipeFile, JsonSerializer.Serialize(saved)); } catch { }
    }

    void Undo() { if (undo.Count == 0) return; redo.Add(recipe.Copy()); recipe = undo[^1]; undo.RemoveAt(undo.Count - 1); Changed(); }
    void Redo() { if (redo.Count == 0) return; undo.Add(recipe.Copy()); recipe = redo[^1]; redo.RemoveAt(redo.Count - 1); Changed(); }

    /// Full size render to a folder.
    void Export(string dir, string what)
    {
        var p = Current; if (p == null || source == null) return;
        var r = recipe.Copy();
        status = "RENDERING FULL SIZE…"; Invalidate();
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
                Ui(() => { status = what + " • " + Path.GetFileName(path); Invalidate(); });
            }
            catch (Exception e) { Ui(() => { status = "NOT SAVED • " + e.Message.ToUpperInvariant(); Invalidate(); }); }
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
        status = "BACKUP FOLDER • " + store.Root;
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
        status = $"IMPORTED {n}";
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
            Task.Run(() => { Bitmap b = null; try { b = Engine.Read(p, 240); } catch { } Ui(() => { if (b != null) { thumbs[p] = b; Invalidate(); } }); });
        return null;
    }

    void SavePresets() { try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(PresetFile, JsonSerializer.Serialize(presets)); } catch { } }

    // MARK: drawing

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        hits.Clear();
        float W = ClientSize.Width, H = ClientSize.Height, top = S(48f), bottom = S(42f), left = S(232f), right = S(372f);

        using (var b = new SolidBrush(PanelC)) g.FillRectangle(b, 0, 0, W, top);
        using (var f = F(19)) using (var b = new SolidBrush(Lit)) g.DrawString("OSMK • SAFELIGHT", f, b, S(16f), S(12f));
        using (var f = new Font("Yu Gothic UI", S(13f), FontStyle.Bold, GraphicsUnit.Pixel)) using (var b = new SolidBrush(Dim)) g.DrawString("フォトエディットシステム", f, b, S(250f), S(15f));
        using (var f = F(15)) using (var b = new SolidBrush(link.Phone.Length > 0 ? Led : Dim))
        {
            var t = link.Phone.Length > 0 ? "● LINK • " + link.Phone.ToUpperInvariant() : "○ NO IPHONE";
            var sz = g.MeasureString(t, f);
            g.DrawString(t, f, b, W - sz.Width - S(16f), S(14f));
        }

        DrawPhoto(g, new RectangleF(left, top, W - left - right, H - top - bottom));
        DrawTools(g, new RectangleF(W - right, top, right, H - top - bottom));
        DrawBottom(g, new RectangleF(0, H - bottom, W, bottom));
        DrawStrip(g, new RectangleF(0, top, left, H - top - bottom));        // last: its menu lies over the photo
    }

    void DrawStrip(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(PanelC)) g.FillRectangle(b, r);
        using var lit = new SolidBrush(Lit); using var dim = new SolidBrush(Dim); using var red = new SolidBrush(Red);
        using var lineP = new Pen(LineC, S(1f)); using var redP = new Pen(Red, S(2.5f));

        // folder switch
        var head = new RectangleF(r.X + S(8f), r.Y + S(8f), r.Width - S(16f), S(34f));
        var name = view == null ? "ALL PHOTOS" : Path.GetFileName(view.TrimEnd(Path.DirectorySeparatorChar)).ToUpperInvariant();
        if (name.Length > 16) name = name[..15] + "…";
        using (var path = Round(head, S(17f))) using (var pen = new Pen(folderMenu ? Red : LineC, S(1.4f))) g.DrawPath(pen, path);
        using (var f = F(14)) g.DrawString((folderMenu ? "▴ " : "▾ ") + name, f, lit, head.X + S(12f), head.Y + S(8f));
        using (var f = T(12)) { var c = files.Count.ToString(); var sz = g.MeasureString(c, f); g.DrawString(c, f, dim, head.Right - sz.Width - S(12f), head.Y + S(9f)); }
        hits.Add(new Hit { R = head, Key = "head", Click = () => { folderMenu = !folderMenu; listScroll = 0; Invalidate(); } });

        var grid = new RectangleF(r.X, head.Bottom + S(8f), r.Width, r.Bottom - head.Bottom - S(8f));
        float cell = (grid.Width - S(24f)) / 2, gap = S(8f), y0 = grid.Y - scroll;
        g.SetClip(grid);
        if (files.Count == 0)
            using (var f = T(13))
                g.DrawString(store.Root.Length == 0 ? "Pick the backup folder\n(bottom left)" : "No photos here yet.\nBack up from the iPhone\nor drop photos in.", f, dim, grid.X + S(14f), grid.Y + S(10f));
        using var vf = F(12);
        for (int i = 0; i < files.Count; i++)
        {
            float x = grid.X + S(8f) + (i % 2) * (cell + gap), y = y0 + (i / 2) * (cell + gap);
            if (y + cell < grid.Y || y > grid.Bottom) continue;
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
                if (Store.Videos.Contains(Path.GetExtension(files[i]).ToLowerInvariant())) g.DrawString("VIDEO", vf, dim, x + S(6f), y + S(6f));
            }
            if (saved.ContainsKey(files[i])) using (var b = new SolidBrush(Led)) g.FillEllipse(b, x + cell - S(11f), y + S(5f), S(7f), S(7f));
            if (i == sel) g.DrawRectangle(redP, x + 1, y + 1, cell - 2, cell - 2);
            int k2 = i;
            hits.Add(new Hit { R = RectangleF.Intersect(cr, grid), Click = () => Open(k2) });
        }
        g.ResetClip();

        if (!folderMenu) return;
        // the menu: all, each folder with photos, other places
        var items = new List<(string, Action, bool)> { ("ALL PHOTOS", () => ShowFolder(null), view == null) };
        foreach (var d in store.Folders())
        {
            var rel = Path.GetRelativePath(store.Root, d).ToUpperInvariant();
            var dd = d; items.Add(("  " + rel, () => ShowFolder(dd), string.Equals(view, d, StringComparison.OrdinalIgnoreCase)));
        }
        bool outside = view != null && (store.Root.Length == 0 || !view.StartsWith(store.Root, StringComparison.OrdinalIgnoreCase));
        items.Add(("OTHER FOLDER…", BrowseOther, outside));
        items.Add(("BACKUP FOLDER…", ChooseFolder, false));
        float mh = Math.Min(items.Count * S(32f) + S(12f), r.Height - S(60f));
        var menu = new RectangleF(head.X, head.Bottom + S(6f), S(320f), mh);
        using (var b = new SolidBrush(Color.FromArgb(250, 32, 32, 32))) using (var path = Round(menu, S(10f))) { g.FillPath(b, path); using var pen = new Pen(LineC, S(1.2f)); g.DrawPath(pen, path); }
        hits.Add(new Hit { R = menu, Key = "menu" });
        g.SetClip(menu);
        using (var f = F(13))
            for (int i = 0; i < items.Count; i++)
            {
                var ir = new RectangleF(menu.X + S(6f), menu.Y + S(6f) + i * S(32f) - listScroll, menu.Width - S(12f), S(30f));
                if (ir.Bottom < menu.Y || ir.Y > menu.Bottom) continue;
                var (t, a, on) = items[i];
                if (on) using (var b = new SolidBrush(Color.FromArgb(60, Red))) g.FillRectangle(b, ir);
                g.DrawString(t, f, on ? red : lit, ir.X + S(8f), ir.Y + S(7f));
                hits.Add(new Hit { R = RectangleF.Intersect(ir, menu), Click = a, Key = "menu" });
            }
        g.ResetClip();
    }

    void DrawPhoto(Graphics g, RectangleF r)
    {
        var area = RectangleF.Inflate(r, -S(18f), -S(18f));
        var img = before ? original : (shown ?? original);
        var p = Current;
        using var f = F(14);
        if (img != null)
        {
            float k = Math.Min(area.Width / img.Width, area.Height / img.Height);
            float w = img.Width * k, h = img.Height * k;
            g.DrawImage(img, area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h);
            if (before) using (var b = new SolidBrush(Red)) g.DrawString("BEFORE", f, b, area.X, area.Y);
            hits.Add(new Hit { R = area, Key = "photo" });

            // histogram, top right, in dots
            var hr = new RectangleF(r.Right - S(150f), r.Y + S(10f), S(136f), S(48f));
            using (var b = new SolidBrush(Color.FromArgb(150, 0, 0, 0))) g.FillRectangle(b, hr);
            using var lb = new SolidBrush(Lit);
            float bw = hr.Width / 32;
            for (int i = 0; i < 32; i++)
            {
                int dots = (int)(Math.Max(hist[i * 2], hist[i * 2 + 1]) * 9);
                for (int d = 0; d < dots; d++) g.FillEllipse(lb, hr.X + i * bw + bw * 0.2f, hr.Bottom - S(3f) - (d + 1) * bw * 0.95f, bw * 0.6f, bw * 0.6f);
            }
        }
        else if (p != null)
        {
            using var b = new SolidBrush(Dim);
            var video = Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant());
            var t = video ? "VIDEO • CLICK TO PLAY" : "LOADING…";
            var sz = g.MeasureString(t, f);
            g.DrawString(t, f, b, area.X + (area.Width - sz.Width) / 2, area.Y + area.Height / 2);
            if (video) hits.Add(new Hit { R = area, Click = () => { try { Process.Start(new ProcessStartInfo(p) { UseShellExecute = true }); } catch { } } });
        }
        if (p != null) using (var tf = T(12)) using (var b = new SolidBrush(Dim)) g.DrawString(Path.GetFileName(p), tf, b, r.X + S(18f), r.Bottom - S(20f));
    }

    void DrawTools(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(PanelC)) g.FillRectangle(b, r);
        float x = r.X + S(16f), w = r.Width - S(32f), y = r.Y + S(12f);

        // the tool groups, 3 across
        float gw = (w - S(12f)) / 3, gh = S(30f);
        for (int i = 0; i < Engine.Groups.Length; i++)
        {
            var name = Engine.Groups[i];
            var gr = new RectangleF(x + (i % 3) * (gw + S(6f)), y + (i / 3) * (gh + S(6f)), gw, gh);
            Tab(g, gr, name, name == group, () => { group = name; listScroll = 0; Invalidate(); }, 11.5f);
        }
        y += 4 * (gh + S(6f)) + S(6f);
        using (var pen = new Pen(LineC, S(1f))) g.DrawLine(pen, x, y, x + w, y);
        y += S(12f);

        var modes = Engine.Modes(group);
        if (modes.Length > 0)
        {
            float mw = (w - S(6f) * (modes.Length - 1)) / modes.Length;
            for (int i = 0; i < modes.Length; i++)
            {
                int k = i; var mr = new RectangleF(x + i * (mw + S(6f)), y, mw, S(28f));
                Tab(g, mr, modes[i], Mode == i, () => { mode[group] = k; Invalidate(); }, 11.5f);
            }
            y += S(40f);
        }

        float keysTop = r.Bottom - S(98f);
        var body = new RectangleF(r.X, y, r.Width, keysTop - y - S(8f));
        g.SetClip(body);
        switch (group)
        {
            case "LUT":
            {
                y = Slider(g, Engine.Params(group, 0)[0], x, y, w);
                var names = new List<string> { "STD" }; names.AddRange(looks.Select(l => l.Name));
                List(g, names, recipe.Look + 1, i => Set(() => recipe.Look = i - 1), x, y, w, body);
                break;
            }
            case "FILTER":
                y = Slider(g, Engine.Params(group, 0)[0], x, y, w);
                List(g, Engine.MistNames, recipe.Mist, i => Set(() => recipe.Mist = i), x, y, w, body);
                break;
            case "FX":
                y = Slider(g, Engine.Params(group, 0)[0], x, y, w);
                List(g, Engine.FxNames, recipe.Fx, i => Set(() => recipe.Fx = i), x, y, w, body);
                break;
            case "CROP":
            {
                float kw = (w - S(12f)) / 3;
                Key(g, new RectangleF(x, y, kw, S(30f)), "⟲ 90°", true, () => Set(() => recipe.Rot = (recipe.Rot + 3) % 4));
                Key(g, new RectangleF(x + kw + S(6f), y, kw, S(30f)), "⟳ 90°", true, () => Set(() => recipe.Rot = (recipe.Rot + 1) % 4));
                Key(g, new RectangleF(x + 2 * (kw + S(6f)), y, kw, S(30f)), "FLIP", true, () => Set(() => recipe.Flip = !recipe.Flip));
                y += S(42f);
                foreach (var p in Engine.Params(group, 0)) y = Slider(g, p, x, y, w);
                List(g, Engine.Ratios.Select(q => q.Item1).ToList(), recipe.Ratio, i => Set(() => recipe.Ratio = i), x, y, w, body, 2);
                break;
            }
            case "PRESETS":
            {
                Key(g, new RectangleF(x, y, w, S(32f)), "+ SAVE THIS LOOK", !recipe.Empty, () =>
                {
                    var r2 = recipe.Save();
                    foreach (var k in new[] { "ANG", "CSIZE", "CX", "CY", "#RATIO", "#ROT", "#FLIP" }) r2.Remove(k);
                    presets.Add(new KeyValuePair<string, Dictionary<string, int>>($"PRESET {presets.Count + 1}", r2)); SavePresets();
                }, true);
                y += S(44f);
                if (presets.Count == 0)
                    using (var tf = T(13)) using (var db = new SolidBrush(Dim))
                        g.DrawString("Saved looks appear here.\nClick to use, right-click to delete.", tf, db, x, y);
                List(g, presets.Select(q => q.Key).ToList(), -1, i => Set(() => ApplyPreset(i)), x, y, w, body, 1, "preset");
                break;
            }
            default:
                foreach (var p in Engine.Params(group, Mode)) y = Slider(g, p, x, y, w);
                break;
        }
        g.ResetClip();

        float kw2 = (w - S(12f)) / 3, ky = keysTop;
        Key(g, new RectangleF(x, ky, kw2, S(34f)), "UNDO", undo.Count > 0, Undo);
        Key(g, new RectangleF(x + kw2 + S(6f), ky, kw2, S(34f)), "REDO", redo.Count > 0, Redo);
        Key(g, new RectangleF(x + 2 * (kw2 + S(6f)), ky, kw2, S(34f)), "RESET", !recipe.Empty, () => Set(() => recipe = new Recipe()));
        Key(g, new RectangleF(x, ky + S(44f), (w - S(6f)) / 2, S(40f)), "SAVE", source != null, () => { if (store.Root.Length == 0) ChooseFolder(); else Export(store.Edits, "SAVED IN EDITS"); }, true);
        Key(g, new RectangleF(x + (w + S(6f)) / 2, ky + S(44f), (w - S(6f)) / 2, S(40f)), "→ IPHONE", source != null, () =>
        {
            if (store.Root.Length == 0) { ChooseFolder(); return; }
            Directory.CreateDirectory(store.Outbox); Export(store.Outbox, "IN OUTBOX • IPHONE › GET FROM PC");
        });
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
        using var f = F(14); using var lit = new SolidBrush(Lit); using var red = new SolidBrush(Red);
        float cw = (w - S(6f) * (cols - 1)) / cols, top = y - listScroll;
        for (int i = 0; i < names.Count; i++)
        {
            var lr = new RectangleF(x + (i % cols) * (cw + S(6f)), top + (i / cols) * S(32f), cw, S(30f));
            if (lr.Bottom < body.Y || lr.Y > body.Bottom) continue;
            bool sel2 = i == on;
            if (sel2) using (var b = new SolidBrush(Color.FromArgb(55, Red))) g.FillRectangle(b, lr);
            g.DrawString((sel2 ? "● " : "  ") + names[i], f, sel2 ? red : lit, lr.X + S(6f), lr.Y + S(7f));
            int k = i; hits.Add(new Hit { R = RectangleF.Intersect(lr, body), Click = () => pick(k), Key = key == null ? "list" : key + ":" + k });
        }
    }

    float Slider(Graphics g, Param p, float x, float y, float w)
    {
        string k = p.Key; int v = recipe[k], def = Recipe.Def(k);
        using (var f = F(13)) using (var b = new SolidBrush(Dim))
        {
            float tx = x;
            if (p.Hue >= 0) { using var cb = new SolidBrush(Chips[p.Hue]); g.FillEllipse(cb, x, y + S(3f), S(10f), S(10f)); tx += S(16f); }
            g.DrawString(p.Name, f, b, tx, y);
        }
        string txt = p.Div > 1
            ? (v > 0 ? "+" : v < 0 ? "−" : "") + Math.Abs(v / (double)p.Div).ToString(p.Div == 20 ? "0.00" : "0.0")
            : (p.Lo < 0 && v > 0 ? "+" : v < 0 ? "−" : "") + Math.Abs(v);
        using (var f = F(14)) using (var b = new SolidBrush(v != def ? Led : Lit)) { var sz = g.MeasureString(txt, f); g.DrawString(txt, f, b, x + w - sz.Width, y - S(1f)); }
        float ty = y + S(27f), step = w / 40, rad = S(2.4f);
        int at = (int)Math.Round((v - p.Lo) / (float)(p.Hi - p.Lo) * 40), mid = (int)Math.Round((def - p.Lo) / (float)(p.Hi - p.Lo) * 40);
        for (int i = 0; i <= 40; i++)
        {
            bool lit = i >= Math.Min(at, mid) && i <= Math.Max(at, mid);
            var c = i == at ? Red : lit ? Lit : LineC;
            float rr = i == at ? rad * 1.8f : (i == mid ? rad * 1.3f : rad);
            using var b = new SolidBrush(c); g.FillEllipse(b, x + i * step - rr, ty - rr, rr * 2, rr * 2);
        }
        hits.Add(new Hit
        {
            R = new RectangleF(x - S(6f), y + S(14f), w + S(12f), S(28f)), Key = k, P = p,
            Drag = px =>
            {
                int nv = (int)Math.Round(p.Lo + Math.Clamp((px - x) / w, 0f, 1f) * (p.Hi - p.Lo));
                if (Math.Abs(nv - def) <= (p.Hi - p.Lo) / 80) nv = def;              // sticks at the default
                if (nv != recipe[k]) { recipe[k] = nv; Render(); Invalidate(); }
            },
        });
        return y + S(48f);
    }

    void Tab(Graphics g, RectangleF r, string t, bool on, Action a, float size = 12)
    {
        using var path = Round(r, r.Height / 2);
        using (var pen = new Pen(on ? Lit : LineC, S(1.2f))) { if (on) using (var b = new SolidBrush(Lit)) g.FillPath(b, path); g.DrawPath(pen, path); }
        using var f = F(size); using var br = new SolidBrush(on ? Color.Black : Lit);
        var sz = g.MeasureString(t, f); g.DrawString(t, f, br, r.X + (r.Width - sz.Width) / 2, r.Y + (r.Height - sz.Height) / 2);
        hits.Add(new Hit { R = r, Click = a });
    }

    void Key(Graphics g, RectangleF r, string t, bool on, Action a, bool red = false)
    {
        using var path = Round(r, r.Height / 2);
        using (var pen = new Pen(on ? (red ? Red : Lit) : LineC, S(1.3f))) { if (on && red) using (var b = new SolidBrush(Red)) g.FillPath(b, path); g.DrawPath(pen, path); }
        using var f = F(14); using var br = new SolidBrush(on ? (red ? Color.Black : Lit) : Dim);
        var sz = g.MeasureString(t, f); g.DrawString(t, f, br, r.X + (r.Width - sz.Width) / 2, r.Y + (r.Height - sz.Height) / 2);
        if (on) hits.Add(new Hit { R = r, Click = () => { a(); Invalidate(); } });
    }

    void DrawBottom(Graphics g, RectangleF r)
    {
        using (var b = new SolidBrush(PanelC)) g.FillRectangle(b, r);
        using (var pen = new Pen(LineC, S(1f))) g.DrawLine(pen, r.X, r.Y, r.Right, r.Y);
        using var f = F(14); using var tf = T(13);
        using var lit = new SolidBrush(Lit); using var dim = new SolidBrush(Dim); using var red = new SolidBrush(Red); using var led = new SolidBrush(Led);
        float x = S(16f), y = r.Y + S(12f);

        var tag = "↓ BACKUP  ";
        g.DrawString(tag, f, store.Root.Length == 0 ? red : lit, x, y);
        float tw = g.MeasureString(tag, f).Width;
        var folder = store.Root.Length == 0 ? "PICK FOLDER" : store.Root;
        if (folder.Length > 48) folder = "…" + folder[^47..];
        g.DrawString(folder, tf, store.Root.Length == 0 ? red : lit, x + tw, y + S(1f));
        float fw = tw + g.MeasureString(folder, tf).Width;
        hits.Add(new Hit { R = new RectangleF(x, r.Y, fw, r.Height), Click = ChooseFolder });
        x += fw + S(28f);

        var imp = "+ IMPORT"; var sz = g.MeasureString(imp, f);
        g.DrawString(imp, f, lit, x, y);
        hits.Add(new Hit { R = new RectangleF(x, r.Y, sz.Width, r.Height), Click = PickFiles });
        x += sz.Width + S(28f);

        var ip = showIP ? "IP " + LinkServer.Address() + "  HIDE" : "IP ••••  SHOW";
        sz = g.MeasureString(ip, f);
        g.DrawString(ip, f, dim, x, y);
        hits.Add(new Hit { R = new RectangleF(x, r.Y, sz.Width, r.Height), Click = ToggleIP });
        x += sz.Width + S(28f);

        var st = status.Length > 80 ? status[..80] + "…" : status;
        var sw = g.MeasureString(st, tf).Width;
        g.DrawString(st, tf, status.StartsWith("●") || status.StartsWith("↓") ? led : lit, Math.Max(x, r.Right - sw - S(16f)), y + S(1f));
    }

    void ToggleIP()
    {
        showIP = !showIP;
        try { var m = Path.Combine(Store.ConfigDir, "showip"); Directory.CreateDirectory(Store.ConfigDir); if (showIP) File.WriteAllText(m, "1"); else File.Delete(m); } catch { }
        Invalidate();
    }

    static GraphicsPath Round(RectangleF r, float rad)
    {
        var p = new GraphicsPath(); float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90); p.CloseFigure();
        return p;
    }

    // MARK: input

    Hit At(Point p) => hits.LastOrDefault(x => x.R.Contains(p));

    protected override void OnMouseDown(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (folderMenu && h?.Key != "menu" && h?.Key != "head") { folderMenu = false; Invalidate(); return; }
        if (h == null) return;
        if (e.Button == MouseButtons.Right)
        {
            if (h.Key != null && h.Key.StartsWith("preset:")) { presets.RemoveAt(int.Parse(h.Key[7..])); SavePresets(); Invalidate(); }
            return;
        }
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
        var h = At(e.Location);
        if (h?.P != null) { var k = h.P.Key; Set(() => recipe[k] = Recipe.Def(k)); }        // double click = back to default
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (h?.P != null)
        {
            var p = h.P; int step = Math.Max(1, (p.Hi - p.Lo) / 100);
            Set(() => recipe[p.Key] = Math.Clamp(recipe[p.Key] + Math.Sign(e.Delta) * step, p.Lo, p.Hi));
            return;
        }
        if (folderMenu || e.X > ClientSize.Width - S(372))
        {
            listScroll = Math.Max(0, listScroll - e.Delta / 2); Invalidate(); return;
        }
        if (e.X < S(232))
        {
            float cell = (S(232f) - S(24f)) / 2 + S(8f);
            int rows = (files.Count + 1) / 2;
            scroll = (int)Math.Clamp(scroll - e.Delta, 0f, Math.Max(0f, rows * cell - (ClientSize.Height - S(140f))));
            Invalidate();
        }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Down) { Open(Math.Min(files.Count - 1, sel + 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Up) { Open(Math.Max(0, sel - 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Space && !before) { before = true; Invalidate(); }
        else if (e.Control && e.KeyCode == Keys.Z) Undo();
        else if (e.Control && e.KeyCode == Keys.Y) Redo();
        else if (e.Control && e.KeyCode == Keys.S && store.Root.Length > 0) Export(store.Edits, "SAVED IN EDITS");
        else if (e.KeyCode == Keys.Escape && folderMenu) { folderMenu = false; Invalidate(); }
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
