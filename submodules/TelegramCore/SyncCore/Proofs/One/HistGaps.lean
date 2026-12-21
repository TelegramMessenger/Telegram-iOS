import Proofs.One.HistWellStep

/-!
# Phase C4d, Task 3: every page record and request of the one world is of its one epoch or an older one

The projection's `gaps` is 1; the machine's moves never change it; an M3 move's gap sets a record's and a request's to 0.
So every record and request carries 0 or 1, and the projection keeps history's `GapsOk`.
-/

namespace Proofs

open Model SyncCore SyncCore.History

@[simp] theorem HistoryWorld.setStore_gaps' (w : HistoryWorld) (p : Nat) (s : HStore) :
    (w.setStore p s).gaps = w.gaps := rfl

@[simp] theorem HistoryWorld.writeStore_gaps' (w : HistoryWorld) (p : Nat) (s : HStore) :
    (w.writeStore p s).gaps = w.gaps := rfl

@[simp] theorem HistoryWorld.setRecord_gaps' (w : HistoryWorld) (r : PageRec) :
    (w.setRecord r).gaps = w.gaps := rfl

@[simp] theorem HistoryWorld.feed_gaps' (w : HistoryWorld) (x : History.Input Token) :
    (w.feed x).gaps = w.gaps := by
  unfold HistoryWorld.feed; split <;> rfl

@[simp] theorem HistoryWorld.commit_gaps' (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    (w.commit t plan).gaps = w.gaps := by
  unfold HistoryWorld.commit; split
  · rfl
  · dsimp only; split
    · split <;> rfl
    · split
      · split <;> rfl
      · split <;> rfl

@[simp] theorem HistoryWorld.performEffect_gaps' (w : HistoryWorld) (x : History.Effect Token) :
    (w.performEffect x).gaps = w.gaps := by
  cases x with
  | readCandidates t e c y content =>
    cases h : content.bind w.record? <;> simp [HistoryWorld.performEffect, h, HistoryWorld.setRecord]
  | confirm t e b content =>
    cases h : content.bind w.record? <;> simp [HistoryWorld.performEffect, h, HistoryWorld.setRecord]
  | commit t plan => exact HistoryWorld.commit_gaps' w t plan
  | _ => rfl

set_option maxHeartbeats 1000000 in
/-- The machine's moves leave the world's gaps. -/
theorem HistoryWorld.next_gaps_machine {w w' : HistoryWorld} {c : HChoice} (hm : c.ofMachine = true)
    (hn : w.next c = some w') : w'.gaps = w.gaps := by
  cases c <;> simp only [HChoice.ofMachine, Bool.false_eq_true] at hm <;> simp only [HistoryWorld.next] at hn <;>
    (repeat' (first | split at hn | (rw [Option.map_eq_some_iff] at hn; obtain ⟨_, _, hn⟩ := hn) | (rw [Option.bind_eq_some_iff] at hn; obtain ⟨_, _, hn⟩ := hn))) <;>
    first | (subst hn; simp; done) | (rw [← hn]; simp; done) | (injection hn with hn; subst hn; simp; done) | (cases hn; simp; done) | (cases hn; done) | (simp at hn; done)

/-- Every record and request of the one world of its one epoch (1) or an older one (0). -/
def GapsWell (o : OneHistory) : Prop := (∀ a ∈ o.world.answered, a.gaps ≤ 1) ∧ ∀ q ∈ o.world.requests, q.2.2.2 ≤ 1

theorem gapsOk_project {o : OneHistory} (g : GapsWell o) (chats : List OneChat) : GapsOk (o.project chats) :=
  ⟨fun a ha => g.1 a ha, fun q hq => g.2 q hq⟩

theorem gapsWell_hs {o o' : OneHistory} {r r' : RStore} {server : Server} {left : List Nat} {d : HChoice}
    (g : GapsWell o) (hn : o.next r server left d = some (o', r')) : GapsWell o' := by
  obtain ⟨hmach, hjoin, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨hrf, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · obtain ⟨_, hc⟩ := refused_cases hrf
    unfold GapsWell; rcases hc with ⟨i, q, _, _, he⟩ | ⟨i, q, _, _, he⟩ <;> rw [he]
    · exact ⟨g.1, fun q hq => g.2 q (List.mem_of_mem_eraseIdx hq)⟩
    · exact g
  have G := (gapsOk_project (o := o.at r) g (oneChats r server)).next hW
  have h1 : W.gaps = 1 := (HistoryWorld.next_gaps_machine hmach hW).trans rfl
  exact ⟨fun a ha => h1 ▸ G.records a ha, fun q hq => h1 ▸ G.requests q hq⟩

theorem gapsWell_afterMain {o : OneHistory} (g : GapsWell o) (before : World) (c : Choice) (after : World)
    (r r' : RStore) : GapsWell (o.afterMain before c after r r') := by
  have gp : ∀ (x : OneHistory) (on : Nat → Bool), GapsWell x → GapsWell (x.gapped on) := by
    intro x on hx
    refine ⟨fun a ha => ?_, fun q hq => ?_⟩
    · simp only [OneHistory.gapped, List.mem_map] at ha
      obtain ⟨b, hb, rfl⟩ := ha
      split
      · exact Nat.zero_le _
      · exact hx.1 b hb
    · simp only [OneHistory.gapped, List.mem_map] at hq
      obtain ⟨b, hb, rfl⟩ := hq
      split
      · exact Nat.zero_le _
      · exact hx.2 b hb
  have hr : ∀ (x : OneHistory) (l : List (Nat × Nat)), GapsWell x → GapsWell { x with heard := l } := fun _ _ hx => hx
  unfold OneHistory.afterMain
  split
  · exact ⟨fun a ha => by simp [HistoryWorld.killed] at ha, fun q hq => by simp [HistoryWorld.killed] at hq⟩
  · split
    · exact g
    · exact g
  · split
    · exact g
    · exact g
  · split
    · exact hr _ _ (gp o (fun _ => true) g)
    · exact g
  · split
    · split
      · exact g
      · exact g
    · exact g
  · split
    · split
      · exact g
      · exact gp o _ g
    · exact g
  · split
    · split
      · exact g
      · split
        · exact gp _ _ g
        · exact g
    · exact g
  · exact g

/-- Every reachable one world's records and requests are of its one epoch or an older one. -/
theorem sw_gaps_always {w : SyncWorld} (h : SReachable w) : GapsWell w.hist := by
  induction h with
  | initial => exact ⟨fun a ha => (by cases ha), fun q hq => (by cases hq)⟩
  | fresh => exact ⟨fun a ha => (by cases ha), fun q hq => (by cases hq)⟩
  | @step w0 w1 hr s ih =>
    rcases sw_one_moves s with ⟨c, hn, hrs, hhs⟩ | ⟨hm, hrs, hhs⟩ | ⟨⟨d, hd⟩, hm⟩
    · rw [hhs]; exact gapsWell_afterMain ih _ _ _ _ _
    · rw [hhs]; exact ih
    · simp only [SyncWorld.next] at hd
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hd
      exact gapsWell_hs ih hx

end Proofs
