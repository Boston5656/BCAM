# Makes the raw voice lines with Kokoro-82M (Apache-2.0), Japanese female voice jf_alpha.
# The OSMK effect is added afterwards; this only writes the clean takes.
import os, soundfile as sf, numpy as np
from kokoro import KPipeline
out = "voice_raw"; os.makedirs(out, exist_ok=True)
pipe = KPipeline(lang_code="j")
for line in open("tools/voice/lines.txt", encoding="utf-8"):
    key, text = line.rstrip("\n").split("\t")
    for speed in (0.9, 1.0):
        parts = [a for _, _, a in pipe(text, voice="jf_alpha", speed=speed)]
        audio = np.concatenate([np.asarray(p, dtype=np.float32) for p in parts])
        sf.write(f"{out}/{key}_s{int(speed*100)}.wav", audio, 24000)
        print(key, speed, len(audio) / 24000, "s")
