/* Bamboo Live Translation — C ABI for the Rust core (TinyASR + Hy-MT2 + VietTiny-TTS).
 *
 * All callbacks are invoked from arbitrary background threads; the host must marshal to its UI thread.
 * Every function returning `char *` returns a heap-allocated UTF-8 JSON object
 *   {"ok": true, "data": ...}  or  {"ok": false, "error": "..."}
 * that the caller must free with bamboo_string_free(). NULL is treated as an empty/error result.
 *
 * Events pushed through the callback have the shape {"event": "<name>", "payload": {...}}.
 * Event names: job-update, job-remove, history-cleared, settings, models-changed,
 *              download-progress, live-state, live-update, session-finalize.
 */
#ifndef BAMBOO_H
#define BAMBOO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Bamboo Bamboo;
typedef void (*bamboo_event_fn)(const char *event_json, void *userdata);
/* Speaker diarization hook: returns a malloc/strdup-allocated JSON string
 * {"speakers":[...]} (one 1-based speaker per cue), or NULL if unavailable.
 * Rust frees the returned pointer with free(). Called on a background thread. */
typedef char *(*bamboo_diarize_fn)(const char *wav_path, const char *cues_json, void *userdata);
/* Online speaker assignment for a live sentence: returns 1 or 2 (1-based), or <= 0 if unavailable. */
typedef int32_t (*bamboo_live_speaker_fn)(const char *session_id, const float *pcm16k, size_t n, void *userdata);

/* Creates the app state (loads settings + history from disk, spawns nothing heavy). */
Bamboo *bamboo_new(bamboo_event_fn callback, void *userdata);
/* Registers the optional host diarizer used by the live-session finalize pass. */
void bamboo_set_diarizer(Bamboo *b, bamboo_diarize_fn callback, void *userdata);
/* Registers the optional host online diarizer used while a live session is running. */
void bamboo_set_live_diarizer(Bamboo *b, bamboo_live_speaker_fn callback, void *userdata);
void bamboo_free(Bamboo *b);
void bamboo_string_free(char *s);

/* Static registry + current settings + model status + persisted history. */
char *bamboo_bootstrap(Bamboo *b);
char *bamboo_update_settings(Bamboo *b, const char *settings_json);
char *bamboo_refresh_say_voices(Bamboo *b);

/* Model management. */
char *bamboo_download_specs(Bamboo *b);
char *bamboo_missing_models(Bamboo *b, const char *prefix);
char *bamboo_missing_essentials(Bamboo *b);
char *bamboo_download_model(Bamboo *b, const char *id);
char *bamboo_cancel_download(Bamboo *b, const char *id);

/* Pipeline entry points (asynchronous: progress arrives as events). */
char *bamboo_transcribe_file(Bamboo *b, const char *path);
char *bamboo_run_text_source(Bamboo *b, const char *text);
char *bamboo_run_text_target(Bamboo *b, const char *text);
char *bamboo_delete_job(Bamboo *b, const char *id);
/* Deletes every sentence job that belongs to one live listening session. */
char *bamboo_delete_session(Bamboo *b, const char *session_id);
char *bamboo_clear_history(Bamboo *b);
char *bamboo_cancel_pending(Bamboo *b);

/* Live translation: the host captures audio (microphone via AVAudioEngine, or system/app audio via
 * Core Audio process taps), converts to 16 kHz mono f32 and pushes chunks here. TinyASR commits
 * sentences on its own; committed sentences are translated and synthesized in the background and
 * reported through job-update events. `source_kind` ("mic" | "system") and `source_label` (e.g.
 * "Mic trực tiếp", "Âm thanh máy", "Google Chrome") are stored on the jobs produced by the session. */
char *bamboo_live_start(Bamboo *b, const char *source_kind, const char *source_label);
void bamboo_live_push(Bamboo *b, const float *pcm16k, size_t n);
char *bamboo_live_stop(Bamboo *b);

const char *bamboo_version(void);

#ifdef __cplusplus
}
#endif

#endif /* BAMBOO_H */
