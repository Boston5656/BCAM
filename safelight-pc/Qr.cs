using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace Safelight;

/// A small QR code maker (byte mode, error level L, versions 1–5: up to 106 letters), for the LINK page:
/// the iPhone scans it to find this PC when Bonjour can't.
static class Qr
{
    static readonly int[] Cap = { 0, 17, 32, 53, 78, 106 }, Data = { 0, 19, 34, 55, 80, 108 }, Ec = { 0, 7, 10, 15, 20, 26 }, Align = { 0, 0, 18, 22, 26, 30 };
    static readonly int[] Exp = new int[512], Log = new int[256];

    static Qr()
    {
        int x = 1;
        for (int i = 0; i < 255; i++) { Exp[i] = x; Log[x] = i; x <<= 1; if ((x & 0x100) != 0) x ^= 0x11d; }
        for (int i = 255; i < 512; i++) Exp[i] = Exp[i - 255];
    }

    static int Mul(int a, int b) => a == 0 || b == 0 ? 0 : Exp[Log[a] + Log[b]];

    static int[] Rs(List<int> data, int n)
    {
        var g = new List<int> { 1 };
        for (int i = 0; i < n; i++)
        {
            var ng = new int[g.Count + 1];
            for (int j = 0; j < g.Count; j++) { ng[j] ^= g[j]; ng[j + 1] ^= Mul(g[j], Exp[i]); }
            g = ng.ToList();
        }
        var r = new int[n];
        foreach (var d in data)
        {
            int f = d ^ r[0];
            for (int j = 0; j < n - 1; j++) r[j] = r[j + 1];
            r[n - 1] = 0;
            for (int j = 0; j < n; j++) r[j] ^= Mul(g[j + 1], f);
        }
        return r;
    }

    static int Format(int mask)
    {
        int d = (1 << 3) | mask, v = d << 10;
        for (int i = 14; i > 9; i--) if (((v >> i) & 1) != 0) v ^= 0x537 << (i - 10);
        return ((d << 10) | v) ^ 0x5412;
    }

    static bool MaskBit(int mask, int r, int c) => mask switch
    {
        0 => (r + c) % 2 == 0,
        1 => r % 2 == 0,
        2 => c % 3 == 0,
        3 => (r + c) % 3 == 0,
        4 => (r / 2 + c / 3) % 2 == 0,
        5 => (r * c) % 2 + (r * c) % 3 == 0,
        6 => ((r * c) % 2 + (r * c) % 3) % 2 == 0,
        _ => ((r + c) % 2 + (r * c) % 3) % 2 == 0,
    };

    /// The modules (true = dark); null if the text is too long.
    public static bool[,] Make(string text)
    {
        var b = Encoding.UTF8.GetBytes(text);
        int ver = 0;
        for (int v = 1; v <= 5; v++) if (Cap[v] >= b.Length) { ver = v; break; }
        if (ver == 0) return null;
        int n = 17 + 4 * ver;

        var bits = new List<int>();
        void Put(int v, int k) { for (int i = k - 1; i >= 0; i--) bits.Add((v >> i) & 1); }
        Put(4, 4); Put(b.Length, 8);
        foreach (var c in b) Put(c, 8);
        int cap = Data[ver] * 8;
        Put(0, Math.Min(4, cap - bits.Count));
        while (bits.Count % 8 != 0) bits.Add(0);
        var data = new List<int>();
        for (int i = 0; i < bits.Count; i += 8) { int v = 0; for (int k = 0; k < 8; k++) v = v << 1 | bits[i + k]; data.Add(v); }
        for (int i = 0; data.Count < Data[ver]; i++) data.Add(i % 2 == 0 ? 0xEC : 0x11);
        var cw = data.Concat(Rs(data, Ec[ver])).ToList();

        var M = new bool?[n, n];
        void Finder(int r, int c)
        {
            for (int i = -1; i < 8; i++) for (int j = -1; j < 8; j++)
            {
                if (r + i < 0 || r + i >= n || c + j < 0 || c + j >= n) continue;
                bool on = (i >= 0 && i <= 6 && (j == 0 || j == 6)) || (j >= 0 && j <= 6 && (i == 0 || i == 6)) || (i >= 2 && i <= 4 && j >= 2 && j <= 4);
                M[r + i, c + j] = on;
            }
        }
        Finder(0, 0); Finder(0, n - 7); Finder(n - 7, 0);
        for (int i = 8; i < n - 8; i++) { M[6, i] = i % 2 == 0; M[i, 6] = i % 2 == 0; }
        if (Align[ver] > 0)
        {
            int a = Align[ver];
            for (int i = -2; i <= 2; i++) for (int j = -2; j <= 2; j++) M[a + i, a + j] = Math.Max(Math.Abs(i), Math.Abs(j)) != 1;
        }
        M[n - 8, 8] = true;
        var res = new bool[n, n];
        for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) res[r, c] = M[r, c].HasValue;
        for (int i = 0; i < 9; i++) { res[8, i] = true; res[i, 8] = true; }
        for (int i = 0; i < 8; i++) { res[8, n - 1 - i] = true; res[n - 1 - i, 8] = true; }

        var stream = new List<int>();
        foreach (var c in cw) for (int i = 7; i >= 0; i--) stream.Add((c >> i) & 1);

        var p1 = new (int, int)[] { (8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8), (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8) };
        var p2 = new (int, int)[] { (n - 1, 8), (n - 2, 8), (n - 3, 8), (n - 4, 8), (n - 5, 8), (n - 6, 8), (n - 7, 8), (8, n - 8), (8, n - 7), (8, n - 6), (8, n - 5), (8, n - 4), (8, n - 3), (8, n - 2), (8, n - 1) };

        bool[,] best = null; int bestP = int.MaxValue;
        for (int mask = 0; mask < 8; mask++)
        {
            var G = new bool[n, n];
            for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) G[r, c] = M[r, c] ?? false;
            int k = 0, col = n - 1; bool up = true;
            while (col > 0)
            {
                if (col == 6) col--;
                for (int s = 0; s < n; s++)
                {
                    int r = up ? n - 1 - s : s;
                    for (int dc = 0; dc < 2; dc++)
                    {
                        int c = col - dc;
                        if (res[r, c]) continue;
                        int bit = k < stream.Count ? stream[k] : 0; k++;
                        G[r, c] = (bit == 1) ^ MaskBit(mask, r, c);
                    }
                }
                up = !up; col -= 2;
            }
            int f = Format(mask);
            for (int i = 0; i < 15; i++)
            {
                bool on = ((f >> (14 - i)) & 1) == 1;
                G[p1[i].Item1, p1[i].Item2] = on; G[p2[i].Item1, p2[i].Item2] = on;
            }
            G[n - 8, 8] = true;

            int p = 0;
            for (int line = 0; line < 2 * n; line++)
            {
                int run = 1;
                bool At(int i) => line < n ? G[line, i] : G[i, line - n];
                for (int i = 1; i < n; i++)
                {
                    if (At(i) == At(i - 1)) run++;
                    else { if (run >= 5) p += run - 2; run = 1; }
                }
                if (run >= 5) p += run - 2;
            }
            for (int r = 0; r < n - 1; r++) for (int c = 0; c < n - 1; c++)
                if (G[r, c] == G[r, c + 1] && G[r, c] == G[r + 1, c] && G[r, c] == G[r + 1, c + 1]) p += 3;
            int dark = 0; for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) if (G[r, c]) dark++;
            p += Math.Abs(dark * 20 / (n * n) - 10) * 10;
            if (p < bestP) { bestP = p; best = G; }
        }
        return best;
    }
}
