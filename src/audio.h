#ifndef SHV_AUDIO_H
#define SHV_AUDIO_H
/* name = nama file WAV di SHV_DIR. Return 0 kalau file ada dan diminta diputar. */
int  audio_play(const char *name, int loop);
void audio_stop(void);
/* volume 0..256 (256 = penuh). Di-reset ke penuh tiap audio_play. */
void audio_set_volume(int vol);
void audio_shutdown(void);
#endif
