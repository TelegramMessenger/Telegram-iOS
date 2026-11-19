# M5 Task 4: history liveness, the proof's design

Theorem (`Proofs/History/Liveness.lean`): `history_synced_reachable`: from every reachable `HistoryWorld` whose core
runs, quiescent steps (`HChoice.quiescent`: performs, answers, confirmation answers, deliveries, timers, the host's
wants) reach one where every viewed chat has no hole (`HistorySynced.b`). Viewing does not change on a quiescent step.

## World changes it needs

- `HReachable.launch` takes a stopped core (`w.core = none`), as M3's `launch`: a relaunch over a running core would
  reuse its live tokens.
- `closeOk` also needs `closed.1 ≤ closed.2`: `subtractRange` over a crossed range splits a hole into two overlapping
  ones (safe, but not a progress). Swift's `ClosedRange` cannot be crossed.

## Measures

- Outer: `V w`, the summed length of the viewed chats' holes (`h.2 + 1 - h.1`). Holes are ranges inside `[1, topId]`
  (`HolesOk`), so `V = 0` is synced. No quiescent step adds a hole; a commit closes a range (now never crossed), which
  never lengthens one.
- The drain (a chosen run, no timer fired): lexicographic `(timerFired inputs in the inbox, weight)`. The weight: wants
  13 when they could start and 1 when running, paused or backing off; running fills by stage (request 9, reading 7,
  confirming 4, committing 2); effects (send 3, readCandidates 2, confirm 3, commit 2, startTimer 1, cancel 1); requests
  and confirmations 2; inputs 1; timers 0. Every row of the machine on a fed-back input and on a withdrawn want lowers
  it (`start` turns a 13 into 1 + 9 + 3). The drain's order: withdraw a stale want (one no viewed chat's first hole
  matches), else perform the first effect, answer the first request, the first confirmation, deliver the first input.
  It ends **settled**: nothing in flight but timers, every want fresh.
- From settled, with a viewed chat's first hole `e` (its top `h2`): want `e` if it is not wanted, fire and deliver its
  pause's and its backoff's timers, which starts it alone (nothing else is ready: `next = none`, owners distinct); then
  its fill runs to its commit, which closes a range `(x, h2)` with `x ≤ h2`: `V` drops. On a confirming chat the
  confirmation's cut keeps `h2`, the candidate nearest the edge (`orderByDistance`'s head, the candidates distinct).

## Invariants (over `HReachable`)

- `HInv`, `GapsOk` (Task 3).
- `HolesOk`: every hole is a range inside `[1, topId]`; stored ids distinct; answered pages' ids distinct.
- `MInv`: a stopped core has nothing in flight; a running one (`MOn`):
  - tokens fresh: every token in flight, every page record's, every owner's below `nextToken`;
  - owners (running fills' tokens, pauses', backoff timers') distinct; a paused entry and a waiting entry once each;
    `next = none` (no ready want left unstarted);
  - every running fill has its stage's evidence in flight (an effect, a request, a confirmation, an input), every
    pause and backoff timer its timer's; a pending `cancel` names no running fill;
  - the inbox holds only fed-back inputs.
