# Broadcast video quality: the requested quality first, step down on evidence

Date: 2026-11-23. Subsystem: `submodules/BroadcastPlayback` (master; the app-side player of group-call broadcasts: a
large voice chat's listener, an RTMP stream's viewer). Read its `CLAUDE.md` first.

## Why

On the owner's iPhone, on Wi-Fi, a voice chat's stream showed every video tile at thumbnail for the whole session, also
after the screen asked for full. The cause is measured (2026-11-23, diagnostic logs of the player's sampler on the
device):

- Every part request waits 0.3–1.2 s for the server's answer, whatever the part's size (the TTFB estimate settled at
  0.31–0.45 s). Parts are whole MTProto responses: there is no first-byte time.
- The player samples bandwidth as a segment's bytes over the link's busy time, taking one TTFB off only when the segment
  opened the link's busy period. 29 of 52 segments were requested while the previous one's answer was pending and were
  charged their whole wait: 0.1–0.3 Mbit/s for ~15 KB. The estimate stayed at 0.2–0.3 Mbit/s; hls.js's choice
  (`BroadcastQualityChooser`) then fits nothing above thumbnail (medium 1.0, full 3.3 Mbit/s seeds).
- The lab did not see it: its `PartLink` round trip is 0.02–0.3 s and ends before the next segment is requested. With
  a fixed 0.5 or 0.7 s server wait the lab reproduces it: every tile whose ceiling is medium or full stays at thumbnail.
- The old engine (tgcalls, the App Store build) never adapted: every tile at its ceiling, a stream at full.

Four attempts to keep the estimate-driven design and correct it (a minimum sample size, step-up on early arrival, a
budgeted re-fetch, keeping a step-up only while larger parts arrive as fast) each either left the device-like case at
thumbnail or added stalls on the lab's slow links. On a fast link with a long server wait no sample is bandwidth-bound,
so an estimate cannot be made right there. Their code was not kept.

**The owner's priority:** err on the side of quality; stalling that the builder judges acceptable is acceptable.

## Goals

- A listener or viewer gets each tile at the quality the screen requests (its ceiling) whenever the link carries it,
  whatever the server's answer time.
- A link that cannot carry it settles at a level that keeps up, after at most a brief stall, and tries the higher level
  again later, less often after each failure.
- Never worse than the old engine on any lab cell (it never stepped down), and still fewer stalls than it on slow links.

## Non-goals

- A bandwidth estimator for broadcast parts. No changes to the server, TelegramCore's network layer, or HLS's ABR.
- Faster start or lower latency than today.

## Anti-goals (failure even if it works)

- Thumbnail or medium video on a good connection.
- A link that cannot carry a level stalling over and over at it (probing up without back-off).
- Broadcast samples dragging down the bandwidth estimate HLS videos read from the shared `HLSBandwidthStore`.

## Approaches considered

1. **The requested quality first, step down on evidence** (picked by the owner). Start every tile at its ceiling; the
   estimate no longer lowers quality in advance; step a tile down only when its parts actually arrive too late; step
   back up after a run of on-time segments, with back-off. Matches "err on quality" and does not rely on measuring
   bandwidth through the server's wait. Cost: a slow link can stall briefly before stepping down and on each failed
   step-up; the controller's own lab baseline (which buys its fewer stalls with thumbnail video) is re-recorded.
2. **Keep hls.js's ABR and fix its input**: separate wait from transfer by fitting time = wait + bytes ÷ bandwidth
   across part sizes, seeded by `DownloadThroughputMeter`. Rejected: on a fast link a full part's transfer (~60 ms) is
   swamped by 0.3–1.2 s of wait jitter; quality would hinge on a measurement that noisy.
3. **Seed from the app's throughput meter and sample only large parts.** Rejected: the meter is nil until 512 KB of
   other media arrived in the last 120 s, so a listener who just opened the stream gets nothing from it; and large
   broadcast parts were wait-bound on the device too.

## Design

### Levels: a ceiling and a per-tile cap

- Each requested tile (listener format) and the stream's one channel (unified format, ladder medium–full) has a
  **cap**: the highest level the player will request for it. A segment requests each tile at `min(ceiling, cap)`,
  never below the tile's floor (`minQuality`).
- The cap starts at the ceiling: on start, on a rejoin, on a resync, on a network class change, and for a tile whose
  ceiling is raised (the user asked for it: the raise's in-place re-fetch stays as today, at the new ceiling).
- `BroadcastQualityChooser` and the estimate no longer choose levels. (Removing the chooser and its tests, or keeping
  the type unused, is the builder's call; nothing may call it for a choice.)

### Evidence the link cannot keep up (step down)

- **A late part.** A video (or unified) part above its floor that is still in flight when the buffer left can no longer
  wait for it is abandoned and requested again one level lower, and that tile's cap drops to that level. "Can no longer
  wait": buffered ahead ≤ the TTFB estimate + a margin (my call: 0.25 s; the level below is assumed to cost about one
  wait), and the part has been in flight longer than twice the TTFB estimate (my call, from planning): a slow answer,
  not only a late request. When the server's wait alone makes a part late, stepping down cannot help (the level below
  waits as long), and on the device the median wait is close to the buffer the player keeps at the live edge. This replaces hls.js's estimate-based abandon (`checkAbandon`'s `HLSAbr.abandonDecision`) for broadcast parts.
  Audio is never abandoned (unchanged).
- **A stall waiting on video.** When playback stalls (listener underrun, or the stream player's stall) and the segment
  it waits for has its audio but a video part still in flight, that tile's cap drops one level (the part itself is
  handled by the abandon rule).
- One step per event. With several tiles, a step down goes to the tile whose part was late; where one event implicates
  several (a stall waiting on more than one video part), the smallest ceiling steps down first and the focused (highest
  ceiling) tile last, as today's chooser orders them.

### One event, one level (my calls, from the builder check)

- **One late part steps its tile down at most one level.** Its replacement (at the level below) is exempt from the
  late-part rule; a stall waiting on a part already replaced does not step again; and after a step-down that tile does
  not step down again for 2 s. Without this, one slow answer took a tile from its ceiling to its floor in under a
  second: the replacement is late at once (the 100 ms poll finds it still under the line), and the stall that follows
  counts again.
- **Later segments follow the cap.** When a tile's cap drops, its parts in later in-flight segments above the cap are
  requested again at the cap (they would be late too); this is part of the same event.
- **Several late parts in one poll** step each of their tiles once.
- **Issue order:** a segment's video parts are issued highest ceiling first (the focused tile first). Parts share the
  link in request order, so the last-issued part is the one that runs late; today's order (`requestedChannels`) made
  that the focused tile in the lab.
- **The server's lateness is not the link's.** Lateness counts only for a part whose request is in flight. A part
  between NotReady retries (no request in flight) is the server not having it yet (the lab's 2 s NotReady burst, a live
  edge), not evidence against the link. One exception: a part that has had only NotReady answers for 2 s while its
  segment's audio has data steps its tile down one level, for a level the server refuses for good (FLOOD_WAIT reads as
  NotReady; a stream's server refuses thumbnail).
- **Streams** step down only through the late-part rule. A stream player's stall has causes of its own (unreadable
  parts, its 0.2 s threshold) and does not step down.

### Evidence it can (step up)

- A segment is **on time** when it completes with at least the start buffer still ahead (listener 1 s, stream 2 s:
  `startBufferMs`, `unifiedStartBufferMs`).
- After `stepUpSegments` on-time segments in a row (my call: 4; the builder may tune it within 2–8) since the tile's
  last cap change, the cap rises one level toward the ceiling. One tile per step, the focused (highest ceiling) tile first.
- **Back-off.** A step-up followed, within its next `stepUpSegments` segments, by a step-down of that tile is a failed
  step-up: the tile's required run doubles (4, 8, 16 … up to 64 segments, about a minute; the cap of the doubling may
  be tuned within 32–128). A step-up that holds for
  that long resets it to 4. Resets with the cap (start, rejoin, resync, network class, raised ceiling).

### What the estimate still does

- The broadcast player stops writing samples to the shared `HLSBandwidthStore` (they measure the server's wait). The
  TTFB estimate (`BroadcastTTFBEstimator`, the player's own) stays; the abandon rule uses it. Learned level bitrates
  stay only if a rule still reads them (the builder's call to remove what becomes dead).

### Logging

One app-log line per cap change, in the session's log (`BroadcastListenerSession` / `GroupCallStreamPlayer`):
`broadcast: <endpoint> down to <level>: <reason>` (late part at …, stall waiting on video) and
`broadcast: <endpoint> up to <level>: <n> segments on time`, plus the back-off when it grows. The device check reads them.

## The lab

- **A server wait.** `PartLink` gains a per-request wait before the response's bytes, for data and NotReady answers
  alike, drawn deterministically (a seeded generator). The device logs have no per-request issue-to-answer times, only
  these (owner's iPhone, 2026-11-23, 332 segments, Wi-Fi): a segment's busy time as the store charges it (from the later
  of the previous completion and the busy period's start, summed over its parts) p10 506 ms, p25 601, median 758, p75
  910, p90 1116, up to 2.6 s; the TTFB estimate (NotReady answers on an idle link) 0.31–0.45 s. Choose the per-request
  distribution so that the lab's charged segment busy times match those quantiles within ±15% and its TTFB estimate
  lands in 0.3–0.45 s (a starting point: median 0.45 s, p90 0.9 s, tail to 1.5 s). The profile is `wifi-server-wait`
  (50 Mbit/s plus that wait), in a **separate cell set for gate 3 and the quality metric**, not in `LabProfiles.all`:
  `BroadcastEngineBaseline` (the old engine, recorded, not regenerable) has no such cells, and the calibration and gate 1
  stay as they are. A parameter
  for the audio part's size (a silent chat's Opus is ~220 bytes a part; the lab's fixture is 12 300) is worth adding:
  the device's first segments were that small.
- **A quality metric.** Per cell, the share of video parts played (delivered and not replaced before playing) at their
  tile's ceiling at that time, after the first 3 s and excluding a second around the tiles swap; and the same for the
  stream (`video.unified`).
- **Gates:**
  1. Every cell no worse than the old engine on the audio metrics (`testTheControllerIsNoWorseThanTheLegacyModelInAnyCell`,
     unchanged).
  2. Slow links still stall less than the old engine (`testTilesOnSlowLinksStallLessThanTheLegacyModel`). If the
     quality-first policy cannot meet it on `tiles-3g-none` and `tiles-step-down-none` after tuning the step-up run and
     back-off (bounds below), it becomes "no more stalls than the old engine" (my call, under the owner's "err on the
     side of quality"); the raise keeps re-fetching at the new ceiling. The commit says which held.
  3. New: on `wifi`, `lte` and `wifi-server-wait` (tiles and stream, with and without events) at least 95% of played
     video parts at their ceiling.
  4. The controller's own baseline (`BroadcastLabBaseline`) is re-recorded with the new policy; the commit shows the
     before/after table. Slow cells may stall more than today's baseline (the owner accepted it), within gate 1.
- Tests pinning the old estimate-driven behaviour (`BroadcastControllerQualityTests`' chooser and abandon cases,
  `BroadcastQualityChooserTests`) are rewritten for the new rules or removed with the code they test.

## Verification on the device

On the owner's iPhone, a voice chat stream with video, on Wi-Fi: every tile reaches its ceiling within a few seconds and
stays there (the log's `up to`/`down to` lines; no `down to` on good Wi-Fi). With a throttled link (Network Link
Conditioner, 3G): the tile steps down after at most a brief stall, settles, and its step-ups back off.

## Left to the builder

The step-up run and back-off values within the bounds above, the abandon margin (0.25 s, within 0.15–0.5 s), removing
dead code (the chooser, bitrate learning), how the quality metric is computed and aggregated from the lab's deliveries,
the per-request wait distribution within the calibration targets, and keeping the lab's profiles in step with the Go
SFU's (`tools/go_sfu/broadcast_server.go`) where it shares their names.
