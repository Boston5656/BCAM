using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Threading;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace Safelight;

/// Where things are kept. The user picks the folder; everything else lives inside it.
sealed class Store
{
    public static readonly string ConfigDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "OSMK", "Safelight");
    static string ConfigFile => Path.Combine(ConfigDir, "settings.json");

    public string Root = "";
    public string Outbox => Path.Combine(Root, "OUTBOX");
    public string Edits => Path.Combine(Root, "EDITS");
    string IndexFile => Path.Combine(Root, ".osmk", "index.txt");
    readonly Dictionary<string, string> have = new();         // id → path (relative to ROOT)
    readonly HashSet<string> taken = new(StringComparer.OrdinalIgnoreCase);   // names a line is writing right now (LANES)
    readonly object gate = new();

    public static Store Load()
    {
        var s = new Store();
        try { var d = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(ConfigFile)); s.Root = d.GetValueOrDefault("root", ""); } catch { }
        if (s.Root.Length > 0 && !Directory.Exists(s.Root)) s.Root = "";
        s.LoadIndex();
        return s;
    }

    public void SetRoot(string r)
    {
        Root = r;
        Directory.CreateDirectory(ConfigDir);
        File.WriteAllText(ConfigFile, JsonSerializer.Serialize(new Dictionary<string, string> { ["root"] = r }));
        LoadIndex();
    }

    void LoadIndex()
    {
        lock (gate)
        {
            have.Clear();
            if (Root.Length == 0 || !File.Exists(IndexFile)) return;
            foreach (var l in File.ReadLines(IndexFile)) { var t = l.IndexOf('\t'); if (t > 0) have[l[..t]] = l[(t + 1)..]; }
        }
    }

    /// Already in the folder: listed in the ledger (ROOT\.osmk\index.txt) and the file is still there.
    public bool Has(string id)
    {
        lock (gate)
        {
            if (!have.TryGetValue(id, out var rel)) return false;
            if (File.Exists(Path.Combine(Root, rel))) return true;
            have.Remove(id);                                   // someone deleted it: it is sent again
            return false;
        }
    }
    public int Known { get { lock (gate) return have.Count; } }
    string HistoryFile => Path.Combine(Root, ".osmk", "history.txt");
    /// One line per backup: when, what happened. Newest first.
    public void Log(string line)
    {
        if (Root.Length == 0) return;
        try { Directory.CreateDirectory(Path.GetDirectoryName(HistoryFile)); File.AppendAllText(HistoryFile, DateTime.Now.ToString("yyyy-MM-dd HH:mm") + "\t" + line + "\n"); } catch { }
    }
    public List<(string when, string what)> History(int n)
    {
        var o = new List<(string, string)>();
        try
        {
            if (Root.Length == 0 || !File.Exists(HistoryFile)) return o;
            foreach (var l in File.ReadLines(HistoryFile).Reverse().Take(n)) { var t = l.IndexOf('\t'); if (t > 0) o.Add((l[..t], l[(t + 1)..])); }
        }
        catch { }
        return o;
    }
    public string PathOf(string id) { lock (gate) return have.TryGetValue(id, out var r) ? Path.Combine(Root, r) : null; }

    /// A free name in ROOT\yyyy\yyyy-MM for a new file. The name is held until Release, so two lines
    /// (LANES) bringing two files of the same name never write into one.
    public string PlaceFor(string name, DateTime when, string album = null)
    {
        var dir = string.IsNullOrWhiteSpace(album) ? Path.Combine(Root, when.ToString("yyyy"), when.ToString("yyyy-MM"))
                                                   : Path.Combine(Root, "ALBUMS", Clean(album));
        Directory.CreateDirectory(dir);
        name = string.Concat(name.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c));
        lock (gate)
        {
            var path = Path.Combine(dir, name);
            for (int i = 1; File.Exists(path) || taken.Contains(path); i++) path = Path.Combine(dir, Path.GetFileNameWithoutExtension(name) + "_" + i + Path.GetExtension(name));
            taken.Add(path);
            return path;
        }
    }
    public void Release(string path) { if (path == null) return; lock (gate) taken.Remove(path); }

    /// An album's name as a folder name (Thai and other letters kept).
    public static string Clean(string s)
    {
        s = string.Concat(s.Trim().Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c)).TrimEnd('.', ' ');
        return s.Length == 0 ? "ALBUM" : s;
    }

    public void Remember(string id, string path)
    {
        lock (gate)
        {
            have[id] = Path.GetRelativePath(Root, path);
            Directory.CreateDirectory(Path.GetDirectoryName(IndexFile));
            File.AppendAllText(IndexFile, id + "\t" + Path.GetRelativePath(Root, path) + "\n");
        }
    }

    public static readonly string[] Pictures = { ".jpg", ".jpeg", ".png", ".heic", ".heif", ".tif", ".tiff", ".dng", ".webp", ".bmp" };
    public static readonly string[] Videos = { ".mov", ".mp4", ".m4v" };

    static bool Media(string f) { var e = Path.GetExtension(f).ToLowerInvariant(); return Pictures.Contains(e) || Videos.Contains(e); }

    /// Every photo and video in a folder (default: the backup folder, without OUTBOX), newest first.
    public List<string> All(string dir = null)
    {
        dir ??= Root;
        if (dir.Length == 0 || !Directory.Exists(dir)) return new();
        var list = new List<(string, DateTime)>();
        try
        {
            // FileInfo from the folder listing already carries its date: no extra trip to the disk per file (fast with 80,000 photos)
            foreach (var fi in new DirectoryInfo(dir).EnumerateFiles("*", new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true }))
            {
                var f = fi.FullName;
                if (Root.Length > 0 && f.StartsWith(Outbox, StringComparison.OrdinalIgnoreCase)) continue;
                if (f.Contains(Path.DirectorySeparatorChar + ".osmk") || f.EndsWith(".part")) continue;
                if (Media(f)) list.Add((f, fi.LastWriteTime));
            }
        }
        catch { }
        return list.OrderByDescending(x => x.Item2).Select(x => x.Item1).ToList();
    }

    /// Folders inside the backup folder that hold photos (for the menu), newest first.
    public List<string> Folders()
    {
        if (Root.Length == 0) return new();
        var o = new List<string>();
        try
        {
            foreach (var d in Directory.EnumerateDirectories(Root, "*", new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true }))
            {
                if (d.Contains(Path.DirectorySeparatorChar + ".osmk")) continue;
                if (Directory.EnumerateFiles(d).Any(Media)) o.Add(d);
            }
        }
        catch { }
        return o.OrderByDescending(x => x, StringComparer.OrdinalIgnoreCase).ToList();
    }

    public List<string> OutboxFiles()
    {
        if (Root.Length == 0 || !Directory.Exists(Outbox)) return new();
        return Directory.EnumerateFiles(Outbox).Where(f => Pictures.Contains(Path.GetExtension(f).ToLowerInvariant()) || Videos.Contains(Path.GetExtension(f).ToLowerInvariant())).Select(Path.GetFileName).ToList();
    }
}

/// OSMK LINK server: the iPhone connects here (TCP 47820), found by Bonjour "_osmk._tcp".
sealed class LinkServer
{
    public const int Port = 47820;
    readonly Store store;
    TcpListener listener;
    public event Action<string> Status;          // a short line for the bottom bar
    public event Action<string> Arrived;         // a new file is in the folder
    public string Phone = "";
    public event Action Progress;                // counts below changed (the BACKUP page redraws)
    public volatile bool Busy;
    public int Total, Index, NewFiles; public long Bytes; public string Now = ""; public DateTime Started;
    public long FileSize, FileGot;                         // the file coming in right now
    public string State = "";                              // how the last backup ended: done / paused / stopped / lost
    // LANES: one backup may come over several lines at once; they share one "job" and are counted as one backup
    readonly object jobGate = new();
    string job = "", endState = ""; int lanes;
    public int Lanes { get { lock (jobGate) return lanes; } }
    public double Speed => Busy && Bytes > 0 ? Bytes / 1048576.0 / Math.Max(1, (DateTime.Now - Started).TotalSeconds) : 0;

    public LinkServer(Store s) { store = s; LoadPaired(); }

    // MARK: the LINK line: one iPhone stays connected (pairing, remote control, BACKUP NOW from the PC)

    public Session Link;                                   // the iPhone linked right now, or null
    public event Action LinkChanged;
    public event Action<JsonElement> Remote;               // a command from the linked iPhone
    public Func<string, string, Task<bool>> AskPair;       // (device, code) → allowed?
    public string LostPhone = ""; public DateTime LostAt;
    public (int body, int dots) PhoneSkin = (-1, -1);      // the linked iPhone's BODY and DOTS
    public readonly Dictionary<string, string> Paired = new();     // iPhone id → name
    static string PairFile => Path.Combine(Store.ConfigDir, "paired.json");

    void LoadPaired()
    {
        try { foreach (var kv in JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(PairFile))) Paired[kv.Key] = kv.Value; } catch { }
    }
    void SavePaired()
    {
        try { Directory.CreateDirectory(Store.ConfigDir); lock (Paired) File.WriteAllText(PairFile, JsonSerializer.Serialize(Paired)); } catch { }
    }
    public void Forget(string id)
    {
        lock (Paired) Paired.Remove(id);
        SavePaired();
        if (Link?.Id == id) Link.Close();
    }

    public long Free()
    {
        try { return store.Root.Length == 0 ? 0 : new DriveInfo(Path.GetPathRoot(store.Root)).AvailableFreeSpace; } catch { return 0; }
    }

    /// When the PC is on the iPhone's own hotspot (172.20.10.x) it says so in SETTINGS.
    public static bool OnHotspot => Address().StartsWith("172.20.10.");

    void ServeLink(TcpClient c, Stream s, JsonDocument hello)
    {
        var r = hello.RootElement;
        string id = r.TryGetProperty("id", out var i) ? i.GetString() ?? "" : "";
        string dev = r.TryGetProperty("device", out var d) ? d.GetString() ?? "IPHONE" : "IPHONE";
        string code = r.TryGetProperty("code", out var cd) ? cd.GetString() ?? "" : "";
        if (r.TryGetProperty("body", out var sb) && r.TryGetProperty("dots", out var sd)) PhoneSkin = (sb.GetInt32(), sd.GetInt32());
        bool known; lock (Paired) known = id.Length > 0 && Paired.ContainsKey(id);
        if (!known)
        {
            Say(s, new { t = "pair" });
            bool ok = false;
            try { var ask = AskPair?.Invoke(dev, code); if (ask != null && ask.Wait(TimeSpan.FromSeconds(90))) ok = ask.Result; } catch { }
            if (!ok) { Say(s, new { t = "denied" }); return; }
            lock (Paired) Paired[id] = dev;
            SavePaired();
        }
        var ses = new Session(c) { Device = dev, Id = id };
        var old = Link; Link = ses; old?.Close();
        Phone = dev; LostPhone = "";
        ses.Send(new { t = "ok", name = Environment.MachineName, dest = store.Root, free = Free() });
        LinkChanged?.Invoke();
        try
        {
            c.ReceiveTimeout = 15000;                         // the phone says "ping" every few seconds
            while (true)
            {
                var m = ReadLine(s);
                if (m == null) break;
                var t = m.RootElement.TryGetProperty("t", out var tt) ? tt.GetString() : "";
                if (t == "ping") { ses.Send(new { t = "pong" }); continue; }
                if (t == "bye") break;
                Remote?.Invoke(m.RootElement.Clone());
            }
        }
        catch { }
        finally
        {
            if (Link == ses) { Link = null; LostPhone = dev; LostAt = DateTime.Now; LinkChanged?.Invoke(); }
        }
    }

    public void Start()
    {
        listener = new TcpListener(IPAddress.Any, Port);
        listener.Start();
        Task.Run(Accept);
        Bonjour.Register(Environment.MachineName, Port);
    }

    async Task Accept()
    {
        while (true)
        {
            TcpClient c;
            try { c = await listener.AcceptTcpClientAsync(); }
            catch (ObjectDisposedException) { return; }
            catch (InvalidOperationException) { return; }
            catch { await Task.Delay(50); continue; }        // a phone that went away while knocking must not shut the door
            try
            {
                // a phone that vanished (killed, out of Wi-Fi) is noticed in about 40 s instead of never
                c.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
                c.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveTime, 20);
                c.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveInterval, 5);
                c.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveRetryCount, 4);
            }
            catch { }
            _ = Task.Run(() => Serve(c));
        }
    }

    void Serve(TcpClient c)
    {
        using var client = c;
        c.NoDelay = true;
        var s = new BufferedStream(c.GetStream(), 1 << 16);
        int files = 0; bool v2 = false, inJob = false, ended = false;
        string held = null;                                // the name this line is writing (given back however it ends)
        try
        {
            while (true)
            {
                var m = ReadLine(s);
                if (m == null) break;
                var t = m.RootElement.GetProperty("t").GetString();
                switch (t)
                {
                    case "hello":
                        if (m.RootElement.TryGetProperty("mode", out var md) && md.GetString() == "link") { ServeLink(c, s, m); return; }
                        Phone = m.RootElement.TryGetProperty("device", out var dv) ? dv.GetString() : "IPHONE";
                        Status?.Invoke("● LINK " + Phone.ToUpperInvariant());
                        v2 = m.RootElement.TryGetProperty("v", out var vv) && vv.TryGetInt32(out var vi) && vi >= 2;
                        var jb = m.RootElement.TryGetProperty("job", out var jj) ? jj.GetString() ?? "" : "";
                        if (jb.Length == 0) jb = Guid.NewGuid().ToString();      // an older iPhone: every line its own backup
                        lock (jobGate)
                        {
                            if (jb != job) { job = jb; endState = ""; lanes = 0; Total = 0; Index = 0; NewFiles = 0; Bytes = 0; Now = ""; FileSize = 0; FileGot = 0; Started = DateTime.Now; }
                            lanes++; inJob = true; Busy = true; State = "";
                        }
                        Progress?.Invoke();
                        Say(s, new { t = "ok", name = Environment.MachineName, dest = store.Root, v = 3 });
                        break;
                    case "plan":
                        Total = m.RootElement.TryGetProperty("total", out var tt) ? tt.GetInt32() : 0; Progress?.Invoke();
                        break;
                    case "known":
                    {
                        // a whole batch at once: which of these the folder already has
                        var known = new List<string>();
                        foreach (var e in m.RootElement.GetProperty("ids").EnumerateArray()) { var k = e.GetString(); if (k != null && store.Has(k)) known.Add(k); }
                        Say(s, new { t = "known", ids = known });
                        break;
                    }
                    case "have":
                    {
                        var id = m.RootElement.GetProperty("id").GetString();
                        var name = m.RootElement.GetProperty("name").GetString();
                        if (m.RootElement.TryGetProperty("n", out var nn)) Index = Math.Max(Index, nn.GetInt32());
                        Now = name; Progress?.Invoke();
                        var when = DateTimeOffset.FromUnixTimeMilliseconds((long)(m.RootElement.GetProperty("date").GetDouble() * 1000)).LocalDateTime;
                        var album = m.RootElement.TryGetProperty("album", out var al) ? al.GetString() : null;
                        if (store.Root.Length == 0) { Say(s, new { t = "skip" }); break; }
                        if (!string.IsNullOrWhiteSpace(album))
                        {
                            // an album goes in its own folder (ROOT\ALBUMS\name); a photo the PC already has is copied there, not sent again
                            var key = id + "@" + album;
                            if (store.Has(key)) { Say(s, new { t = "skip" }); break; }
                            var had = store.PathOf(id);
                            if (had != null && File.Exists(had))
                            {
                                var dest = store.PlaceFor(name, when, album);
                                try { File.Copy(had, dest); store.Remember(key, dest); Arrived?.Invoke(dest); } catch { }
                                store.Release(dest);
                                Say(s, new { t = "skip" }); break;
                            }
                        }
                        else if (store.Has(id)) { Say(s, new { t = "skip" }); break; }
                        // a file cut off last time waits as .part: a new iPhone sends only the rest
                        var path = store.PlaceFor(name, when, album);
                        held = path;
                        var part = path + ".part";
                        long partHave = v2 && File.Exists(part) ? new FileInfo(part).Length : 0;
                        Say(s, new { t = "send", from = partHave });
                        var d = ReadLine(s);
                        long size = d.RootElement.GetProperty("size").GetInt64();
                        long fromAt = v2 && d.RootElement.TryGetProperty("from", out var fr) ? fr.GetInt64() : 0;
                        if (size > 0)
                        {
                            if (fromAt <= 0 || fromAt != partHave) fromAt = 0;
                            Now = name; FileSize = size; FileGot = fromAt; Progress?.Invoke();
                            using (var f = new FileStream(part, fromAt > 0 ? FileMode.Append : FileMode.Create, FileAccess.Write))
                                Copy(s, f, size - fromAt, k => { FileGot += k; Interlocked.Add(ref Bytes, k); Progress?.Invoke(); });
                            if (File.Exists(path)) { var again = store.PlaceFor(name, when, album); store.Release(path); path = again; held = again; }
                            File.Move(part, path);
                            File.SetCreationTime(path, when); File.SetLastWriteTime(path, when);
                            store.Remember(id, path);
                            if (!string.IsNullOrWhiteSpace(album)) store.Remember(id + "@" + album, path);
                            files++; Interlocked.Increment(ref NewFiles); FileGot = FileSize; Progress?.Invoke();
                            Status?.Invoke($"↓ BACKUP {NewFiles} • {Interlocked.Read(ref Bytes) / 1048576} MB • {name}");
                            Arrived?.Invoke(path);
                        }
                        store.Release(held); held = null;
                        Say(s, new { t = "done" });
                        break;
                    }
                    case "inbox":
                        Say(s, new { t = "list", files = store.OutboxFiles() });
                        break;
                    case "get":
                    {
                        var n = Path.GetFileName(m.RootElement.GetProperty("name").GetString());
                        var p = Path.Combine(store.Outbox, n);
                        if (!File.Exists(p)) { Say(s, new { t = "file", size = 0 }); break; }
                        var len = new FileInfo(p).Length;
                        Say(s, new { t = "file", size = len });
                        using (var f = File.OpenRead(p)) f.CopyTo(s);
                        s.Flush();
                        Status?.Invoke("↑ SENT " + n);
                        break;
                    }
                    case "got":
                    {
                        var n = Path.GetFileName(m.RootElement.GetProperty("name").GetString());
                        var p = Path.Combine(store.Outbox, n);
                        var sent = Path.Combine(store.Outbox, "SENT");
                        Directory.CreateDirectory(sent);
                        if (File.Exists(p)) { var q = Path.Combine(sent, n); if (File.Exists(q)) File.Delete(q); File.Move(p, q); }
                        break;
                    }
                    case "end":
                    {
                        var st = m.RootElement.TryGetProperty("state", out var stt) ? stt.GetString() ?? "done" : "done";
                        bool lastLine;
                        lock (jobGate) { if (st != "done") endState = st; lanes--; lastLine = lanes <= 0; }
                        ended = true;
                        if (!lastLine) return;                       // the other lines of this backup are still going
                        State = endState.Length > 0 ? endState : "done";
                        store.Log(State.ToUpperInvariant() + " · " + NewFiles + " NEW" + (Total > 0 ? " · " + Index + " / " + Total : "") + " · " + Phone.ToUpperInvariant());
                        Busy = false; Now = ""; if (Total > 0 && State == "done") Index = Total; Progress?.Invoke();
                        Status?.Invoke(NewFiles > 0 ? $"BACKUP DONE • {NewFiles} NEW" : "UP TO DATE");
                        return;
                    }
                }
            }
        }
        catch (Exception e) { Status?.Invoke("LINK LOST • " + e.Message.ToUpperInvariant()); }
        finally
        {
            store.Release(held);
            if (inJob && !ended)
            {
                // this line dropped: the backup is lost only when it was the last line still open
                bool lastLine;
                lock (jobGate) { lanes--; lastLine = lanes <= 0; }
                if (lastLine && Busy) { State = "lost"; store.Log("LINK LOST AT " + Index + " / " + Total + " · " + NewFiles + " NEW · WAITING TO GO ON"); Busy = false; Progress?.Invoke(); }
            }
        }
    }

    static JsonDocument ReadLine(Stream s)
    {
        var b = new List<byte>(256);
        while (true)
        {
            int x = s.ReadByte();
            if (x < 0) return null;
            if (x == '\n') break;
            b.Add((byte)x);
        }
        return JsonDocument.Parse(b.ToArray());
    }

    static void Say(Stream s, object o)
    {
        var d = JsonSerializer.SerializeToUtf8Bytes(o);
        s.Write(d); s.WriteByte((byte)'\n'); s.Flush();
    }

    static void Copy(Stream from, Stream to, long n, Action<long> got = null)
    {
        var buf = new byte[1 << 20];
        while (n > 0)
        {
            int k = from.Read(buf, 0, (int)Math.Min(buf.Length, n));
            if (k <= 0) throw new IOException("cut off");
            to.Write(buf, 0, k); n -= k;
            got?.Invoke(k);
        }
    }

    /// The address to type on the phone when Bonjour is blocked (guest Wi-Fi, some routers).
    /// Every address this PC has right now, with what it is (Wi-Fi, a cable to the iPhone, LAN).
    public static List<(string ip, string kind)> Addresses()
    {
        var o = new List<(string, string)>();
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
            var kind = ni.Description.Contains("Apple", StringComparison.OrdinalIgnoreCase) ? "IPHONE CABLE"
                     : ni.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 ? "WI-FI" : "LAN";
            foreach (var a in ni.GetIPProperties().UnicastAddresses)
                if (a.Address.AddressFamily == AddressFamily.InterNetwork && !a.Address.ToString().StartsWith("169.254.")) o.Add((a.Address.ToString(), kind));
        }
        return o;
    }

    public static string Address()
    {
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
            if (ni.GetIPProperties().GatewayAddresses.Count == 0) continue;
            foreach (var a in ni.GetIPProperties().UnicastAddresses)
                if (a.Address.AddressFamily == AddressFamily.InterNetwork) return a.Address.ToString();
        }
        return "—";
    }
}

/// Windows 10/11's own mDNS (no Bonjour install needed).
static class Bonjour
{
    [StructLayout(LayoutKind.Sequential)]
    struct Request
    {
        public uint Version;
        public uint InterfaceIndex;
        public IntPtr Instance;
        public IntPtr Callback;
        public IntPtr Context;
        public IntPtr Credentials;
        public int Unicast;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    delegate void Done(uint status, IntPtr context, IntPtr instance);

    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr DnsServiceConstructInstance(string service, string host, IntPtr ip4, IntPtr ip6, ushort port, ushort priority, ushort weight, uint count, IntPtr keys, IntPtr values);

    [DllImport("dnsapi.dll")]
    static extern uint DnsServiceRegister(ref Request r, IntPtr cancel);

    static Done keep;
    static Request req;
    public static bool Ok;

    public static void Register(string name, int port)
    {
        try
        {
            var host = Environment.MachineName + ".local";
            var inst = DnsServiceConstructInstance(name + "._osmk._tcp.local", host, IntPtr.Zero, IntPtr.Zero, (ushort)port, 0, 0, 0, IntPtr.Zero, IntPtr.Zero);
            keep = (s, c, i) => { Ok = s == 0; };
            req = new Request { Version = 1, Instance = inst, Callback = Marshal.GetFunctionPointerForDelegate(keep) };
            Ok = DnsServiceRegister(ref req, IntPtr.Zero) == 9506;       // DNS_REQUEST_PENDING
        }
        catch { Ok = false; }
    }
}


/// The open line to the linked iPhone. Writes go straight to the socket (reads happen on another thread).
sealed class Session
{
    readonly TcpClient c; readonly NetworkStream ns; readonly object w = new();
    public string Device = "", Id = "";
    public Session(TcpClient client) { c = client; ns = client.GetStream(); }

    public void Send(object o)
    {
        lock (w)
        {
            try { var d = JsonSerializer.SerializeToUtf8Bytes(o); ns.Write(d); ns.WriteByte((byte)'\n'); ns.Flush(); } catch { }
        }
    }

    /// A picture for the phone: a line with its size, then the JPEG bytes.
    public void SendImage(object head, byte[] jpg)
    {
        lock (w)
        {
            try { var d = JsonSerializer.SerializeToUtf8Bytes(head); ns.Write(d); ns.WriteByte((byte)'\n'); ns.Write(jpg); ns.Flush(); } catch { }
        }
    }

    public void Close() { try { c.Close(); } catch { } }
}
