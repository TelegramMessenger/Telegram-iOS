# Broadcast runner (the new player in the tgcalls testbench)

A host binary that plays the tgcalls testbench's broadcast scenarios with the app-side broadcast player and writes the
testbench's report, so `broadcast_report.py compare` holds it to the old engine's recorded baseline
(`submodules/TgVoipWebrtc/tgcalls/tools/cli/broadcast-baseline/`).

## Shape

- **The player** (`Sources/`, Swift, `BroadcastRunnerCore`). Listener scenarios run the app's own composition:
  `BroadcastListenerSession` (controller, handoff coordinator, audio handover, levels, the rejoin rule) on
  `RunnerPlatform`, which binds the decoders (`BroadcastMediaC`), the audio core (`BroadcastAudioCoreC`) and
  `RunnerVideo` and fetches through `RunnerEnvironment`. Its rejoin is the app's sequence: the session sees `none`, then
  `broadcast`, after the CLI's two round trips (`RunnerRejoin.session`). Unified runs the controller on
  `RunnerEnvironment` with the stream player model.
- **The harness** (`Harness/`, C++ with a C API, `BroadcastRunnerHarness`): everything that is not the player. It
  reuses the testbench's own libraries (`tools/cli`: `group_participant`, `broadcast_metrics`, `broadcast_signals`,
  `broadcast_report`), so speakers, detectors and report keys are the old engine's.
- **Swift sees C through modules** made by `swift_interop_hint`: the harness's header, and the C-only wrapper libraries
  `//submodules/TgVoipWebrtc:broadcast_audio_core_c` and `:broadcast_media_c` (the libraries' other headers are C++,
  which a Swift module cannot hold). This is the first host target in the repo mixing Swift with C/C++; it builds with
  a plain `./build-input/bazel-9.2.0-darwin-arm64 build //Tests/BroadcastRunner:broadcast_runner`.
- The harness defines the `webrtc::AudioDeviceModule::Create` stub every host binary linking webrtc's
  `audio_device_data_observer.cc` needs.

## Running

From the repository root (the fixtures' default path is relative):

- `./bazel-bin/Tests/BroadcastRunner/broadcast_runner --self-check` checks that every linked piece answers.
- One run takes the old engine's broadcast flags (tgcalls_cli's former `--mode broadcast`, which recorded the
  baseline), e.g.
  `… broadcast_runner --mode broadcast --broadcast-scenario handoff --broadcast-profile wifi --duration 25 --broadcast-report /tmp/r/handoff.json`.
  The report is the old engine's schema with `"implementation": "player"`. A unified report carries only the
  controller's four `video.unified.*` keys and `server.*` (the stream's player is the lab's `ChunkMediaPlayerV2` model,
  sampled as the lab samples it), so compare it with
  `--metrics video.unified.startMs,video.unified.stallCount,video.unified.stallMs,video.unified.latencyMedianMs`.
- The matrix: `run-matrix.sh` (its header has the compare calls). Today the listener compare exits 0. **The unified
  compare exits 1** with exactly one line: `unified-wifi-events video.unified.stallMs`, measured 259–311 ms against a
  limit of 209.3. That is an accepted difference (see "Results"). Read that exit by its lines: any other unified
  failure, or that stall well above the measured range, is a regression.
- Tests: `./build-input/bazel-9.2.0-darwin-arm64 test //Tests/BroadcastRunner:BroadcastRunnerTests` (the player side:
  outcomes, part info, audio handover, stop and teardown, rejoin, arguments), `//Tests/BroadcastRunner:harness_test`
  (a handoff run: the core heard in `none`, then the promotion) and `//Tests/BroadcastRunner:broadcast_part_format_test`
  (the emulated server's parts read by the old engine's decoders, their test-only copy in
  `submodules/TgVoipWebrtc/BroadcastMedia/Tests/EngineReference`: the format's specification).
- **Teardown order matters to the report:**
  - The core stays active until `Finish` stops the listener's device. The audio report counts a trailing silence of
    30 ms or more as a stall, and the gap was 16–19 ms with four runs at a time.
  - Nothing reaches the core or the harness once the teardown has run, since `Finish` frees both: the platform's fetch
    gate (`RunnerPlatform.stop()`), then `session.stop(keepingAudio: true)`, which closes the audio gate without
    resetting or deactivating the core.
  - When the coordinator ends broadcast (the handoff), the session deactivates and resets the core, as the app does.

## Diagnosing a run

A report says how many stalls, not when. Two environment switches, both off by default:

- `BROADCAST_RUNNER_TRACE=1` prints the controller's deliveries and plays and the core's enqueues
  (`TRACE <ms since entering broadcast> …`), and the environment's traffic: `load <ts> <kind>`, `answer <ts> <kind>
  status=<0 ok, 1 NotReady, 2 resync, 3 join missing> bytes=… took=<ms from the load>`, `edge?` / `edge <ms>`,
  `position <ms>` (a stream's start or jump), `discard [<ts>…]`; for a stream also `player plays|stalls at <ms>` when the
  player model changes state. `play … ahead=Nms` is how long before its host time the core got the play.
  **A negative `ahead` is a gap**: the core plays silence until it learns of a segment, then from the host-time
  position. Only a start or a resume has `ahead=0`; the next segment's play arrives ~990 ms ahead. The first runs found
  every next play 3–12 ms late, and ~42 ms late with two runs side by side (timer slop under load), because the
  controller's timeline sent it only once the previous segment had ended: a 40–50 ms stall at every boundary in half the
  parallel runs. Fixed in the controller (it announces the next play when the segment is queued); the video follows the
  same rule (`BroadcastPlayhead`, in BroadcastPlayback). At the end, `teardown` and the harness's `listener stopped`
  bound the time the core must stay audible.
- `BROADCAST_RUNNER_STALL_TRACE=1` prints, at the end, the audio stalls counted from each 250 ms offset on
  (`STALLTRACE <offset> <count> <ms>`, without the handoff window, so the handoff gap shows too); a drop between two
  offsets puts a stall there. The last line, from the run's end on, is what the teardown alone recorded (must be 0).

## Results (2026-11-02)

The new player passes the old engine's baseline in every listener cell (audio, tiles, handoff: 500 checks, 0 failures,
confirmed by a second matrix) and in every stream check but one, accepted as a deliberate difference. Tables, the
aggregated cells and the compare outputs: `results/` (`results/README.md`).

- **Audio:** starts in 50–420 ms against the engine's 0.8–1.4 s, 110–460 ms closer to live, and with events at most one
  stall of 30–260 ms where the engine's lasted 1.1–2.0 s (wifi: none against 1.4 s).
- **Tiles:** in the 25 s cells every tile plays 670–700 frames of 702 against the engine's 100–590, with no video stall
  without events (the engine stalls 0.4–12 s; on step-down 4.2 s against 21 s), and on 3g 3.4 s from live against 7.6 s.
  **Partly bought with quality**, which the compare cannot see. On poor-lte, 3g and step-down the player's ABR shows
  smaller video. On 3g it shows 320 px for every frame, where the engine showed its tiles at their ceilings for the
  frames it managed.
- **Handoff:** the same gap as the engine's (10–12 blocks of 10 ms), no overlap.
- **Streams (controller):** start 30–40% sooner, and in every cell with events no more stalls and far less stall time
  (3g: none against the engine's 2, 7.2 s), except **wifi with events: 259–311 ms of stall (mean 281) against 156**.
  - The stream player stops with 0.2 s left (its live threshold, where the engine played to zero).
  - After the scripted NotReady burst, the first retry that succeeds lands within one retry cadence (100 ms plus the
    round trip and timer slop) of the burst's end, and it lands late in most runs.
  - The user accepted it rather than retrying faster (more requests during real outages, FLOOD_WAIT among them) or
    asking the player for 0.1 s.
- **Tails the median gate hides** (neither reproduced, `results/README.md`): a ~3.9 s audio loss in two parallel
  tiles-wifi-none runs at the same moment, and six short stalls in one audio-step-down-events run.
- **What changed to get there:** the controller sends the next segment's play ahead of its host time (the late plays
  in "Diagnosing a run"). The final review then made the runner's teardown safe and kept the core audible through
  it, and made a stopping player reset the core. The audio and handoff cells passed again after that (160 checks, 0
  failures, confirmed).
