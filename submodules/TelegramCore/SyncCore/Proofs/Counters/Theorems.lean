import Proofs.Counters.Exact

/-!
The unread counters' theorems (unread counters plan 4, Task 9; the spec's section on what is proved): every reachable
world's counters agree with the server outside their exceptions (`counters_agree_always`, `Agree.lean`), a confirmed
counter with nothing exempt is the server's count (`counters_confirmed_exact`, `Exact.lean`), and from every reachable
world quiescent steps reach a synced world where every counter on screen is confirmed, and exact unless an excused id
pays for its error (`counters_visible_confirmed`). Their scope (plan 4's D2): the keys are independent, and a repeated
read-all at one version is one request.
-/

namespace Model

open SyncCore SyncCore.Counters

/-- Every shown counter becomes confirmed and exact: from every reachable world, quiescent steps reach M3's synced world
with nothing of the counters' in flight or pending, where every key on screen is confirmed and, with nothing excused,
counts exactly the server's ids. -/
theorem counters_visible_confirmed {w : UWorld} (h : UReachable w) :
    ∃ w', UQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      CountersQuiet w'.ct ∧ ∀ c ∈ w'.ct.chats, c.key ∈ w'.ct.visible → ∃ i, c.index = some i ∧ i.confirmed = true ∧
        (c.excused = [] → i.count = c.server.length) := by
  obtain ⟨w', r, hs, hch, hq, hv⟩ := counters_visible_confirmed_run h
  have hr' := r.reachable h
  refine ⟨w', r, hs, hch, hq, fun c hc hvis => ?_⟩
  obtain ⟨i, hi, hconf⟩ := hv c hc hvis
  refine ⟨i, hi, hconf, fun hex => counters_confirmed_exact hr' c hc i hi hconf ?_⟩
  -- quiet: nothing in flight, no local read, no read-all stored
  obtain ⟨_, _, _, _, hpu, _, hcq⟩ := hq
  obtain ⟨hpr, hra⟩ := hcq c hc
  refine ⟨hex, ?_, hpr, hra⟩
  unfold CounterWorld.inFlight; rw [hpu]; rfl

end Model
