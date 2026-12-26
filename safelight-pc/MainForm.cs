using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace Safelight;

/// OSMK • SAFELIGHT for Windows: the iPhone's SAFELIGHT page on a PC. A grey body with one big black screen (the photo, as large as it goes;
/// the dot panel slides in when a tool is chosen), the LED strip below as the menu, the photos on the left, our own title bar.
/// Every part is drawn once into its own picture and only drawn again when it changes, so scrolling and dragging stay smooth.
sealed partial class MainForm : Form
{
    static Color BodyC = Color.FromArgb(94, 94, 94), Lip = Color.FromArgb(150, 150, 150);
    static readonly Color Rim = Color.FromArgb(26, 26, 26);
    static Color Lit = Color.FromArgb(242, 242, 242);
    static readonly Color Dim = Color.FromArgb(150, 150, 150);
    // skins, the same as the camera app: body metal + dot colour
    static readonly string[] BodyNames = { "SILVER", "BLACK", "WHITE", "METAL BLUE", "METAL RED", "METAL GREY", "METAL BLACK", "CAMERA", "CARBON",
        "LEATHER", "LEATHER BROWN", "LEATHER BLACK", "LEATHER NAVY", "LEATHER BURGUNDY", "LEATHER OLIVE", "CARBON MATTE" }, DotNames = { "WHITE", "RED", "BLUE", "YELLOW", "GREEN", "ORANGE" };
    static readonly Color[] DotColors = { Color.FromArgb(245, 245, 245), Color.FromArgb(255, 59, 48), Color.FromArgb(74, 168, 255), Color.FromArgb(255, 209, 59), Color.FromArgb(61, 255, 122), Color.FromArgb(255, 138, 31) };
    static readonly string[] BodyFiles = { null, null, null, "mblue", "mred", "mgrey", "mblack", "camera", "carbon", "leather", "lbrown", "lblack", "lnavy", "lburgundy", "lolive", "cmatte" };
    int bodyIdx, dotIdx;
    // CARBON (gloss): the clear coat's reflection of a gently domed body, white with alpha, stretched over the window
    Bitmap coat, coatSized;
    Bitmap Coat(int w, int h)
    {
        if (BodyFiles[bodyIdx] != "carbon" || w < 2 || h < 2) return null;
        try { coat ??= new Bitmap(Path.Combine(AppContext.BaseDirectory, "Skins", "coat_gloss.png")); } catch { return null; }
        if (coatSized == null || coatSized.Width != w || coatSized.Height != h)
        {
            coatSized?.Dispose(); coatSized = new Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
            using var cg = Graphics.FromImage(coatSized);
            cg.InterpolationMode = InterpolationMode.HighQualityBilinear; cg.DrawImage(coat, 0, 0, w, h);
        }
        return coatSized;
    }
    static readonly Color Red = Color.FromArgb(229, 72, 59), Green = Color.FromArgb(52, 199, 89), Led = Color.FromArgb(255, 186, 80);
    static readonly Color[] Chips = { Color.FromArgb(255, 77, 61), Color.FromArgb(255, 138, 31), Color.FromArgb(255, 209, 59), Color.FromArgb(61, 255, 122),
                                      Color.FromArgb(61, 232, 224), Color.FromArgb(74, 168, 255), Color.FromArgb(168, 122, 255), Color.FromArgb(255, 94, 196) };

    readonly Store store = Store.Load();
    readonly LinkServer link;
    readonly List<Look> looks = new();
    TextureBrush body;
    readonly Timer clock = new() { Interval = 8 };
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint ms);
    readonly System.Diagnostics.Stopwatch frameClock = System.Diagnostics.Stopwatch.StartNew();
    double lastFrame, stepLeft;                                 // animations run on real time, in 8 ms steps

    // photos
    List<string> files = new();
    string view;
    bool folderMenu;
    int sel = -1;
    float stripScroll, stripTarget, menuScroll;
    // the photos on the left: 1 or 2 columns, or away (the screen takes the room). G changes it, so does GALLERY in the title bar
    int stripCols = 1;
    bool stripShown = true;
    string screen = "edit";                                      // edit | library | backup
    float libScroll, libTarget; int libSize = 1, libHover = -1;
    readonly List<(RectangleF r, int i)> libCells = new();
    int LibAt(Point p) { foreach (var (r, i) in libCells) if (r.Contains(p)) return i; return -1; }
    readonly List<string> recent = new();
    // LINK: pairing question, the iPhone as a remote
    TaskCompletionSource<bool> pairWait; string pairDevice = "", pairCode = ""; DateTime pairAt;
    int rev;                                               // counts finished pictures: the phone fetches a new one when it changes
    string remoteKey = ""; DateTime remoteAt, remoteSettle, stateAt; bool stateDirty; string phonePick = "";
    int wholeW, wholeH, cropW, cropH;                      // sizes of the last pictures sent to the phone
    readonly Dictionary<string, Bitmap> thumbs = new();
    readonly Dictionary<string, Bitmap> cells = new();          // thumbs already cut to the cell, round corners
    readonly HashSet<string> thumbAsked = new();
    Engine.Pix source, fast, small;
    Bitmap original, shown;
    bool shownWhole;                                             // `shown` is the uncut picture (CROP)
    float[] hist = new float[64], rgbHist = new float[192];
    double drawU, drawV;
    string info = "";
    Mark.Info markInfo = new();
    // ZOOM, sharp: when zoomed in and still, the edit is drawn again from the full-size photo (as LR shows 1:1)
    Engine.Pix hiSource; string hiPath = ""; Bitmap hiShown; string hiKey = ""; int hiTicket; bool hiLoading;
    readonly Timer hiTimer = new() { Interval = 350 };
    bool gesturing;                                            // fingers on the glass: draw the quick picture
    string HiWant => (Current ?? "") + "|" + recipe.Json + (clipView ? "|clip" : "");
    bool clipView;            // CLIP: blown whites lit red-orange, crushed blacks lit blue (on the screen only)
    void WantHi() { hiTimer.Stop(); if (zoom > 1.25f && !Cropping) hiTimer.Start(); }
    void MakeHi()
    {
        hiTimer.Stop();
        var p = Current;
        if (p == null || zoom <= 1.25f || Cropping || gesturing || source == null) return;
        var key = HiWant;
        if (key == hiKey && hiShown != null) return;
        int ticket = ++hiTicket;
        var r = recipe.Copy(); var list = looks.ToList();
        var mi = markInfo; var have = hiPath == p ? hiSource : null;
        if (have == null) { hiLoading = true; Dirty(L.Photo); }
        Task.Run(() =>
        {
            try
            {
                var src = have;
                if (src == null) using (var b = Engine.Read(p, 8192)) src = Engine.FromBitmap(b);
                Ui(() => { if (Current == p) { hiSource = src; hiPath = p; } });
                if (ticket != hiTicket) return;
                var o = Engine.Run(src, r, list, true, mi);
                if (clipView) Engine.Clip(o);
                var bmp = Engine.ToBitmap(o);
                Ui(() =>
                {
                    hiLoading = false;
                    if (ticket != hiTicket || HiWant != key) { bmp.Dispose(); return; }
                    hiShown?.Dispose(); hiShown = bmp; hiKey = key; Dirty(L.Photo);
                });
            }
            catch { Ui(() => { hiLoading = false; Dirty(L.Photo); }); }
        });
    }

    // the edit
    Recipe recipe = new();
    readonly List<Recipe> undo = new(), redo = new();
    Dictionary<string, Recipe> saved = new();
    List<Recipe> presets = new();
    static Recipe clipboard;
    int presetSel = -1;
    string group = "LIGHTING", page = "tools";
    bool hidden = true;                                          // the panel: away until a tool is chosen
    float panelIn, panelVel;                                     // 0 away … 1 in (slides on a spring: a small bounce)
    float screenIn = 1, screenVel;                               // LIBRARY / BACKUP / EDIT come in with a bounce
    readonly List<(RectangleF r, DateTime at)> pulses = new();   // a ring that pops out of what was pressed
    readonly Dictionary<string, int> mode = new();
    int point = 2, ground;
    int freeSel = 0, freeIdx = -1; PointF freeStart, free0;      // FREE curve: chosen point, the one held, where it was, where the click landed

    /// FREE ↔ 5 POINTS. Going free starts from the line as it is now, so nothing jumps.
    void ToggleFree()
    {
        int md = Mode;
        if (recipe.IsFree(md)) { Step("tap", () => recipe.SetFree(md, Array.Empty<PointF>())); return; }
        var five = Engine.Points.Select(p => (float)recipe[md + "C" + p]).ToArray();
        var pts = Enumerable.Range(0, 5).Select(i => new PointF(i / 4f, Core.Curve(five, i / 4f))).ToList();
        Step("tap", () => { recipe.SetFree(md, pts); foreach (var p in Engine.Points) recipe.V.Remove(md + "C" + p); });
        freeSel = 2;
    }
    // the photo background dims like a light dimmer: it eases to the next shade instead of flashing
    Color groundFrom = Color.Black; double groundAt = -1e9; const double GroundMs = 420;
    Color GroundC
    {
        get
        {
            double t = Math.Clamp((frameClock.Elapsed.TotalMilliseconds - groundAt) / GroundMs, 0, 1);
            t = t * t * (3 - 2 * t);
            var to = Skin.Grounds[ground];
            return Color.FromArgb((int)(groundFrom.R + (to.R - groundFrom.R) * t), (int)(groundFrom.G + (to.G - groundFrom.G) * t), (int)(groundFrom.B + (to.B - groundFrom.B) * t));
        }
    }
    bool groundAnim;
    bool GroundMoving => frameClock.Elapsed.TotalMilliseconds - groundAt < GroundMs + 20;
    bool split, comparing, showIP;
    float zoom = 1; PointF pan;
    float fineAcc, fineLast; int fineNow = 1;                  // FINE slider moves
    int glitch; DateTime glitchAt;
    string note = ""; DateTime noteAt = DateTime.MinValue;
    int renderTicket;
    readonly Dictionary<int, Bitmap> lutThumbs = new();
    string lutFor = "";
    float lutScroll, lutMax;
    // masks
    int maskSel, maskTab; bool maskPick, maskShow = true, maskHold; int maskArm = -1;
    bool lassoOpen, lassoSnap = true; int maskInk;                   // LASSO still taking points · SNAP to edges · colour of the mask dots
    static readonly string[] InkNames = { "BLUE", "RED", "GREEN", "WHITE" };
    static readonly Color[] MaskInks = { Color.FromArgb(41, 120, 255), Color.FromArgb(255, 59, 48), Color.FromArgb(61, 255, 122), Color.FromArgb(245, 245, 245) };
    Bitmap dotsPic; string dotsKey;
    byte[] snapGrey; int snapW, snapH; string snapFor;               // the picture in grey for SNAP
    PointF steady; DateTime sentPaint;                               // BRUSH: steady hand, and how often the photo follows

    // panel
    float panelScroll, panelTarget;
    RectangleF screenRect, panelRect, photoRect, imgRect, barRect, stripRect;
    int imgW, imgH;                                              // size of the picture on screen (before scaling)
    PanelBuild pb;
    readonly List<(RectangleF box, RectangleF img)> halves = new();

    // layers
    enum L { Title, Strip, Screen, Photo, Panel, Bar }
    sealed class Layer { public Bitmap Bmp; public Rectangle R; public bool Dirty = true; public readonly List<Hit> Hits = new(); }
    readonly Dictionary<L, Layer> layers = Enum.GetValues<L>().ToDictionary(k => k, k => new Layer());
    readonly List<Hit> overlay = new();
    List<Hit> hits;                                              // the list being filled while drawing

    enum Kind { Key, Slider, Curve, Wheel, Photo, Crop }
    sealed class Hit
    {
        public RectangleF R; public Action Click, Right; public string Key; public Kind Kind = Kind.Key;
        public Param P; public float Len; public int Zone;
    }
    // what the mouse is doing
    Hit down; Point downAt; MouseButtons button; int axis, v0, a0; float scroll0; bool kept; PointF pan0;
    RectangleF cropStart; bool cl, cr, ct, cb; string knob; double ku, kv; Mask mask0;
    string tapKey = ""; DateTime tapAt = DateTime.MinValue;
    Point hover;

    public MainForm()
    {
        Text = "BEWARE SAFELIGHT";
        FormBorderStyle = FormBorderStyle.Sizable;
        try { Icon = new Icon(Path.Combine(AppContext.BaseDirectory, "osmk.ico")); } catch { }
        BackColor = BodyC;
        DoubleBuffered = true;
        KeyPreview = true;
        MinimumSize = new Size(1000, 640);
        ClientSize = new Size(S(1280), S(800));
        StartPosition = FormStartPosition.CenterScreen;

        try { var sk = File.ReadAllText(Path.Combine(Store.ConfigDir, "skin")).Split(','); bodyIdx = int.Parse(sk[0]); dotIdx = int.Parse(sk[1]); } catch { }
        try { int gv = int.Parse(File.ReadAllText(Path.Combine(Store.ConfigDir, "gallery")).Trim()); stripShown = gv != 0; stripCols = gv == 2 ? 2 : 1; } catch { }
        ApplySkin(bodyIdx, dotIdx, false);

        var lutDir = Path.Combine(AppContext.BaseDirectory, "LUTs");
        if (Directory.Exists(lutDir))
            foreach (var c in Directory.EnumerateFiles(lutDir, "*.cube").OrderBy(x => x))
                try { var l = Look.Load(c); if (l != null) looks.Add(l); } catch { }
        try { saved = JsonSerializer.Deserialize<Dictionary<string, Recipe>>(File.ReadAllText(RecipeFile), Recipe.Opt) ?? new(); } catch { }
        try { presets = JsonSerializer.Deserialize<List<Recipe>>(File.ReadAllText(PresetFile), Recipe.Opt) ?? new(); } catch { }
        try { File.Delete(Path.Combine(Store.ConfigDir, "showip")); } catch { }    // the IP always starts hidden

        link = new LinkServer(store);
        link.Status += s => Ui(() => { Tell(s, null); Dirty(L.Screen, L.Title); });
        link.Progress += () => Ui(() => { if (screen == "backup") Dirty(L.Screen); });
        link.LinkChanged += () => Ui(() => { if (link.Link == null) phonePick = ""; stateDirty = true; Sound.Play(link.Link != null ? "unfold" : "fold"); Invalidate(); });
        link.Remote += m => Ui(() => OnRemote(m));
        link.AskPair = (dev, code) =>
        {
            var tcs = new TaskCompletionSource<bool>();
            Ui(() => { pairWait?.TrySetResult(false); pairWait = tcs; pairDevice = dev; pairCode = code; pairAt = DateTime.Now; Sound.Play("unfold"); try { Activate(); } catch { } Invalidate(); });
            return tcs.Task;
        };
        link.Arrived += p => Ui(() => { recent.Insert(0, p); if (recent.Count > 40) recent.RemoveAt(40); if (view == null) { var keep = Current; files.Insert(0, p); if (keep != null) sel = files.IndexOf(keep); Dirty(L.Strip); } Dirty(L.Title); });
        try { link.Start(); } catch (Exception e) { note = "PORT " + LinkServer.Port + " BUSY • " + e.Message.ToUpperInvariant(); noteAt = DateTime.Now; }

        try { timeBeginPeriod(1); FormClosed += (_, _) => timeEndPeriod(1); } catch { }   // a steady clock: no uneven frames
        clock.Tick += (s, e) => Tick();
        hiTimer.Tick += (s, e) => MakeHi();
        clock.Start();

        files = store.All();
        if (files.Count > 0) Open(0);
        AllowDrop = true;
        DragEnter += (s, e) => e.Effect = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        DragDrop += (s, e) => Import((string[])e.Data.GetData(DataFormats.FileDrop));
        // DYNAMIC intro first (poured paint that runs out to black, then "OSMK • SAFELIGHT"); a click skips it
        introTimer.Tick += (s, e) =>
        {
            if (introAt is DateTime t0 && (DateTime.Now - t0).TotalSeconds < LiquidIntro.Length) { base.Invalidate(); return; }
            EndIntro();
        };
        Shown += (s, e) => { introAt = DateTime.Now; introTimer.Start(); };
        MouseDown += (s, e) => { if (introAt != null) EndIntro(); };
    }

    DateTime? introAt;
    readonly Timer introTimer = new() { Interval = 16 };
    void EndIntro() { if (introAt == null) return; introAt = null; introTimer.Stop(); Invalidate(); Glitch(); }

    string Current => sel >= 0 && sel < files.Count ? files[sel] : null;
    static string RecipeFile => Path.Combine(Store.ConfigDir, "recipes3.json");
    static string PresetFile => Path.Combine(Store.ConfigDir, "presets3.json");
    float U = 1;                                                 // grows with big windows, so a big screen is not all empty
    float S(float x) => x * DeviceDpi / 96f * U;
    int S(int x) => (int)(x * DeviceDpi / 96f * U);
    float P(float logical) => MathF.Max(1, MathF.Round(S(logical)));
    float Q => MathF.Max(2, MathF.Round(S(1.75f)));
    void Ui(Action a) { if (IsHandleCreated) BeginInvoke(a); }
    int Mode => mode.TryGetValue(group, out var m) ? m : 0;
    Skin Sk => Skin.Of(ground);
    // text straight on the photo background: the dot colour on a dark ground, near-black on grey or white (it used to vanish there)
    Color InkOn => ground >= 2 ? Color.FromArgb(8, 8, 8) : Lit;
    Color InkMid => ground >= 2 ? Color.FromArgb(40, 40, 40) : Color.FromArgb(215, 215, 215);
    Color InkDim => ground == 3 ? Color.FromArgb(105, 105, 105) : ground == 2 ? Color.FromArgb(55, 55, 55) : Dim;
    bool Cropping => page == "tools" && group == "CROP" && !hidden;
    bool Masking => page == "tools" && group == "MASK" && !hidden;
    Mask Cur => maskSel >= 0 && maskSel < recipe.Masks.Count ? recipe.Masks[maskSel] : null;

    void Dirty(params L[] ls) { foreach (var l in ls) layers[l].Dirty = true; base.Invalidate(); }
    new void Invalidate() { foreach (var l in layers.Values) l.Dirty = true; base.Invalidate(); }
    void Glitch(string sound = null) { if (sound != null) Sound.Play(sound); glitch = EPix.RunFrames; glitchAt = DateTime.Now; Dirty(L.Panel, L.Bar); }
    void Tell(string s, string sound) { note = s; noteAt = DateTime.Now; if (sound != null) Sound.Play(sound); Dirty(L.Photo); }

    /// Animations: the panel sliding, smooth scrolling, the running letters, messages going away.
    void Tick()
    {
        if (stateDirty && link.Link != null && (DateTime.Now - stateAt).TotalMilliseconds > 45) { stateDirty = false; stateAt = DateTime.Now; SendState(); }
        if (remoteSettle != default && (DateTime.Now - remoteSettle).TotalMilliseconds > 280) { remoteSettle = default; Changed(); }
        if (showIP && (DateTime.Now - ipAt).TotalMinutes >= 2) { showIP = false; Invalidate(); }
        if (qrShow && (DateTime.Now - qrAt).TotalMinutes >= 2) { qrShow = false; Invalidate(); }
        if (pairWait != null && (DateTime.Now - pairAt).TotalSeconds > 90) { pairWait.TrySetResult(false); pairWait = null; Invalidate(); }
        // real time since the last frame: animations move by time, not by how often the timer fired
        double nowMs = frameClock.Elapsed.TotalMilliseconds, dt = Math.Clamp(nowMs - lastFrame, 0, 60);
        lastFrame = nowMs; stepLeft = Math.Min(stepLeft + dt, 80);
        int steps = 0; while (stepLeft >= 8) { stepLeft -= 8; steps++; }
        float glide = 1 - MathF.Pow(0.7f, (float)dt / 15f);   // the old 0.3 per 15 ms, at any frame rate

        if (GroundMoving) { Dirty(L.Screen); groundAnim = true; } else if (groundAnim) { groundAnim = false; Dirty(L.Photo); }
        float target = (page != "tools" || !hidden) ? 1 : 0;
        if (Math.Abs(panelIn - target) > 0.001f || Math.Abs(panelVel) > 0.001f)
        {
            bool was = panelIn > 0.01f;
            for (int i = 0; i < steps; i++) { panelVel = (panelVel + (target - panelIn) * 0.05f) * 0.78f; panelIn += panelVel; }
            if (Math.Abs(panelIn - target) < 0.003f && Math.Abs(panelVel) < 0.003f) { panelIn = target; panelVel = 0; }
            if (!was) Dirty(L.Panel);
            base.Invalidate();
        }
        if (Math.Abs(screenIn - 1) > 0.001f || Math.Abs(screenVel) > 0.001f)
        {
            for (int i = 0; i < steps; i++) { screenVel = (screenVel + (1 - screenIn) * 0.05f) * 0.78f; screenIn += screenVel; }
            if (Math.Abs(screenIn - 1) < 0.003f && Math.Abs(screenVel) < 0.003f) { screenIn = 1; screenVel = 0; }
            base.Invalidate();
        }
        if (pulses.Count > 0) { pulses.RemoveAll(p => (DateTime.Now - p.at).TotalMilliseconds > 260); base.Invalidate(); }
        if (Math.Abs(stripScroll - stripTarget) > 0.3f) { stripScroll += (stripTarget - stripScroll) * glide; Dirty(L.Strip); }
        else if (stripScroll != stripTarget) { stripScroll = stripTarget; Dirty(L.Strip); }
        if (Math.Abs(libScroll - libTarget) > 0.3f) { libScroll += (libTarget - libScroll) * glide; Dirty(L.Screen); }
        else if (libScroll != libTarget) { libScroll = libTarget; Dirty(L.Screen); }
        if (Math.Abs(panelScroll - panelTarget) > 0.3f) { panelScroll += (panelTarget - panelScroll) * glide; Dirty(L.Panel); }
        else if (panelScroll != panelTarget) { panelScroll = panelTarget; Dirty(L.Panel); }
        if (glitch > 0)
        {
            int left = EPix.RunFrames - (int)((DateTime.Now - glitchAt).TotalMilliseconds / 42);
            if (left != glitch) { glitch = Math.Max(0, left); Dirty(L.Panel, L.Bar); }
        }
        if (note.Length > 0 && (DateTime.Now - noteAt).TotalSeconds > 3) { note = ""; Dirty(L.Photo); }
        // a halo on its way: the parts it is drawn in, again; the photo change
        if (haloLive.Count > 0) { var ls = new List<L>(haloLive); haloLive.Clear(); foreach (var l in ls) Dirty(l); }
        if (pour != null) { PourTick(); base.Invalidate(); }
    }

    // MARK: our own title bar (like LINE): still moves, snaps and resizes

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
    [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref Margins m);
    [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int index, uint dpi);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
    [StructLayout(LayoutKind.Sequential)] struct Margins { public int L, R, T, B; }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int L, T, R, B; }

    /// A normal Windows window (snaps, maximizes on any screen, Win+arrows, shadow) whose title bar and frame we draw ourselves:
    /// WM_NCCALCSIZE gives the whole window to us; when maximized the frame Windows hangs off the screen is taken back.
    // MARK: two fingers on the screen (Legion Go): pinch to zoom where the fingers are, move both to pan
    [StructLayout(LayoutKind.Sequential)] struct GestureInfo { public uint cbSize, dwFlags, dwID; public IntPtr hwndTarget; public short x, y; public uint dwInstanceID, dwSequenceID; public ulong ullArguments; public uint cbExtraArgs; }
    [StructLayout(LayoutKind.Sequential)] struct GestureConfig { public uint dwID, dwWant, dwBlock; }
    [DllImport("user32.dll")] static extern bool GetGestureInfo(IntPtr h, ref GestureInfo gi);
    [DllImport("user32.dll")] static extern bool CloseGestureInfoHandle(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetGestureConfig(IntPtr hwnd, uint reserved, uint n, [In] GestureConfig[] cfg, uint size);
    float pinchDist, pinchZoom; Point pinchAt;

    bool Gesture(ref Message m)
    {
        var gi = new GestureInfo { cbSize = (uint)Marshal.SizeOf<GestureInfo>() };
        if (!GetGestureInfo(m.LParam, ref gi)) return false;
        if (gi.dwID != 3) return false;                                       // only GID_ZOOM; everything else as before
        var at = PointToClient(new Point(gi.x, gi.y));
        float dist = (float)(gi.ullArguments & 0xFFFFFFFF);
        bool begin = (gi.dwFlags & 1) != 0, end = (gi.dwFlags & 4) != 0;
        if (screen != "edit" || Cropping || imgRect.Width <= 0 || !photoRect.Contains(at)) { CloseGestureInfoHandle(m.LParam); return true; }
        if (begin || pinchDist <= 0) { pinchDist = Math.Max(1, dist); pinchZoom = zoom; pinchAt = at; gesturing = true; hiTimer.Stop(); }
        else
        {
            // pan with the middle of the fingers, then zoom around it
            if (zoom > 1.01f) pan = new PointF(pan.X + at.X - pinchAt.X, pan.Y + at.Y - pinchAt.Y);
            pinchAt = at;
            ZoomAt(at, Math.Clamp(pinchZoom * dist / pinchDist, 1, 8));
        }
        if (end) { gesturing = false; pinchDist = 0; if (zoom < 1.03f) { zoom = 1; pan = PointF.Empty; } WantHi(); }
        Dirty(L.Photo);
        CloseGestureInfoHandle(m.LParam);
        return true;
    }

    /// Zoom so the point under `at` stays under it.
    void ZoomAt(Point at, float nz)
    {
        if (nz < 1.03f) nz = 1;
        float k = nz / zoom;
        var box = photoRect; var pic = imgRect;
        float cx = pic.X + pic.Width / 2, cy = pic.Y + pic.Height / 2, bx = box.X + box.Width / 2, by = box.Y + box.Height / 2;
        float ncx = at.X + (cx - at.X) * k, ncy = at.Y + (cy - at.Y) * k;
        zoom = nz;
        pan = nz == 1 ? PointF.Empty : new PointF(ncx - bx, ncy - by);
        imgRect = new RectangleF(ncx - pic.Width * k / 2, ncy - pic.Height * k / 2, pic.Width * k, pic.Height * k);
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        try { SetGestureConfig(Handle, 0, 1, new[] { new GestureConfig { dwID = 3, dwWant = 1, dwBlock = 0 } }, (uint)Marshal.SizeOf<GestureConfig>()); } catch { }
        try { int round = 2; DwmSetWindowAttribute(Handle, 33, ref round, 4); } catch { }
        // dark everywhere Windows might still draw something of its own (no white edge after maximize → restore)
        try { int on = 1; DwmSetWindowAttribute(Handle, 20, ref on, 4); } catch { }
        try { int black = 0x00000000; DwmSetWindowAttribute(Handle, 35, ref black, 4); } catch { }
        try { int rim = 0x00303030; DwmSetWindowAttribute(Handle, 34, ref rim, 4); } catch { }
        try { var mg = new Margins { T = 1 }; DwmExtendFrameIntoClientArea(Handle, ref mg); } catch { }
        SetWindowPos(Handle, IntPtr.Zero, 0, 0, 0, 0, 0x0027);
    }

    float TitleH => S(40f);

    int Frame()
    {
        try { uint d = (uint)DeviceDpi; return GetSystemMetricsForDpi(32, d) + GetSystemMetricsForDpi(92, d); }
        catch { return 8; }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0119)                                             // WM_GESTURE
        {
            try { if (Gesture(ref m)) { m.Result = IntPtr.Zero; return; } } catch { }
        }
        switch (m.Msg)
        {
            case 0x83 when m.WParam == IntPtr.Zero:                       // WM_NCCALCSIZE (no rect list): all client too
                m.Result = IntPtr.Zero;
                return;
            case 0x83 when m.WParam != IntPtr.Zero:                       // WM_NCCALCSIZE
                if (WindowState == FormWindowState.Maximized)
                {
                    var r = Marshal.PtrToStructure<Rect>(m.LParam);
                    int f = Frame();
                    r.L += f; r.T += f; r.R -= f; r.B -= f;
                    Marshal.StructureToPtr(r, m.LParam, false);
                }
                m.Result = IntPtr.Zero;
                return;
            case 0x86:                                                   // WM_NCACTIVATE
                m.Result = (IntPtr)1;
                return;
            case 0x84:                                                   // WM_NCHITTEST
            {
                var p = PointToClient(new Point(unchecked((short)(long)m.LParam), unchecked((short)((long)m.LParam >> 16))));
                if (WindowState != FormWindowState.Maximized)
                {
                    int b = S(6), W = ClientSize.Width, H = ClientSize.Height;
                    bool l = p.X < b, r = p.X >= W - b, t = p.Y < b, bo = p.Y >= H - b;
                    int hit = t && l ? 13 : t && r ? 14 : bo && l ? 16 : bo && r ? 17 : l ? 10 : r ? 11 : t ? 12 : bo ? 15 : 0;
                    if (hit != 0) { m.Result = (IntPtr)hit; return; }
                }
                if (p.Y >= 0 && p.Y < TitleH && !layers[L.Title].Hits.Any(h => h.R.Contains(p))) { m.Result = (IntPtr)2; return; }
                m.Result = (IntPtr)1;
                return;
            }
        }
        base.WndProc(ref m);
    }

    void Maximize() => WindowState = WindowState == FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized;

    FormWindowState lastState = FormWindowState.Normal;
    protected override void OnSizeChanged(EventArgs e)
    {
        base.OnSizeChanged(e);
        if (WindowState != lastState)
        {
            lastState = WindowState;
            if (IsHandleCreated) BeginInvoke(new Action(() => { SetWindowPos(Handle, IntPtr.Zero, 0, 0, 0, 0, 0x0027); Invalidate(); }));
        }
    }

    protected override void OnPaintBackground(PaintEventArgs e) => e.Graphics.Clear(Color.Black);

    protected override void OnDpiChanged(DpiChangedEventArgs e)
    {
        base.OnDpiChanged(e);
        cells.Clear(); barGrid?.Dispose(); barGrid = null;
        Invalidate();
    }

    // MARK: photos

    void Open(int i)
    {
        if (i < 0 || i >= files.Count) return;
        if (i != sel) Sound.Play("page");
        // POUR: the change starts from the photo on the screen now (before it is let go below)
        if (i != sel && sel >= 0) StartPour(shown ?? original);
        sel = i;
        var p = files[i];
        recipe = saved.TryGetValue(p, out var v) ? v.Copy() : new Recipe();
        undo.Clear(); redo.Clear();
        source = null; fast = null; small = null; original?.Dispose(); original = null; shown?.Dispose(); shown = null;
        hiShown?.Dispose(); hiShown = null; hiKey = ""; hiSource = null; hiPath = ""; hiTicket++; hiLoading = false;
        zoom = 1; pan = PointF.Empty; page = "tools"; maskSel = 0; maskPick = recipe.Masks.Count == 0; maskArm = -1;
        foreach (var t in lutThumbs.Values) t.Dispose();
        lutThumbs.Clear(); lutFor = "";
        info = Path.GetFileName(p).ToUpperInvariant();
        stateDirty = true;
        Dirty(L.Strip, L.Title, L.Photo, L.Panel, L.Bar, L.Screen);
        if (Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant())) return;
        int ticket = ++renderTicket;
        Task.Run(() =>
        {
            Bitmap b = null; string size = "";
            try { b = Engine.Read(p, 1800); size = Engine.Size(p); } catch (Exception e) { Ui(() => Tell("CAN'T OPEN • " + e.Message.ToUpperInvariant(), "no")); }
            Engine.Pix px = null, fx = null, sm = null;
            if (b != null) { px = Engine.FromBitmap(b); fx = Engine.Shrink(px, 900); sm = Engine.Shrink(px, 220); }
            var mi = Mark.Read(p, "");
            Ui(() =>
            {
                if (ticket != renderTicket) { b?.Dispose(); return; }
                original = b; source = px; fast = fx; small = sm; markInfo = mi;
                if (size.Length > 0) info = Path.GetFileName(p).ToUpperInvariant() + " • " + size;
                Dirty(L.Title, L.Screen);
                Render();
            });
        });
    }

    /// The picture with the edit. `quick`: the small copy (while something is being dragged).
    void Render(bool quick = false)
    {
        if (source == null) { Dirty(L.Photo); return; }
        int ticket = ++renderTicket;
        var r = recipe.Copy(); var src = quick && fast != null ? fast : source;
        bool whole = Cropping;
        var mi = markInfo; mi.Look = r.Look >= 0 && r.Look < looks.Count ? looks[r.Look].Name : "STD";
        Task.Run(() =>
        {
            Engine.Pix o;
            try { o = Engine.Run(src, r, looks, !whole, mi); }
            catch (Exception e) { Ui(() => Tell("EDIT ERROR • " + e.Message.ToUpperInvariant(), "no")); return; }
            var h = Engine.Histogram(o); var hr = Engine.HistogramRGB(o);
            if (clipView) Engine.Clip(o);
            var bmp = Engine.ToBitmap(o);
            Ui(() =>
            {
                if (ticket != renderTicket) { bmp.Dispose(); return; }
                shown?.Dispose(); shown = bmp; shownWhole = whole; hist = h; rgbHist = hr; rev++; stateDirty = true;   // quick renders too: the phone follows the finger
                Dirty(L.Photo, L.Panel);
                if (!quick) WantHi();
            });
        });
        if (group == "TONE FX" && !quick) LutThumbs();
    }

    void LutThumbs()
    {
        if (small == null) return;
        var r = recipe.Copy(); r.Look = -1; r.Mark = 0;
        var key = Current + r.Json;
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
                Ui(() => { if (lutFor != key) { b.Dispose(); return; } if (lutThumbs.TryGetValue(k, out var old)) old.Dispose(); lutThumbs[k] = b; Dirty(L.Panel); });
            }
        });
    }

    void Changed(bool quick = false) { if (!quick) Remember(); Render(quick); Dirty(L.Panel, L.Bar, L.Screen); stateDirty = true; }
    void Push() { undo.Add(recipe.Copy()); if (undo.Count > 100) undo.RemoveAt(0); redo.Clear(); Dirty(L.Screen); }
    void Step(string sound, Action a) { Push(); a(); if (sound != null) Sound.Play(sound); Changed(); }

    void Remember()
    {
        var p = Current; if (p == null) return;
        if (recipe.Empty) saved.Remove(p); else saved[p] = recipe.Copy();
        try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(RecipeFile, JsonSerializer.Serialize(saved, Recipe.Opt)); } catch { }
        Dirty(L.Strip);
    }

    void Undo() { if (undo.Count == 0) return; redo.Add(recipe.Copy()); recipe = undo[^1]; undo.RemoveAt(undo.Count - 1); Sound.Play("undo"); Changed(); }
    void Redo() { if (redo.Count == 0) return; undo.Add(recipe.Copy()); recipe = redo[^1]; redo.RemoveAt(redo.Count - 1); Sound.Play("redo"); Changed(); }

    void Export(string dir, string what)
    {
        var p = Current; if (p == null || source == null) return;
        if (store.Root.Length == 0) { ChooseFolder(); if (store.Root.Length == 0) return; }
        var r = recipe.Copy();
        var mi = markInfo; mi.Look = r.Look >= 0 && r.Look < looks.Count ? looks[r.Look].Name : "STD";
        page = "tools";
        Tell("SAVING…", "ask");
        Task.Run(() =>
        {
            try
            {
                Engine.Pix full;
                using (var b = Engine.Read(p)) full = Engine.FromBitmap(b);
                using var o = Engine.ToBitmap(Engine.Run(full, r, looks, true, mi));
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
        var r0 = recipe.Copy(); r0.Look = -1; r0.Mark = 0;
        foreach (var k in new[] { "EXP", "HIGHLIGHT", "SHADOW", "WHITES", "BLACKS", "CONTRAST", "VIBRANCE" }) r0[k] = Recipe.Def(k);
        var p = Engine.Run(small, r0, looks);
        var y = new List<double>();
        for (int i = 0; i < p.D.Length; i += 4) y.Add((p.D[i + 2] * 0.2126 + p.D[i + 1] * 0.7152 + p.D[i] * 0.0722) / 255);
        y.Sort();
        double Pq(double q) => y[(int)(q * (y.Count - 1))];
        double mid = Math.Max(0.02, Pq(0.5)), lo = Pq(0.02), hi = Pq(0.98);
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
            void Clear(IEnumerable<string> ks) { foreach (var k in ks.ToList()) recipe.V.Remove(k); }
            switch (group)
            {
                case "CURVE": for (int m = 0; m < 4; m++) { int mm = m; Clear(Engine.Points.Select(p => mm + "C" + p)); recipe.SetFree(m, Array.Empty<PointF>()); } break;
                case "COLOR": Clear(new[] { "TEMP", "TINT", "VIBRANCE", "SATURATION" }); for (int m = 0; m < 3; m++) { int mm = m; Clear(Engine.Hues.Select(h => mm + "X" + h)); } break;
                case "GRADING": for (int z = 0; z < 10; z++) Clear(new[] { z + "GH", z + "GS", z + "GL" }); Clear(new[] { "BLEND", "BALANCE" }); break;
                case "MASK": recipe.Masks.Clear(); maskSel = 0; maskPick = true; break;
                case "TONE FX": recipe.Look = -1; recipe.Mist = 0; Clear(new[] { "LOOKA", "FILA" }); break;
                case "STYLE": recipe.Fx = 0; Clear(new[] { "FXA" }); break;
                case "CROP": recipe.SquareUp(); recipe.Rot = 0; recipe.Flip = false; Clear(new[] { "ANG" }); break;
                case "WATERMARK": recipe.Mark = 0; Clear(new[] { "MKS" }); break;
                case "SAVE": recipe = new Recipe(); break;
                default: Clear(Engine.Params(group, 0).Select(p => p.Key)); break;
            }
        });
    }

    void SavePresets() { try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(PresetFile, JsonSerializer.Serialize(presets, Recipe.Opt)); } catch { } }

    void AddPreset()
    {
        presets.Add(recipe.Style());
        if (presets.Count > 12) presets.RemoveAt(0);
        presetSel = presets.Count - 1; SavePresets();
        page = "tools";
        Tell($"SAVED AS MY {presets.Count}", "keep");
        Dirty(L.Panel);
    }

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
        view = dir; folderMenu = false; stripScroll = stripTarget = 0;
        files = store.All(dir); sel = -1;
        source = null; original?.Dispose(); original = null; shown?.Dispose(); shown = null;
        Sound.Play("fold");
        if (files.Count > 0) Open(0); else Invalidate();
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

    /// Keeps the small pictures in memory to a few thousand: the oldest go (they come back from the disk cache at once).
    readonly Queue<string> thumbOrder = new();
    void Trim()
    {
        if (thumbs.Count <= 1500) return;
        while (thumbs.Count > 1200 && thumbOrder.Count > 0)
        {
            var old = thumbOrder.Dequeue();
            if (old == Current || recent.Contains(old)) continue;
            if (thumbs.Remove(old, out var b)) b.Dispose();
            thumbAsked.Remove(old);
            foreach (var k in cells.Keys.Where(k => k.StartsWith(old + "|")).ToList()) { cells[k].Dispose(); cells.Remove(k); }
        }
    }

    /// The thumbnail already cut to the cell with round corners: drawing it is a plain copy, so the list scrolls smoothly.
    Bitmap Cell(string p, int w, int h)
    {
        var key = p + "|" + w + "x" + h;
        if (cells.TryGetValue(key, out var c)) return c;
        if (!thumbs.TryGetValue(p, out var t))
        {
            if (thumbAsked.Add(p) && !Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant()))
                Thumbs.Ask(p, b => Ui(() => { if (b != null) { thumbs[p] = b; thumbOrder.Enqueue(p); Trim(); Dirty(L.Strip); if (screen != "edit") Dirty(L.Screen); } }),
                           () => Ui(() => thumbAsked.Remove(p)));
            return null;
        }
        c = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(c))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias; g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            using var path = Round(new RectangleF(0, 0, w, h), S(10f));
            using (var tb = new TextureBrush(t))
            {
                float k = Math.Max(w / (float)t.Width, h / (float)t.Height);
                tb.TranslateTransform((w - t.Width * k) / 2, (h - t.Height * k) / 2); tb.ScaleTransform(k, k);
                g.FillPath(tb, path);
            }
        }
        cells[key] = c;
        return c;
    }

    /// The IP is private: showing it asks first (with a warning), and it hides again by itself after 2 minutes.
    bool ipAsk, qrShow; DateTime ipAt, qrAt;
    void ToggleIP()
    {
        if (showIP) { showIP = false; Sound.Play("fold"); }
        else { ipAsk = true; Sound.Play("unfold"); }
        Invalidate();
    }

    /// The QR in the middle of the screen, big, on a dark veil; what not to do with it underneath. Click anywhere = close.
    void DrawQrPop(Graphics g, float W, float H)
    {
        overlay.Add(new Hit { R = new RectangleF(0, 0, W, H), Key = "qrpop", Click = () => { qrShow = false; Sound.Play("fold"); Invalidate(); } });
        using (var dim = new SolidBrush(Color.FromArgb(225, 0, 0, 0))) g.FillRectangle(dim, 0, 0, W, H);
        var qr = Qr.Make("osmk:" + LinkServer.Address() + ":" + LinkServer.Port + ":" + Environment.MachineName);
        float box = MathF.Floor(Math.Min(W, H) * 0.42f), qx = (W - box) / 2, qy = H * 0.5f - box * 0.62f;
        if (qr != null)
        {
            int qn = qr.GetLength(0); float cell = MathF.Floor(box / (qn + 8));
            float side = cell * (qn + 8); qx = MathF.Round((W - side) / 2); box = side;
            using (var wb = new SolidBrush(Color.White)) g.FillRectangle(wb, qx, qy, side, side);
            using var kb = new SolidBrush(Color.Black);
            for (int r = 0; r < qn; r++) for (int c = 0; c < qn; c++) if (qr[r, c]) g.FillRectangle(kb, qx + (c + 4) * cell, qy + (r + 4) * cell, cell, cell);
        }
        float y = qy + box + S(26f), lp = P(1.35f);
        void Line(string t, Color c, float p) { Dots.Draw(g, t, (W - Dots.Width(t, p)) / 2, y, p, c); y += Dots.Height(p) + S(12f); }
        Line("SCAN WITH OSUMIKA ON YOUR OWN IPHONE", Lit, P(1.6f));
        y += S(6f);
        Line("THIS CODE HOLDS YOUR PC'S PRIVATE IP ADDRESS.", Led, lp);
        Line("DON'T SHOW IT, SCREENSHOT IT, STREAM IT OR SEND IT TO ANYONE.", Color.FromArgb(220, 220, 220), lp);
        Line("IT CLOSES BY ITSELF AFTER 2 MINUTES • CLICK ANYWHERE TO CLOSE", Dim, P(1.15f));
    }

    void DrawIpAsk(Graphics g, float W, float H)
    {
        overlay.Add(new Hit { R = new RectangleF(0, 0, W, H), Key = "pairblock" });
        using (var dim = new SolidBrush(Color.FromArgb(190, 0, 0, 0))) g.FillRectangle(dim, 0, 0, W, H);
        float cw = S(560f), ch = S(300f);
        var r = new RectangleF((W - cw) / 2, (H - ch) / 2, cw, ch);
        using (var p = Round(r, S(18f))) { using (var b = new SolidBrush(Color.FromArgb(12, 12, 12))) g.FillPath(b, p); using var pen = new Pen(Led, S(1.2f)); g.DrawPath(pen, p); }
        float y = r.Y + S(26f), x = r.X + S(28f), lp = P(1.25f);
        Dots.Draw(g, "SHOW THE IP ADDRESS?", x, y, P(1.6f), Led); y += S(40f);
        foreach (var line in new[]
        {
            "YOUR IP ADDRESS IS PRIVATE. IT SAYS WHERE THIS PC IS",
            "ON YOUR NETWORK.",
            "DON'T SHOW IT, SCREENSHOT IT, STREAM IT OR SEND IT",
            "TO ANYONE. USE IT ONLY TO LINK YOUR OWN IPHONE.",
            "IT HIDES AGAIN BY ITSELF AFTER 2 MINUTES.",
        }) { Dots.Draw(g, line, x, y, lp, Color.FromArgb(220, 220, 220)); y += S(24f); }
        void Key(string t, float kx, bool yes)
        {
            var kr = new RectangleF(kx, r.Bottom - S(54f), S(150f), S(34f));
            using (var p = Round(kr, kr.Height / 2))
            {
                using (var b = new SolidBrush(yes ? Led : Color.FromArgb(10, 10, 10))) g.FillPath(b, p);
                using var pen = new Pen(yes ? Led : Color.FromArgb(90, 90, 90), S(1.2f)); g.DrawPath(pen, p);
            }
            Dots.Center(g, t, kr, P(1.4f), yes ? Color.Black : Lit);
            overlay.Add(new Hit { R = kr, Click = () => { ipAsk = false; if (yes) { showIP = true; ipAt = DateTime.Now; } Sound.Play(yes ? "save" : "fold"); Invalidate(); } });
        }
        Key("I UNDERSTAND", r.X + cw / 2 - S(160f), true);
        Key("CANCEL", r.X + cw / 2 + S(10f), false);
    }

    void OpenGroup(string g)
    {
        bool wasCrop = Cropping;
        if (screen != "edit" && page == "tools" && g == group) { screen = "edit"; hidden = false; Glitch("unfold"); }
        else if (page == "tools" && g == group) { hidden = !hidden; if (hidden) Sound.Play("fold"); else Glitch("unfold"); }
        else
        {
            screen = "edit";
            group = g; hidden = false; page = "tools"; panelScroll = panelTarget = 0; lutScroll = 0;
            Glitch("menu" + Math.Min(13, Array.IndexOf(Engine.Groups, g)));
            if (g == "TONE FX") LutThumbs();
            if (g == "MASK") { maskPick = recipe.Masks.Count == 0; maskArm = -1; maskSel = Math.Clamp(maskSel, 0, Math.Max(0, recipe.Masks.Count - 1)); }
        }
        if (Cropping != wasCrop) { zoom = 1; pan = PointF.Empty; Render(); }
        Invalidate();
    }

    // MARK: drawing helpers

    void ScreenBox(Graphics g, RectangleF r, float rad, Color fill, float lip = 2f)
    {
        using (var p = Round(new RectangleF(r.X - S(2f), r.Y - S(2f) + S(lip), r.Width + S(4f), r.Height + S(4f)), rad + S(2f))) using (var b = new SolidBrush(Lip)) g.FillPath(b, p);
        using (var p = Round(RectangleF.Inflate(r, S(2f), S(2f)), rad + S(2f))) using (var b = new SolidBrush(Rim)) g.FillPath(b, p);
        using (var p = Round(r, rad)) using (var b = new SolidBrush(fill)) g.FillPath(b, p);
    }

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

    static Graphics Prep(Graphics g)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.InterpolationMode = InterpolationMode.HighQualityBilinear;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        return g;
    }

    // MARK: layout + layers

    void Arrange(float W, float H)
    {
        float u = Math.Clamp(H * 96f / DeviceDpi / 860f, 1f, 1.6f);
        if (Math.Abs(u - U) > 0.01f) { U = u; cells.Clear(); barGrid?.Dispose(); barGrid = null; foreach (var l in layers.Values) l.Dirty = true; }
        float m = S(14f), stripW = stripCols == 2 ? S(290f) : S(150f), barH = S(42f), top = TitleH + S(12f);
        stripRect = stripShown ? new RectangleF(m, top, stripW, H - top - m) : RectangleF.Empty;
        float x0 = stripShown ? stripRect.Right + S(18f) : m;
        barRect = new RectangleF(x0, H - m - barH, W - m - x0, barH);
        screenRect = new RectangleF(x0, top, W - m - x0, barRect.Y - S(12f) - top);
        var s = screenRect;
        bool wide = group is "CURVE" or "GRADING" && page == "tools";
        float pw = wide ? Math.Min(S(520f), s.Width * 0.46f) : S(340f);
        float slide = (1 - panelIn) * (pw + S(40f));
        panelRect = new RectangleF(s.Right - S(20f) - pw + slide, s.Y + S(14f), pw, s.Height - S(22f));
        // the photo takes its new size at once (one redraw); only the panel slides over it
        float settled = (page != "tools" || !hidden) ? 1 : 0;
        float right = s.Right - S(12f) - (pw + S(32f)) * settled;
        photoRect = new RectangleF(s.X + S(76f), s.Y + S(7f), right - s.X - S(76f), s.Height - S(14f));
    }

    Layer Layered(L which, RectangleF rf, Action<Graphics> draw, bool clear)
    {
        var l = layers[which];
        var r = Rectangle.Round(rf);
        if (r.Width < 1 || r.Height < 1) return l;
        if (l.Bmp != null && l.R.Size == r.Size && l.R.Location != r.Location)
        {
            // only moved (the panel sliding): keep the picture, move its buttons with it
            float dx = r.X - l.R.X, dy = r.Y - l.R.Y;
            foreach (var h in l.Hits) h.R = new RectangleF(h.R.X + dx, h.R.Y + dy, h.R.Width, h.R.Height);
            l.R = r;
        }
        if (l.R != r || l.Bmp == null) { l.Bmp?.Dispose(); l.Bmp = new Bitmap(r.Width, r.Height, PixelFormat.Format32bppPArgb); l.R = r; l.Dirty = true; }
        if (!l.Dirty) return l;
        l.Hits.Clear(); hits = l.Hits;
        using (var g = Prep(Graphics.FromImage(l.Bmp)))
        {
            if (clear) g.Clear(Color.Transparent);
            g.TranslateTransform(-r.X, -r.Y);
            draw(g);
        }
        l.Dirty = false;
        return l;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.CompositingMode = CompositingMode.SourceOver;
        float W = ClientSize.Width, H = ClientSize.Height;
        if (introAt is DateTime ia)
        {
            LiquidIntro.Draw(g, W, H, (DateTime.Now - ia).TotalSeconds, MathF.Max(6, MathF.Round(S(8f))), Skin.Dot, Color.FromArgb(255, 46, 46));
            return;
        }
        Arrange(W, H);
        g.FillRectangle(body, 0, 0, W, H);
        if (Coat((int)W, (int)H) is Bitmap cb) g.DrawImageUnscaled(cb, 0, 0);

        var lt = Layered(L.Title, new RectangleF(0, 0, W, TitleH), DrawTitle, false);
        var ls = stripShown ? Layered(L.Strip, RectangleF.Inflate(stripRect, S(4f), S(4f)), gg => DrawStrip(gg, stripRect), true) : null;
        if (!stripShown) layers[L.Strip].Hits.Clear();
        var lsc = Layered(L.Screen, RectangleF.Inflate(screenRect, S(4f), S(4f)), gg => DrawScreen(gg, screenRect), true);
        bool editing = screen == "edit";
        var lp = editing ? Layered(L.Photo, photoRect, gg => DrawPhoto(gg, photoRect), true) : null;
        Layer lpa = null;
        if (editing && panelIn > 0.01f) lpa = Layered(L.Panel, RectangleF.Inflate(panelRect, S(6f), 0), gg => DrawPanel(gg, panelRect), true);
        var lb = Layered(L.Bar, RectangleF.Inflate(barRect, S(2f), S(3f)), gg => DrawBar(gg, barRect), true);

        int lift = (int)Math.Round((1 - screenIn) * S(38f));     // the screen drops in and settles
        foreach (var l in new[] { lt, ls, lb }) if (l?.Bmp != null) g.DrawImageUnscaled(l.Bmp, l.R.X, l.R.Y);
        if (lsc.Bmp != null) g.DrawImageUnscaled(lsc.Bmp, lsc.R.X, lsc.R.Y + lift);
        var st = g.Save();
        using (var clip = Round(screenRect, S(24f))) g.SetClip(clip);
        if (lp?.Bmp != null) g.DrawImageUnscaled(lp.Bmp, lp.R.X, lp.R.Y);
        if (editing && pour?.Frame != null) g.DrawImageUnscaled(pour.Frame, (int)photoRect.X, (int)photoRect.Y);
        if (lpa?.Bmp != null) g.DrawImageUnscaled(lpa.Bmp, lpa.R.X, lpa.R.Y);
        g.Restore(st);
        overlay.Clear(); hits = overlay;
        Prep(g);
        foreach (var (pr, at) in pulses)
        {
            float t = (float)Math.Min(1, (DateTime.Now - at).TotalMilliseconds / 260);
            float ease = 1 - (1 - t) * (1 - t);
            var rr = RectangleF.Inflate(pr, S(2f) + ease * S(10f), S(2f) + ease * S(10f));
            using var pen = new Pen(Color.FromArgb((int)((1 - t) * 150), 255, 255, 255), S(1.6f));
            using var path = Round(rr, Math.Min(rr.Width, rr.Height) / 2);
            g.DrawPath(pen, path);
        }
        if (folderMenu) DrawMenu(g);
        if (pairWait != null) DrawPair(g, W, H);
        else if (ipAsk) DrawIpAsk(g, W, H);
        else if (qrShow) DrawQrPop(g, W, H);
    }

    // MARK: title bar

    void DrawTitle(Graphics g)
    {
        var r = new RectangleF(0, 0, ClientSize.Width, TitleH);
        using (var b = new SolidBrush(Color.FromArgb(14, 14, 14))) g.FillRectangle(b, r);
        float p = P(1.6f), y = r.Y + (r.Height - Dots.Height(p)) / 2, x = S(18f), cy = r.Y + r.Height / 2;
        Dots.Draw(g, "BEWARE", x, y, p, Lit); x += Dots.Width("BEWARE", p) + S(12f);
        using (var b = new SolidBrush(Red)) g.FillEllipse(b, x, cy - S(3.5f), S(7f), S(7f));
        x += S(19f);
        Dots.Draw(g, "SAFELIGHT", x, y, p, Dim); x += Dots.Width("SAFELIGHT ", p);
        Dots.Draw(g, "フォトエディットシステム", x, y, p, Lit); x += Dots.Width("フォトエディットシステム", p) + S(28f);

        float kw = S(46f), right = r.Right;
        var keys = new (string[], Action, bool)[] { (EIcon.Close, Close, true), (WindowState == FormWindowState.Maximized ? EIcon.Restore : EIcon.Max, Maximize, false), (EIcon.Min, () => WindowState = FormWindowState.Minimized, false) };
        foreach (var (icon, act, close) in keys)
        {
            var kr = new RectangleF(right - kw, r.Y, kw, r.Height);
            bool over = kr.Contains(hover);
            if (over) using (var b = new SolidBrush(close ? Red : Color.FromArgb(40, 40, 40))) g.FillRectangle(b, kr);
            var ic = new EPix(9, 9, Skin.Of(0)); ic.Icon(icon, 0, 0, EPix.On);
            ic.Inks[1] = over && close ? Color.White : Color.FromArgb(200, 200, 200);
            float q = P(1.1f);
            ic.Draw(g, kr.X + (kr.Width - 9 * q) / 2, cy - 4.5f * q, q);
            hits.Add(new Hit { R = kr, Click = act, Key = "caption" });
            right -= kw;
        }
        right -= S(10f);
        bool linked = link.Link != null, lost = !linked && link.LostPhone.Length > 0 && (DateTime.Now - link.LostAt).TotalMinutes < 30;
        bool remote = linked && (DateTime.Now - remoteAt).TotalSeconds < 4;
        var lt = linked ? "● " + link.Link.Device.ToUpperInvariant() + (remote ? " • REMOTE" : "") : lost ? "○ " + link.LostPhone.ToUpperInvariant() + " • LOST" : "○ NO LINK";
        float lp = P(1.25f);
        right -= Dots.Width(lt, lp);
        Dots.Draw(g, lt, right, cy - Dots.Height(lp) / 2, lp, linked ? Green : lost ? Led : Dim);
        hits.Add(new Hit { R = new RectangleF(right - S(4f), cy - S(11f), Dots.Width(lt, lp) + S(8f), S(22f)), Click = () => ShowScreen("backup") });
        right -= S(14f);
        right = TitlePill(g, right, cy, Sound.On ? "SOUND ON" : "SOUND OFF", Sound.On, Sound.Toggle, Color.FromArgb(242, 242, 242)).X - S(8f);
        right = TitlePill(g, right, cy, link.Busy ? "↓ BACKUP • " + link.NewFiles : "↓ BACKUP", screen == "backup" || link.Busy, () => ShowScreen("backup"), link.Busy ? Green : Color.FromArgb(242, 242, 242)).X - S(8f);
        right = TitlePill(g, right, cy, "LIBRARY", screen == "library", () => ShowScreen("library"), Color.FromArgb(242, 242, 242)).X - S(8f);
        right = TitlePill(g, right, cy, "SETTINGS", page == "settings", ToggleSettings, Color.FromArgb(242, 242, 242)).X - S(8f);
        right = TitlePill(g, right, cy, !stripShown ? "GALLERY OFF" : stripCols == 2 ? "GALLERY ×2" : "GALLERY ×1", stripShown, NextGallery, Color.FromArgb(242, 242, 242)).X - S(14f);
        var t = Dots.Fit(info, right - x, P(1.25f));
        Dots.Draw(g, t, x + Math.Max(0, (right - x - Dots.Width(t, P(1.25f))) / 2), cy - Dots.Height(P(1.25f)) / 2, P(1.25f), Color.FromArgb(150, 150, 150));
    }

    // MARK: the big screen: box + keys

    void DrawScreen(Graphics g, RectangleF s)
    {
        ScreenBox(g, s, S(24f), GroundC, 1.5f);
        var st = g.Save();
        using (var clip = Round(s, S(24f))) g.SetClip(clip, CombineMode.Intersect);
        if (screen == "library") DrawLibrary(g, s);
        else if (screen == "backup") DrawBackup(g, s);
        else DrawKeys(g, s);
        g.Restore(st);
    }

    // MARK: the linked iPhone

    void DrawPair(Graphics g, float W, float H)
    {
        overlay.Add(new Hit { R = new RectangleF(0, 0, W, H), Key = "pairblock" });
        using (var dim = new SolidBrush(Color.FromArgb(190, 0, 0, 0))) g.FillRectangle(dim, 0, 0, W, H);
        float cw = S(480f), ch = S(300f);
        var r = new RectangleF((W - cw) / 2, (H - ch) / 2, cw, ch);
        using (var p = Round(r, S(18f))) { using (var b = new SolidBrush(Color.FromArgb(12, 12, 12))) g.FillPath(b, p); using var pen = new Pen(Color.FromArgb(80, 80, 80), S(1.2f)); g.DrawPath(pen, p); }
        float tp = P(1.5f);
        var head = pairDevice.ToUpperInvariant() + " WANTS TO LINK";
        Dots.Draw(g, head, r.X + (cw - Dots.Width(head, tp)) / 2, r.Y + S(26f), tp, Lit);
        var sub = "THE SAME CODE IS ON THE IPHONE";
        Dots.Draw(g, sub, r.X + (cw - Dots.Width(sub, P(1.1f))) / 2, r.Y + S(52f), P(1.1f), Dim);
        float bw = S(62f), gap = S(14f), x0 = r.X + (cw - (4 * bw + 3 * gap)) / 2, by = r.Y + S(80f);
        for (int i = 0; i < 4; i++)
        {
            var cr = new RectangleF(x0 + i * (bw + gap), by, bw, S(78f));
            using (var p = Round(cr, S(10f))) { using (var b = new SolidBrush(Color.FromArgb(4, 4, 4))) g.FillPath(b, p); using var pen = new Pen(Color.FromArgb(70, 70, 70), S(1f)); g.DrawPath(pen, p); }
            var d = i < pairCode.Length ? pairCode[i].ToString() : "-";
            Dots.Center(g, d, cr, P(4.2f), Led);
        }
        void Key(string t, float x, bool yes)
        {
            var kr = new RectangleF(x, r.Bottom - S(54f), S(130f), S(34f));
            using (var p = Round(kr, kr.Height / 2))
            {
                using (var b = new SolidBrush(yes ? Green : Color.FromArgb(10, 10, 10))) g.FillPath(b, p);
                using var pen = new Pen(yes ? Green : Color.FromArgb(90, 90, 90), S(1.2f)); g.DrawPath(pen, p);
            }
            Dots.Center(g, t, kr, P(1.4f), yes ? Color.Black : Lit);
            overlay.Add(new Hit { R = kr, Click = () => { pairWait?.TrySetResult(yes); pairWait = null; Sound.Play(yes ? "save" : "fold"); Invalidate(); } });
        }
        foreach (var (wl, wy) in new[] { ("ALLOW ONLY IF THIS IS YOUR OWN IPHONE.", S(170f)), ("NEVER SHARE THIS CODE OR READ IT OUT TO ANYONE.", S(188f)) })
            Dots.Draw(g, wl, r.X + (cw - Dots.Width(wl, P(1.05f))) / 2, r.Y + wy, P(1.05f), Led);
        Key("ALLOW", r.X + cw / 2 - S(140f), true);
        Key("NO", r.X + cw / 2 + S(10f), false);
    }

    /// Every tool and slider, so the phone can show the whole panel as bars (sent once when it links).
    void SendCatalog()
    {
        var ses = link.Link; if (ses == null) return;
        var groups = Engine.Groups.Select(g =>
        {
            var modes = Engine.Modes(g);
            int n = Math.Max(1, modes.Length);
            return new
            {
                g, modes,
                p = Enumerable.Range(0, n).Select(m => Engine.Params(g, m).Select(q => new { name = q.Name, key = q.Key, lo = q.Lo, hi = q.Hi, div = q.Div }).ToArray()).ToArray(),
            };
        }).ToArray();
        var choices = new Dictionary<string, string[]>
        {
            ["TONE FX"] = looks.Select(l => l.Name.ToUpperInvariant()).ToArray(),
            ["FILTER"] = Engine.MistNames, ["STYLE"] = Engine.FxNames, ["WATERMARK"] = Engine.MarkNames,
            ["SAVE"] = presets.Select((_, i) => $"MY {i + 1}").ToArray(),
        };
        ses.Send(new { t = "catalog", groups, choices });
    }

    /// What the phone needs to draw its remote: the photo's place in the list, the tool, every value, masks and the crop frame.
    void SendState()
    {
        var ses = link.Link; if (ses == null) return;
        var masks = recipe.Masks.Select(m => new { type = m.Type, u = m.U, v = m.V, a = m.A, rx = m.Rx, ry = m.Ry, reach = m.Reach, edge = m.Edge, s = m.S, exp = m["EXP", 0], amt = m.Amt }).ToList();
        float[] frame = { 0, 0, 1, 1 };
        if (wholeW > 0) { var f = recipe.Frame(wholeW, wholeH); frame = new[] { f.X / wholeW, f.Y / wholeH, f.Width / wholeW, f.Height / wholeH }; }
        ses.Send(new
        {
            t = "state", file = Current == null ? "" : Path.GetFileName(Current), i = sel, n = files.Count, group,
            v = recipe.V, masks, sel = maskPick ? -1 : maskSel, frame, ratio = recipe.Ratio, free = recipe.Fw >= 0,
            curve = mode.TryGetValue("CURVE", out var cm) ? cm : 0, zone = mode.TryGetValue("GRADING", out var gz) ? gz : 0,
            aspect = cropH > 0 ? cropW / (double)cropH : 0, hist, rev,
            look = recipe.Look, mist = recipe.Mist, fx = recipe.Fx, mark = recipe.Mark, preset = presetSel,
        });
    }

    /// The edited photo, small, for the phone (whole = without the crop, for the CROP tool).
    void SendPhoto(bool whole)
    {
        var ses = link.Link; if (ses == null || fast == null) return;
        // the picture already on screen is exactly what the phone wants: send it instead of rendering again
        if (!whole && shown != null && !shownWhole && !comparing)
        {
            Bitmap copy; try { copy = (Bitmap)shown.Clone(); } catch { copy = null; }
            if (copy != null)
            {
                Task.Run(() =>
                {
                    try
                    {
                        int w = copy.Width, h = copy.Height; float k = Math.Min(1f, 1440f / Math.Max(w, h));
                        using var small = k < 1 ? new Bitmap(copy, Math.Max(1, (int)(w * k)), Math.Max(1, (int)(h * k))) : (Bitmap)copy.Clone();
                        copy.Dispose();
                        var enc = ImageCodecInfo.GetImageEncoders().First(e => e.FormatID == ImageFormat.Jpeg.Guid);
                        using var ep = new EncoderParameters(1); ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 82L);
                        byte[] bytes; using (var ms = new MemoryStream()) { small.Save(ms, enc, ep); bytes = ms.ToArray(); }
                        Ui(() => { cropW = w; cropH = h; });
                        ses.SendImage(new { t = "img", size = bytes.Length, whole = false, w, h }, bytes);
                    }
                    catch { }
                });
                return;
            }
        }
        var r = recipe.Copy(); var src = fast; var lk = looks.ToList();
        Task.Run(() =>
        {
            try
            {
                var o = Engine.Run(src, r, lk, !whole, null);
                int w = o.W, h = o.H;
                byte[] bytes;
                using (var bmp = Engine.ToBitmap(o)) using (var ms = new MemoryStream()) { bmp.Save(ms, ImageFormat.Jpeg); bytes = ms.ToArray(); }
                Ui(() => { if (whole) { wholeW = w; wholeH = h; } else { cropW = w; cropH = h; } stateDirty = true; });
                ses.SendImage(new { t = "img", size = bytes.Length, whole, w, h }, bytes);
            }
            catch { }
        });
    }

    void OnRemote(JsonElement m)
    {
        string t = m.TryGetProperty("t", out var tt) ? tt.GetString() : "";
        double D(string k, double d = 0) => m.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : d;
        string Str(string k) => m.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : "";
        void Tool(string g) { if (group != g || hidden || page != "tools" || screen != "edit") { screen = "edit"; page = "tools"; if (group == g) { hidden = false; Invalidate(); } else OpenGroup(g); } }
        remoteAt = DateTime.Now; Dirty(L.Title);
        switch (t)
        {
            case "hi": stateDirty = true; SendCatalog(); break;
            case "reset": if (screen == "edit") ResetGroup(); break;
            case "screen": { var sc = Str("s"); if (sc is "library" or "backup") ShowScreen(sc); break; }
            case "choose":
            {
                var g = Str("g"); int i = (int)D("i");
                switch (g)
                {
                    case "TONE FX": Tool(g); Step("film" + ((i + 4) % 4), () => recipe.Look = Math.Clamp(i, -1, looks.Count - 1)); break;
                    case "FILTER": Tool("TONE FX"); Step("glass" + (Math.Max(0, i) % 4), () => recipe.Mist = Math.Clamp(i, 0, Engine.MistNames.Length - 1)); break;
                    case "STYLE": Tool(g); Step("bit" + (Math.Max(0, i) % 5), () => recipe.Fx = Math.Clamp(i, 0, Engine.FxNames.Length - 1)); break;
                    case "WATERMARK": Tool(g); Step("stamp" + (Math.Max(0, i) % 5), () => recipe.Mark = Math.Clamp(i, 0, Engine.MarkNames.Length - 1)); break;
                    case "SAVE": if (i >= 0 && i < presets.Count) { Tool(g); presetSel = i; Step("mine" + (i % 4), () => recipe = recipe.Wear(presets[i])); } break;
                }
                stateDirty = true;
                break;
            }
            case "pick": phonePick = Str("text"); Dirty(L.Screen); break;
            case "group": { var g = Str("g"); if (Array.IndexOf(Engine.Groups, g) >= 0) Tool(g); stateDirty = true; break; }
            case "mode": { var g = Str("g"); if (g.Length > 0) { mode[g] = (int)D("i"); Dirty(L.Panel); } break; }
            case "set":
            {
                var k = Str("k"); int v = (int)Math.Round(D("v"));
                if (k.Length == 0 || recipe[k] == v) break;
                if (k != remoteKey || (DateTime.Now - remoteSettle).TotalSeconds > 1.5) Push();
                recipe[k] = v; remoteKey = k; remoteSettle = DateTime.Now;
                Changed(true);
                break;
            }
            case "nav": if (files.Count > 0) Open(Math.Clamp(sel + (int)D("d"), 0, files.Count - 1)); break;
            case "before": split = false; comparing = D("on") > 0; Dirty(L.Photo, L.Screen); break;
            case "undo": Undo(); break;
            case "redo": Redo(); break;
            case "save": Export(store.Edits, "SAVED IN EDITS"); break;
            case "photo": SendPhoto(D("whole") > 0); break;
            case "rotate": Tool("CROP"); Step("rotate", () => recipe.Turn()); break;
            case "flip": Tool("CROP"); Step("flip", () => recipe.Mirror()); break;
            case "ratio":
            {
                int i = Math.Clamp((int)D("i"), 0, Engine.Ratios.Length - 1);
                Tool("CROP"); Step("tab1", () => { recipe.SquareUp(); recipe.Ratio = i; });
                break;
            }
            case "freecrop":
                Tool("CROP"); if (wholeW > 0) Step("tab1", () => recipe.Loosen(wholeW, wholeH, false));
                break;
            case "crop":
            {
                if (wholeW <= 0) break;
                Tool("CROP");
                float W = wholeW, H = wholeH;
                var f = new RectangleF((float)(D("x") * W), (float)(D("y") * H), (float)(D("w") * W), (float)(D("h") * H));
                if (D("start") > 0) Push();
                recipe.Place(f, W, H); remoteSettle = DateTime.Now; remoteKey = "crop";
                Changed(true);
                break;
            }
            case "mask":
            {
                Tool("MASK");
                var op = Str("op");
                double asp = cropH > 0 ? cropW / (double)cropH : 1;
                double u0 = D("x0") * asp, v0 = D("y0"), u1 = D("x1") * asp, v1 = D("y1");
                var mm = Cur;
                switch (op)
                {
                    case "new":
                    {
                        int k = Math.Clamp((int)D("kind"), 0, 3);
                        Push();
                        var nm = new Mask { Type = k, U = u0, V = v0 };
                        nm.Set["EXP"] = 10;
                        if (k == 0) { nm.A = 90; nm.Edge = 60; }
                        if (k == 1) { nm.Rx = 0.2; nm.Ry = 0.2; }
                        if (k == 2) { nm.A = 90; nm.Reach = 0.5; }
                        if (k == 3) nm.Pts.Add(new List<double> { u0, v0 });
                        recipe.Masks.Add(nm); maskSel = recipe.Masks.Count - 1; maskPick = false; maskTab = k == 3 ? 0 : 1; maskShow = true;
                        Changed(true); remoteSettle = DateTime.Now;
                        break;
                    }
                    case "draw":
                    {
                        if (mm == null) break;
                        double dx = u1 - u0, dy = v1 - v0, d = Math.Sqrt(dx * dx + dy * dy), an = Math.Atan2(dy, dx) * 180 / Math.PI;
                        if (d < 0.004) break;
                        switch (mm.Type)
                        {
                            case 0: mm.U = (u0 + u1) / 2; mm.V = (v0 + v1) / 2; mm.A = an + 180; mm.Edge = (int)Math.Clamp(d / 2 / 0.42 * 100, 3, 100); break;
                            case 1: mm.U = u0; mm.V = v0; mm.Rx = mm.Ry = Math.Max(0.01, d); break;
                            case 2: mm.U = u0; mm.V = v0; mm.A = an; mm.Reach = Math.Max(0.02, d); break;
                            case 3: if (mm.Pts.Count == 0) mm.Pts.Add(new List<double>()); mm.Pts[^1].Add(u1); mm.Pts[^1].Add(v1); break;
                        }
                        Changed(true); remoteSettle = DateTime.Now;
                        break;
                    }
                    case "stroke": if (mm != null && mm.Type == 3) { Push(); mm.Pts.Add(new List<double> { u0, v0 }); Changed(true); remoteSettle = DateTime.Now; } break;
                    case "move":
                        if (mm == null) break;
                        if (D("start") > 0) Push();
                        mm.U = u0; mm.V = v0; Changed(true); remoteSettle = DateTime.Now;
                        break;
                    case "select": { int i = (int)D("i"); if (i >= 0 && i < recipe.Masks.Count) { maskSel = i; maskPick = false; } else maskPick = true; Dirty(L.Panel, L.Photo); stateDirty = true; break; }
                    case "delete": if (mm != null) { int i = maskSel; Step("fold", () => recipe.Masks.RemoveAt(i)); maskSel = Math.Max(0, maskSel - 1); maskPick = recipe.Masks.Count == 0; } break;
                }
                break;
            }
        }
    }

    // MARK: LIBRARY (all photos as a grid) and BACKUP (what the iPhone is sending)

    RectangleF SmallPill(Graphics g, float x, float cy, string t, bool on, Action a)
    {
        float p = P(1.25f), w = Dots.Width(t, p) + S(22f), h = S(22f);
        var r = new RectangleF(x, cy - h / 2, w, h);
        using (var path = Round(r, h / 2))
        {
            using (var b = new SolidBrush(on ? Color.FromArgb(242, 242, 242) : Color.FromArgb(10, 10, 10))) g.FillPath(b, path);
            using var pen = new Pen(on ? Color.FromArgb(242, 242, 242) : Color.FromArgb(70, 70, 70), S(1.2f)); g.DrawPath(pen, path);
        }
        Dots.Center(g, t, r, p, on ? Color.Black : Color.FromArgb(215, 215, 215));
        hits.Add(new Hit { R = r, Click = () => { Sound.Play("tab1"); a(); Invalidate(); } });
        return r;
    }

    void DrawLibrary(Graphics g, RectangleF s)
    {
        float pad = S(26f), hp = P(1.8f), cy = s.Y + S(34f);
        Dots.Draw(g, "LIBRARY", s.X + pad, cy - Dots.Height(hp) / 2, hp, InkOn);
        float x = s.X + pad + Dots.Width("LIBRARY", hp) + S(16f);
        var where = (view == null ? "ALL PHOTOS" : Path.GetFileName(view.TrimEnd(Path.DirectorySeparatorChar)).ToUpperInvariant()) + " • " + files.Count;
        Dots.Draw(g, where, x, cy - Dots.Height(P(1.25f)) / 2, P(1.25f), InkDim);
        float rx = s.Right - pad;
        foreach (var (n, k) in new[] { ("L", 2), ("M", 1), ("S", 0) })
        {
            float w = Dots.Width(n, P(1.25f)) + S(22f);
            rx -= w; int kk = k; SmallPill(g, rx, cy, n, libSize == k, () => { libSize = kk; libTarget = libScroll = 0; }); rx -= S(6f);
        }
        SmallPill(g, rx - Dots.Width("EDIT", P(1.25f)) - S(22f) - S(10f), cy, "EDIT", false, () => ShowScreen("edit"));

        var area = new RectangleF(s.X + pad, s.Y + S(64f), s.Width - pad * 2, s.Height - S(64f) - S(14f));
        float want = S(new[] { 150f, 210f, 290f }[libSize]), gap = S(12f);
        int cols = Math.Max(1, (int)((area.Width + gap) / (want + gap)));
        float cw = MathF.Floor((area.Width - gap * (cols - 1)) / cols), ch = MathF.Floor(cw * 0.75f);
        int rows = (files.Count + cols - 1) / cols;
        float max = Math.Max(0, rows * (ch + gap) - gap - area.Height);
        libTarget = Math.Clamp(libTarget, 0, max); libScroll = Math.Clamp(libScroll, 0, max);
        if (files.Count == 0)
        {
            Dots.Draw(g, store.Root.Length == 0 ? "PICK THE BACKUP FOLDER IN ↓ BACKUP" : "NO PHOTOS YET • BACK UP FROM THE IPHONE OR + IMPORT", area.X, area.Y + S(10f), P(1.4f), InkMid);
            return;
        }
        var st = g.Save();
        g.SetClip(RectangleF.Inflate(area, S(4f), S(4f)), CombineMode.Intersect);
        hits.Add(new Hit { R = area, Key = "lib" });
        int first = Math.Max(0, (int)(libScroll / (ch + gap)) * cols), last = Math.Min(files.Count - 1, ((int)((libScroll + area.Height) / (ch + gap)) + 1) * cols + cols - 1);
        libCells.Clear();
        using var rim = new SolidBrush(Rim); using var red = new SolidBrush(Red); using var led = new SolidBrush(Led); using var dark = new SolidBrush(Color.FromArgb(14, 14, 14));
        for (int i = first; i <= last; i++)
        {
            var cr = new RectangleF(area.X + (i % cols) * (cw + gap), MathF.Round(area.Y + (i / cols) * (ch + gap) - libScroll), cw, ch);
            bool on = i == sel, over = i == libHover;
            libCells.Add((RectangleF.Intersect(cr, area), i));
            using (var path = Round(RectangleF.Inflate(cr, on ? S(2.5f) : S(1f), on ? S(2.5f) : S(1f)), S(12f))) g.FillPath(on ? red : rim, path);
            var c = Cell(files[i], (int)cw, (int)ch);
            if (c != null) g.DrawImageUnscaled(c, (int)cr.X, (int)cr.Y);
            else
            {
                using (var path = Round(cr, S(10f))) g.FillPath(dark, path);
                if (Store.Videos.Contains(Path.GetExtension(files[i]).ToLowerInvariant())) Dots.Center(g, "VIDEO", cr, P(1.25f), InkDim);
            }
            if (saved.ContainsKey(files[i])) g.FillEllipse(led, cr.Right - S(14f), cr.Y + S(7f), S(7f), S(7f));
            if (over)
            {
                var nm = Dots.Fit(Path.GetFileName(files[i]).ToUpperInvariant(), cw - S(16f), P(1.1f));
                var band = new RectangleF(cr.X, cr.Bottom - S(22f), cw, S(22f));
                using (var bb = new SolidBrush(Color.FromArgb(170, 0, 0, 0))) g.FillRectangle(bb, band);
                Dots.Draw(g, nm, band.X + S(8f), band.Y + (band.Height - Dots.Height(P(1.1f))) / 2, P(1.1f), Color.White);
            }
            int k = i;
            hits.Add(new Hit { R = RectangleF.Intersect(cr, area), Key = "lib", Click = () => { Open(k); screen = "edit"; Invalidate(); } });
        }
        g.Restore(st);
    }

    // MARK: BACKUP, tablet layout: FROM / SAVE TO / DISK on top, NOW and the count in the middle, arrivals and history below

    /// A dark glass card, as the phone's displays: black border and the hard white lip under it.
    void Card(Graphics g, RectangleF r, float rad)
    {
        using (var lip = Round(new RectangleF(r.X, r.Y + S(1.5f), r.Width, r.Height), rad)) using (var b = new SolidBrush(Color.FromArgb(150, 255, 255, 255))) g.FillPath(b, lip);
        using (var path = Round(r, rad))
        {
            using (var b = new SolidBrush(Color.FromArgb(4, 4, 4))) g.FillPath(b, path);
            using var pen = new Pen(Color.FromArgb(180, 0, 0, 0), S(1f)); g.DrawPath(pen, path);
        }
    }

    void LedDots(Graphics g, float x, float y, float w, float frac, Color c, float r)
    {
        float step = r * 3.2f; int n = Math.Max(4, (int)(w / step)), lit = (int)Math.Round(Math.Clamp(frac, 0, 1) * n);
        using var on = new SolidBrush(c); using var off = new SolidBrush(Color.FromArgb(38, 38, 38));
        for (int i = 0; i < n; i++) g.FillEllipse(i < lit ? on : off, x + i * step + step / 2 - r, y - r, r * 2, r * 2);
    }

    RectangleF BigPill(Graphics g, RectangleF r, string t, bool on, Action a)
    {
        using (var lip = Round(new RectangleF(r.X, r.Y + S(1.5f), r.Width, r.Height), r.Height / 2)) using (var b = new SolidBrush(Color.FromArgb(150, 255, 255, 255))) g.FillPath(b, lip);
        using (var path = Round(r, r.Height / 2))
        {
            using (var b = new SolidBrush(on ? Led : Color.FromArgb(6, 6, 6))) g.FillPath(b, path);
            using var pen = new Pen(Color.FromArgb(180, 0, 0, 0), S(1f)); g.DrawPath(pen, path);
        }
        Dots.Center(g, t, r, P(r.Height > S(40f) ? 1.8f : 1.3f), on ? Color.FromArgb(20, 12, 4) : Led);
        hits.Add(new Hit { R = r, Click = () => { Sound.Play("tab1"); a(); Invalidate(); } });
        return r;
    }

    void DrawBackup(Graphics g, RectangleF s)
    {
        float pad = S(20f), gap = S(16f), x0 = s.X + pad, w = s.Width - pad * 2, y = s.Y + S(18f);
        float lp = P(1.25f), lh = Dots.Height(lp), sp = P(1.05f);
        bool lk = link.Link != null, lost = !lk && link.LostPhone.Length > 0;

        // header
        float hp = P(1.8f);
        Dots.Draw(g, "BACKUP", x0, y, hp, Led);
        float hx = x0 + Dots.Width("BACKUP", hp) + S(16f), hy = y + Dots.Height(hp) / 2;
        string st = link.Busy ? "RECEIVING" : lk ? "LINKED" : lost ? "LINK LOST • WAITING FOR IT" : "WAITING FOR THE IPHONE";
        var stc = link.Busy || lk ? Green : lost ? Led : InkDim;
        using (var b = new SolidBrush(stc)) g.FillEllipse(b, hx, hy - S(4f), S(8f), S(8f));
        Dots.Draw(g, st, hx + S(14f), hy - lh / 2, lp, stc);
        SmallPill(g, s.Right - pad - Dots.Width("EDIT", P(1.25f)) - S(22f), hy, "EDIT", false, () => ShowScreen("edit"));
        y += Dots.Height(hp) + S(18f);

        // row 1: FROM · SAVE TO · DISK
        float h1 = S(116f), cw = (w - gap * 2) / 3;
        var c1 = new RectangleF(x0, y, cw, h1); var c2 = new RectangleF(x0 + cw + gap, y, cw, h1); var c3 = new RectangleF(x0 + (cw + gap) * 2, y, cw, h1);
        foreach (var c in new[] { c1, c2, c3 }) Card(g, c, S(16f));
        float ix = S(16f), ty = S(14f);
        void Head(RectangleF c, string t, Color? led)
        {
            Dots.Draw(g, t, c.X + ix, c.Y + ty, sp, InkDim);
            if (led is Color lc) using (var b = new SolidBrush(lc)) g.FillEllipse(b, c.Right - S(22f), c.Y + ty, S(7f), S(7f));
        }
        Head(c1, "FROM", link.Busy || lk ? Green : lost ? Led : Color.FromArgb(70, 70, 70));
        string phone = lk ? link.Link.Device : link.Busy ? link.Phone : lost ? link.LostPhone : "NO IPHONE YET";
        Dots.Draw(g, Dots.Fit(phone.ToUpperInvariant(), cw - ix * 2, P(1.6f)), c1.X + ix, c1.Y + S(34f), P(1.6f), InkOn);
        string sub = link.Busy && link.Speed > 0 ? $"OSUMIKA • {link.Speed:0.0} MB/S" : showIP ? "IP " + LinkServer.Address() : lk ? "OSUMIKA • LINKED" : "OSUMIKA → FILE → BACKUP, OR SCAN THE QR";
        Dots.Draw(g, Dots.Fit(sub, cw - ix * 2, sp), c1.X + ix, c1.Y + S(60f), sp, Led);
        var k1 = SmallPill(g, c1.X + ix, c1.Bottom - S(22f), "SHOW QR", false, () => { qrShow = true; qrAt = DateTime.Now; Sound.Play("unfold"); });
        SmallPill(g, k1.Right + S(8f), c1.Bottom - S(22f), showIP ? "HIDE IP" : "SHOW IP", showIP, ToggleIP);

        Head(c2, "SAVE TO", store.Root.Length > 0 ? Green : Red);
        Dots.Draw(g, Dots.Fit(store.Root.Length == 0 ? "NOT CHOSEN" : Path.GetFileName(store.Root.TrimEnd('\\', '/')).ToUpperInvariant(), cw - ix * 2, P(1.6f)), c2.X + ix, c2.Y + S(34f), P(1.6f), InkOn);
        Dots.Draw(g, Dots.Fit(store.Root.Length == 0 ? "PICK A FOLDER FOR THE PHOTOS" : store.Root.ToUpperInvariant(), cw - ix * 2, sp), c2.X + ix, c2.Y + S(60f), sp, Led);
        var k2 = SmallPill(g, c2.X + ix, c2.Bottom - S(22f), "CHANGE", store.Root.Length == 0, ChooseFolder);
        SmallPill(g, k2.Right + S(8f), c2.Bottom - S(22f), "OPEN", false, () => { if (store.Root.Length > 0) try { Process.Start(new ProcessStartInfo(store.Root) { UseShellExecute = true }); } catch { } });

        Head(c3, "DISK", null);
        long free = 0, size = 0;
        try { if (store.Root.Length > 0) { var di = new DriveInfo(Path.GetPathRoot(store.Root)); free = di.AvailableFreeSpace; size = di.TotalSize; } } catch { }
        Dots.Draw(g, size > 0 ? $"{free / 1073741824.0:0} GB FREE" : "—", c3.X + ix, c3.Y + S(34f), P(1.6f), InkOn);
        Dots.Draw(g, size > 0 ? $"USED {(size - free) * 100 / Math.Max(1, size)} % OF {size / 1073741824.0:0} GB" : "", c3.X + ix, c3.Y + S(60f), sp, Led);
        LedDots(g, c3.X + ix, c3.Bottom - S(22f), cw - ix * 2, size > 0 ? (size - free) / (float)size : 0, (size > 0 && free < size / 10) ? Red : Green, S(1.8f));
        y += h1 + gap;

        // row 3 (bottom) first, so the middle takes what is left
        float h3 = Math.Max(S(170f), (s.Bottom - y) * 0.34f), yb = s.Bottom - pad - h3;
        float hm = yb - gap - y;

        // row 2: NOW · count
        float nw = (w - gap) * 0.4f;
        var cn = new RectangleF(x0, y, nw, hm); var cc = new RectangleF(x0 + nw + gap, y, w - nw - gap, hm);
        Card(g, cn, S(18f)); Card(g, cc, S(18f));
        Head(cn, "NOW", link.Busy ? Led : null);
        var img = new RectangleF(cn.X + ix, cn.Y + S(32f), cn.Width - ix * 2, cn.Height - S(32f) - S(62f));
        if (recent.Count > 0)
        {
            var c = Cell(recent[0], (int)img.Width, (int)img.Height);
            if (c != null) { var stc2 = g.Save(); using (var clip = Round(img, S(12f))) g.SetClip(clip); g.DrawImageUnscaled(c, (int)img.X, (int)img.Y); g.Restore(stc2); }
            else using (var path = Round(img, S(12f))) using (var b = new SolidBrush(Color.FromArgb(14, 14, 14))) g.FillPath(b, path);
            var rp = recent[0];
            hits.Add(new Hit { R = img, Click = () => { int k = files.IndexOf(rp); if (k >= 0) { Open(k); screen = "edit"; Invalidate(); } } });
        }
        else using (var path = Round(img, S(12f))) using (var b = new SolidBrush(Color.FromArgb(14, 14, 14))) g.FillPath(b, path);
        string nowName = link.Now.Length > 0 ? link.Now : recent.Count > 0 ? Path.GetFileName(recent[0]) : "—";
        Dots.Draw(g, Dots.Fit(nowName.ToUpperInvariant(), img.Width * 0.7f, P(1.5f)), cn.X + ix, img.Bottom + S(12f), P(1.5f), Led);
        if (link.FileSize > 0) { var t = $"{link.FileSize / 1048576.0:0.0} MB"; Dots.Draw(g, t, cn.Right - ix - Dots.Width(t, P(1.5f)), img.Bottom + S(12f), P(1.5f), InkOn); }
        LedDots(g, cn.X + ix, cn.Bottom - S(16f), cn.Width - ix * 2, link.FileSize > 0 ? link.FileGot / (float)link.FileSize : 0, Led, S(1.6f));

        // the count
        float cx = cc.X + S(22f), cwid = cc.Width - S(44f), yy = cc.Y + ty;
        Dots.Draw(g, link.Busy ? "BACKING UP • " + link.Phone.ToUpperInvariant() : link.State.Length > 0 ? "LAST TIME: " + link.State.ToUpperInvariant() : "READY", cx, yy, sp, InkDim);
        var kn = $"FOLDER KNOWS {store.Known:N0} FILES";
        Dots.Draw(g, kn, cc.Right - S(22f) - Dots.Width(kn, sp), yy, sp, InkDim);
        yy += S(26f);
        float bp = P(Math.Clamp(hm / 70f, 3.2f, 6.5f));
        string big = link.Total > 0 ? link.Index.ToString("N0") : link.NewFiles.ToString("N0");
        Dots.Draw(g, big, cx, yy, bp, Led);
        yy += Dots.Height(bp) + S(12f);
        float mp = P(2.2f);
        Dots.Draw(g, link.Total > 0 ? "/ " + link.Total.ToString("N0") : "NEW", cx, yy, mp, InkMid);
        float frac = link.Total > 0 ? Math.Clamp(link.Index / (float)link.Total, 0, 1) : 0;
        var pc = $"{(int)(frac * 100)} %";
        Dots.Draw(g, pc, cc.Right - S(22f) - Dots.Width(pc, mp), yy, mp, Led);
        yy += Dots.Height(mp) + S(16f);
        LedDots(g, cx, yy, cwid, frac, link.State == "done" && !link.Busy ? Green : Led, S(2.2f));
        yy += S(18f);
        string spd = link.Busy && link.Speed > 0 ? $"{link.Speed:0.0} MB/S" : $"{link.NewFiles:N0} NEW • {link.Bytes / 1048576.0:0.0} MB";
        Dots.Draw(g, spd, cx, yy, P(1.5f), InkOn);
        if (link.Busy && link.Speed > 0 && link.Index > 0 && link.Total > link.Index)
        {
            double secs = (link.Total - link.Index) * (link.Bytes / (double)link.Index) / (link.Speed * 1048576.0);
            var left = secs < 90 ? $"ABOUT {Math.Max(1, (int)secs)} SEC LEFT" : secs < 5400 ? $"ABOUT {(int)(secs / 60)} MIN LEFT" : $"ABOUT {secs / 3600:0.0} HR LEFT";
            Dots.Draw(g, left, cc.Right - S(22f) - Dots.Width(left, P(1.5f)), yy, P(1.5f), InkOn);
        }
        yy += S(28f);
        if (phonePick.Length > 0) { Dots.Draw(g, Dots.Fit("PHONE HAS PICKED: " + phonePick.ToUpperInvariant(), cwid, sp), cx, yy, sp, Led); }
        Dots.Draw(g, "UNFINISHED FILES WAIT AS .PART • A STOPPED BACKUP GOES ON FROM THE SAME PHOTO", cx, cc.Bottom - S(78f), sp, InkDim);
        // keys: the linked phone starts, pauses and stops from here
        float kh = S(46f), kw = (cwid - S(24f)) / 3, ky = cc.Bottom - S(18f) - kh;
        if (link.Busy)
        {
            BigPill(g, new RectangleF(cx, ky, kw, kh), "PAUSE", true, () => link.Link?.Send(new { t = "cmd", @do = "pause" }));
            BigPill(g, new RectangleF(cx + kw + S(12f), ky, kw, kh), "STOP", false, () => link.Link?.Send(new { t = "cmd", @do = "stop" }));
        }
        else
        {
            bool again = link.State == "paused" || link.State == "lost";
            BigPill(g, new RectangleF(cx, ky, kw, kh), again ? "RESUME" : "BACKUP NOW", lk, () => link.Link?.Send(new { t = "cmd", @do = again ? "resume" : "backup" }));
            BigPill(g, new RectangleF(cx + kw + S(12f), ky, kw, kh), "STOP", false, () => link.Link?.Send(new { t = "cmd", @do = "stop" }));
        }
        BigPill(g, new RectangleF(cx + (kw + S(12f)) * 2, ky, kw, kh), "OPEN FOLDER", false, () => { if (store.Root.Length > 0) try { Process.Start(new ProcessStartInfo(store.Root) { UseShellExecute = true }); } catch { } });

        // row 3: just arrived · history
        float aw = (w - gap) * 0.66f;
        var ca = new RectangleF(x0, yb, aw, h3); var ch = new RectangleF(x0 + aw + gap, yb, w - aw - gap, h3);
        Card(g, ca, S(18f)); Card(g, ch, S(18f));
        Head(ca, "JUST ARRIVED", null);
        var nt = "NEWEST →"; Dots.Draw(g, nt, ca.Right - ix - Dots.Width(nt, sp), ca.Y + ty, sp, InkDim);
        float th = h3 - S(68f), tw = th * 0.9f, tg = S(10f);
        if (recent.Count == 0) Dots.Draw(g, "NONE YET", ca.X + ix, ca.Y + S(40f), lp, InkDim);
        int fit = Math.Max(1, (int)((ca.Width - ix * 2 + tg) / (tw + tg))), shown = Math.Min(fit, recent.Count);
        for (int i = 0; i < shown; i++)
        {
            var p = recent[shown - 1 - i];                    // oldest left, newest right
            var cr = new RectangleF(ca.X + ix + i * (tw + tg), ca.Y + S(34f), tw, th);
            var c = Cell(p, (int)tw, (int)th);
            if (c != null) { var stc3 = g.Save(); using (var clip = Round(cr, S(9f))) g.SetClip(clip); g.DrawImageUnscaled(c, (int)cr.X, (int)cr.Y); g.Restore(stc3); }
            else using (var path = Round(cr, S(9f))) using (var b = new SolidBrush(Color.FromArgb(14, 14, 14))) g.FillPath(b, path);
            if (i == shown - 1) using (var pen = new Pen(Led, S(2f))) using (var path = Round(RectangleF.Inflate(cr, S(3f), S(3f)), S(11f))) g.DrawPath(pen, path);
            Dots.Draw(g, Dots.Fit(Path.GetFileNameWithoutExtension(p).ToUpperInvariant(), tw, P(0.9f)), cr.X, cr.Bottom + S(8f), P(0.9f), InkDim);
            hits.Add(new Hit { R = cr, Click = () => { int k = files.IndexOf(p); if (k >= 0) { Open(k); screen = "edit"; Invalidate(); } } });
        }
        Head(ch, "HISTORY", null);
        var hist = store.History(Math.Max(1, (int)((h3 - S(40f)) / S(40f))));
        if (hist.Count == 0) Dots.Draw(g, "NOTHING YET", ch.X + ix, ch.Y + S(40f), lp, InkDim);
        float hy2 = ch.Y + S(38f);
        foreach (var (when, what) in hist)
        {
            var col = what.StartsWith("DONE") ? Green : Led;
            using (var b = new SolidBrush(col)) g.FillEllipse(b, ch.X + ix, hy2 + S(3f), S(7f), S(7f));
            Dots.Draw(g, when, ch.X + ix + S(16f), hy2, lp, InkOn);
            Dots.Draw(g, Dots.Fit(what, ch.Width - ix * 2 - S(16f), sp), ch.X + ix + S(16f), hy2 + lh + S(6f), sp, col);
            hy2 += S(40f);
        }
    }

    void DrawKeys(Graphics g, RectangleF s)
    {
        float q = Q, k = S(44f);
        var spots = Enumerable.Range(0, 5).Select(i => new PointF(s.X + S(17f), s.Y + S(10f) + i * (s.Height - S(120f)) / 4.6f)).ToArray();
        void Key(int i, string[] icon, bool dim, bool lit, Action a, Action right = null)
        {
            var r = new RectangleF(spots[i].X, spots[i].Y, k, k);
            var px = new EPix(9, 12, Sk); px.Icon(icon, 0, 0, dim ? EPix.Low : (lit ? EPix.Hi : EPix.On));
            if (lit) for (int j = 0; j < 9; j++) px.Set(j, 11, EPix.Hi);
            px.Draw(g, r.X + (k - 9 * q) / 2, r.Y + (k - 9 * q) / 2, q);
            hits.Add(new Hit { R = r, Click = dim ? null : a, Right = dim ? null : right });
        }
        Key(0, EIcon.Undo, undo.Count == 0, false, Undo);
        Key(1, EIcon.Redo, redo.Count == 0, false, Redo);
        {
            var r = new RectangleF(spots[2].X, spots[2].Y, k, k);
            var px = new EPix(11, 14, Sk);
            for (int i = 1; i < 10; i++) { px.Set(i, 0, EPix.On); px.Set(i, 10, EPix.On); px.Set(0, i, EPix.On); px.Set(10, i, EPix.On); }
            foreach (var (w, x, y) in new (double, int, int)[] { (0, 2, 2), (0.17, 6, 2), (0.5, 2, 6), (1, 6, 6) })
            { int c = (int)(w * 255); var ink = px.Ink(Color.FromArgb(c, c, c)); for (int j = 0; j < 3; j++) for (int i = 0; i < 3; i++) px.Set(x + i, y + j, ink); }
            for (int i = 0; i < 4; i++) { var c = i == ground ? EPix.On : EPix.Low; px.Set(i * 3, 13, c); px.Set(i * 3 + 1, 13, c); }
            px.Draw(g, r.X + (k - 11 * q) / 2, r.Y + (k - 14 * q) / 2, q);
            hits.Add(new Hit { R = r, Click = () => { groundFrom = GroundC; groundAt = frameClock.Elapsed.TotalMilliseconds; ground = (ground + 1) % 4; Sound.Play("bg" + ground); Invalidate(); } });   // every layer re-inks: dark dots on a light ground
        }
        // left click: BEFORE / AFTER · right click: both pictures
        Key(3, split ? EIcon.Sides : EIcon.Compare, original == null, split || comparing,
            () => { split = false; comparing = !comparing; Sound.Play(comparing ? "before" : "after"); Dirty(L.Photo, L.Screen); },
            () => { comparing = false; split = !split; Sound.Play(split ? "split" : "after"); Dirty(L.Photo, L.Screen); });
        Key(4, EIcon.Of("LIBRARY"), false, false, () => ShowScreen("library"));
        {
            int w = EPix.W("SAVE") + 12;
            var px = new EPix(w, 15, Sk); px.Pill(0, 0, w, 15); px.Text("SAVE", 6, 4, EPix.None);
            var r = new RectangleF(s.X + S(5f), s.Bottom - S(52f), S(68f), k);
            px.Draw(g, r.X + (r.Width - w * q) / 2, r.Y + (k - 15 * q) / 2, q);
            hits.Add(new Hit { R = r, Click = () => { if (source == null) return; page = "save"; Glitch("ask"); Invalidate(); } });
        }
    }

    // MARK: the photo (zoom, before/after, crop frame, masks)

    void DrawPhoto(Graphics g, RectangleF r)
    {
        // the shade behind the photo is the screen layer under it (so the dimmer only redraws that, not the photo)
        var p = Current;
        var after = shown ?? original;
        g.InterpolationMode = zoom > 1.01f ? InterpolationMode.Bilinear : InterpolationMode.HighQualityBilinear;
        if (after != null)
        {
            if (split && original != null && !Cropping)
            {
                float gap = S(6f), w = (r.Width - gap) / 2;
                var lb = new RectangleF(r.X, r.Y, w, r.Height); var rb = new RectangleF(r.X + w + gap, r.Y, w, r.Height);
                halves.Clear();
                halves.Add((lb, Fit(g, original, lb, zoom, pan, "BEFORE")));
                halves.Add((rb, Fit(g, after, rb, zoom, pan, "AFTER")));
            }
            else
            {
                var img = comparing ? original : after;
                // zoomed in and still: the full-size render, when it matches the edit on screen
                bool hi = !comparing && !Cropping && !gesturing && zoom > 1.01f && hiShown != null && hiKey == HiWant;
                if (hi) g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                var box = Cropping ? RectangleF.Inflate(r, -S(22f), -S(14f)) : r;
                imgRect = Fit(g, hi ? hiShown : img, box, Cropping ? 1 : zoom, pan, comparing ? "BEFORE" : null);
                imgW = img.Width; imgH = img.Height;
                if (zoom > 1.25f && !hi && (hiLoading || hiTimer.Enabled) && !comparing) PhotoTag(g, "1:1 LOADING", box.Right - S(120f), box.Y + S(8f));
                if (Cropping && !comparing && shownWhole) CropFrame(g);
                if (Masking && !comparing) MaskLayer(g);
            }
            hits.Add(new Hit { R = r, Key = "photo", Kind = Cropping ? Kind.Crop : Kind.Photo });
        }
        else if (p != null)
        {
            var video = Store.Videos.Contains(Path.GetExtension(p).ToLowerInvariant());
            Dots.Center(g, video ? "VIDEO • CLICK TO PLAY" : "LOADING", r, Q, Sk.Mid);
            if (video) hits.Add(new Hit { R = r, Click = () => { try { Process.Start(new ProcessStartInfo(p) { UseShellExecute = true }); } catch { } } });
        }
        else Dots.Center(g, store.Root.Length == 0 ? "PICK THE BACKUP FOLDER (TOP RIGHT)" : "NO PHOTO", r, Q, Sk.Mid);
        if (note.Length > 0) PhotoTag(g, note, r.X + S(8f), r.Y + S(8f));
    }

    RectangleF Fit(Graphics g, Bitmap img, RectangleF box, float z, PointF off, string tag)
    {
        float k = Math.Min(box.Width / img.Width, box.Height / img.Height) * z;
        float w = img.Width * k, h = img.Height * k;
        float mx = Math.Max(0, (w - box.Width) / 2), my = Math.Max(0, (h - box.Height) / 2);
        float ox = Math.Clamp(off.X, -mx, mx), oy = Math.Clamp(off.Y, -my, my);
        var rr = new RectangleF(box.X + (box.Width - w) / 2 + ox, box.Y + (box.Height - h) / 2 + oy, w, h);
        var st = g.Save(); g.SetClip(box, CombineMode.Intersect);
        g.DrawImage(img, rr);
        g.Restore(st);
        if (tag != null) PhotoTag(g, tag, Math.Max(box.X, rr.X) + S(8f), Math.Max(box.Y, rr.Y) + S(8f));
        return rr;
    }

    void PhotoTag(Graphics g, string t, float x, float y)
    {
        float q = Q; int w = EPix.W(t) + 12;
        var r = new RectangleF(x, y, w * q, 13 * q);
        using (var b = new SolidBrush(Color.FromArgb(184, 0, 0, 0))) using (var path = Round(r, r.Height / 2)) g.FillPath(b, path);
        var px = new EPix(w, 13, Skin.Of(0)); px.Text(t, 6, 3, EPix.Hi); px.Draw(g, x, y, q);
    }

    /// The crop frame on the uncut picture: shade outside, dotted edge, thirds, corner and side handles (as on the phone).
    void CropFrame(Graphics g)
    {
        var f0 = recipe.Frame(imgW, imgH);
        float k = imgRect.Width / imgW;
        var f = new RectangleF(imgRect.X + f0.X * k, imgRect.Y + f0.Y * k, f0.Width * k, f0.Height * k);
        using (var shade = new GraphicsPath { FillMode = FillMode.Alternate })
        {
            shade.AddRectangle(imgRect);
            if (recipe.Circle) shade.AddEllipse(f); else shade.AddRectangle(f);
            using var b = new SolidBrush(Color.FromArgb(ground >= 2 ? 199 : 179, GroundC)); g.FillPath(b, shade);
        }
        float q = S(3f);
        var bx = RectangleF.Inflate(f, -q / 2, -q / 2);
        using var dots = new GraphicsPath(); using var thirds = new GraphicsPath(); using var corner = new GraphicsPath();
        void Dot(GraphicsPath p, float x, float y, float r) => p.AddEllipse(x - r, y - r, r * 2, r * 2);
        if (recipe.Circle)
        {
            int n = Math.Max(24, (int)(bx.Width * Math.PI / (q * 2)));
            for (int i = 0; i < n; i++) { double a = i / (double)n * 2 * Math.PI; Dot(dots, bx.X + bx.Width / 2 + (float)Math.Cos(a) * bx.Width / 2, bx.Y + bx.Height / 2 + (float)Math.Sin(a) * bx.Height / 2, S(1.3f)); }
        }
        else
        {
            for (float x = bx.Left; x <= bx.Right; x += q * 2) { Dot(dots, x, bx.Top, S(1.3f)); Dot(dots, x, bx.Bottom, S(1.3f)); }
            for (float y = bx.Top; y <= bx.Bottom; y += q * 2) { Dot(dots, bx.Left, y, S(1.3f)); Dot(dots, bx.Right, y, S(1.3f)); }
            foreach (var t in new[] { 1f, 2f })
            {
                float gx = bx.X + bx.Width * t / 3, gy = bx.Y + bx.Height * t / 3;
                for (float x = bx.Left; x <= bx.Right; x += q * 3) Dot(thirds, x, gy, S(1.1f));
                for (float y = bx.Top; y <= bx.Bottom; y += q * 3) Dot(thirds, gx, y, S(1.1f));
            }
            for (int i = -3; i <= 3; i++) for (int e = 0; e < 2; e++)
            {
                float a = i * q, c = e * q;
                Dot(corner, bx.X + bx.Width / 2 + a, bx.Top + c, S(1.5f)); Dot(corner, bx.X + bx.Width / 2 + a, bx.Bottom - c, S(1.5f));
                Dot(corner, bx.Left + c, bx.Y + bx.Height / 2 + a, S(1.5f)); Dot(corner, bx.Right - c, bx.Y + bx.Height / 2 + a, S(1.5f));
            }
        }
        for (int i = 0; i < 7; i++) for (int e = 0; e < 2; e++)
        {
            float a = i * q, c = e * q;
            foreach (var (x, y) in new[] { (bx.Left + a, bx.Top + c), (bx.Right - a, bx.Top + c), (bx.Left + a, bx.Bottom - c), (bx.Right - a, bx.Bottom - c),
                                           (bx.Left + c, bx.Top + a), (bx.Right - c, bx.Top + a), (bx.Left + c, bx.Bottom - a), (bx.Right - c, bx.Bottom - a) }) Dot(corner, x, y, S(1.5f));
        }
        using (var b = new SolidBrush(Color.FromArgb(191, 191, 191))) g.FillPath(b, thirds);
        using (var b = new SolidBrush(Color.FromArgb(235, 235, 235))) g.FillPath(b, dots);
        using (var b = new SolidBrush(Lit)) g.FillPath(b, corner);
        if (!recipe.Circle && f.Width > S(110f) && f.Height > S(50f))
        {
            double a = f0.Width / Math.Max(1, f0.Height);
            var s = a >= 1 ? a.ToString("0.00") + ":1" : "1:" + (1 / a).ToString("0.00");
            PhotoTag(g, s.Replace(".00", ""), f.X + S(6f), f.Y + S(6f));
        }
    }

    // masks on the photo: units ↔ screen (u = x / height of the picture)
    PointF Out(double u, double v) => new((float)(imgRect.X + u * imgRect.Height), (float)(imgRect.Y + v * imgRect.Height));
    (double, double) Into(PointF p) => ((p.X - imgRect.X) / imgRect.Height, (p.Y - imgRect.Y) / imgRect.Height);

    List<(PointF at, string kind)> Knobs(Mask m)
    {
        var o = new List<(PointF, string)>();
        double k = Math.PI / 180, ca = Math.Cos(m.A * k), sa = Math.Sin(m.A * k), e = m.Edge / 100.0, px = 1.0 / imgRect.Height;
        PointF Pt(double along, double across) => Out(m.U + ca * along - sa * across, m.V + sa * along + ca * across);
        switch (m.Type)
        {
            case 0:
            {
                double b = e * 0.42, z = Math.Min(imgRect.Width, imgRect.Height) * 0.28 * px;
                o.Add((Pt(0, z), "turn")); o.Add((Pt(Math.Max(b, S(24f) * px), 0), "edge")); o.Add((Pt(0, 0), "move"));
                break;
            }
            case 1:
                o.Add((Pt(m.Rx, 0), "rx")); o.Add((Pt(0, m.Ry), "ry")); o.Add((Pt(-Math.Max(m.Rx * (1 - e), S(20f) * px), 0), "edge"));
                o.Add((Pt(0, -m.Ry - S(24f) * px), "turn")); o.Add((Pt(0, 0), "move"));
                break;
            case 2:
            {
                PointF Ray(double d, double r) => Pt(Math.Cos(d * k) * r, Math.Sin(d * k) * r);
                double q = m.S * (1 - e);
                o.Add((Ray(0, m.Reach), "aim")); o.Add((Ray(m.S, m.Reach * 0.72), "spread")); o.Add((Ray(-q, m.Reach * 0.5), "edge")); o.Add((Pt(0, 0), "move"));
                break;
            }
            case 5:
            {
                double z = Math.Min(imgRect.Width, imgRect.Height) * 0.28 * px, q = m.Rx * (1 - e);
                o.Add((Pt(0, z), "turn")); o.Add((Pt(m.Rx, 0), "rx")); o.Add((Pt(-Math.Max(q, S(20f) * px), 0), "edge")); o.Add((Pt(0, 0), "move"));
                break;
            }
            case 6:
                if (m.Pts.Count > 0)
                {
                    var r = m.Pts[0]; int n = r.Count / 2;
                    if (n <= 40) for (int j = 0; j < n; j++) o.Add((Out(r[j * 2], r[j * 2 + 1]), "v:" + j));
                    if (n >= 3) o.Add((Out(m.U, m.V), "move"));
                }
                break;
        }
        return o;
    }

    void MaskLayer(Graphics g)
    {
        var m = Cur;
        if (m != null && (maskShow || maskHold))
        {
            // where the mask works, as LED dots (BLUE by default, as on the phone); drawn once per change, then reused
            var fl = m.Flat(); double fs = 0; for (int i = 0; i < fl.Length; i++) fs += fl[i] * (1 + (i % 7) * 0.13);
            string key = string.Join(",", m.Params(1)) + "|" + fl.Length + "|" + fs.ToString("R") + "|" + imgRect + "|" + maskInk;
            if (dotsKey != key || dotsPic == null)
            {
                dotsPic?.Dispose(); dotsKey = key;
                float gap = S(6f), sp = gap / 2;
                int w = Math.Max(1, (int)(imgRect.Width / sp) + 1), h = Math.Max(1, (int)(imgRect.Height / sp) + 1);
                var a = m.Picture(w, h, 1);
                dotsPic = new Bitmap(Math.Max(1, (int)imgRect.Width), Math.Max(1, (int)imgRect.Height), PixelFormat.Format32bppPArgb);
                using var dg = Graphics.FromImage(dotsPic);
                dg.SmoothingMode = SmoothingMode.AntiAlias;
                using var path = new GraphicsPath();
                int row = 0;
                for (float y = gap / 2; y < imgRect.Height; y += gap * 0.87f, row++)
                    for (float x = row % 2 == 0 ? 0 : gap / 2; x < imgRect.Width + gap; x += gap)
                    {
                        int ix = Math.Min(w - 1, (int)(x / sp)), iy = Math.Min(h - 1, (int)(y / sp));
                        float s = a[iy * w + ix] / 255f;
                        if (s > 0.04f) { float rr = S(0.45f) + s * S(2.2f); path.AddEllipse(x - rr, y - rr, rr * 2, rr * 2); }
                    }
                using var ink = new SolidBrush(Color.FromArgb(220, MaskInks[Math.Clamp(maskInk, 0, 3)]));
                dg.FillPath(ink, path);
            }
            var st = g.Save(); g.SetClip(imgRect, CombineMode.Intersect);
            g.DrawImageUnscaled(dotsPic, (int)imgRect.X, (int)imgRect.Y);
            g.Restore(st);
        }
        if (maskPick && !maskHold) return;
        using var white = new SolidBrush(Color.White); using var shade = new SolidBrush(Color.FromArgb(140, 0, 0, 0)); using var lit = new SolidBrush(Lit);
        for (int i = 0; i < recipe.Masks.Count; i++)
        {
            if (i == maskSel) continue;
            var o = recipe.Masks[i];
            PointF? at = null;
            if (o.Type != 3 && (o.Type != 6 || o.Shaped)) at = Out(o.U, o.V);
            else if (o.Pts.Count > 0 && o.Pts[0].Count > 1) at = Out(o.Pts[0][0], o.Pts[0][1]);
            if (at is PointF p) { g.FillEllipse(shade, p.X - S(8f), p.Y - S(8f), S(16f), S(16f)); g.FillEllipse(white, p.X - S(3f), p.Y - S(3f), S(6f), S(6f)); }
        }
        if (m == null || m.Type == 3) { if (m != null) Brush(g); return; }
        if (m.Type == 6) { Lasso(g, m); return; }
        // outline
        double kk = Math.PI / 180, ca = Math.Cos(m.A * kk), sa = Math.Sin(m.A * kk), e = m.Edge / 100.0;
        PointF Pt(double along, double across) => Out(m.U + ca * along - sa * across, m.V + sa * along + ca * across);
        using var pen = new Pen(Lit, S(1.6f)) { DashPattern = new[] { 1f, 2.5f } };
        using var faint = new Pen(Color.FromArgb(150, 255, 255, 255), S(1.2f)) { DashPattern = new[] { 1f, 5f } };
        var st2 = g.Save(); g.SetClip(imgRect, CombineMode.Intersect);
        double far = 3;
        if (m.Type == 0)
        {
            double b = e * 0.42;
            g.DrawLine(pen, Pt(0, -far), Pt(0, far));
            if (b * imgRect.Height > 3) { g.DrawLine(faint, Pt(-b, -far), Pt(-b, far)); g.DrawLine(faint, Pt(b, -far), Pt(b, far)); }
        }
        else if (m.Type == 5)
        {
            double w = m.Rx, q = w * (1 - e);
            g.DrawLine(pen, Pt(-w, -far), Pt(-w, far)); g.DrawLine(pen, Pt(w, -far), Pt(w, far));
            if (m.Edge > 3 && q * imgRect.Height > 3) { g.DrawLine(faint, Pt(-q, -far), Pt(-q, far)); g.DrawLine(faint, Pt(q, -far), Pt(q, far)); }
        }
        else if (m.Type == 1)
        {
            PointF[] Ring(double q) => Enumerable.Range(0, 73).Select(i => { double w = i / 72.0 * 2 * Math.PI; return Pt(Math.Cos(w) * m.Rx * q, Math.Sin(w) * m.Ry * q); }).ToArray();
            g.DrawLines(pen, Ring(1));
            if (m.Edge > 3 && m.Edge < 97) g.DrawLines(faint, Ring(1 - e));
        }
        else
        {
            PointF Ray(double d, double r) => Pt(Math.Cos(d * kk) * r, Math.Sin(d * kk) * r);
            var rim = new List<PointF> { Pt(0, 0) };
            for (int i = 0; i <= 24; i++) rim.Add(Ray(-m.S + m.S * 2 * i / 24, m.Reach));
            rim.Add(Pt(0, 0));
            g.DrawLines(pen, rim.ToArray());
        }
        g.Restore(st2);
        foreach (var (p, kind) in Knobs(m))
        {
            bool big = kind == "move"; float r = big ? S(7.2f) : S(5.2f);
            g.FillEllipse(shade, p.X - r - S(3f), p.Y - r - S(3f), (r + S(3f)) * 2, (r + S(3f)) * 2);
            int n = big ? 18 : 13;
            for (int i = 0; i < n; i++) { double a = i / (double)n * 2 * Math.PI; g.FillEllipse(white, p.X + (float)Math.Cos(a) * r - S(1.05f), p.Y + (float)Math.Sin(a) * r - S(1.05f), S(2.1f), S(2.1f)); }
            if (big) g.FillEllipse(lit, p.X - S(2.2f), p.Y - S(2.2f), S(4.4f), S(4.4f));
        }
    }

    /// LASSO: the ring, its corners and its middle; while still open, the first point is lit (click it to close).
    void Lasso(Graphics g, Mask m)
    {
        if (m.Pts.Count == 0 || m.Pts[0].Count < 2) return;
        var r = m.Pts[0]; var l = new List<PointF>();
        for (int i = 0; i + 1 < r.Count; i += 2) l.Add(Out(r[i], r[i + 1]));
        if (l.Count >= 3) l.Add(l[0]);
        using var pen = new Pen(Lit, S(1.6f)) { DashPattern = new[] { 1f, 2.5f } };
        using var white = new SolidBrush(Color.White); using var shade = new SolidBrush(Color.FromArgb(140, 0, 0, 0)); using var lit = new SolidBrush(Lit);
        var st = g.Save(); g.SetClip(imgRect, CombineMode.Intersect);
        if (l.Count >= 2) g.DrawLines(pen, l.ToArray());
        g.Restore(st);
        foreach (var (p, kind) in Knobs(m))
        {
            if (kind == "move") { g.FillEllipse(shade, p.X - S(10f), p.Y - S(10f), S(20f), S(20f)); g.FillEllipse(lit, p.X - S(3f), p.Y - S(3f), S(6f), S(6f)); continue; }
            g.FillEllipse(shade, p.X - S(5f), p.Y - S(5f), S(10f), S(10f)); g.FillEllipse(white, p.X - S(2.4f), p.Y - S(2.4f), S(4.8f), S(4.8f));
        }
        if (lassoOpen)
        {
            var f = l[0];
            g.FillEllipse(shade, f.X - S(11f), f.Y - S(11f), S(22f), S(22f)); g.FillEllipse(lit, f.X - S(7f), f.Y - S(7f), S(14f), S(14f)); g.FillEllipse(white, f.X - S(3f), f.Y - S(3f), S(6f), S(6f));
        }
    }

    void Brush(Graphics g)
    {
        var m = Cur; if (m == null || !imgRect.Contains(hover)) return;
        float r = (float)(m.R * imgRect.Height);
        using var pen = new Pen(Lit, S(1.2f)) { DashPattern = new[] { 1f, 3f } };
        g.DrawEllipse(pen, hover.X - r, hover.Y - r, r * 2, r * 2);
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
        b.Head = new EPix(b.C, HeadRows, Sk); b.Body = new EPix(b.C, 1200, Sk);
        b.Head.Run = glitch; b.Body.Run = glitch;
        float room = r.Height - HeadRows * q;
        switch (page)
        {
            case "settings":
                SettingsPage(b);
                break;
            case "save":
                Histogram(b);
                b.Body.Text("SAVE", 0, 3, EPix.On); b.Body.Text("THE ORIGINAL IS KEPT", 0, 14, EPix.Mid); b.Y = 28;
                Flow(b, new (string, bool, Action)[]
                {
                    ("SAVE COPY", true, () => Export(store.Edits, "SAVED IN EDITS")),
                    ("→ IPHONE", false, () => Export(store.Outbox, "WAITING FOR THE IPHONE")),
                    ("+ PRESET", false, AddPreset),
                    ("CANCEL", false, () => { page = "tools"; Sound.Play("unfold"); Invalidate(); }),
                });
                break;
            default:
                if (group == "MASK") MaskHeader(b);
                else { Histogram(b); Header(b); }
                if (group != "CURVE" && group != "MASK") RgbGraph(b);
                Tools(b, room);
                if (b.ThumbsTop < 0) InfoBlock(b);
                break;
        }
        pb = b;
        float maxScroll = b.ThumbsTop >= 0 ? 0 : Math.Max(0, b.Y * q - room);
        panelTarget = Math.Clamp(panelTarget, 0, maxScroll); panelScroll = Math.Clamp(panelScroll, 0, maxScroll);

        b.Head.Draw(g, r.X, r.Y, q);
        foreach (var h in b.HeadHits) { h.R = new RectangleF(r.X + h.R.X, r.Y + h.R.Y, h.R.Width, h.R.Height); hits.Add(h); }

        var area = new RectangleF(r.X - S(4f), r.Y + HeadRows * q, r.Width + S(8f), r.Height - HeadRows * q);
        hits.Insert(0, new Hit { R = area, Key = "panel" });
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
            h.R = RectangleF.Intersect(rr, area);
            hits.Add(h);
        }
    }

    /// The head of the panel: the tool's name (the big RGB histogram sits under it).
    void Histogram(PanelBuild b)
    {
        var t = page == "save" ? "SAVE" : group;
        b.Head.Text(t, 0, 5, EPix.On);
    }

    /// Red, green and blue, as on the draft: full panel width, where they overlap the dots go white.
    void RgbGraph(PanelBuild b)
    {
        const int H = 34;
        int top = b.Y + 2, C = b.C;
        var inks = new byte[8];
        for (int m = 1; m < 8; m++)
        {
            bool r = (m & 1) != 0, gg = (m & 2) != 0, bb = (m & 4) != 0;
            inks[m] = b.Body.Ink(Color.FromArgb(r ? 245 : 55, gg ? 235 : 55, bb ? 245 : 70));
        }
        byte rim = b.Body.Ink(Color.FromArgb(38, 38, 38));
        for (int x = 0; x < C; x++)
        {
            float f = x * 63f / Math.Max(1, C - 1); int i0 = (int)f, i1 = Math.Min(63, i0 + 1); float t = f - i0;
            int Hgt(int ch) => (int)Math.Round((rgbHist[ch * 64 + i0] * (1 - t) + rgbHist[ch * 64 + i1] * t) * (H - 1));
            int hr = Hgt(0), hg = Hgt(1), hb = Hgt(2);
            for (int k = 0; k < H; k++)
            {
                int m = (hr > k ? 1 : 0) | (hg > k ? 2 : 0) | (hb > k ? 4 : 0);
                b.Body.Set(x, top + H - 1 - k, m == 0 ? (k == 0 ? rim : EPix.None) : inks[m]);
            }
        }
        b.Y = top + H + 6;
    }

    /// Under the tools: the file and how it was taken, and how many steps can be undone.
    void InfoBlock(PanelBuild b)
    {
        b.Y += 10;
        for (int x = 0; x < b.C; x += 2) b.Body.Set(x, b.Y, EPix.Low);
        b.Y += 6;
        b.Body.Text("INFO", 0, b.Y, EPix.Mid); b.Y += 12;
        void Line(string s) { if (string.IsNullOrWhiteSpace(s)) return; b.Body.Text(Dots.Fit(s.ToUpperInvariant(), b.C, 1), 0, b.Y, EPix.On); b.Y += 11; }
        Line(info);
        Line(markInfo?.Line1);
        Line(markInfo?.Date);
        b.Y += 4;
        b.Body.Text("HISTORY", 0, b.Y, EPix.Mid); b.Y += 12;
        Line("STEPS " + undo.Count + "  •  REDO " + redo.Count + (recipe.Masks.Count > 0 ? "  •  MASKS " + recipe.Masks.Count : ""));
        b.Y += 6;
    }

    /// Settings: how the phone finds this PC (the IP lives here now), the backup folder, sound.
    void SettingsPage(PanelBuild b)
    {
        b.Head.Text("SETTINGS", 0, 5, EPix.On);
        {
            var s = "DONE"; int w = EPix.W(s) + 14, x = b.C - w;
            b.Head.Pill(x, 1, w, 15); b.Head.Text(s, x + 7, 5, EPix.None);
            b.HeadHits.Add(new Hit { R = new RectangleF(x * Q - S(4f), -S(6f), w * Q + S(8f), HeadRows * Q + S(6f)), Click = () => { page = "tools"; Sound.Play("fold"); Invalidate(); } });
        }
        void Sect(string s) { b.Y += 4; b.Body.Text(s, 0, b.Y, EPix.Mid); b.Y += 13; }
        void Row(string k, string v)
        {
            b.Body.Text(k, 0, b.Y, EPix.Mid);
            var t = Dots.Fit(v.ToUpperInvariant(), b.C - 40, 1);
            b.Body.Text(t, b.C - EPix.W(t), b.Y, EPix.On); b.Y += 12;
        }
        b.Y = 4;
        Sect("LINK");
        Row("PC", Environment.MachineName);
        var ips = LinkServer.Addresses();
        if (ips.Count == 0) Row("IP", "NO NETWORK");
        foreach (var (ip, kind) in ips) Row(kind, showIP ? ip : "• • • •");
        Row("PORT", LinkServer.Port.ToString());
        Row("PHONE", link.Link != null ? link.Link.Device : "NOT LINKED");
        Row("NETWORK", ips.Any(a => a.kind == "IPHONE CABLE") ? "IPHONE CABLE" : LinkServer.OnHotspot ? "IPHONE HOTSPOT" : "WI-FI / LAN");
        b.Y += 3;
        Flow(b, new (string, bool, Action)[] { (showIP ? "HIDE IP" : "SHOW IP", showIP, ToggleIP) });
        Sect("IPHONES ALLOWED");
        List<KeyValuePair<string, string>> known; lock (link.Paired) known = link.Paired.ToList();
        if (known.Count == 0) { b.Body.Text("NONE YET (THE FIRST LINK ASKS HERE)", 0, b.Y, EPix.Low); b.Y += 12; }
        foreach (var kv in known)
        {
            var id = kv.Key;
            b.Body.Text(Dots.Fit(kv.Value.ToUpperInvariant(), b.C - 50, 1), 0, b.Y + 3, EPix.On);
            int fw = EPix.W("FORGET") + 11, fx = b.C - fw;
            b.Body.Ring(fx, b.Y, fw, 13, EPix.Low); b.Body.Text("FORGET", fx + 5, b.Y + 3, EPix.On);
            b.Hits.Add(new Hit { R = new RectangleF(fx * Q, b.Y * Q - S(3f), fw * Q, 13 * Q + S(6f)), Click = () => { link.Forget(id); Sound.Play("fold"); Invalidate(); } });
            b.Y += 17;
        }
        Sect("BACKUP FOLDER");
        Row("TO", store.Root.Length == 0 ? "NOT CHOSEN" : store.Root);
        b.Y += 3;
        Flow(b, new (string, bool, Action)[]
        {
            ("CHANGE", store.Root.Length == 0, ChooseFolder),
            ("OPEN", false, () => { if (store.Root.Length > 0) try { Process.Start(new ProcessStartInfo(store.Root) { UseShellExecute = true }); } catch { } }),
        });
        Sect("LOOK");
        b.Body.Text("BODY", 0, b.Y, EPix.Mid); b.Y += 12;
        Flow(b, BodyNames.Select((n, i) => (n, bodyIdx == i, (Action)(() => { ApplySkin(i, dotIdx); Sound.Play("tab" + (i % 4)); }))).ToArray());
        b.Body.Text("DOTS", 0, b.Y, EPix.Mid); b.Y += 12;
        Flow(b, DotNames.Select((n, i) => (n, dotIdx == i, (Action)(() => { ApplySkin(bodyIdx, i); Sound.Play("tab" + (i % 4)); }))).ToArray());
        if (link.PhoneSkin.body >= 0)
            Flow(b, new (string, bool, Action)[] { ("SAME AS THE IPHONE", bodyIdx == link.PhoneSkin.body && dotIdx == link.PhoneSkin.dots, () => { ApplySkin(link.PhoneSkin.body, link.PhoneSkin.dots); Sound.Play("save"); }) });
        Sect("SOUND");
        Flow(b, new (string, bool, Action)[] { (Sound.On ? "SOUND ON" : "SOUND OFF", Sound.On, Sound.Toggle) });
    }

    void ShowScreen(string s)
    {
        screen = screen == s ? "edit" : s;
        screenIn = 0; screenVel = 0;
        Glitch(screen == "edit" ? "fold" : "unfold");
        Invalidate();
    }

    /// Body metal (SILVER / BLACK / WHITE) and dot colour, like the camera app's BODY and DOTS.
    void ApplySkin(int b, int d, bool save = true)
    {
        bodyIdx = Math.Clamp(b, 0, BodyNames.Length - 1); dotIdx = Math.Clamp(d, 0, 5);
        (int face, int dot, int lip) = bodyIdx switch { 1 => (30, 20, 72), 2 => (206, 190, 238), _ => (94, 84, 150) };
        BodyC = Color.FromArgb(face, face, face); Lip = Color.FromArgb(lip, lip, lip);
        Lit = DotColors[dotIdx]; Skin.Dot = Lit;
        Bitmap tile = null;
        if (BodyFiles[bodyIdx] is string k)
            try
            {
                // the same surface tiles as the iPhone (metal grain, crinkle paint, carbon, leather)
                using var src = new Bitmap(Path.Combine(AppContext.BaseDirectory, "Skins", "skin_" + k + ".jpg"));
                int n = Math.Max(64, S(256));
                tile = new Bitmap(src, n, n);
                long r = 0, gg = 0, bb = 0;
                for (int y = 0; y < n; y += 8) for (int x = 0; x < n; x += 8) { var c = tile.GetPixel(x, y); r += c.R; gg += c.G; bb += c.B; }
                int cnt = (n / 8) * (n / 8);
                BodyC = Color.FromArgb((int)(r / cnt), (int)(gg / cnt), (int)(bb / cnt));
                Lip = Color.FromArgb(Math.Min(255, BodyC.R + 50), Math.Min(255, BodyC.G + 50), Math.Min(255, BodyC.B + 50));
            }
            catch { tile = null; }
        if (tile == null)
        {
            tile = new Bitmap(3, 3);
            for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) tile.SetPixel(x, y, BodyC);
            tile.SetPixel(1, 1, Color.FromArgb(dot, dot, dot));
        }
        body?.Dispose(); body = new TextureBrush(tile);
        BackColor = BodyC;
        barGrid?.Dispose(); barGrid = null; cells.Clear();
        if (save) try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(Path.Combine(Store.ConfigDir, "skin"), bodyIdx + "," + dotIdx); } catch { }
        Invalidate();
    }

    void ToggleSettings()
    {
        if (page == "settings") { page = "tools"; Sound.Play("fold"); }
        else { page = "settings"; panelScroll = panelTarget = 0; Glitch("unfold"); }
        Invalidate();
    }

    void Header(PanelBuild b)
    {
        int right = b.C;
        void Add(string s, bool solid, Action go)
        {
            int w = EPix.W(s) + 14, x = right - w;
            if (solid) b.Head.Pill(x, 1, w, 15); else b.Head.Ring(x, 1, w, 15, EPix.Mid);
            b.Head.Text(s, x + 7, 5, solid ? EPix.None : EPix.On);
            b.HeadHits.Add(new Hit { R = new RectangleF(x * Q - S(4f), -S(6f), w * Q + S(8f), HeadRows * Q + S(6f)), Click = go });
            right = x - 5;
        }
        Add(group == "SAVE" ? "RESET ALL" : "RESET", false, ResetGroup);
        switch (group)
        {
            case "GRADING": Add("PRO", GradePro, TogglePro); break;
            case "LIGHTING":
                Add("AUTO", true, Auto);
                Add("CLIP", clipView, () => { clipView = !clipView; Sound.Play(clipView ? "unfold" : "fold"); Render(); Dirty(L.Panel); });
                break;
            case "CURVE":
                Add("DONE", true, () => OpenGroup("LIGHTING"));
                Add(recipe.IsFree(Mode) ? "5 POINTS" : "FREE", recipe.IsFree(Mode), ToggleFree);
                break;
            case "CROP":
                Add("FLIP", false, () => Step("flip", () => recipe.Mirror()));
                Add("ROTATE", false, () => Step("rotate", () => recipe.Turn()));
                break;
        }
    }

    int nameW;

    void Tools(PanelBuild b, float room)
    {
        var ps = group is "GRADING" or "MASK" ? Array.Empty<Param>() : Engine.Params(group, Mode);
        nameW = (ps.Length == 0 ? 0 : ps.Max(p => EPix.W(p.Name))) + (group == "COLOR" ? 15 : 7);
        switch (group)
        {
            case "CURVE": Curve(b, room); break;
            case "GRADING": Grade(b); break;
            case "MASK": MaskTools(b); break;
            case "COLOR":
                // white balance and saturation, then the colour mix (HUE / SAT / LUM per colour)
                foreach (var p in ps.Take(4)) Slider(b, p);
                b.Y += 6;
                Tabs(b, Engine.Modes(group), Mode, i => { mode[group] = i; Glitch("tab" + i); });
                foreach (var p in ps.Skip(4)) Slider(b, p);
                break;
            case "TONE FX":
                // FILTER (glass in front of the lens) first, then the LUTs as a grid under it
                Slider(b, ps[0]); b.Y += 2;
                Flow(b, Engine.MistNames.Select((n, i) => (n, recipe.Mist == i, (Action)(() => Step("glass" + (i % 4), () => recipe.Mist = i)))).ToArray());
                b.Y += 6;
                Slider(b, ps[1]);
                b.ThumbsTop = b.Y * Q + S(4f);
                break;
            case "STYLE":
                Slider(b, ps[0]); b.Y += 2;
                Flow(b, Engine.FxNames.Select((n, i) => (n, recipe.Fx == i, (Action)(() => Step("bit" + (i % 5), () => recipe.Fx = i)))).ToArray());
                break;
            case "WATERMARK":
                Slider(b, ps[0]); b.Y += 2;
                Flow(b, Engine.MarkNames.Select((n, i) => (n, recipe.Mark == i, (Action)(() => Step("stamp" + (i % 5), () => recipe.Mark = i)))).ToArray());
                if (recipe.Mark >= 3)
                {
                    b.Y += 4;
                    Flow(b, Mark.Themes.Select((n, i) => (n, recipe["MKT"] == i, (Action)(() => Step("stamp" + (i % 5), () => recipe["MKT"] = i)))).ToArray());
                }
                break;
            case "CROP":
            {
                Slider(b, ps[0]); b.Y += 2;
                var keys = new List<(string, bool, Action)>();
                bool free = recipe.Fw >= 0, held = recipe.Lock;
                keys.Add(("FREE", free && !held, () => LooseCrop(false)));
                keys.Add(("LOCK", free && held, () => LooseCrop(true)));
                for (int i = 0; i < Engine.Ratios.Length; i++)
                {
                    int k = i;
                    keys.Add((Engine.Ratios[i].Item1, !free && recipe.Ratio == i, () => Step("ratio" + (k % 5), () => { recipe.SquareUp(); recipe.Ratio = k; })));
                }
                Flow(b, keys.ToArray());
                break;
            }
            case "SAVE":
            {
                b.Y += 2;
                b.Body.Text("THE ORIGINAL IS KEPT", 0, b.Y, EPix.Mid); b.Y += 12;
                Flow(b, new (string, bool, Action)[]
                {
                    ("SAVE COPY", true, () => Export(store.Edits, "SAVED IN EDITS")),
                    ("→ IPHONE", false, () => Export(store.Outbox, "WAITING FOR THE IPHONE")),
                });
                b.Y += 8;
                b.Body.Text("PRESETS", 0, b.Y, EPix.Mid); b.Y += 12;
                var keys = new List<(string, bool, Action)> { ("+ NEW", false, AddPreset), ("COPY", false, () => { clipboard = recipe.Style(); Tell("EDIT COPIED", "copy"); }),
                    ("PASTE", false, () => { if (clipboard != null) Step("paste", () => recipe = recipe.Wear(clipboard)); else Tell("NOTHING COPIED YET", "no"); }) };
                if (presetSel >= 0 && presetSel < presets.Count) keys.Add(("DELETE", false, () => { presets.RemoveAt(presetSel); presetSel = -1; SavePresets(); Sound.Play("bin"); Dirty(L.Panel); }));
                Flow(b, keys.ToArray());
                if (presets.Count > 0)
                {
                    b.Y += 2;
                    Flow(b, presets.Select((p, i) => ($"MY {i + 1}", presetSel == i, (Action)(() => { presetSel = i; Step("mine" + (i % 4), () => recipe = recipe.Wear(presets[i])); }))).ToArray());
                }
                break;
            }
            default:
                foreach (var p in ps) Slider(b, p);
                break;
        }
    }

    void LooseCrop(bool lk)
    {
        if (shown == null) return;
        float w = shownWhole ? shown.Width : imgW, h = shownWhole ? shown.Height : imgH;
        Step(lk ? "lock" : "free", () => { if (recipe.Fw >= 0) recipe.Lock = lk; else recipe.Loosen(w, h, lk); });
    }

    static string ValueText(Param p, int v)
    {
        var sign = v > 0 && p.Lo < 0 ? "+" : "";
        if (p.Div == 1) return sign + v;
        return sign + (v / (double)p.Div).ToString(p.Div >= 20 ? "0.00" : "0.0");
    }

    void Slider(PanelBuild b, Param p, int? name = null, int def0 = int.MinValue)
    {
        const int row = 18;
        int def = def0 != int.MinValue ? def0 : (p.Key[0] == '@' ? Recipe.MaskDef(p.Key[(p.Key.IndexOf(':') + 1)..]) : Recipe.Def(p.Key));
        int v = recipe[p.Key], o = b.Y + row / 2, x = 0;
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
        int zero = p.Lo < 0 && def == 0 ? x0 + n / 2 : x0 + (int)Math.Round((def - p.Lo) / (double)(p.Hi - p.Lo) * n);
        for (int k = x0; k <= x0 + n; k++) b.Body.Set(k, o, moved && k >= Math.Min(pos, zero) && k <= Math.Max(pos, zero) ? tint : EPix.Low);
        if (p.Lo < 0) { b.Body.Set(zero, o - 2, EPix.Low); b.Body.Set(zero, o + 2, EPix.Low); }
        foreach (var k in new[] { -2, -1, 1, 2 }) b.Body.Set(pos + k, o, EPix.None);
        for (int j = -5; j <= 5; j++) b.Body.Set(pos, o + j, EPix.Hi);
        b.Hits.Add(new Hit { R = new RectangleF(0, b.Y * Q, b.C * Q, row * Q), Kind = Kind.Slider, P = p, Len = n * Q, Key = p.Key, Zone = def });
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
            b.Hits.Add(new Hit { R = new RectangleF(x * Q, b.Y * Q - S(3f), w * Q, 13 * Q + S(6f)), Click = () => { go(k); Invalidate(); } });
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
            b.Hits.Add(new Hit { R = new RectangleF(x * Q - S(2f), b.Y * Q - S(3f), w * Q + S(4f), 13 * Q + S(6f)), Click = () => { go(); Invalidate(); } });
            x += w + 4;
        }
        b.Y += 17;
    }

    // MARK: masks (panel)

    void MaskHeader(PanelBuild b)
    {
        var list = recipe.Masks;
        if (list.Count == 0) { b.Head.Text("NEW MASK", 0, 5, EPix.On); return; }
        int show = EPix.W("SHOW") + 12, room = b.C - show - 6, w = Math.Min(23, room / (list.Count + 1) - 3), x = 0;
        void Chip(bool on, Action go)
        {
            if (on) b.Head.Pill(x, 1, w, 17); else b.Head.Ring(x, 1, w, 17, EPix.Low);
            b.HeadHits.Add(new Hit { R = new RectangleF(x * Q - S(2f), -S(6f), w * Q + S(4f), HeadRows * Q + S(6f)), Click = () => { go(); Invalidate(); } });
        }
        for (int i = 0; i < list.Count; i++)
        {
            bool on = i == maskSel && !maskPick; int k = i;
            Chip(on, () => { maskSel = k; maskPick = false; maskArm = -1; Sound.Play("tab" + (k % 4)); });
            int side = Math.Min(13, w - 4), ox = x + (w - side) / 2;
            for (int j = 0; j < side; j++) for (int qx = 0; qx < side; qx++)
            {
                double px = qx / (double)(side - 1) * 2 - 1, py = j / (double)(side - 1) * 2 - 1, a = Strength(list[i].Type, px, py);
                if (a > 0.62 || (a > 0.22 && (qx + j) % 2 == 0)) b.Head.Set(ox + qx, 3 + j + (13 - side) / 2, on ? EPix.None : EPix.On);
            }
            x += w + 3;
        }
        Chip(maskPick, () => { maskPick = true; maskArm = -1; Sound.Play("unfold"); });
        for (int i = -3; i <= 3; i++) { b.Head.Set(x + w / 2 + i, 9, maskPick ? EPix.None : EPix.On); b.Head.Set(x + w / 2, 9 + i, maskPick ? EPix.None : EPix.On); }
        int sx = b.C - show;
        if (maskShow) b.Head.Pill(sx, 2, show, 15); else b.Head.Ring(sx, 2, show, 15, EPix.Mid);
        b.Head.Text("SHOW", sx + 6, 6, maskShow ? EPix.None : EPix.On);
        b.HeadHits.Add(new Hit { R = new RectangleF(sx * Q - S(4f), -S(6f), show * Q + S(8f), HeadRows * Q + S(6f)), Click = () => { maskShow = !maskShow; Sound.Play(maskShow ? "before" : "after"); Invalidate(); } });
    }

    static double Strength(int k, double x, double y)
    {
        double S(double t) { double q = Math.Clamp(t, 0, 1); return q * q * (3 - 2 * q); }
        switch (k)
        {
            case 0: return S((y + 0.75) / 1.5);
            case 1: return S((1 - Math.Sqrt((x / 0.82) * (x / 0.82) + (y / 0.92) * (y / 0.92))) / 0.75);
            case 2: { double a = Math.Abs(Math.Atan2(x, y + 1.05)), r = Math.Sqrt(x * x + (y + 1.05) * (y + 1.05)); return S((1 - a / 0.62) / 0.6) * S((1 - r / 2.15) / 0.35); }
            case 5: return S((1 - Math.Abs(y) / 0.42) / 0.55);
            case 6: { double a = Math.Atan2(y, x), r = Math.Sqrt(x / 0.95 * (x / 0.95) + y / 0.85 * (y / 0.85)), edge = 0.62 + 0.16 * Math.Sin(a * 3) + 0.06 * Math.Cos(a * 5); return S((edge - r) / 0.12 + 0.5); }
            default: return Math.Abs(x) < 0.9 ? S((1 - Math.Abs(y - Math.Sin(x * 3.2) * 0.38) / 0.42) / 0.6) : 0;
        }
    }

    void MaskTools(PanelBuild b)
    {
        var m = Cur;
        if (m == null || maskPick) { PickMask(b); return; }
        b.Y += 2;
        Tabs(b, new[] { "SHAPE", "LIGHT", "COLOR", "DETAIL" }, maskTab, i => { maskTab = i; Glitch("tab" + i); });
        // a joined mask (ADD / SUBTRACT / INTERSECT) has its own shape, but the light, colour and detail of the mask it joins
        int i0 = maskTab == 0 ? maskSel : MaskHead(maskSel);
        Param Pm(string n, string k = null, int lo = -100, int hi = 100, int div = 1) => new Param(n, "@" + i0 + ":" + (k ?? n), lo, hi, div);
        if (i0 != maskSel) { b.Body.Text("SETTINGS OF MASK " + (i0 + 1) + " (JOINED)", 0, b.Y + 2, EPix.Mid); b.Y += 12; }
        var ps = maskTab switch
        {
            0 => (m.Type == 3 ? new[] { Pm("SIZE", lo: 4, hi: 100) } : Array.Empty<Param>())
                 .Concat(new[] { Pm(m.Type == 6 ? "FEATHER" : "EDGE", "EDGE", lo: 0), Pm("EXPAND"), Pm("FALLOFF"), Pm("DENSITY", "AMT", 0) })
                 .Concat(m.Type == 1 ? new[] { Pm("ROUND", lo: 0) } : Array.Empty<Param>())
                 .Concat(m.Rg == 1 ? new[] { Pm("LUM LOW", "RLOW", 0), Pm("LUM HIGH", "RHIGH", 0), Pm("SOFT", "RSOFT", 0) }
                       : m.Rg == 2 ? new[] { Pm("HUE", "RHUE", 0, 360), Pm("WIDTH", "RWIDTH", 0), Pm("SOFT", "RSOFT", 0) } : Array.Empty<Param>()).ToArray(),
            1 => new[] { Pm("EXPOSURE", "EXP", div: 20), Pm("CONTRAST"), Pm("HIGHLIGHT"), Pm("SHADOW") },
            2 => new[] { Pm("TEMP"), Pm("TINT"), Pm("SATURATION") },
            _ => new[] { Pm("CLARITY"), Pm("SHARPEN", lo: 0), Pm("BLUR", lo: 0) },
        };
        nameW = ps.Max(p => EPix.W(p.Name)) + 7;
        foreach (var p in ps) Slider(b, p);
        if (maskTab != 0) return;
        b.Y += 3;
        var keys = new List<(string, bool, Action)>();
        if (m.Type == 6)
        {
            if (lassoOpen) keys.Add(("CLOSE", true, CloseLasso));
            keys.Add(("SNAP", lassoSnap, () => { lassoSnap = !lassoSnap; Sound.Play(lassoSnap ? "unfold" : "fold"); Dirty(L.Panel); }));
        }
        keys.Add(("JOIN: " + Mask.Ops[Math.Clamp(m.Op, 0, 3)], m.Op != 0, () =>
        {
            if (maskSel == 0) { Tell("JOIN NEEDS A MASK BEFORE IT", "no"); return; }
            Step("tab" + maskSel % 4, () => Cur.Op = (Cur.Op + 1) % 4);
        }));
        keys.Add(("RANGE: " + Mask.Ranges[Math.Clamp(m.Rg, 0, 2)], m.Rg != 0, () => Step("tab" + (Cur.Rg + 1) % 3, () => Cur.Rg = (Cur.Rg + 1) % 3)));
        keys.Add(("DOTS: " + InkNames[Math.Clamp(maskInk, 0, 3)], false, () => { maskInk = (maskInk + 1) % 4; maskShow = true; Sound.Play("tap"); Invalidate(); }));
        Flow(b, keys.Concat(new (string, bool, Action)[]
        {
            ("INVERT", m.Inv, () => Step("flip", () => Cur.Inv = !Cur.Inv)),
            ("COPY", false, () => Step("copy", () => { recipe.Masks.Add(Cur.Copy()); maskSel = recipe.Masks.Count - 1; })),
            ("DELETE", false, () => Step("bin", () => { lassoOpen = false; recipe.Masks.RemoveAt(maskSel); maskSel = Math.Max(0, maskSel - 1); maskPick = recipe.Masks.Count == 0; })),
        }).ToArray());
        b.Y += 2;
        var hint = m.Type == 3 ? "PAINT ON THE PHOTO" : m.Type == 6 ? (lassoOpen ? (lassoSnap ? "CLICK POINTS • SNAPS TO EDGES • CLICK THE FIRST TO CLOSE" : "CLICK POINTS • CLICK THE FIRST TO CLOSE") : "DRAG THE CORNERS OR THE MIDDLE") : "DRAG THE POINTS ON THE PHOTO";
        b.Body.Text(hint, 0, b.Y + 2, EPix.Mid); b.Y += 12;
    }

    void PickMask(PanelBuild b)
    {
        int cols = 2, cw = b.C / cols, w = cw - 5, h = 42;
        var shades = Enumerable.Range(1, 8).Select(s => b.Body.Ink(Color.FromArgb((int)((0.16 + s / 8.0 * 0.84) * 255), Sk.On))).ToArray();
        for (int n = 0; n < Mask.Shown.Length; n++)
        {
            int kind = Mask.Shown[n];
            int x0 = (n % cols) * cw, y0 = 5 + (n / cols) * (h + 20); bool armed = maskArm == kind; double half = (h - 3) / 2.0;
            for (int j = 0; j < h - 2; j++) for (int i = 0; i < w - 4; i++)
            {
                double px = (i - (w - 5) / 2.0) / half, py = (j - half) / half, a = Strength(kind, px, py);
                if (a > 0.05) b.Body.Set(x0 + 2 + i, y0 + j, shades[Math.Clamp((int)Math.Ceiling(a * 8) - 1, 0, 7)]);
            }
            if (armed)
            {
                for (int i = 0; i < w; i++) { b.Body.Set(x0 + i, y0 - 4, EPix.On); b.Body.Set(x0 + i, y0 + h + 13, EPix.On); }
                for (int j = -3; j < h + 13; j++) { b.Body.Set(x0, y0 + j, EPix.On); b.Body.Set(x0 + w - 1, y0 + j, EPix.On); }
            }
            var nm = Mask.Name(kind);
            b.Body.Text(nm, x0 + (w - EPix.W(nm)) / 2, y0 + h + 3, armed ? EPix.On : EPix.Mid);
            int k = kind;
            b.Hits.Add(new Hit { R = new RectangleF(x0 * Q - S(2f), (y0 - 5) * Q, cw * Q, (h + 20) * Q), Key = "maskkind:" + k, Click = () => { maskArm = maskArm == k ? -1 : k; if (maskArm >= 0) Tell(k == 3 ? "NOW PAINT ON THE PHOTO" : k == 6 ? "NOW CLICK POINTS ON THE PHOTO" : "NOW DRAG ON THE PHOTO • OR CLICK TO DROP IT", null); Dirty(L.Panel); } });
        }
        b.Y = 5 + ((Mask.Shown.Length + cols - 1) / cols) * (h + 20);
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
        bool free = recipe.IsFree(md); var fin = recipe.FreeInput(md);
        double top0 = ph - 1;
        double Yc(double u) { float x = (float)Math.Clamp(u, 0, 1); return (1 - (free ? Core.CurveFree(fin, x) : Core.Curve(pts, x))) * top0; }
        double e = 1.0 / (pw - 1);
        for (int x = 0; x < pw; x++)
        {
            double u = x * e, v = Yc(u), slope = (Yc(u + e) - Yc(u - e)) / (Math.Min(1, u + e) - Math.Max(0, u - e)) * e;
            double k = Math.Sqrt(1 + slope * slope); int reach = (int)Math.Ceiling(2.2 * k);
            for (int rr = Math.Max(-3, (int)v - reach); rr <= Math.Min(ph + 2, (int)v + 1 + reach); rr++)
            {
                int a = (int)Math.Round(Math.Clamp(1.75 - Math.Abs(rr - v) / k, 0, 1) * 5);
                if (a > 0) b.Body.Set(left + x, up + rr, shades[a - 1]);
            }
        }
        var white = b.Body.Ink(Color.FromArgb(245, 245, 245));
        // FREE: the points where they are (click the graph to add one, drag to move, double-click to take it away)
        var spots = free
            ? recipe.FreePoints(md).Select((q, k) => (left + (int)Math.Round(q.X * (pw - 1)), my + (int)Math.Round((1 - q.Y) * top0), k == freeSel)).ToList()
            : Enumerable.Range(0, 5).Select(i => (left + i * (pw - 1) / 4, my + (int)Math.Round(Yc(i / 4.0)), i == point)).ToList();
        foreach (var (cx, cy, on) in spots)
        {
            int R = on ? 7 : 4;
            for (int dy = -(R + 2); dy <= R + 2; dy++) for (int dx = -(R + 2); dx <= R + 2; dx++)
            {
                double z = Math.Sqrt(dx * dx + dy * dy); int px = cx + dx, py = cy + dy;
                if (px < 0 || py < 0 || px >= n || py >= rows || z > R + 1.4) continue;
                byte ink = z > R + 0.4 ? EPix.None : (on ? (z > R - 1.6 || z < 2.3 ? white : EPix.None) : shades[4]);
                b.Body.Set(px, top + py, ink);
            }
        }
        b.Y += rows + 3;
        if (free)
        {
            var q = recipe.FreePoints(md); int k = Math.Clamp(freeSel, 0, Math.Max(0, q.Count - 1));
            string t = q.Count == 0 ? "" : $"POINT {k + 1}/{q.Count}   IN {(int)Math.Round(q[k].X * 255)}   OUT {(int)Math.Round(q[k].Y * 255)}";
            b.Body.Text(t, 0, b.Y + 2, EPix.On);
            b.Body.Text("CLICK TO ADD · DRAG TO MOVE · DOUBLE-CLICK TO REMOVE", 0, b.Y + 12, EPix.Mid);
            b.Y += 22;
            return;
        }
        for (int i = 0; i < 5; i++)
        {
            int x = i * b.C / 5, w = (i + 1) * b.C / 5 - x - 1, v = (int)pts[i]; bool sel2 = i == point;
            string nm = Engine.Points[i], s = (v > 0 ? "+" : "") + v;
            if (sel2) b.Body.Pill(x, b.Y, w, 20);
            byte ink = sel2 ? EPix.None : (v != 0 ? EPix.On : EPix.Mid);
            b.Body.Text(nm, x + (w - EPix.W(nm)) / 2, b.Y + 2, ink); b.Body.Text(s, x + (w - EPix.W(s)) / 2, b.Y + 11, ink);
            int k = i;
            b.Hits.Add(new Hit { R = new RectangleF(x * Qp, b.Y * Qp, w * Qp, 20 * Qp), Click = () => { point = k; Sound.Play("point" + k); Dirty(L.Panel); } });
        }
        b.Y += 20;
        Slider(b, new Param(Engine.Points[point], md + "C" + Engine.Points[point]), EPix.W("SHADOW") + 7);
    }

    // MARK: grading

    /// The three colour wheels one under the other (easier to aim than three small ones side by side).
    bool GradePro => recipe["GPRO"] == 1;
    /// GRADING PRO: 7 wheels (GLOBAL + 6 zones, kept at 3…9) instead of SHADOW / MID / HIGH (0…2), as on the phone.
    void TogglePro()
    {
        bool on = !GradePro;
        Step(on ? "unfold" : "fold", () => recipe["GPRO"] = on ? 1 : 0);
        mode["GRADING"] = on ? 3 : 0; Glitch("tab0");
    }

    void GradePro7(PanelBuild b)
    {
        if (Mode < 3) mode["GRADING"] = 3;
        int cur = Mode; float W = b.C * Q, gap = S(12f), d = MathF.Floor(Math.Min(S(132f), (W - gap * 2) / 3)), gapY = S(30f);
        var names = new[] { "GLOBAL", "BLACK", "DARK", "SHADOW", "LIGHT", "HIGHLIGHT", "SPECULAR" };
        float top0 = b.Y * Q + S(4f), side = (W - d * 3 - gap * 2) / 2;
        for (int k = 0; k < 7; k++)
        {
            int z = k + 3, col = k == 0 ? 1 : (k - 1) % 3, row = k == 0 ? 0 : 1 + (k - 1) / 3;
            var r = new RectangleF(side + col * (d + gap), top0 + row * (d + gapY), d, d);
            b.Discs.Add((z, r));
            b.Hits.Add(new Hit { R = RectangleF.Inflate(r, S(4f), S(2f)), Kind = Kind.Wheel, Zone = z, Len = d / Wheel.N * ((Wheel.N - 1) / 2f - 5) });
            int w = EPix.W(names[k]), tx = Math.Clamp((int)Math.Round((r.X + d / 2) / Q) - w / 2, 0, b.C - w), ty = (int)Math.Ceiling((r.Bottom + S(6f)) / Q);
            b.Body.Text(names[k], tx, ty, z == cur ? EPix.On : EPix.Mid);
        }
        b.Y = (int)Math.Ceiling((top0 + 3 * d + 3 * gapY) / Q) + 4;
        int ci = cur - 3;
        string info = $"{names[ci]}   HUE {recipe[cur + "GH"]}   SAT {recipe[cur + "GS"]}   LUM {recipe[cur + "GL"]}";
        b.Body.Text(info, 0, b.Y, EPix.On); b.Y += 14;
        nameW = Math.Max(EPix.W("BALANCE"), EPix.W(names[ci] + " LUM")) + 7;
        Slider(b, new Param(names[ci] + " LUM", cur + "GL"));
        Slider(b, new Param("BLEND", "BLEND", 0, 100));
        Slider(b, new Param("BALANCE"));
    }

    void Grade(PanelBuild b)
    {
        if (GradePro) { GradePro7(b); return; }
        if (Mode > 2) mode["GRADING"] = 0;
        int cur = Mode; float W = b.C * Q, d = MathF.Floor(Math.Min(S(170f), W * 0.46f)), gapY = S(14f);
        var names = new[] { "SHADOW", "MID", "HIGH" };
        float top0 = b.Y * Q + S(4f);
        for (int z = 0; z < 3; z++)
        {
            var r = new RectangleF(S(2f), top0 + z * (d + gapY), d, d);
            b.Discs.Add((z, r));
            b.Hits.Add(new Hit { R = RectangleF.Inflate(r, S(4f), S(2f)), Kind = Kind.Wheel, Zone = z, Len = d / Wheel.N * ((Wheel.N - 1) / 2f - 5) });
            int tx = (int)Math.Ceiling((r.Right + S(18f)) / Q), ty = (int)Math.Round((r.Y + d / 2) / Q) - 12;
            bool on = z == cur;
            b.Body.Text(names[z], tx, ty, on ? EPix.On : EPix.Mid);
            int sat = recipe[z + "GS"], hue = recipe[z + "GH"], lum = recipe[z + "GL"];
            b.Body.Text("HUE " + hue, tx, ty + 11, on ? EPix.On : EPix.Low);
            b.Body.Text("SAT " + sat, tx, ty + 20, on ? EPix.On : EPix.Low);
            b.Body.Text("LUM " + lum, tx, ty + 29, on ? EPix.On : EPix.Low);
            int k = z;
            b.Hits.Add(new Hit { R = new RectangleF(tx * Q - S(4f), (ty - 3) * Q, (b.C - tx) * Q, 40 * Q), Click = () => { mode["GRADING"] = k; Sound.Play("ball" + k); Invalidate(); } });
        }
        b.Y = (int)Math.Ceiling((top0 + 3 * d + 2 * gapY) / Q) + 8;
        nameW = Math.Max(EPix.W("BALANCE"), EPix.W(names[cur] + " LUM")) + 7;
        Slider(b, new Param(names[cur] + " LUM", cur + "GL"));
        Slider(b, new Param("BLEND", "BLEND", 0, 100));
        Slider(b, new Param("BALANCE"));
    }

    void Marker(Graphics g, int z, RectangleF r)
    {
        float q = r.Width / Wheel.N; double R = (Wheel.N - 1) / 2.0;
        double sat = recipe[z + "GS"] / 100.0, hue = recipe[z + "GH"] / 360.0;
        int mx = (int)Math.Round(R + Math.Cos(hue * 2 * Math.PI) * (R - 5) * sat), my = (int)Math.Round(R - Math.Sin(hue * 2 * Math.PI) * (R - 5) * sat);
        using var ring = new GraphicsPath(); using var whiteP = new GraphicsPath(); using var inner = new GraphicsPath();
        void Dot(GraphicsPath p, int x, int y) { float k = q * 0.5f; p.AddEllipse(r.X + (x + 0.5f) * q - k, r.Y + (y + 0.5f) * q - k, k * 2, k * 2); }
        if (Mode == z)
            for (int y = 0; y < Wheel.N; y++) for (int x = 0; x < Wheel.N; x++)
            {
                double d = Math.Sqrt((x - R) * (x - R) + (y - R) * (y - R));
                if (d <= R + 0.35 && d > R - 0.65) Dot(ring, x, y);
            }
        for (int dy = -4; dy <= 4; dy++) for (int dx = -4; dx <= 4; dx++)
        {
            double d = Math.Sqrt(dx * dx + dy * dy);
            if (d <= 2) Dot(inner, mx + dx, my + dy); else if (d <= 3.2) Dot(whiteP, mx + dx, my + dy);
        }
        using (var b = new SolidBrush(Color.FromArgb(245, 245, 245))) g.FillPath(b, ring);
        using (var b = new SolidBrush(Color.FromArgb(4, 4, 4))) g.FillEllipse(b, r.X + (mx - 4) * q, r.Y + (my - 4) * q, q * 9, q * 9);
        using (var b = new SolidBrush(sat > 0 ? Wheel.Tone(hue, 1) : Color.FromArgb(18, 18, 18))) g.FillPath(b, inner);
        using (var b = new SolidBrush(Color.White)) g.FillPath(b, whiteP);
    }

    // MARK: LUT thumbnails

    void LutGrid(Graphics g, RectangleF r, RectangleF clip)
    {
        int cols = 3; float gap = S(8f), w = (r.Width - gap * (cols - 1)) / cols, h = w * 0.66f, lab = S(18f);
        lutMax = Math.Max(0, ((looks.Count + cols) / cols) * (h + lab + gap) - r.Height);
        lutScroll = Math.Clamp(lutScroll, 0, lutMax);
        // the grid scrolls only inside its own box: nothing slides up over the FILTER keys and sliders above it
        clip = RectangleF.Intersect(new RectangleF(r.X - S(4f), r.Y - S(4f), r.Width + S(8f), r.Height + S(4f)), clip);
        var keep = g.Save(); g.SetClip(clip, CombineMode.Intersect);
        int pk = recipe.Look + 1;
        Halo(g, "lut", recipe.Look, new RectangleF(r.X + (pk % cols) * (w + gap), r.Y + (pk / cols) * (h + lab + gap) - lutScroll, w, h), S(6f), L.Panel);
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
            var name = i < 0 ? "NONE" : looks[i].Name;
            float q = Q; int fit = Math.Max(1, (int)(w / (6 * q)));
            if (name.Length > fit) name = name[..fit];
            var px = new EPix((int)(w / q), 7, Sk); px.Text(name, (px.Cols - EPix.W(name)) / 2, 0, on ? EPix.On : EPix.Mid); px.Draw(g, cr.X, cr.Bottom + S(5f), q);
            int look = i;
            var hr = RectangleF.Intersect(new RectangleF(cr.X, cr.Y, w, h + lab), clip);
            if (hr.Height > 0) hits.Add(new Hit { R = hr, Click = () => Step("film" + ((look + 1) % 4), () => recipe.Look = look), Key = "lut" });
        }
        g.Restore(keep);
    }

    // MARK: the LED strip: the menu, as on the phone

    Bitmap barGrid; Size barGridSize;

    void DrawBar(Graphics g, RectangleF r)
    {
        float q = Q;
        using (var p = Round(new RectangleF(r.X, r.Y + S(1.5f), r.Width, r.Height), r.Height / 2)) using (var b = new SolidBrush(Color.FromArgb(178, 255, 255, 255))) g.FillPath(b, p);
        using (var p = Round(r, r.Height / 2)) using (var b = new SolidBrush(Color.FromArgb(3, 3, 3))) g.FillPath(b, p);
        int cols = (int)(r.Width / q);
        // the dim dot grid behind is drawn once
        var gs = new Size((int)r.Width, (int)(28 * q));
        if (barGrid == null || barGridSize != gs)
        {
            barGrid?.Dispose(); barGridSize = gs;
            barGrid = new Bitmap(gs.Width, gs.Height, PixelFormat.Format32bppPArgb);
            using var gg = Prep(Graphics.FromImage(barGrid));
            var grid = new EPix(cols, 28, Skin.Of(0)); var ink = grid.Ink(Color.FromArgb(20, 20, 20));
            for (int y = 0; y < 28; y++) for (int x = 0; x < cols; x++) grid.Set(x, y, ink);
            grid.Draw(gg, 0, 0, q);
        }
        var st = g.Save();
        using (var clip = Round(r, r.Height / 2)) g.SetClip(clip, CombineMode.Intersect);
        float gy = r.Y + (r.Height - 28 * q) / 2;
        g.DrawImageUnscaled(barGrid, (int)r.X, (int)gy);
        var px = new EPix(cols, 28, Skin.Of(0));
        var all = Engine.Groups.Concat(new[] { "LIBRARY", "BACKUP" }).ToArray();
        string cur = screen == "edit" ? group : screen.ToUpperInvariant();
        int wide = EPix.W(cur) + 36, each = Math.Max(26, Math.Min(44, (cols - 4 - wide) / Math.Max(1, all.Length - 1))), x0 = 2;
        foreach (var gName in all)
        {
            bool isScreen = gName is "LIBRARY" or "BACKUP";
            bool on = gName == cur && (isScreen || page != "tools" || !hidden);
            int w = gName == cur ? wide : each;
            if (on)
            {
                px.Pill(x0, 2, w, 24);
                px.Icon(EIcon.Of(gName), x0 + 10, 9, EPix.None);
                px.Run = glitch; px.Text(gName, x0 + 24, 10, EPix.None); px.Run = 0;
            }
            else if (gName == cur)
            {
                px.Ring(x0, 2, w, 24, EPix.Mid);
                px.Icon(EIcon.Of(gName), x0 + 10, 9, EPix.On);
                px.Text(gName, x0 + 24, 10, EPix.On);
            }
            else
            {
                bool t = Touched(gName); int c = x0 + w / 2;
                px.Icon(EIcon.Of(gName), c - 4, 9, t ? EPix.On : EPix.Mid);
                if (t) for (int k = -1; k <= 1; k++) px.Set(c + k, 22, EPix.On);
            }
            var gg2 = gName;
            hits.Add(new Hit { R = new RectangleF(r.X + x0 * q, r.Y, w * q, r.Height), Click = () => { if (gg2 == "LIBRARY" || gg2 == "BACKUP") ShowScreen(gg2.ToLowerInvariant()); else OpenGroup(gg2); }, Key = "bar" });
            x0 += w;
        }
        px.Draw(g, r.X, gy, q);
        g.Restore(st);
    }

    bool Touched(string g)
    {
        bool Any(IEnumerable<string> ks) => ks.Any(k => recipe[k] != Recipe.Def(k));
        return g switch
        {
            "CURVE" => Enumerable.Range(0, 4).Any(m => recipe.IsFree(m) || Any(Engine.Points.Select(p => m + "C" + p))),
            "COLOR" => Any(new[] { "TEMP", "TINT", "VIBRANCE", "SATURATION" }) || Enumerable.Range(0, 3).Any(m => Any(Engine.Hues.Select(h => m + "X" + h))),
            "GRADING" => Any(Enumerable.Range(0, 10).SelectMany(z => new[] { z + "GS", z + "GL" }).Concat(new[] { "BLEND", "BALANCE" })),
            "MASK" => recipe.Masks.Count > 0,
            "TONE FX" => recipe.Look >= 0 || recipe.Mist > 0,
            "STYLE" => recipe.Fx > 0,
            "CROP" => recipe.Geometry,
            "WATERMARK" => recipe.Mark > 0,
            "SAVE" => false,
            "LIBRARY" or "BACKUP" => false,
            _ => Any(Engine.Params(g, 0).Select(p => p.Key)),
        };
    }

    // MARK: photos on the left

    /// GALLERY ×1 → ×2 → OFF → ×1: one column, two columns, or away so the photo fills more of the window.
    void NextGallery()
    {
        if (!stripShown) { stripShown = true; stripCols = 1; }
        else if (stripCols == 1) stripCols = 2;
        else stripShown = false;
        folderMenu = false;
        Sound.Play(stripShown ? "unfold" : "fold");
        try { Directory.CreateDirectory(Store.ConfigDir); File.WriteAllText(Path.Combine(Store.ConfigDir, "gallery"), stripShown ? stripCols.ToString() : "0"); } catch { }
        // keep the photo being edited in view
        if (stripShown && sel >= 0) { float th = stripCols == 2 ? S(112f) : S(102f); stripTarget = Math.Max(0, (sel / stripCols) * (th + S(10f)) - S(120f)); stripScroll = stripTarget; }
        Invalidate();
        foreach (var l in layers.Values) l.Dirty = true;
    }

    void DrawStrip(Graphics g, RectangleF r)
    {
        float p = P(1.5f), ih = S(38f);
        var imp = new RectangleF(r.X, r.Bottom - ih, r.Width, ih);
        // one long screen: the name and the count at its top, the photos under them
        var scr = new RectangleF(r.X, r.Y, r.Width, imp.Y - S(12f) - r.Y);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        ScreenBox(g, scr, S(20f), Color.Black);
        var head = new RectangleF(scr.X, scr.Y, scr.Width, S(34f));
        var name = view == null ? "ALL PHOTOS" : Path.GetFileName(view.TrimEnd(Path.DirectorySeparatorChar)).ToUpperInvariant();
        var cnt = files.Count.ToString();
        float cw = Dots.Width(cnt, p);
        Dots.Draw(g, (folderMenu ? "▴ " : "▾ ") + Dots.Fit(name, head.Width - S(44f) - cw, p), head.X + S(14f), head.Y + (head.Height - Dots.Height(p)) / 2, p, folderMenu ? Red : Lit);
        Dots.Draw(g, cnt, head.Right - S(14f) - cw, head.Y + (head.Height - Dots.Height(p)) / 2, p, Dim);
        hits.Add(new Hit { R = head, Key = "head", Click = () => { folderMenu = !folderMenu; menuScroll = 0; Sound.Play(folderMenu ? "unfold" : "fold"); Dirty(L.Strip); } });
        // a row of dots under the name
        using (var rb = new SolidBrush(Color.FromArgb(110, Lit)))
            for (float rx = head.X + S(14f); rx < head.Right - S(14f); rx += S(5f)) g.FillEllipse(rb, rx - S(0.8f), head.Bottom - S(0.8f), S(1.6f), S(1.6f));

        ScreenBox(g, imp, imp.Height / 2, Color.FromArgb(10, 10, 10));
        Dots.Center(g, "+ IMPORT", imp, p, Color.FromArgb(205, 205, 205));
        hits.Add(new Hit { R = imp, Click = PickFiles });

        float pad = S(12f);
        var list = new RectangleF(scr.X + pad, head.Bottom + S(10f), scr.Width - pad * 2, scr.Bottom - S(10f) - head.Bottom - S(10f));
        int cols = stripCols;
        float gap = S(10f), colW = (list.Width - gap * (cols - 1)) / cols, th = MathF.Round(cols == 2 ? colW * 0.8f : list.Width * 0.68f);
        int rows = (files.Count + cols - 1) / cols;
        float max = Math.Max(0, rows * (th + gap) - gap - list.Height);
        stripTarget = Math.Clamp(stripTarget, 0, max); stripScroll = Math.Clamp(stripScroll, 0, max);
        var st = g.Save();
        // the photos slide under the screen's edge: clip to its inside
        using (var inside = Round(new RectangleF(scr.X + S(3f), head.Bottom + S(3f), scr.Width - S(6f), scr.Bottom - head.Bottom - S(6f)), S(16f))) g.SetClip(inside, CombineMode.Intersect);
        if (files.Count == 0)
        {
            var lines = store.Root.Length == 0 ? new[] { "PICK THE", "BACKUP FOLDER", "(TOP RIGHT)" } : new[] { "NO PHOTOS", "BACK UP FROM", "THE IPHONE", "OR DROP HERE" };
            for (int i = 0; i < lines.Length; i++) Dots.Draw(g, lines[i], list.X + S(4f), list.Y + i * S(16f), P(1.25f), Color.FromArgb(225, 225, 225));
        }
        RectangleF Cell0(int i) => new(MathF.Round(list.X + (i % cols) * (colW + gap)), MathF.Round(list.Y + (i / cols) * (th + gap) - stripScroll), MathF.Round(colW), th);
        // the halo first: the photos paint over its inside
        if (sel >= 0 && sel < files.Count) Halo(g, "strip", sel, Cell0(sel), S(10f), L.Strip);
        int first = Math.Max(0, ((int)(stripScroll / (th + gap)) - 1) * cols), last = Math.Min(files.Count - 1, ((int)((stripScroll + list.Height) / (th + gap)) + 2) * cols - 1);
        using var rim = new SolidBrush(Rim); using var led = new SolidBrush(Led); using var dark = new SolidBrush(Color.FromArgb(14, 14, 14));
        for (int i = first; i <= last; i++)
        {
            var cr = Cell0(i);
            if (i != sel) using (var path = Round(RectangleF.Inflate(cr, S(1f), S(1f)), S(11f))) g.FillPath(rim, path);
            var c = Cell(files[i], (int)cr.Width, (int)cr.Height);
            if (c != null) g.DrawImageUnscaled(c, (int)cr.X, (int)cr.Y);
            else
            {
                using (var path = Round(cr, S(10f))) g.FillPath(dark, path);
                if (Store.Videos.Contains(Path.GetExtension(files[i]).ToLowerInvariant())) Dots.Center(g, "VIDEO", cr, P(1.25f), Dim);
            }
            if (saved.ContainsKey(files[i])) g.FillEllipse(led, cr.Right - S(13f), cr.Y + S(6f), S(7f), S(7f));
            int k2 = i;
            hits.Add(new Hit { R = RectangleF.Intersect(cr, RectangleF.Inflate(list, 0, S(8f))), Click = () => Open(k2), Key = "strip" });
        }
        g.Restore(st);
        hits.Insert(0, new Hit { R = list, Key = "strip" });
    }

    void DrawMenu(Graphics g)
    {
        var head = new RectangleF(stripRect.X, stripRect.Y, stripRect.Width, S(32f));
        float p = P(1.5f);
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
        var menu = new RectangleF(head.X, head.Bottom + S(8f), S(300f), Math.Min(items.Count * row + S(12f), stripRect.Height - S(60f)));
        ScreenBox(g, menu, S(12f), Color.FromArgb(10, 10, 10));
        hits.Add(new Hit { R = menu, Key = "menu" });
        var ms = g.Save(); g.SetClip(menu);
        menuScroll = Math.Clamp(menuScroll, 0, Math.Max(0, items.Count * row + S(12f) - menu.Height));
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

    Hit At(Point p)
    {
        foreach (var list in new[] { overlay, layers[L.Title].Hits, layers[L.Bar].Hits, layers[L.Strip].Hits })
        {
            var h = list.LastOrDefault(x => x.R.Contains(p)); if (h != null) return h;
        }
        if (screen != "edit") return layers[L.Screen].Hits.LastOrDefault(x => x.R.Contains(p));
        if (panelIn > 0.5f)
        {
            var ph = layers[L.Panel].Hits;
            var h = ph.LastOrDefault(x => x.R.Contains(p) && x.Key != "panel");
            h ??= ph.LastOrDefault(x => x.Kind == Kind.Slider && RectangleF.Inflate(x.R, S(18f), S(3f)).Contains(p));
            h ??= ph.LastOrDefault(x => x.R.Contains(p));
            if (h != null) return h;
        }
        return layers[L.Photo].Hits.LastOrDefault(x => x.R.Contains(p)) ?? layers[L.Screen].Hits.LastOrDefault(x => x.R.Contains(p));
    }

    void Keep() { if (!kept) { kept = true; Push(); } }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (folderMenu && h?.Key != "menu" && h?.Key != "head") { folderMenu = false; Sound.Play("fold"); Dirty(L.Strip); return; }
        down = h; downAt = e.Location; button = e.Button; axis = 0; kept = false; knob = null;
        if (h?.Click != null && h.R.Width < S(320f) && h.R.Height < S(120f)) { pulses.Add((h.R, DateTime.Now)); if (pulses.Count > 6) pulses.RemoveAt(0); }
        scroll0 = h?.Key == "lut" ? lutScroll : h?.Key == "strip" ? stripTarget : h?.Key == "lib" ? libTarget : panelTarget;
        if (h == null) return;
        if (e.Button == MouseButtons.Right) return;
        switch (h.Kind)
        {
            case Kind.Slider: v0 = recipe[h.P.Key]; fineAcc = 0; fineLast = 0; fineNow = 1; break;
            case Kind.Curve when recipe.IsFree(Mode):
            {
                float side = h.Zone, wdt = h.R.Width, plotTop = h.R.Y + (h.R.Height - h.Len) / 2;
                float u = (e.X - h.R.X - side) / Math.Max(1, wdt - side * 2), w = 1 - (e.Y - plotTop) / Math.Max(1, h.Len);
                free0 = new PointF(u, w); freeIdx = -1;
                var pts = recipe.FreePoints(Mode); double best = 22 * Q / 2.0 + 10;
                for (int k = 0; k < pts.Count; k++)
                {
                    double dd = Math.Sqrt(Math.Pow((pts[k].X - u) * (wdt - side * 2), 2) + Math.Pow((pts[k].Y - w) * h.Len, 2));
                    if (dd < best) { best = dd; freeIdx = k; }
                }
                if (freeIdx >= 0) { freeStart = pts[freeIdx]; if (freeSel != freeIdx) { freeSel = freeIdx; Sound.Play("point" + freeIdx % 5); Dirty(L.Panel); } }
                break;
            }
            case Kind.Curve:
            {
                float side = h.Zone, wdt = h.R.Width;
                int i = Math.Clamp((int)Math.Round((e.X - h.R.X - side) / Math.Max(1, wdt - side * 2) * 4), 0, 4);
                if (point != i) { point = i; Sound.Play("point" + i); Dirty(L.Panel); }
                v0 = recipe[Mode + "C" + Engine.Points[point]];
                break;
            }
            case Kind.Wheel:
                if (Mode != h.Zone) { mode["GRADING"] = h.Zone; Sound.Play("ball" + h.Zone % 3); Dirty(L.Panel); }
                v0 = recipe[h.Zone + "GS"]; a0 = recipe[h.Zone + "GH"];
                break;
            case Kind.Crop: CropGrab(e.Location); break;
            case Kind.Photo:
                pan0 = pan;
                if (Masking && !comparing) { if (maskArm >= 0) DrawMask(e.Location); else MaskGrab(e.Location); }
                break;
        }
    }

    // crop: which part of the frame the mouse has
    void CropGrab(Point p)
    {
        if (!shownWhole || imgW == 0) { down = null; return; }
        float k = imgRect.Width / imgW;
        var f0 = recipe.Frame(imgW, imgH);
        var f = new RectangleF(imgRect.X + f0.X * k, imgRect.Y + f0.Y * k, f0.Width * k, f0.Height * k);
        cropStart = f0;
        float near = S(30f), inX = Math.Min(near, f.Width * 0.3f), inY = Math.Min(near, f.Height * 0.3f);
        cl = cr = ct = cb = false;
        if (p.X > f.Left - near && p.X < f.Right + near && p.Y > f.Top - near && p.Y < f.Bottom + near)
        {
            cl = p.X < f.Left + inX; cr = p.X > f.Right - inX; ct = p.Y < f.Top + inY; cb = p.Y > f.Bottom - inY;
        }
    }

    RectangleF CropMoved(float dx, float dy)
    {
        float k = imgRect.Width / imgW; dx /= k; dy /= k;
        var f = cropStart; float W = imgW, H = imgH, small = S(30f) / k;
        bool sides = cl || cr || ct || cb;
        if (!sides) return new RectangleF(Math.Clamp(f.X + dx, 0, W - f.Width), Math.Clamp(f.Y + dy, 0, H - f.Height), f.Width, f.Height);
        if (!recipe.ShapeHeld)
        {
            float x0 = f.Left, x1 = f.Right, y0 = f.Top, y1 = f.Bottom;
            if (cl) x0 = Math.Clamp(x0 + dx, 0, x1 - small);
            if (cr) x1 = Math.Clamp(x1 + dx, x0 + small, W);
            if (ct) y0 = Math.Clamp(y0 + dy, 0, y1 - small);
            if (cb) y1 = Math.Clamp(y1 + dy, y0 + small, H);
            return new RectangleF(x0, y0, Math.Max(1, x1 - x0), Math.Max(1, y1 - y0));
        }
        float sum = 0, n = 0;
        if (cl) { sum += 1 - dx / f.Width; n++; }
        if (cr) { sum += 1 + dx / f.Width; n++; }
        if (ct) { sum += 1 - dy / f.Height; n++; }
        if (cb) { sum += 1 + dy / f.Height; n++; }
        float midX = f.X + f.Width / 2, midY = f.Y + f.Height / 2;
        float roomX = cl ? f.Right : (cr ? W - f.Left : 2 * Math.Min(midX, W - midX));
        float roomY = ct ? f.Bottom : (cb ? H - f.Top : 2 * Math.Min(midY, H - midY));
        float most = Math.Min(roomX / f.Width, roomY / f.Height), least = Math.Min(most, small / Math.Min(f.Width, f.Height));
        float kk = Math.Clamp(sum / Math.Max(1, n), least, most);
        float w = f.Width * kk, h = f.Height * kk;
        float x = cl ? f.Right - w : (cr ? f.Left : midX - w / 2), y = ct ? f.Bottom - h : (cb ? f.Top : midY - h / 2);
        return new RectangleF(x, y, w, h);
    }

    /// A new mask: in the middle of the photo (click), or where it was dropped (dragged onto the photo).
    void NewMask(int kind, Point? at)
    {
        if (imgRect.Width <= 0) return;
        var (u, v) = Into(at ?? new Point((int)(imgRect.X + imgRect.Width / 2), (int)(imgRect.Y + imgRect.Height / 2)));
        Step("point2", () =>
        {
            var nm = new Mask { Type = kind, U = u, V = v };
            nm.Set["EXP"] = 10;
            if (kind == 0) { nm.A = 90; nm.Edge = 60; }
            if (kind == 1) { double w = imgRect.Width / imgRect.Height; nm.Rx = Math.Min(w, 1) * 0.22; nm.Ry = 0.22; }
            if (kind == 2) { nm.A = 90; nm.Reach = 0.5; }
            if (kind == 5) { nm.A = 90; nm.Rx = 0.06; }
            if (kind == 6) { nm.Pts.Add(new List<double> { u, v }); nm.Edge = 20; lassoOpen = true; }
            recipe.Masks.Add(nm); maskSel = recipe.Masks.Count - 1; maskPick = false; maskTab = kind == 3 || kind == 6 ? 0 : 1; maskShow = true;
        });
        Tell(kind == 3 ? "PAINT ON THE PHOTO" : kind == 6 ? "CLICK POINTS • CLICK THE FIRST TO CLOSE" : "DRAG THE POINTS ON THE PHOTO", null);
    }

    /// The mask whose sliders count for mask i (itself, or the first of the masks it is joined to).
    int MaskHead(int i)
    {
        int h = Math.Min(i, recipe.Masks.Count - 1);
        while (h > 0 && recipe.Masks[h].Op != 0) h--;
        return Math.Max(0, h);
    }

    /// LASSO done (the ring was always closed in the picture); the corners can still be moved.
    void CloseLasso()
    {
        if (!lassoOpen) return;
        lassoOpen = false;
        var m = Cur;
        if (m != null && m.Type == 6 && !m.Shaped) { Step("bin", () => { recipe.Masks.RemoveAt(maskSel); maskSel = Math.Max(0, maskSel - 1); maskPick = recipe.Masks.Count == 0; }); Tell("A LASSO NEEDS 3 POINTS", "no"); return; }
        Sound.Play("keep"); Glitch(null); Dirty(L.Panel, L.Photo);
    }

    /// SNAP: the shown picture in grey, long side 640 (u · h, v · h), made once per photo and shape.
    bool SnapGrey()
    {
        if (shown == null) return false;
        string key = Current + "|" + shown.Width + "x" + shown.Height + "|" + shownWhole;
        if (snapFor == key && snapGrey != null) return true;
        float k = 640f / Math.Max(shown.Width, shown.Height);
        int w = Math.Max(3, (int)(shown.Width * k)), h = Math.Max(3, (int)(shown.Height * k));
        using var small = new Bitmap(shown, w, h);
        var d = small.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var px = new byte[w * h * 4]; Marshal.Copy(d.Scan0, px, 0, px.Length); small.UnlockBits(d);
        var g = new byte[w * h];
        for (int i = 0; i < w * h; i++) g[i] = (byte)((px[i * 4 + 2] * 54 + px[i * 4 + 1] * 183 + px[i * 4] * 19) >> 8);
        snapGrey = g; snapW = w; snapH = h; snapFor = key;
        return true;
    }

    /// LASSO open: a click adds a corner (with SNAP: along the edges to it).
    void LassoPoint(Point p)
    {
        var m = Cur; if (m == null || m.Pts.Count == 0) return;
        var r = m.Pts[0]; var (u, v) = Into(p);
        var first = Out(r[0], r[1]);
        if (r.Count >= 6 && Math.Sqrt((first.X - p.X) * (first.X - p.X) + (first.Y - p.Y) * (first.Y - p.Y)) < S(14f)) { CloseLasso(); return; }
        var add = new List<double>();
        if (lassoSnap && SnapGrey())
        {
            double k = snapH; double lu = r[^2], lv = r[^1];
            var path = Mask.Snap(snapGrey, snapW, snapH, (int)(lu * k), (int)(lv * k), (int)(u * k), (int)(v * k));
            for (int j = 1; j < path.Count; j++) { add.Add(path[j].x / k); add.Add(path[j].y / k); }
        }
        if (add.Count == 0) { add.Add(u); add.Add(v); } else { add[^2] = u; add[^1] = v; }
        Keep(); r.AddRange(add); m.Centre(); Changed(true);
        Sound.Play("point" + (r.Count / 2) % 5);
        knob = "lassodraw"; maskHold = true;
    }

    /// A kind is chosen: the mask is drawn by dragging, from anywhere over the screen (also beside the photo).
    /// Linear: from where the fade starts to where it ends. Radial: from the middle out. Cone: from the tip, the way it points.
    void DrawMask(Point p)
    {
        int k = maskArm; maskArm = -1;
        NewMask(k, p);
        var m = Cur; if (m == null) return;
        if (k == 3) { if (imgRect.Contains(p)) MaskGrab(p); return; }
        if (k == 6) { knob = "lassodraw"; mask0 = m.Copy(); maskHold = true; return; }
        (drawU, drawV) = Into(p);
        knob = "draw"; mask0 = m.Copy(); maskHold = true;
    }

    // masks: a knob, or the brush
    void MaskGrab(Point p)
    {
        var m = Cur;
        if (m == null || maskPick) return;
        if (m.Type == 6 && lassoOpen) { LassoPoint(p); return; }
        if (m.Type == 3)
        {
            if (!imgRect.Contains(p)) return;
            Keep(); var (u, v) = Into(p);
            m.Pts.Add(new List<double> { u, v }); knob = "paint"; maskHold = true; steady = new PointF((float)u, (float)v); sentPaint = DateTime.Now; Changed(true); return;
        }
        float best = S(18f);
        foreach (var (at, kind) in Knobs(m))
        {
            float d = MathF.Sqrt((at.X - p.X) * (at.X - p.X) + (at.Y - p.Y) * (at.Y - p.Y));
            if (d < best) { best = d; knob = kind; }
        }
        if (knob == null) return;
        var (pu, pv) = Into(p);
        ku = pu - m.U; kv = pv - m.V; mask0 = m.Copy(); maskHold = true;
        Dirty(L.Photo);
    }

    void MaskDrag(Point p)
    {
        var m = Cur; if (m == null || knob == null) return;
        Keep();
        var (u, v) = Into(p);
        if (knob == "paint")
        {
            // steady hand: the line point trails the pointer on a short string; the photo follows about 20 times a second
            double sx = steady.X, sy = steady.Y, ddx = u - sx, ddy = v - sy, dd = Math.Sqrt(ddx * ddx + ddy * ddy), str = m.R * 0.35;
            if (dd <= str) return;
            double kk = (dd - str) / dd; sx += ddx * kk; sy += ddy * kk; steady = new PointF((float)sx, (float)sy);
            var st = m.Pts[^1];
            if (Math.Sqrt((sx - st[^2]) * (sx - st[^2]) + (sy - st[^1]) * (sy - st[^1])) <= Math.Max(0.003, m.R * 0.12)) return;
            st.Add(sx); st.Add(sy);
            if ((DateTime.Now - sentPaint).TotalMilliseconds > 45) { sentPaint = DateTime.Now; Changed(true); } else Dirty(L.Photo);
            return;
        }
        if (knob == "lassodraw")
        {
            var r = m.Pts[0];
            if (Math.Sqrt((u - r[^2]) * (u - r[^2]) + (v - r[^1]) * (v - r[^1])) < 0.006) return;
            r.Add(u); r.Add(v); m.Centre(); Changed(true); return;
        }
        if (knob.StartsWith("v:"))
        {
            int j = int.Parse(knob[2..]); var r = m.Pts[0];
            if (r.Count > j * 2 + 1) { r[j * 2] = u; r[j * 2 + 1] = v; m.Centre(); Changed(true); }
            return;
        }
        if (knob == "move" && m.Type == 6)
        {
            double nu = u - ku, nv = v - kv, du = nu - m.U, dv = nv - m.V; var r = m.Pts[0];
            for (int j = 0; j + 1 < r.Count; j += 2) { r[j] += du; r[j + 1] += dv; }
            m.U = nu; m.V = nv; Changed(true); return;
        }
        if (knob == "draw")
        {
            double ddx = u - drawU, ddy = v - drawV, d = Math.Sqrt(ddx * ddx + ddy * ddy), an = Math.Atan2(ddy, ddx) * 180 / Math.PI;
            if (d < 0.004) return;
            switch (m.Type)
            {
                case 0: m.U = (u + drawU) / 2; m.V = (v + drawV) / 2; m.A = an + 180; m.Edge = (int)Math.Clamp(d / 2 / 0.42 * 100, 3, 100); break;
                case 1: m.U = drawU; m.V = drawV; m.Rx = m.Ry = Math.Max(0.01, d); break;
                case 2: m.U = drawU; m.V = drawV; m.A = an; m.Reach = Math.Max(0.02, d); break;
                case 5: m.U = drawU; m.V = drawV; m.A = an; m.Rx = Math.Max(0.005, d); break;
            }
            Changed(true); return;
        }
        double dx = u - m.U, dy = v - m.V, ang = Math.Atan2(dy, dx) * 180 / Math.PI, dist = Math.Sqrt(dx * dx + dy * dy);
        double k = Math.PI / 180, ca = Math.Cos(m.A * k), sa = Math.Sin(m.A * k), along = dx * ca + dy * sa, across = -dx * sa + dy * ca;
        switch (knob)
        {
            case "move": m.U = u - ku; m.V = v - kv; break;
            case "turn": m.A = m.Type == 0 || m.Type == 5 ? ang - 90 : ang + 90; break;
            case "edge":
                if (m.Type == 0) m.Edge = (int)Math.Clamp(Math.Abs(along) / 0.42 * 100, 0, 100);
                else if (m.Type == 1 || m.Type == 5) m.Edge = (int)Math.Clamp((1 - Math.Max(0, -along) / Math.Max(0.001, m.Rx)) * 100, 0, 100);
                else { double g = Math.Abs(Math.Atan2(across, along)) * 180 / Math.PI; m.Edge = (int)Math.Clamp((1 - g / Math.Max(1, m.S)) * 100, 0, 100); }
                break;
            case "rx": m.Rx = Math.Max(m.Type == 5 ? 0.005 : 0.01, Math.Abs(along)); break;
            case "ry": m.Ry = Math.Max(0.01, Math.Abs(across)); break;
            case "aim": m.A = ang; m.Reach = Math.Max(0.02, dist); break;
            case "spread": m.S = Math.Clamp(Math.Abs(Math.Atan2(across, along)) * 180 / Math.PI, 2, 89); break;
        }
        Changed(true);
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        var old = hover; hover = e.Location;
        if (old.Y < TitleH || hover.Y < TitleH) Dirty(L.Title);
        if (Masking && Cur?.Type == 3) Dirty(L.Photo);
        if (screen == "library") { int over = LibAt(e.Location); if (over != libHover) { libHover = over; Dirty(L.Screen); } }
        if (down == null) { var want = Masking && maskArm >= 0 && photoRect.Contains(e.Location) ? Cursors.Cross : Cursors.Default; if (Cursor != want) Cursor = want; }
        if (down == null || e.Button == MouseButtons.None) return;
        float dx = e.X - downAt.X, dy = e.Y - downAt.Y;
        if (button == MouseButtons.Right) return;
        if (down.Key != null && down.Key.StartsWith("maskkind:"))
        {
            if (axis == 0 && Math.Sqrt(dx * dx + dy * dy) >= 6) { axis = 3; Cursor = Cursors.Hand; }
            return;
        }
        if (axis == 0)
        {
            if (Math.Sqrt(dx * dx + dy * dy) < 4) return;
            axis = down.Kind switch { Kind.Curve or Kind.Wheel or Kind.Crop or Kind.Photo => 1, Kind.Slider => Math.Abs(dx) >= Math.Abs(dy) ? 1 : 2, _ => 2 };
        }
        if (axis == 2)
        {
            if (down.Key == "lut") { lutScroll = Math.Clamp(scroll0 - dy, 0, lutMax); Dirty(L.Panel); }
            else if (down.Key == "strip") { stripTarget = stripScroll = scroll0 - dy; Dirty(L.Strip); }
            else if (down.Key == "lib") { libTarget = libScroll = scroll0 - dy; Dirty(L.Screen); }
            else { panelTarget = panelScroll = scroll0 - dy; Dirty(L.Panel); }
            return;
        }
        switch (down.Kind)
        {
            case Kind.Slider:
            {
                var p = down.P; int def = down.Zone;
                // FINE: the further the pointer goes off the bar (up or down), the finer it moves: 1/2, 1/4, 1/10
                float off = Math.Abs(dy) / S(1f);
                int fine = off < 40 ? 1 : off < 90 ? 2 : off < 150 ? 4 : 10;
                if (fine != fineNow) { fineNow = fine; note = fine > 1 ? "FINE 1/" + fine : ""; noteAt = DateTime.Now; Sound.Play("tab1"); Dirty(L.Photo); }
                fineAcc += (dx - fineLast) / Math.Max(1, down.Len) * (p.Hi - p.Lo) / fine; fineLast = dx;
                int n = Math.Clamp(v0 + (int)Math.Round(fineAcc), p.Lo, p.Hi), old2 = recipe[p.Key];
                if (n == old2) return;
                Keep();
                int part = Math.Max(1, (p.Hi - p.Lo) / 50);
                if (n == def || (n > def) != (old2 > def) && old2 != def) Sound.Play("zero");
                else if (n == p.Lo || n == p.Hi) Sound.Play("end");
                else if ((n - p.Lo) / part != (old2 - p.Lo) / part) Sound.Step((n - p.Lo) / (double)(p.Hi - p.Lo));
                recipe[p.Key] = n; Changed(true);
                break;
            }
            case Kind.Curve when recipe.IsFree(Mode):
            {
                int md = Mode; var pts = recipe.FreePoints(md);
                if (freeIdx < 0 || freeIdx >= pts.Count) return;
                int i = freeIdx, last = pts.Count - 1; float side = down.Zone, wdt = down.R.Width;
                float x = freeStart.X + dx / Math.Max(1, wdt - side * 2), y = Math.Clamp(freeStart.Y - dy / Math.Max(1, down.Len), 0, 1);
                // the ends stay at the ends; the others keep their order
                x = i == 0 ? 0 : i == last ? 1 : Math.Clamp(x, pts[i - 1].X + 0.01f, pts[i + 1].X - 0.01f);
                if ((int)(y * 40) != (int)(pts[i].Y * 40)) Sound.Play("line" + Math.Clamp((int)(y * 12), 0, 11));
                pts[i] = new PointF(x, y);
                Keep(); recipe.SetFree(md, pts); Changed(true);
                break;
            }
            case Kind.Curve:
            {
                var k = Mode + "C" + Engine.Points[point];
                int n = Math.Clamp(v0 - (int)Math.Round(dy / down.Len * 200), -100, 100), old2 = recipe[k];
                if (n == old2) return;
                Keep();
                if (n == 0) Sound.Play("zero"); else if ((n + 100) / 5 != (old2 + 100) / 5) Sound.Play("line" + Math.Clamp((n + 100) * 12 / 201, 0, 11));
                recipe[k] = n; Changed(true);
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
                Keep(); recipe[z + "GS"] = sat; recipe[z + "GH"] = sat == 0 ? 0 : hue; Changed(true);
                break;
            }
            case Kind.Crop:
            {
                var f = CropMoved(dx, dy);
                var before = recipe.Json;
                Keep();
                recipe.Place(f, imgW, imgH);
                if (recipe.Json != before)
                {
                    float part = (f.Width / imgW + f.Height / imgH) / 2;
                    if ((cl || cr || ct || cb) && (int)(part * 40) != (int)((cropStart.Width / imgW + cropStart.Height / imgH) / 2 * 40)) Sound.Step(part);
                    Dirty(L.Photo, L.Bar);
                }
                break;
            }
            case Kind.Photo:
                if (Masking && knob != null) { MaskDrag(e.Location); return; }
                if (zoom > 1.01f) { pan = new PointF(pan0.X + dx, pan0.Y + dy); Dirty(L.Photo); }
                break;
        }
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        var h = down; down = null;
        if (fineNow > 1) { fineNow = 1; note = ""; Dirty(L.Photo); }
        if (axis == 3 && h?.Key != null && h.Key.StartsWith("maskkind:"))
        {
            Cursor = Cursors.Default; axis = 0;
            if (imgRect.Contains(e.Location)) NewMask(int.Parse(h.Key[9..]), e.Location);
            return;
        }
        if (maskHold) { maskHold = false; Dirty(L.Photo); }
        if (kept) { kept = false; knob = null; Changed(); return; }
        knob = null;
        if (h == null || axis != 0) return;
        if (e.Button == MouseButtons.Right) { if (h.Right != null) h.Right(); return; }
        switch (h.Kind)
        {
            case Kind.Key:
                if (h.Click != null) { if (h.Key != "head" && h.Key != "bar" && h.Key != "caption") Sound.Play("tap"); h.Click(); }
                break;
            case Kind.Slider:
                if (IsDouble(h.P.Key) && recipe[h.P.Key] != h.Zone) { var k = h.P.Key; int d = h.Zone; Step("zero", () => recipe[k] = d); }
                break;
            case Kind.Curve when recipe.IsFree(Mode):
            {
                int md = Mode; var pts = recipe.FreePoints(md);
                if (freeIdx >= 0)
                {
                    // double-click on a point: it goes (not the two ends)
                    if (IsDouble("free" + freeIdx) && freeIdx > 0 && freeIdx < pts.Count - 1)
                    {
                        pts.RemoveAt(freeIdx); freeSel = Math.Max(0, freeIdx - 1);
                        Step("zero", () => recipe.SetFree(md, pts));
                    }
                }
                else if (pts.Count < 16)
                {
                    // a click on the graph: a new point on the line, right there
                    float u = Math.Clamp(free0.X, 0.01f, 0.99f), y = Core.CurveFree(recipe.FreeInput(md), u);
                    pts.Add(new PointF(u, y)); pts = pts.OrderBy(p => p.X).ToList();
                    freeSel = pts.FindIndex(p => p.X == u);
                    Step("point" + Math.Max(0, freeSel) % 5, () => recipe.SetFree(md, pts));
                }
                break;
            }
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
        if (h?.Kind == Kind.Photo && !Masking)
        {
            if (zoom != 1 || pan != PointF.Empty) { zoom = 1; pan = PointF.Empty; Sound.Play("zoom0"); Dirty(L.Photo); }        // back to the whole picture
            return;
        }
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var h = At(e.Location);
        if (folderMenu) { menuScroll = Math.Max(0, menuScroll - e.Delta / 2f); base.Invalidate(); return; }
        if (screen == "library" && screenRect.Contains(e.Location)) { libTarget -= e.Delta * 1.2f; Dirty(L.Screen); return; }
        if (h?.Kind == Kind.Photo && !Cropping && (split ? halves.Count == 2 : imgRect.Width > 0))
        {
            // zoom where the mouse is (both halves together when BEFORE | AFTER)
            float nz = Math.Clamp(zoom * (e.Delta > 0 ? 1.2f : 1 / 1.2f), 1, 8);
            if (nz < 1.03f) nz = 1;
            float k = nz / zoom;
            var box = photoRect; var pic = imgRect;
            if (split) { var hv = halves.FirstOrDefault(x => x.box.Contains(e.Location)); if (hv.box.Width == 0) hv = halves[0]; box = hv.box; pic = hv.img; }
            float cx = pic.X + pic.Width / 2, cy = pic.Y + pic.Height / 2;
            float bx = box.X + box.Width / 2, by = box.Y + box.Height / 2;
            // the picture's centre moves away from the mouse by the same factor
            float ncx = e.X + (cx - e.X) * k, ncy = e.Y + (cy - e.Y) * k;
            zoom = nz;
            pan = nz == 1 ? PointF.Empty : new PointF(ncx - bx, ncy - by);
            Dirty(L.Photo); WantHi();
            return;
        }
        if (h?.Key == "lut") { lutScroll = Math.Clamp(lutScroll - e.Delta / 2f, 0, lutMax); Dirty(L.Panel); return; }
        if (h?.Key == "strip" || stripRect.Contains(e.Location)) { stripTarget -= e.Delta * 0.9f; Dirty(L.Strip); return; }
        if (h?.Kind == Kind.Slider && (pb == null || pb.Y * Q <= panelRect.Height - HeadRows * Q))
        {
            var p = h.P; int step = Math.Max(1, (p.Hi - p.Lo) / 100), n = Math.Clamp(recipe[p.Key] + Math.Sign(e.Delta) * step, p.Lo, p.Hi);
            if (n != recipe[p.Key]) { Step(null, () => recipe[p.Key] = n); Sound.Step((n - p.Lo) / (double)(p.Hi - p.Lo)); }
            return;
        }
        if (panelRect.Contains(e.Location)) { panelTarget -= e.Delta * 0.6f; Dirty(L.Panel); }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Down) { Open(Math.Min(files.Count - 1, sel + 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Up) { Open(Math.Max(0, sel - 1)); e.Handled = true; }
        else if (e.KeyCode == Keys.Space && !comparing && original != null) { comparing = true; Sound.Play("before"); Dirty(L.Photo, L.Screen); }
        else if (e.Control && e.KeyCode == Keys.Z) Undo();
        else if (e.Control && e.KeyCode == Keys.Y) Redo();
        else if (e.Control && e.KeyCode == Keys.S) Export(store.Edits, "SAVED IN EDITS");
        else if (e.KeyCode == Keys.G && !e.Control) NextGallery();
        else if (e.KeyCode == Keys.Escape)
        {
            bool wasCrop = Cropping;
            if (folderMenu) folderMenu = false; else if (page != "tools") page = "tools"; else hidden = true;
            if (wasCrop != Cropping) { zoom = 1; pan = PointF.Empty; Render(); }
            Invalidate();
        }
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

    protected override void OnKeyUp(KeyEventArgs e) { if (e.KeyCode == Keys.Space && comparing) { comparing = false; Sound.Play("after"); Dirty(L.Photo, L.Screen); } }
    protected override void OnResize(EventArgs e) { base.OnResize(e); Invalidate(); }
    protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = new Point(-1, -1); Dirty(L.Title); }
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
