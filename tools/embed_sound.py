#!/usr/bin/env python3
"""assets/sadbor.wav -> src/embedded_sound.h (kosong kalau file tidak ada)."""
import os, sys
src, out = sys.argv[1], sys.argv[2]
data = open(src, "rb").read() if os.path.exists(src) else b""
with open(out, "w") as f:
    f.write("static const unsigned char SHV_SOUND[] = {\n")
    for i in range(0, len(data), 24):
        f.write(",".join(map(str, data[i:i + 24])) + ",\n")
    f.write("0};\n#define SHV_SOUND_LEN %du\n" % len(data))
print("suara tertanam: %d byte" % len(data) if data else "PERINGATAN: %s tidak ada, suara tidak ditanam" % src)
