# TelegramVoip

The app's wrappers around tgcalls (`OngoingCallContext`, `OngoingGroupCallContext` in `Sources/GroupCallContext.swift`)
and the app-side broadcast player's platform for listeners. The controller and the listener session are
`submodules/BroadcastPlayback` (its `CLAUDE.md`).

## The broadcast player inside the group call context

Every call that has an engine creates `OngoingGroupCallContext(…, broadcastPlayer: true)`; RTMP streams have no
engine at all (`GroupCallStreamPlayer` in `submodules/TelegramCallsUI`, `GroupCallMediaPath`). With `broadcastPlayer`,
`Impl` owns a `BroadcastListenerSession` on its queue, bound by `GroupCallBroadcastPlatform` (the screencast contexts
pass false and keep none):

- **Modes** (`GroupCallModeRouting`). The engine knows only `none` and `rtc`: a `.broadcast` is the engine's `none`
  and the session's broadcast; `none` and `rtc` go to both, the call's keep flag to the session. A context without a
  session (screencast) idles its engine in `none` for a broadcast. A unified broadcast never reaches a call context:
  `PresentationGroupCall` logs it and leaves the engine in `none` (`GroupCallMediaPath.callContextBroadcast`), and the
  call shows connecting with nothing playing. That is why a joined call's kind must be known at creation:
  `PresentationCallManager.joinGroupCall` asks `getCurrentGroupCall` when the cached call lacks it
  (`GroupCallMediaPath.resolvedStreamKind`; a cached active call's `isStream` reads back nil after a relaunch).
- **Network state.** The engine's connectivity reaches `session.setRtcConnected` from the ObjC callback, on the
  queue, in the same step (the handoff's "stopped in the same step"); never through the `networkState` signal. The
  call's `networkState` is the session's (`isBroadcast` = the session's mode is broadcast).
- **Levels.** The engine emits a levels array every 100 ms in any mode (its own level at least), and the call reads
  each array as a full snapshot, so session levels are held (`GroupCallBroadcastLevels`, each ssrc's maximum) and ride
  the engine's next emission as `.source(ssrc)`, as the engine merged its broadcast levels into its tick. Emitted on
  their own they alternated with arrays without them.
- **Volumes, channels, video.** `setVolume` and `setRequestedVideoChannels` go to both; `video(endpointId:)` merges the engine's output and
  `GroupCallBroadcastVideoOutput`'s (one of them produces at a time).
- **Bandwidth.** The session's network class follows `account.networkType` (`broadcastNetworkClass`: none, wifi,
  cellular); a new class starts every tile at its ceiling again. The player keeps no bandwidth estimate (nothing reaches
  `HLSBandwidthStore`).
- **Log.** The session and its controller write their events (plays, stalls, quality steps, edges, rejoins) to the app log
  as `BroadcastListenerSession`; an RTMP stream's controller writes as `GroupCallStreamPlayer`.
- **Teardown.** `stop` (and `deinit`) stop the session and close the platform before the engine stops: the audio core
  is the ObjC context's (`broadcastAudioCore`, borrowed), and after `close()` no answer, decode, enqueue or core call
  goes through.

Pieces:
- `GroupCallBroadcastFetcher`: the controller's fetches through `BroadcastPartSource` (`NetworkBroadcastPartSource`):
  the engine's status mapping, response times in seconds, an audio part's channel map (`BroadcastListenerAudioReadInfo`),
  unified parts as video channel 1. Edge 0 is `.failed`.
- `GroupCallBroadcastVideoOutput`: one decoder per endpoint on its own serial queue, parts opened on delivery (again
  on re-delivery), a 60 Hz timer showing the frame of the latest reached play (`BroadcastPlayhead`), frames out as
  `VideoFrameData`; played-out parts are released. An endpoint whose last part is behind the playing segment (its tile
  is no longer requested) is retired at the next play, decoder, queue and timer with it; a later part recreates it on
  the same subscription (`testAnEndpointNoLongerDeliveredIsRetired`).
- `broadcastPartSlice` (the part header, `BroadcastPartHeaderParse`) and `broadcastNetworkClass`.

## Capturing real parts

`NetworkBroadcastPartSource` writes every loaded part whole to `<caches>/broadcast-parts` in debug builds, with
`-broadcastPartCapture` on the launch arguments or `TG_BROADCAST_PART_CAPTURE=1` in the environment: the decoders'
real fixtures (`submodules/TgVoipWebrtc/BroadcastMedia/CLAUDE.md`). The file names carry the subject and quality
(`audio-<ts>.bin`, `video-<channel>-<quality>-<ts>.bin`, quality 0 thumbnail to 2 full).

## Rules that do not show up as build errors

- **Telegram-Mac builds this package through `Package.swift` without the player**: the broadcast
  files are in its `exclude:` list, and their uses in `GroupCallContext.swift` sit under `#if os(iOS)`. A new file
  that needs `BroadcastPlayback` joins that list.
- `NetworkBroadcastPartSource` answers every response time in seconds; its nil-result fallback once passed
  milliseconds.
- **A broadcast on the session never asks for a new join payload** (`GroupCallEngineModeChange`). The call joins again
  on every new payload, and the engine regenerates its ssrcs whenever it enters `none`, even from `none`. Sending the
  engine `none` with a new payload at every broadcast join result makes the call join again with a new ssrc; the server
  swaps its source, and the stale update about the old ssrc makes the call stop itself 0.4 s in, silent (every listener
  and RTC live story on the app-side player). `requestCall`'s `none` (a rejoin, a promotion) still re-emits.

## Tests

`//submodules/TelegramVoip:TelegramVoipTests` (`Make.py test --target`): the fetcher's mapping and the part slice
(`GroupCallBroadcastFetcherTests`), an H.264 fixture part decoded into `VideoFrameData` for its endpoint
(`GroupCallBroadcastVideoOutputTests`, `BroadcastMedia/Tests/fixtures/h264.mp4`), a closed platform dropping late
answers and audio (`GroupCallBroadcastPlatformTests`, a one-second Ogg Opus fixture), the part-capture switch
(`NetworkBroadcastPartSourceTests`), and the 1:1 versions the app advertises, with a version no engine is
registered for failing the call instead of leaving it initializing (`CallVersionsTests`; the bridge schedules that
failure, since its queue's `dispatch:` runs inline and the owner sets `stateChanged` after init).
