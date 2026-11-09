# M4 Task 4: liveness with the chat list — design notes

Statement wanted (spec 7, the plan's decision 8):

    theorem c_synced_reachable (h : CReachable w) (hv : w.cl.viewing = true) :
      ∃ w', CQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c) ∧
        ChatListSynced w'.cl

Composition (no lexicographic measure across the two worlds):

1. M3's `synced_reachable` on `w.main` (reachable by `main_reachable`) gives a quiescent M3 run to a synced, terminal
   main world. Each M3 quiescent step lifts to `CQuiescentStep.main`; the chat list follows by `afterMain`, which
   keeps `ClInv` and `viewing`.
2. From there only chat-list quiescent steps: they leave the main world as it is (`cl_step_main`), so it stays synced.
   Needed: `cl.core.isSome = main.core.isSome` (kill and launch move both; a terminal main world is launched, since
   `launch` is quiescent), and a chat-list run to `holes = []` (then `covered_always` gives every dialog listed).

The chat-list run (step 2), with `viewing`, the core launched, the dialogs fixed (moves are not quiescent):

- Outer induction on `H = Σ_{h ∈ holes} (1 + #dialogs h covers)`. A page computed during the run is fresh (its dialog is
  a current dialog, covered by its hole, not by its own key), so applying it decreases `H` strictly
  (`covers` is transitive through `above_trans`).
- Inner: a weighted sum over everything in flight that decreases on every step that does not decrease `H`. Weights
  along a fill's pipeline (send effect > request > inbox answer > commit effect > inbox committed), and on the
  sources of wasted fills, which exist only from before the run: answered entries whose page is stale (its dialog
  moved), commit effects and inbox answers for tokens the machine does not await, waiting entries (backoffs: no new
  failure is quiescent), wanted holes the store no longer has. Each such source causes at most one wasted fill; give
  it a weight above a whole fill's.
- Machine invariants needed (`Proofs/ChatList/Machine.lean`): idle ⇒ every wanted hole backs off (`start` runs after
  every row that frees the slot); a running request or commit has its effect, request or answer in flight; a backoff's
  timer is in effects, timers or the inbox. With these, a state where no quiescent step is enabled has `holes = []`.

Checked empirically first: `ChatListWorldTests`' 300 random sessions end synced with a view on.
