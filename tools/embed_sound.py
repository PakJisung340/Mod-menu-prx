#!/usr/bin/env python3
"""Pakai: embed_sound.py OUT.h file1.wav [file2.wav ...]
Menanam semua WAV yang ADA ke OUT.h (file yang tidak ada dilewati dengan peringatan).
Nama file (tanpa folder) jadi nama saat ditulis ke SHV_DIR, mis. sadbor.wav, adzan.wav."""
import os, sys

out, srcs = sys.argv[1], sys.argv[2:]
items = []
for p in srcs:
    if os.path.exists(p):
        items.append((os.path.basename(p), open(p, "rb").read()))
        print("suara tertanam: %s (%d byte)" % (os.path.basename(p), len(items[-1][1])))
    else:
        print("PERINGATAN: %s tidak ada, suara tidak ditanam" % p)

with open(out, "w") as f:
    for i, (name, data) in enumerate(items):
        f.write("static const unsigned char SHV_SOUND_%d[] = {\n" % i)
        for j in range(0, len(data), 24):
            f.write(",".join(map(str, data[j:j + 24])) + ",\n")
        f.write("0};\n")
    f.write("typedef struct { const char *name; const unsigned char *data; unsigned len; } shv_sound_t;\n")
    f.write("static const shv_sound_t SHV_SOUNDS[] = {\n")
    for i, (name, data) in enumerate(items):
        f.write('    { "%s", SHV_SOUND_%d, %du },\n' % (name, i, len(data)))
    f.write("    { 0, 0, 0 }\n};\n")
    f.write("#define SHV_SOUNDS_COUNT %d\n" % len(items))
