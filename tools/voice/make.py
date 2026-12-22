# Makes the raw voice lines with Kokoro-82M (Apache-2.0), Japanese female voice jf_alpha.
# The OSMK effect is added afterwards; this only writes the clean takes.
import os, soundfile as sf, numpy as np
from kokoro import KPipeline
out = "voice_raw"; os.makedirs(out, exist_ok=True)
pipe = KPipeline(lang_code="j")
VOICES = ["jf_gongitsune", "jf_nezumi", "jf_tebukuro"]   # natural takes, no effect
for line in open("tools/voice/lines.txt", encoding="utf-8"):
    key, text = line.rstrip("\n").split("\t")
    for v in VOICES:
        parts = [a for _, _, a in pipe(text, voice=v, speed=1.0)]
        audio = np.concatenate([np.asarray(p, dtype=np.float32) for p in parts])
        sf.write(f"{out}/{key}_{v}.wav", audio, 24000)
        print(key, v, len(audio) / 24000, "s")
