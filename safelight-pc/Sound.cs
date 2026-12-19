using System;
using System.Collections.Generic;
using System.IO;
using System.Media;

namespace Safelight;

/// The phone's own sounds (Sounds\sl_*.wav), switched on and off from the title bar.
static class Sound
{
    static readonly Dictionary<string, SoundPlayer> bank = new();
    static readonly string dir = Path.Combine(AppContext.BaseDirectory, "Sounds");
    static readonly string flag = Path.Combine(Store.ConfigDir, "mute");
    static DateTime lastStep = DateTime.MinValue;
    public static bool On = !File.Exists(flag);

    public static void Toggle()
    {
        On = !On;
        try { Directory.CreateDirectory(Store.ConfigDir); if (On) File.Delete(flag); else File.WriteAllText(flag, "1"); } catch { }
        if (On) Play("tab0");
    }

    public static void Play(string k)
    {
        if (!On) return;
        try
        {
            if (!bank.TryGetValue(k, out var p))
            {
                var f = Path.Combine(dir, "sl_" + k + ".wav");
                if (!File.Exists(f)) f = Path.Combine(dir, k + ".wav");
                if (!File.Exists(f)) { bank[k] = null; return; }
                p = new SoundPlayer(new MemoryStream(File.ReadAllBytes(f)));
                p.Load();
                bank[k] = p;
            }
            p?.Play();
        }
        catch { }
    }

    /// Slider ticks: 12 notes from left to right, not faster than the ear.
    public static void Step(double at)
    {
        if ((DateTime.Now - lastStep).TotalMilliseconds < 40) return;
        lastStep = DateTime.Now;
        Play("step" + Math.Clamp((int)(at * 11.99), 0, 11));
    }
}
