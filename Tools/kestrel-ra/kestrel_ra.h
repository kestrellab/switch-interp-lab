// RetroAchievements for Kestrel Lab (softcore only), a small C layer over rcheevos' rc_client.
// Swift does the networking (URLSession) and shows the pop-ups; this file owns the rc_client and the game's memory.
#ifndef KESTREL_RA_H
#define KESTREL_RA_H

#include <stddef.h>
#include <stdint.h>

struct retro_memory_map;

#ifdef __cplusplus
extern "C" {
#endif

/// Swift sends the request, then calls kra_http_done with the same `request` once, on any thread.
typedef void (*kra_http_fn)(const char *url, const char *post_data, const char *content_type, void *request);
/// Events from rc_client, during kra_do_frame/kra_idle (the emulation thread). `kind` is an RC_CLIENT_EVENT_* value.
typedef void (*kra_event_fn)(uint32_t kind, uint32_t achievement_id, const char *title, const char *detail,
                             const char *badge_url, uint32_t points);
/// Finished login or game load. result is 0 (RC_OK) on success; message is set on failure.
typedef void (*kra_result_fn)(int result, const char *message, void *context);

void kra_init(kra_http_fn http, kra_event_fn event);
void kra_http_done(void *request, const char *body, size_t length, int status);
/// "rcheevos/12.5.0": the part of the User-Agent header rc_client asks frontends to send.
size_t kra_user_agent_clause(char *buffer, size_t size);

void kra_login_password(const char *user, const char *password, kra_result_fn done, void *context);
void kra_login_token(const char *user, const char *token, kra_result_fn done, void *context);
void kra_logout(void);
/// Copies of the signed-in user's names, token and softcore score; false when nobody is signed in.
int kra_user(char *user, size_t user_size, char *display, size_t display_size, char *token, size_t token_size,
             uint32_t *softcore_score);

/// The core's RETRO_ENVIRONMENT_SET_MEMORY_MAPS, copied (the core may free its own copy). NULL clears it.
void kra_set_memory_map(const struct retro_memory_map *map);
typedef void *(*kra_core_memory_data_fn)(unsigned id);
typedef size_t (*kra_core_memory_size_fn)(unsigned id);
/// Call once the core has loaded the game. console_id is an RC_CONSOLE_* value; path is the game file.
void kra_load_game(uint32_t console_id, const char *path, kra_core_memory_data_fn data, kra_core_memory_size_fn size,
                   kra_result_fn done, void *context);
/// After kra_load_game didn't find the game: looks it up again from another path (hashed as console_id), keeping the
/// memory kra_load_game found.
void kra_identify_again(uint32_t console_id, const char *path, kra_result_fn done, void *context);
void kra_unload_game(void);
/// After each emulated frame, and roughly once a second while paused.
void kra_do_frame(void);
void kra_idle(void);

typedef struct kra_achievement {
    uint32_t id;
    uint32_t points;
    int unlocked;
    int64_t unlock_time;
    char title[256];
    char description[512];
    char badge_url[256];
    char locked_badge_url[256];
    /// "3/10" or "30%" for achievements that count toward a target; empty otherwise.
    char progress[24];
    float progress_percent;
} kra_achievement;

/// The loaded game's achievements (core set, without unofficial). Fills up to `capacity`; returns how many there are.
int kra_achievements(kra_achievement *out, int capacity);
typedef struct kra_leaderboard {
    uint32_t id;
    int lower_is_better;
    char title[256];
    char description[512];
} kra_leaderboard;

/// The loaded game's leaderboards. Fills up to `capacity`; returns how many there are.
int kra_leaderboards(kra_leaderboard *out, int capacity);

typedef struct kra_leaderboard_entry {
    uint32_t rank;
    int64_t submitted;
    int is_user;
    char user[64];
    char score[32];
} kra_leaderboard_entry;

/// Finished leaderboard fetch; `entries` is only valid during the call. total is the number of entries on the server.
typedef void (*kra_entries_fn)(int result, const char *message, const kra_leaderboard_entry *entries, int count,
                               int total, void *context);
/// Fetches the top `count` entries, or `count` entries around the signed-in user. Needs a sign-in, not a loaded game.
void kra_fetch_leaderboard(uint32_t leaderboard_id, int around_user, uint32_t count, kra_entries_fn done, void *context);

/// The loaded game's RetroAchievements id and title; false when no game is loaded.
int kra_game(uint32_t *id, char *title, size_t title_size);

#ifdef __cplusplus
}
#endif

#endif
