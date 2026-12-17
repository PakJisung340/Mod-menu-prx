/*
 * Pemutar WAV (PCM 16-bit, mono/stereo) lewat libSceAudioOut, di thread sendiri.
 * File dibaca bertahap (tidak dimuat utuh ke RAM). Sample rate apa pun diubah ke 48 kHz.
 * BELUM diuji di console.
 */
#include "audio.h"
#include "platform.h"

#include <stdio.h>
#include <string.h>

#include "embedded_sound.h"   /* dibuat tools/embed_sound.py saat build */

extern int shv_audio_init(void) __asm__("sceAudioOutInit");
extern int shv_audio_open(int user, int type, int index, unsigned len, unsigned freq, unsigned format)
    __asm__("sceAudioOutOpen");
extern int shv_audio_output(int handle, const void *ptr) __asm__("sceAudioOutOutput");
extern int shv_audio_close(int handle) __asm__("sceAudioOutClose");

#define GRAIN 256
#define OUT_RATE 48000u

static volatile int g_lock, g_running, g_quit, g_loop;
static volatile int g_vol = 256;     /* 0..256 */
static volatile unsigned g_gen;      /* naik tiap play/stop */
static char g_path[256];             /* kosong = stop */

typedef struct { FILE *f; long start; unsigned frames, pos, rate, ch; } wav_t;

static unsigned rd16(const unsigned char *p) { return p[0] | (p[1] << 8); }
static unsigned rd32(const unsigned char *p) { return rd16(p) | (rd16(p + 2) << 16); }

static int wav_open(wav_t *w, const char *path)
{
    unsigned char h[16];
    int have_fmt = 0;
    memset(w, 0, sizeof *w);
    w->f = fopen(path, "rb");
    if (!w->f) return -1;
    if (fread(h, 1, 12, w->f) != 12 || memcmp(h, "RIFF", 4) || memcmp(h + 8, "WAVE", 4)) goto bad;
    while (fread(h, 1, 8, w->f) == 8) {
        unsigned size = rd32(h + 4);
        long next = ftell(w->f) + (long)size + (long)(size & 1);
        if (!memcmp(h, "fmt ", 4)) {
            unsigned tag;
            if (size < 16 || fread(h, 1, 16, w->f) != 16) goto bad;
            tag = rd16(h);
            w->ch = rd16(h + 2);
            w->rate = rd32(h + 4);
            if ((tag != 1 && tag != 0xFFFE) || rd16(h + 14) != 16 || w->ch < 1 || w->ch > 2 ||
                w->rate < 8000 || w->rate > 192000) goto bad;
            have_fmt = 1;
        } else if (!memcmp(h, "data", 4)) {
            if (!have_fmt) goto bad;
            w->start = ftell(w->f);
            w->frames = size / (2 * w->ch);
            if (w->frames) return 0;
            goto bad;
        }
        if (fseek(w->f, next, SEEK_SET)) goto bad;
    }
bad:
    fclose(w->f);
    w->f = NULL;
    return -1;
}

static void wav_close(wav_t *w)
{
    if (w->f) fclose(w->f);
    w->f = NULL;
}

/* satu frame sumber -> stereo; return 0 kalau habis */
static int wav_frame(wav_t *w, short out[2])
{
    unsigned char b[4];
    if (w->pos >= w->frames || fread(b, 2, w->ch, w->f) != w->ch) return 0;
    w->pos++;
    out[0] = (short)rd16(b);
    out[1] = w->ch == 2 ? (short)rd16(b + 2) : out[0];
    return 1;
}

static void lock(void)   { while (__sync_lock_test_and_set(&g_lock, 1)) plat_sleep_ms(1); }
static void unlock(void) { __sync_lock_release(&g_lock); }

static void *audio_thread(void *arg)
{
    static short buf[GRAIN * 2];
    wav_t w = { 0 };
    short a[2] = { 0, 0 }, b[2] = { 0, 0 };
    unsigned gen = 0, frac = 0;
    int handle = -1, loop = 0;
    (void)arg;

    shv_audio_init();                /* error "sudah init" dari game = aman */
    while (!g_quit) {
        if (gen != g_gen) {
            char path[256];
            lock();
            gen = g_gen; loop = g_loop;
            memcpy(path, g_path, sizeof path);
            unlock();
            wav_close(&w);
            if (path[0]) {
                if (wav_open(&w, path) != 0) plat_log("audio: WAV tidak ada / format salah (harus PCM 16-bit)");
                else if (!wav_frame(&w, a)) wav_close(&w);
                else { if (!wav_frame(&w, b)) { b[0] = a[0]; b[1] = a[1]; } frac = 0; }
            }
        }
        if (!w.f) {
            if (handle >= 0) { shv_audio_output(handle, NULL); shv_audio_close(handle); handle = -1; }
            plat_sleep_ms(20);
            continue;
        }
        if (handle < 0) {
            /* user 0xFF = sistem; tipe 0 = MAIN, cadangan 1 = BGM; format 1 = S16 stereo */
            handle = shv_audio_open(0xFF, 0, 0, GRAIN, OUT_RATE, 1);
            if (handle < 0) handle = shv_audio_open(0xFF, 1, 0, GRAIN, OUT_RATE, 1);
            if (handle < 0) {
                char m[64];
                snprintf(m, sizeof m, "audio: sceAudioOutOpen gagal 0x%08X", (unsigned)handle);
                plat_log(m);
                wav_close(&w);
                continue;
            }
        }
        memset(buf, 0, sizeof buf);
        for (int i = 0; i < GRAIN && w.f; i++) {
            for (int c = 0; c < 2; c++)
                buf[i * 2 + c] = (short)(a[c] + (long long)(b[c] - a[c]) * frac / OUT_RATE);
            frac += w.rate;
            while (frac >= OUT_RATE) {
                frac -= OUT_RATE;
                a[0] = b[0]; a[1] = b[1];
                if (wav_frame(&w, b)) continue;
                if (loop && fseek(w.f, w.start, SEEK_SET) == 0) {
                    w.pos = 0;
                    if (wav_frame(&w, b)) continue;
                }
                wav_close(&w);
                break;
            }
        }
        {
            int vol = g_vol;
            if (vol < 256)
                for (int i = 0; i < GRAIN * 2; i++) buf[i] = (short)((buf[i] * vol) >> 8);
        }
        shv_audio_output(handle, buf);   /* memblok sampai buffer sebelumnya terpakai */
    }
    wav_close(&w);
    if (handle >= 0) shv_audio_close(handle);
    g_running = 0;
    return NULL;
}

static void request(const char *path, int loop)
{
    lock();
    snprintf(g_path, sizeof g_path, "%s", path);
    g_loop = loop;
    g_gen++;
    unlock();
}

/* Suara tertanam (sadbor.wav, adzan.wav, ...) ditulis ke SHV_DIR sekali per sesi (menimpa file lama). */
static void extract_embedded(const char *name, const char *path)
{
    static unsigned char done[16];
    for (int i = 0; i < SHV_SOUNDS_COUNT && i < 16; i++) {
        if (done[i] || !SHV_SOUNDS[i].len || strcmp(name, SHV_SOUNDS[i].name)) continue;
        if (plat_write_file(path, (const char *)SHV_SOUNDS[i].data, SHV_SOUNDS[i].len) == 0) done[i] = 1;
        else plat_log("audio: gagal menulis suara tertanam");
        return;
    }
}

int audio_play(const char *name, int loop)
{
    char path[256];
    FILE *f;
    snprintf(path, sizeof path, SHV_DIR "/%s", name);
    extract_embedded(name, path);
    f = fopen(path, "rb");
    if (!f) return -1;
    fclose(f);
    g_vol = 256;
    request(path, loop);
    if (!g_running) {
        g_quit = 0;
        g_running = 1;
        if (plat_start_thread(audio_thread, NULL) != 0) { g_running = 0; return -1; }
    }
    return 0;
}

void audio_stop(void) { request("", 0); }

void audio_set_volume(int vol)
{
    if (vol < 0) vol = 0;
    if (vol > 256) vol = 256;
    g_vol = vol;
}

void audio_shutdown(void)
{
    g_quit = 1;
    for (int i = 0; i < 100 && g_running; i++) plat_sleep_ms(10);
}
