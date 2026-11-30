#pragma once
/* Two-device lockstep play (device 1 = player 1, device 2 = player 2).
 *
 * Both devices run the whole game. Only the controller state travels: every frame each side sends its own input, tagged with the frame it
 * will take effect (current frame + delay), waits until the other side's input for the current frame is there, and then feeds BOTH players'
 * inputs to the game at the same frame. For that to give the same game on both sides the engine runs on the deterministic virtual clock
 * (same as RBO_FAST=1) and paces itself to 60 fps with the real clock.
 *
 * While a session is active: quick save/load, cheats and pause are refused (they would make the two games differ).
 * Both devices must start from identical game files / SaveData and the same KeyConfig (see rbo_net_default_keymap).
 *
 * Call order: rbo_net_configure() -> rbo_start() -> (feed rbo_net_receive() from the network thread) -> rbo_net_shutdown() after the game ended.
 */
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Transport hook: called from the emulator thread with one small packet (<= 16 bytes). Must deliver it reliably and in order. */
typedef void (*RboNetSendFn)(void *ctx, const uint8_t *data, int len);

/* slot: 0 = this device is player 1, 1 = player 2. delay_frames: input delay (e.g. 4 = 67 ms), same value on both sides.
 * local_scans: the 9 DirectInput scan codes the LOCAL controls produce (same order as KeyConfig: up, down, left, right, A, B, C, D, pause);
 * rbo_set_key() with one of these codes becomes this device's player input. Returns 0 on success. */
int  rbo_net_configure(int slot, int delay_frames, const int local_scans[9], RboNetSendFn send, void *ctx);

/* The key block both devices must write into KeyConfig.v4 for player p (p = 0, 1): 9 scan codes, no overlap between the two players. */
void rbo_net_default_keymap(int player, int out[9]);

/* Feed every packet received from the other device (any thread). */
void rbo_net_receive(const uint8_t *data, int len);

/* The other device is gone: stop waiting for it, its player stands still from now on. */
void rbo_net_disconnect(void);
/* Leave network mode (after the game has finished). */
void rbo_net_shutdown(void);
int  rbo_net_active(void);

typedef struct {
    int active;
    int frame;          /* this device's frame counter */
    int peer_frame;     /* newest frame the other device has told us about */
    int state;          /* 0 ok, 1 waiting for the other device, 2 other device lost, 3 games differ (desync) */
    int desync_frame;   /* first frame at which the summaries differed (state 3) */
} RboNetStatus;
void rbo_net_get_status(RboNetStatus *s);

/* engine-internal */
int  rbo_net_local_key(int dik, int down);   /* 1 = consumed (session active): the key became part of this device's input */
void rbo_net_frame(void);                   /* once per presented frame */

#ifdef __cplusplus
}
#endif
