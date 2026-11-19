#ifndef BROADCAST_RUNNER_HARNESS_H
#define BROADCAST_RUNNER_HARNESS_H

// Everything a broadcast testbench run needs that is not the player under test: the Go SFU's emulated broadcast server,
// the WebRTC speakers, the listener's engine and audio device, the testbench's detectors and the report. It mirrors
// tgcalls_cli's broadcast mode (tools/cli/broadcast_mode.cpp at tgcalls 66a4591) step for step, with the old engine's listener replaced by
// the player (Tests/BroadcastRunner/Sources, Swift), which drives it through this C API. See
// Tests/BroadcastRunner/CLAUDE.md.

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <CoreVideo/CoreVideo.h>

#include <TgVoipWebrtc/BroadcastAudioCoreC.h>

#ifdef __cplusplus
extern "C" {
#endif

// GoSfu_Init, GoSfu_Create, GoSfu_Destroy: 0 when the testbench's server comes up on this host.
int32_t BroadcastRunnerHarnessSelfCheck(void);

typedef struct {
    // audio, tiles, unified or handoff.
    const char *_Nonnull scenario;
    // A go_sfu link profile: wifi, lte, poor-lte, 3g, step-down or "<bps>,<rttMs>".
    const char *_Nonnull profile;
    // Scripted events ("" for none), e.g. notready-burst@8,resync@14,join-missing@18.
    const char *_Nonnull events;
    const char *_Nonnull fixtureDir;
    int32_t availabilityDelayMs;
    bool quiet;
} BroadcastRunnerConfig;

typedef struct BroadcastRunnerHarness *BroadcastRunnerHarnessRef;

// The run up to the listener: the server and its endpoints ep-0..2; except for unified, the three speakers joined
// (speaker 0 the time-coded marker, 1 and 2 at 2300 and 2900 Hz), their audio reaching the SFU, then 3 s; client 1
// added with the profile and events. NULL when any of that fails (the reason is printed).
BroadcastRunnerHarnessRef _Nullable BroadcastRunnerHarnessCreate(const BroadcastRunnerConfig *_Nonnull config);

// The listener enters the call. Except for unified: its engine is created in `none` (muted) on a fake audio device
// (48 kHz stereo, the testbench's RecordingRenderer) that carries the audio core, and the device's playout is started,
// as the shared call device is started with the call. Returns startMs: the wall clock (ms) every report time counts
// from.
int64_t BroadcastRunnerHarnessStart(BroadcastRunnerHarnessRef _Nonnull harness);

// The listener's audio core; NULL for unified. Owned by the harness.
BroadcastAudioCoreRef _Nullable BroadcastRunnerHarnessAudioCore(BroadcastRunnerHarnessRef _Nonnull harness);

// The server's clock (ms): GoSfu_BroadcastServerTimeMs.
int64_t BroadcastRunnerHarnessServerTimeMs(BroadcastRunnerHarnessRef _Nonnull harness);
// The newest available unified part (ms): GoSfu_BroadcastLastPartMs.
int64_t BroadcastRunnerHarnessLastPartMs(BroadcastRunnerHarnessRef _Nonnull harness);
// The CLI's rejoin delay: 2 × the profile's round trip (wifi 20, lte 60, poor-lte 150, 3g 300, step-down 80,
// "<bps>,<rtt>" → rtt, otherwise 100 ms).
int32_t BroadcastRunnerHarnessRejoinDelayMs(BroadcastRunnerHarnessRef _Nonnull harness);

// One part through the client's link (GoSfu_BroadcastFetch): blocks for the link's delivery time; any thread.
// kind 0 audio, 1 video, 2 unified; quality 0/1/2. `status`: 0 success, 1 NotReady, 2 Resync, 3 JoinMissing;
// `responseMs`: the server's clock when the request arrived. The bytes (success only, else NULL) are freed with
// BroadcastRunnerHarnessFree.
uint8_t *_Nullable BroadcastRunnerHarnessFetch(BroadcastRunnerHarnessRef _Nonnull harness, int32_t kind, int64_t timestampMs, int32_t channelId, int32_t quality, int32_t *_Nonnull status, int64_t *_Nonnull responseMs, size_t *_Nonnull length);
void BroadcastRunnerHarnessFree(void *_Nullable bytes);

// A frame the player shows now for `endpointId`: from a pixel buffer (its luma plane) or I420's Y plane. Its burned-in
// counter goes to the testbench's frame sink for that endpoint, arriving at the wall clock.
void BroadcastRunnerHarnessRecordFrame(BroadcastRunnerHarnessRef _Nonnull harness, const char *_Nonnull endpointId, CVPixelBufferRef _Nullable pixelBuffer, const uint8_t *_Nullable y, int32_t strideY, int32_t width, int32_t height);

// The audio core's levels (BroadcastAudioCoreTakeLevels), as the engine reported its levels.
void BroadcastRunnerHarnessRecordLevels(BroadcastRunnerHarnessRef _Nonnull harness, const BroadcastAudioLevel *_Nullable levels, size_t count);

// The promotion to speaker, in tgcalls_cli's order with the engine kept out of broadcast: connection mode none, the
// join payload, the SFU join, connection mode rtc, the join response, muted. The engine's connectivity is reported to
// `rtcConnected` on its own thread, on every change. Blocks (up to 5 s for the payload); false when a step fails.
bool BroadcastRunnerHarnessPromote(BroadcastRunnerHarnessRef _Nonnull harness, void (*_Nonnull rtcConnected)(void *_Nullable context, bool isConnected), void *_Nullable context);

// A stream's playback read from the controller (unified only), ms from startMs.
typedef struct {
    bool hasStart;
    double startMs;
    int32_t stallCount;
    double stallMs;
    bool hasLatency;
    double latencyMedianMs;
} BroadcastRunnerControllerPlayback;

void BroadcastRunnerHarnessSetUnifiedController(BroadcastRunnerHarnessRef _Nonnull harness, const BroadcastRunnerControllerPlayback *_Nonnull playback);

// The blocks after startMs in which `tone` ("marker", "2300", "2900", "1000") has been heard so far.
int32_t BroadcastRunnerHarnessHeardBlocks(BroadcastRunnerHarnessRef _Nonnull harness, const char *_Nonnull tone);

// A silent listener-audio part as the server builds it (go_sfu's GoSfu_TestBuildOpusPart), for the runner's tests:
// channel i is `ssrcs[i]`; `endpointsJSON` maps channel indexes to video endpoints ({"1":"ep-a"}). Freed with
// BroadcastRunnerHarnessFree; NULL on error.
uint8_t *_Nullable BroadcastRunnerHarnessTestAudioPart(const uint32_t *_Nonnull ssrcs, int32_t count, const char *_Nonnull endpointsJSON, size_t *_Nonnull length);

// The end of the run: the server's stats read first, the listener and the speakers stopped, the reports computed and
// written to `reportPath` (none when empty) with implementation "player". `promotedAtMs` is ms from startMs, -1 for
// none. Destroys the harness and shuts the server down. False when the report could not be written.
bool BroadcastRunnerHarnessFinish(BroadcastRunnerHarnessRef _Nonnull harness, const char *_Nonnull reportPath, int32_t durationS, int32_t repetition, int32_t rejoins, int64_t promotedAtMs);

#ifdef __cplusplus
}
#endif

#endif
