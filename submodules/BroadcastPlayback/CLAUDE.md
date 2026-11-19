# Broadcast playback (`BroadcastPlayback`)

The controller that replaced group-call broadcast playback inside tgcalls (the old engine's `StreamingMediaContext`,
since removed). It decides what a
large chat's listener or an RTMP stream's viewer fetches and when it plays: live position, segment scheduling, part
statuses, rejoin and per-channel quality. It is ported from hls.js 1.7.3 wherever hls.js has a rule, and reuses
`HLSPlayback`'s estimator, shared store and ABR. Foundation-only, so the testbench runs it on the Mac. Host tests:
`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/BroadcastPlayback:BroadcastPlaybackTests` (about 70 s, most of
it the lab; tables print with `--test_output=all`).

## The environment contract

- **Threading.** Every call and callback happens on the environment's one thread.
- **Response timestamps.** `responseTimestamp` is the server's answer time in **seconds**, everywhere.
- **Progress.** `loadPart`'s `progress` is called only by ranged loads. The app's whole-response loads never call it,
  and the abandon rule then runs time-only (hls.js's "no first byte" branch).
- **Mapping.** A loaded audio part's `BroadcastPartInfo` carries its endpoint → video channel mapping and its audio
  length. The environment reads them; the controller never parses parts.
- **Delivery.** `deliver` hands over a complete segment. A segment delivered again (a part re-fetched at a raised
  ceiling) replaces the earlier delivery. It may come after that segment's play has gone out, even after its host time,
  since the controller's transition runs on a timer a few ms late: replace its parts in place.
- **Discard and freeing.** `discard` names loaded parts that were replaced (a re-fetch) or dropped: a resync, a rejoin,
  a stream's jump, and `stop`, which names every delivered segment not yet played out. **Played-out parts are never
  named**: the environment frees a delivered segment's parts once it has played, or they pile up for the whole
  broadcast.
- **Answers may come synchronously**, inside `loadPart` or `requestLiveEdge` (SwiftSignalKit failures often do). The
  controller handles them there and never re-enters a segment it is still issuing.

## Two clocks

- **Listener format.** The controller's clock is the host's (`BroadcastListenerTimeline`), as the old engine's was:
  - `play(segmentTimestampMs:at:offsetMs:)` says when each segment starts. **The next segment's play goes out as soon
    as that segment is ready behind the playing one**, about a second ahead of its host time (the timeline's
    `announce`); the controller's own transition still happens at the boundary. The audio core plays a segment only from
    the moment it has the play, so a play sent at the boundary was 3–40 ms late and left 30–50 ms
    of silence at every boundary in the testbench under load (`testTheNextSegmentsPlayGoesOutBeforeItsHostTime`).
    An environment plays the latest play whose host time has been reached, and **resets the audio core on a stop**: a
    play announced ahead is up to a second past the stop, and a session started within that second would reach it and
    play the old segment (or silence, if retired) until its own next boundary. The listener session does this for both
    its hosts (`BroadcastListenerSession`, below);
  - a segment with no video ends when its audio has played and the next is ready;
  - an underrun waits for `resumeBufferMs`.
- **Unified format.** The player (`ChunkMediaPlayerV2`) is the clock:
  - the controller sends it a position (`setUnifiedPosition`) and parts;
  - the player reports back through `updatePlayback(positionMs:isPlaying:)`;
  - `isPlaying` false while asked to play counts as a stall.

## Rules that do not show up as build errors

- **Start exactly at hls.js's `liveSyncPosition`.** The listener edge is the server's time, so the position is inside a
  part and the first segment plays from that offset. A stream's edge is its newest part's end
  (`last_timestamp_ms + 1000`).
- **Start and resume buffers:**
  - listener: first play at 1 s buffered, resume at 2 s;
  - streams: the player gets its first parts once 2 s is loaded, and after a player stall again once 2 s is loaded
    ahead of it.

  The lab's sweep set the resume values. For streams no value wins every cell on the real ladder (below): 1000 stalls
  6-7 times on step-down, 2000 2-3 times for 0.5 s more in all, 3000 is slower with events; 2000 since 2026-11-03.
- **The stream values assume a player that plays a live source down to 0.2 s.** Today's `ChunkMediaPlayerV2` stops below
  1 s ahead (`isBuffering = playableDuration < 1.0`). With that, streams stall more than today's engine: 1000 ms against
  170 on wifi with events, 8 stalls against 4 on step-down (`testStreamsAgainstTodaysPlayerThreshold`). The app's
  stream source gives it that threshold (`ChunkMediaPlayerPartsState.minimumPlayableDuration` 0.2).
- **No catch-up** (hls.js's defaults). A stall's length stays in the latency. After a server resync or a
  rejoin the player stays that much further from live, where today's engine went silent and snapped back. The lab's
  gate allows exactly that, and only there: latency ≤ the old engine's + 100 ms, plus the controller's own stall time in
  cells with events (against its own baseline, +100 ms flat).
- **A segment requested before any audio part arrived carries no video**, as today, so start never waits for video.
  Later segments request video with the newest mapping. A segment's own audio part then corrects it: wrong channel ids
  are re-requested, and endpoints it lacks are added.
- **A rejoin keeps playing the buffer**, and fetching resumes after the last ready segment. A resync drops what is in
  flight. In listener format fetching continues at max(new anchor, buffer end). On a stream, a jump past the buffer
  happens once the start buffer is loaded at the anchor; the old buffer plays until then. An anchor behind what the
  player was given (even once played out) continues after it, never seeks back. A stream asks nothing while its edge is
  being asked again, and a rejoin that took longer than the window re-anchors (a jump) like a resync.
- **A stream's ladder is medium and full.** The real server refuses thumbnail for a stream (every request for
  @bbcpersian's got `FLOOD_WAIT_44`, which TelegramCore reads as NotReady), so a stream that abandoned down to it stalled
  until it re-anchored (the simulator parity runs, 2026-11-03). The emulated server serves all three; the lab's stream
  cells and baseline use the real ladder (`testAStreamNeverAsksForTheThumbnailLevel`).
- **Quality:**
  - with no estimator on the class, channels take their ceilings. An estimator without weight (an abandon's reset, a
    seeded prior) is an estimate: its default is what hls.js chooses from, so after an abandon the next segment is
    chosen at the reset bitrate, not loaded at the ceilings;
  - otherwise `BroadcastQualityChooser` takes hls.js's choice extended to a segment of several channels: the smallest
    tiles step down first and the focused tile last. For one channel it is exactly `HLSAbr.nextAutoLevel`;
  - level bitrates are learned from the parts (`BroadcastLevelBitrates`, seeded 3.3 / 1.0 / 0.3 Mbit/s);
  - a raised ceiling re-fetches the endpoint's buffered parts by that segment's own channel id. Never the playing
    segment.
- **Sampling** (one sample per segment):
  - bytes over the busy time the shared store charged its data responses;
  - less hls.js's TTFB estimate when the segment opened the link's busy period;
  - the TTFB is sampled from NotReady and error answers sent with nothing else in flight;
  - the duration is floored at hls.js's 50 ms (`minDelayMs`), so a small part answered within its round trip still
    carries weight (`HLSBandwidthEstimator` floors lower for small parts).

  Without the subtraction, one request per part reads a 12 KB audio part at 0.3 Mbit/s on 3g, and the estimate is
  shared with HLS videos (`HLSBandwidthStore`).
- **Abandon** never runs before the first play, never for audio, and not while the class has no estimator. It is
  time-only (whole responses). In the lab it takes the step-down stream from 6 stalls to 1 and tiles on step-down from
  2 to 1; ranged loads (progress every 64 KB) won 320–1100 ms on three step-down cells but turned the step-down
  stream's 1 stall into 6 (`testRangedProgressAgainstTimeOnly`, with a no-abandon arm).

## The handoff coordinator (`BroadcastHandoffCoordinator`)

The listener-to-speaker rule that `GroupInstanceCustomImpl` applied inside tgcalls, ported exactly so nothing changes
at the handoff. The listener session drives it for both its hosts (the app's call context and the testbench runner):
it tells it the mode the
call sets (`setMode(_:keepBroadcastIfWasEnabled:)`, the engine's old `setConnectionMode` arguments) and the engine's
RTC connectivity (`setRtcConnected`, from the engine's network state, which connects only in `rtc`). It answers with
`isBroadcastPlaying`, which starts and stops the player and the audio core, and the `networkState` the call shows
(`isTransitioningFromBroadcastToRtc` is the app's `isReconnectingAsSpeaker`).

- Leaving broadcast with keep marks it kept: it plays on through the rejoin, connected and transitioning. Without keep
  it stops at once.
- The first RTC connectivity change stops a kept broadcast **at once**, in the same call: the engine stopped it the
  instant ICE and DTLS were writable, with no wait for first audio.
- "Connected" in broadcast comes from a status tick at creation and every 500 ms, as the engine's timer gave it, not
  from audio actually playing.
- **Two quirks, ported on purpose:** a kept broadcast that re-enters broadcast mode stays marked kept, so a later RTC
  change still ends it; and an RTC change while still in `none` ends a kept broadcast, leaving the call not connected.
- Tests: `BroadcastHandoffCoordinatorTests`, on `ScriptedEnvironment`'s manual clock (`--test_filter` runs them without
  the lab).

## The listener session (`BroadcastListenerSession`)

The listener's player as its hosts run it: the app's call context (`OngoingGroupCallContext`) and the
testbench runner, so the testbench holds the app's composition to the engine's baseline. The host implements
`BroadcastListenerPlatform` (network, decoders, the audio core, video), all on one thread, the core's control thread.

- **A fresh controller for every play.** The coordinator's `broadcastPlayingUpdated(true)` creates the controller and
  an audio handover (`BroadcastAudioHandover`), applies the network class and the requested channels, starts it,
  activates the core and polls levels every 100 ms. `false` deactivates the core, stops the handover (gate closed, core
  reset: the contract's reset on stop), stops the controller, stops the video and drops held bytes. A stopped
  controller's late answers are dropped (a generation check).
- **Bytes are held only between a part's load and its segment's delivery**, then handed to the audio handover (once
  per segment) and to the video. A re-delivery carries only the re-fetched part. Played-out parts are freed by the
  host's video output and by the core.
- **The rejoin rule.** A join-missing answer makes the controller ask for a rejoin, which the call performs through its
  own `none`: the session holds broadcast through that `none` (the buffer plays on), and the next broadcast join calls
  the controller's `rejoined()`. A rejoin answered with `rtc` stops at once. Every other `none` without keep (the
  call's own reconnects) stops the player, and the next broadcast starts a fresh one, as the engine restarted.
- **Volumes** reach the core at once, playing or not (the core keeps every ssrc's); channels carry into the next play.
- `stop(keepingAudio: true)` is the testbench's: the core stays active and unreset until its device stops.
- Helpers shared with the runner: `BroadcastPlayhead` (the latest reached play, which video follows) and
  `BroadcastAudioHandover`.
- Tests: `BroadcastListenerSessionTests` (a scripted platform on a manual clock).

## The app's two hosts

- **Listeners and RTC live stories:** `OngoingGroupCallContext` (`submodules/TelegramVoip`, its `CLAUDE.md`) hosts a
  session on its queue, with `GroupCallBroadcastPlatform`: the engine idles in `none` while the session plays, and
  the call's mode changes, levels, volumes, channels, video and network state keep their call sites.
- **RTMP streams and RTMP live stories:** no engine. `GroupCallStreamPlayer` (`submodules/TelegramCallsUI`) runs a
  unified controller on main, feeding `ChunkMediaPlayerV2` through `BroadcastStreamPlayerSource` (each part placed
  by `BroadcastStreamTimeline`'s offset chaining); the player's status is the controller's clock
  (`.playing` is motion), its own audio session the stream's only one. Its parts name their codec, so the player
  decodes video itself; a video tap (`ChunkMediaPlayerV2`'s `onVideoSampleBuffer`) keeps small copies (at most
  480 px, about 15 a second) and releases each on the player's clock as the call's `"unified"` video, which feeds
  the sheet's blurred backdrop. **The sheet's aspect is the player's** (`videoAspect`, read
  from each frame's format description at enqueue, 16:9 for a frame without one): the copies come after the player
  has shown a frame, and the video view's aspect is a default 1.0 until its first copy, so taking it drew the first
  frame square for a moment. The player's view stays hidden until that aspect has been applied, in the layout pass
  that sizes it (`MediaStreamVideoAspect`): posted from the player's queue, it can reach main after the frame.
  `ChunkMediaPlayerV2`'s status carries no dimensions.

## The lab (`Tests/`)

- **What it copies.** It copies the Go SFU's emulated broadcast server and link (`SimulatedBroadcastServer`,
  `PartLink`) and the testbench's scenarios (audio, tiles with the 10 s swap, unified), profiles and scripted events. It
  runs 30 cells at 10 join phases each, with metrics under the testbench report's names.
- **The legacy model.** `LegacyEngineModel` ports the old engine's `StreamingMediaContext` scheduler.
  `BroadcastLabCalibrationTests` holds it to the recorded engine (`BroadcastEngineBaseline`, generated by
  `Tools/engine-baseline/generate.py` from `tgcalls/tools/cli/broadcast-baseline`, which stays as recorded: the old
  engine can no longer be run). Never edit it by hand.
- **Changes to the scheduler go through the lab.**
  - `testTheControllerIsNoWorseThanTheLegacyModelInAnyCell` is the gate: start +50 ms, stalls ≤, stall time +250 ms,
    latency +100 ms (in event cells plus the controller's own stall time, as above).
  - No cell may be worse than `BroadcastLabBaseline`.
  - The legacy model must stay calibrated.
- **What it cannot see.** The audio ring, decode time, frames and heard blocks are the testbench run's
  (`Tests/BroadcastRunner`), on the real decoders and devices.
