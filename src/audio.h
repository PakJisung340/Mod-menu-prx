#ifndef SHV_AUDIO_H
#define SHV_AUDIO_H
/* name = nama file WAV di SHV_DIR. Return 0 kalau file ada dan diminta diputar. */
int  audio_play(const char *name, int loop);
void audio_stop(void);
void audio_shutdown(void);
#endif
