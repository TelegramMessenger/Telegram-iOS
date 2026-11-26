# Opus DRED in 1:1 calls (InstanceV2ReferenceImpl), adaptive mode

Builds on the group-call design (`2026-11-26-opus-dred-group-calls-design.md`): libopus 1.6.1 with DRED, the WebRTC
fork's `TGCALLS PATCH: Opus DRED` (encoder DRED config, decoder rebuild, NetEq gap rules), and the neural weights
downloaded from a public channel post (`GroupCallDredWeightsLoader`).

## Intent

1:1 calls get DRED too, but in libopus's normal adaptive mode: the loss figure libopus plans for is WebRTC's own
estimate from the peer's loss reports, not a fixed preset. A 1:1 call has a real peer that reports loss (no SFU in
between), so the adaptive mode works as designed there.

## Decided by the owner (2026-11-26)

1. **InstanceV2ReferenceImpl only** (call versions 10.0.0 and 11.0.0). Every other engine is untouched.
2. **Switched per call by the call's JSON parameters** (`phoneCall.custom_parameters`, the same at both ends), **default
   on**, and by a **Debug Settings row**, as for group calls.
3. **No loss preset**: libopus gets WebRTC's loss estimate (`fixed_packet_loss_percent` stays 0).
4. **48–64 kbit/s total** audio in 1:1 calls with DRED, DRED included (today a fixed 32 × 1024). First 64 fixed; the
   owner chose the range after the device calls (below): it gives way under congestion, and the floor keeps DRED's
   share when random loss pulls the bandwidth estimate to its bottom.
5. **No wait for the weights**: a call whose weights are not cached when it is answered starts without DRED, and
   the download starts for later calls (option A).
6. **11.0.0 runs on its own field trials** and no longer sets the process-wide string (owner, 2026-11-26). M159's
   WebRTC reads trials only through each object's `Environment`; the process-wide string is only the fallback of an
   `Environment` created without trials, and it is looked up at every read, so until now a 1:1 call replaced a running
   custom-engine group call's trials (its audio allocation, DRED, `DiscardPacketsWithUnknownSsrc`) and such a group call
   the trials of a held 1:1 call. **tgcalls' iOS audio device restarts its audio unit after an interruption always**
   (option A): it read `WebRTC-Audio-iOS-Holding` from the process-wide string, which every 1:1 engine set and the
   custom group engine's string lacks, so the behaviour depended on which call came last; group calls now get it too.
   The other 1:1 engines (13.0.0, 14.0.0, 18/19) keep setting the process-wide string (out of scope).

## Design

### tgcalls

- Key `audio_dred` in the call's JSON parameters (`getCustomParameterBoolDefaultTrue`: absent or `true` = on,
  `false` = off). DRED also needs the weights: `Descriptor::opusDnnWeights` (the same blob as
  `GroupInstanceDescriptor::opusDnnWeights`); none, or a blob that is not well formed, means no DRED either way.
  Only Bazel builds have DRED (`TGCALLS_ENABLE_OPUS_DRED`), as for group calls.
- Sending, with DRED on: the engine's Opus encoders get `dred_duration_10ms = 100` and the weights, nothing else. The
  loss figure is WebRTC's (`OnReceivedUplinkPacketLossFraction`: the peer's reports smoothed over WebRTC's clock with
  a 10 s time constant, capped at 20%, passed as a whole percentage; M159 has no 0/1/5/10/20% steps); in-band FEC
  stays as negotiated (on). The audio sender's `max_bitrate_bps` is 64000 instead of 32 × 1024, and the call's own
  trials set `WebRTC-Audio-Allocation/min:48kbps,max:64kbps/`, so the audio floats between 48 and 64 kbit/s with the
  bandwidth estimate (the send stream asks for 70.4–86.4 kbit/s with its 22.4 kbit/s of packet overhead; measured in
  the CLI). Without DRED, today's fixed allocation: WebRTC's voice engine makes the sender's max both min and max
  (32768).
- Why not a wider range (measured on two devices, 17–24% random loss): WebRTC's loss-based estimator (v2) treats
  random loss as congestion and held the estimate at its floor for the whole lossy period (`Switch to HOLD. Bounded
  BWE: 86`, the fixed 64 kbit/s plus overhead). A floating audio bitrate therefore sits at its minimum exactly when
  DRED is needed; 48 keeps most of DRED's share there.
- Receiving, with DRED on: the call's field trials enable `WebRTC-Audio-OpusDred` and `WebRTC-Audio-OpusGeneratePlc`;
  the decoder factory gives Opus decoders the weights. The call's trials are all it reads (decision 6): every
  `Environment` the engine creates (PeerConnection factory, network manager, port allocator, signaling SCTP) gets
  them, empty with DRED off.
- Log line once per call: `InstanceV2ReferenceImpl: Opus DRED on|off (weights N bytes | no weights | not usable)`.
- Encoder and decoder factories: shared with the group engines' code (`GroupOpusDred`), generalised with a mode
  (group: fixed loss, no FEC, fixed bitrate; 1:1: adaptive).

### App

- `OngoingCallContext` passes `opusDnnWeights` (ObjC `OngoingCallThreadLocalContextWebrtc` → `Descriptor`).
- `PresentationCall`, when the call is answered (`.active`): the weights from the loader's cache, else none and a
  download in the background (no wait); the Debug setting's override written into the call's JSON parameters
  (`audio_dred`; `CallDredSettings.customParameters`).
- Debug Settings ▸ "Calls: DRED" (Server, On, Off), `ExperimentalUISettings.callDredOverride: Bool?`.
- The loader becomes `OpusDredWeightsLoader` (it serves both kinds of call) and gains a no-wait start.
- Call log: `Opus DRED (1:1): server audio_dred …, override …, weights …`.

## What adaptive mode gives (measured, FEC on)

`opus_dred_encoder_test`'s `testAdaptiveDredFollowsReportedLoss`: 20 ms frames, 64 kbit/s, FEC on, a voiced test
signal, WebRTC's encoder on a simulated clock, a report every 500 ms. At 0% no packet carries DRED. With 20% reported
from t = 0 (WebRTC's cap, so the most a 1:1 call can get): none for 4 s (the smoothed figure is still low), DRED in
36% of packets in the fifth second, in every packet from the seventh, reaching back 115 ms then, 195 ms at 10 s and
295 ms from 20 s on (of the 1 s allowed). The packets grow by about 6 bytes on average (DRED's bits come out of the
same bitrate). The earlier figures here, computed from libopus's formula with WebRTC's old steps, overstated it. At
48 kbit/s (the range's floor, where random loss holds the bandwidth estimate): DRED from the eighth second, in every
packet from the eleventh, 115 ms of reach then and 255 ms from 25 s on.

## Results (2026-11-26)

- Host: `opus_dred_encoder_test`'s `testAdaptiveDredFollowsReportedLoss` (above), `group_opus_dred_test` and
  `group_opus_dred_unavailable_test` (the 1:1 factory adaptive with weights, today's packets without; the call's trials
  ignore a process-wide group string), `signaling_sctp_options_test`, `TelegramCallsUITests` 233/233
  (`CallDredSettingsTests`, `OpusDredWeightsLoaderTests`' prefetch).
- CLI (11.0.0, `--opus-dnn-weights`): both sides `Opus DRED on, weights 1998208 bytes, audio 48000-64000 bps`, the
  bitrate allocator asked for 70400–86400 bps (48–64 kbit/s plus overhead), the encoders created with DRED, the
  decoders logging DRED receive lines, audio both ways. (Before the range: min = max = 64000.) `{"audio_dred":false}`: off, 32768 as today; no weights: off; 13.0.0: no DRED line; DRED on one side only:
  audio both ways; 10.0.0 and the mtproto transport the same as 11.0.0; `run-negotiation-tests.sh` green (its
  `android-late-cam` failed once of four runs, its known rate).
- Devices (K1 simulator ↔ iPhone Duo, the link conditioner's loss on the Duo, ~24% each way; at fixed 64 kbit/s): the
  first call after install had no DRED from the Duo (its weights were not cached; it downloaded them for the next
  call). In the second, the Duo's packets carried DRED from about 20 s into the loss (up to 255 ms), K1 rebuilt
  280–480 ms per 10 s from it, and the gaps whose next packet carried no DRED fell from 82 to 17–21 per 10 s (most
  likely speech pauses). Most of the missing audio (~65%) was single lost packets, which in-band FEC covers before
  DRED is asked; K1's own encoder reached a 15% loss figure (DRED both ways). The bandwidth estimate sat at its floor
  throughout the loss (see decision 4).
- App: a `debug_sim_arm64` build; on K1 the Debug row "Calls: DRED" (Server, On, Off) under "Group calls: DRED loss".
- Not yet: a device call at 48–64 kbit/s (the range came after the device calls), and listening against DRED off.

## Approaches considered

- **Adaptive (chosen, owner):** libopus's own balance from the measured loss; no preset to maintain.
- Fixed loss figure as in group calls: rejected by the owner for 1:1 calls (the peer's loss reports are real).
- Weights: no wait (chosen) / download at first ring / wait up to 4 s at answer (see decision 5).

## Verification

- Host: tgcalls test of the adaptive encoder factory (DRED present only when the encoder is told about loss; none at
  0%), of the field trials (DRED keys only with DRED on, everything else from the process-wide string), and the
  JSON/override/weights resolution.
- CLI: a 1:1 call (11.0.0) with `--opus-dnn-weights`: the encoder and decoder set up with DRED, 48–64 kbit/s; without
  weights or with `{"audio_dred":false}`: none; on another engine: none. The CLI's 1:1 media cannot be made lossy
  (host to host over ICE), so the loss → DRED behaviour is checked by the host tests and the device call.
- App: `TelegramCallsUITests` (the Debug override in the JSON, the no-wait start), a simulator build, and a 1:1 call
  on a simulator with the console log.

## Left to the builder

- Exact JSON plumbing for the override, the factory generalisation, test names.
