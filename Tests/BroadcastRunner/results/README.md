# The new player against the old engine's baseline (broadcast Plan 5, Task 6)

Matrix run 2026-11-02 on the host, `run-matrix.sh` twice (A and B, 5 repetitions per cell, 2 at a time), after the
controller's announce fix (8ab8898ec6). `player-*.json` are matrix A aggregated with `broadcast_report.py aggregate
--prefix player`; `compare-listener.txt` and `compare-unified.txt` are `compare` of A against
`tools/cli/broadcast-baseline` with B as `--confirm` (unified on its four controller keys).

- Listener cells (audio, tiles, handoff): 500 checks, 0 failures, 0 unconfirmed.
- After the final review's fixes (d6dcc5233e: teardown, reset on stop), the audio and handoff cells ran twice more
  (C and D, 75 runs each): 160 checks, 0 failures, 0 unconfirmed. Tiles and streams were not rerun; the tables below
  are still matrix A.
- **Plan 6: the listener cells on the shared session** (`BroadcastListenerSession`, the app's composition), matrices E
  and F (125 runs each): 500 checks, 0 failures, 4 unconfirmed. The four are one cell's latency
  (`tiles-poor-lte-events`: audio 4637 against a limit of 4349, the tiles' 4151 against 3891 in E; F passed at 4144).
  That cell sits at its limit in every matrix: one stall per run of 80–1400 ms by join phase, and latency follows
  it (no catch-up). Its per-run latencies were 3777–5096 in A and B and 3807–5016 in E and F; A's median was 4327
  against the same 4349.
- Streams: 40 checks, 1 failure, confirmed: `unified-wifi-events video.unified.stallMs`, 270 against a limit of 209.3
  (engine 156). **Accepted as a deliberate difference** (the user's ruling): the stream player stops with 0.2 s left (the
  spec's live threshold for `ChunkMediaPlayerV2`; the engine played its buffer to zero), and resumes one transfer after
  the first NotReady retry that reaches the server once the scripted 2 s burst is over.
  - **Measured:** the ten matrix runs stalled 259–311 ms, mean 281 (A 311/259/269/271/270, B 311/280/270/270/301).
    That is about +125 ms on the engine's 156. Three separate traced runs gave 262, 172 and 281.
  - **Why it varies:** retries go 100 ms after each answer, as the engine's. Where the first retry after the burst
    lands depends on that cadence plus the round trip and timer slop, measured against the burst's end. Here that
    lands it late in most runs. A random phase would average about 220 ms (a model, not a measurement). The lab's
    200 came from its exact 120 ms cadence.
  - **This check fails in every matrix like these.** The unified compare exits 1 with exactly this line. Any other
    unified failure is a regression, and so is this value well above the measured range.
- **Video quality, which the compare cannot see** (widths and bytes are informational). On poor-lte, 3g and step-down
  the player shows smaller video than the engine, because its ABR steps quality down and the engine's never did. On
  3g every tile frame is 320 px, where the engine showed its tiles at their ceilings (640 and 1280 px) for the far
  fewer frames it managed. On wifi both show the ceilings.
- **Tails the median gate hides,** neither reproduced in a traced rerun:
  - In matrix B, two tiles-wifi-none runs that ran side by side each lost about 3.9 s of audio at the same moment
    (about 2100 blocks heard of 2500; video kept playing). 0 of 18 traced reruns reproduced it, at 2 and 4 runs at a
    time. Most likely a host event.
  - audio-step-down-events A#4 had 6 short stalls (210 ms in all). 4 traced reruns had only the event's single stall.

Medians, player / engine. Lower is better except frames and blocks. Streams are the controller's, sampled from the
lab's player model.

**Audio** (player / engine medians)

| cell | start ms | stalls | stall ms | latency ms | marker blocks |
|---|---|---|---|---|---|
| wifi none | 51 / 1082 | 0 / 0 | 0 / 0 | 3542 / 3912 | 2497 / 2386 |
| wifi events | 51 / 832 | 0 / 1 | 0 / 1420 | 3539 / 3886 | 2485 / 2284 |
| lte none | 82 / 982 | 0 / 0 | 0 / 0 | 3576 / 3943 | 2492 / 2388 |
| lte events | 86 / 988 | 1 / 1 | 30 / 1100 | 3586 / 3955 | 2486 / 2292 |
| poor-lte none | 235 / 1214 | 0 / 0 | 0 / 0 | 3721 / 4112 | 2473 / 2374 |
| poor-lte events | 234 / 1094 | 1 / 1 | 260 / 1410 | 3978 / 4089 | 2447 / 2242 |
| 3g none | 424 / 1198 | 0 / 0 | 0 / 0 | 3920 / 4376 | 2461 / 2367 |
| 3g events | 421 / 1399 | 1 / 1 | 250 / 2020 | 4107 / 4408 | 2439 / 2148 |
| step-down none | 104 / 1029 | 0 / 0 | 0 / 0 | 3600 / 3978 | 8970 / 8864 |
| step-down events | 103 / 1024 | 1 / 1 | 160 / 1110 | 3600 / 3998 | 8936 / 8743 |

**Tiles** (player / engine medians)

| cell | audio stall ms | ep-0 frames | ep-0 stall ms | ep-2 frames | ep-2 stall ms | ep-2 latency ms |
|---|---|---|---|---|---|---|
| wifi none | 0 / 0 | 702 / 576 | 0 / 2374 | 702 / 586 | 0 / 388 | 3056 / 3410 |
| wifi events | 100 / 885 | 702 / 420 | 117 / 4275 | 702 / 420 | 115 / 4270 | 3127 / 3402 |
| lte none | 0 / 0 | 701 / 540 | 0 / 2605 | 701 / 572 | 0 / 774 | 3088 / 3468 |
| lte events | 410 / 1435 | 695 / 390 | 418 / 4978 | 695 / 390 | 418 / 4980 | 3488 / 3530 |
| poor-lte none | 0 / 15 | 698 / 518 | 0 / 3598 | 698 / 518 | 0 / 3604 | 3214 / 3617 |
| poor-lte events | 620 / 3505 | 669 / 346 | 608 / 7213 | 669 / 346 | 608 / 7216 | 3831 / 3663 |
| 3g none | 0 / 10045 | 691 / 187 | 0 / 11894 | 691 / 276 | 0 / 10587 | 3428 / 7634 |
| 3g events | 710 / 9775 | 683 / 98 | 705 / 12112 | 683 / 189 | 704 / 11128 | 4108 / 7436 |
| step-down none | 4170 / 18815 | 2527 / 1944 | 4183 / 21174 | 2527 / 1953 | 4178 / 19272 | 7275 / 13422 |
| step-down events | 4620 / 20610 | 2506 / 1824 | 4637 / 24091 | 2506 / 1824 | 4631 / 24099 | 7721 / 18140 |

**Handoff** (player / engine medians)

| cell | audio stall ms | gap blocks | overlap blocks |
|---|---|---|---|
| wifi none | 0 / 0 | 10 / 11 | 0 / 0 |
| lte none | 0 / 0 | 11 / 11 | 0 / 0 |
| poor-lte none | 0 / 0 | 12 / 12 | 0 / 0 |
| 3g none | 0 / 0 | 11 / 12 | 0 / 0 |
| step-down none | 0 / 0 | 10 / 12 | 0 / 0 |

**Streams (controller)** (player / engine medians)

| cell | start ms | stalls | stall ms | latency ms |
|---|---|---|---|---|
| wifi none | 92 / 152 | 0 / 0 | 0 / 0 | 3966 / 3914 |
| wifi events | 91 / 142 | 1 / 1 | 270 / 156 | 4231 / 3996 |
| lte none | 371 / 564 | 0 / 0 | 0 / 0 | 4271 / 4360 |
| lte events | 381 / 554 | 1 / 1 | 169 / 682 | 4438 / 4404 |
| poor-lte none | 1161 / 1728 | 0 / 0 | 0 / 0 | 5035 / 5581 |
| poor-lte events | 1151 / 1755 | 1 / 2 | 320 / 3174 | 5118 / 5583 |
| 3g none | 2362 / 3470 | 0 / 0 | 0 / 0 | 6232 / 7304 |
| 3g events | 2342 / 3414 | 0 / 2 | 0 / 7180 | 6191 / 7120 |
| step-down none | 402 / 578 | 1 / 4 | 1920 / 13162 | 6148 / 10836 |
| step-down events | 392 / 568 | 2 / 5 | 2280 / 13902 | 6650 / 10984 |

