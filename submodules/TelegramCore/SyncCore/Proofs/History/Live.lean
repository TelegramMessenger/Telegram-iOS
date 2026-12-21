import Proofs.History.Machine
import Proofs.History.Safety

/-!
The history world's machine invariant (M5 Task 4), what liveness needs of every reachable world: a stopped core has
nothing in flight; a running one's tokens are fresh, its owners distinct (`MFacts`), and every running fill, pause and
backoff timer has its item in flight: a token with the kind of thing that will come back for it (an effect, a request,
a confirmation, an input or a timer). A world step only moves an item from one list to another, a cancel drops only
items no running fill owns, and a delivered input is either the one its fill waits on (`RowOk`) or leaves its owner's
item where it was.
-/

namespace Model

open SyncCore SyncCore.History

/-- An effect's item: its token and the kind of what comes back (0 a page, 1 candidates, 2 a confirmation, 3 a commit's
end, 4 a timer). A cancel brings nothing back. -/
def effItem : History.Effect Token → Option (Nat × Nat)
  | .send t .. => some (t.n, 0)
  | .readCandidates t .. => some (t.n, 1)
  | .confirm t .. => some (t.n, 2)
  | .commit t _ => some (t.n, 3)
  | .startTimer t _ => some (t.n, 4)
  | .cancel _ => none

def inItem : History.Input Token → Option (Nat × Nat)
  | .answered t _ => some (t.n, 0)
  | .candidates t _ => some (t.n, 1)
  | .confirmed t _ | .confirmFailed t _ => some (t.n, 2)
  | .committed t _ => some (t.n, 3)
  | .timerFired t => some (t.n, 4)
  | _ => none

def stageKind : Stage Token → Nat
  | .request _ => 0
  | .reading .. => 1
  | .confirming .. => 2
  | .committing => 3

/-- Everything in flight, as items. -/
def items (w : HistoryWorld) : List (Nat × Nat) :=
  w.effects.filterMap effItem ++ w.requests.map (fun q => (q.1.n, 0)) ++ w.confirms.map (fun q => (q.1.n, 2)) ++
    w.inbox.filterMap inItem ++ w.timers.map (fun t => (t.n, 4))

theorem mem_items (w : HistoryWorld) (it : Nat × Nat) : it ∈ items w ↔
    (∃ e ∈ w.effects, effItem e = some it) ∨ (∃ q ∈ w.requests, (q.1.n, 0) = it) ∨
      (∃ q ∈ w.confirms, (q.1.n, 2) = it) ∨ (∃ x ∈ w.inbox, inItem x = some it) ∨ ∃ t ∈ w.timers, (t.n, 4) = it := by
  simp only [items, List.mem_append, List.mem_filterMap, List.mem_map, or_assoc]

structure HMOn (w : HistoryWorld) (s : HState) : Prop where
  facts : MFacts s
  fresh : ∀ it ∈ items w, it.1 < s.nextToken
  fresh_x : ∀ t, History.Effect.cancel t ∈ w.effects → t.n < s.nextToken
  fresh_a : ∀ r ∈ w.answered, r.token.n < s.nextToken
  kinds : ∀ x ∈ w.inbox, (inItem x).isSome
  ev_run : ∀ f ∈ s.running, (f.token.n, stageKind f.stage) ∈ items w
  ev_paused : ∀ p ∈ s.paused, (p.2.n, 4) ∈ items w
  ev_wait : ∀ y ∈ s.waiting, ∀ t, y.timer = some t → (t.n, 4) ∈ items w
  cancel_ok : ∀ t, History.Effect.cancel t ∈ w.effects → ∀ f ∈ s.running, f.token ≠ t

structure HMInv (w : HistoryWorld) : Prop where
  off : w.core = none → w.effects = [] ∧ w.requests = [] ∧ w.confirms = [] ∧ w.inbox = [] ∧ w.timers = [] ∧
    w.answered = []
  on : ∀ s, w.core = some s → HMOn w s

theorem token_ext {a b : Token} (h : a.n = b.n) : a = b := by cases a; cases b; simp_all

/-- A step that only moves items (none appears from nothing, and one goes only with a cancel naming its token, never a
timer) keeps the invariant. -/
theorem HMOn.move {w w' : HistoryWorld} {s : HState} (m : HMOn w s) (hsub : ∀ it ∈ items w', it ∈ items w)
    (hkeep : ∀ it ∈ items w, it ∈ items w' ∨ ∃ t, History.Effect.cancel t ∈ w.effects ∧ it.1 = t.n ∧ it.2 ≠ 4)
    (hx : ∀ t, History.Effect.cancel t ∈ w'.effects → History.Effect.cancel t ∈ w.effects)
    (ha : ∀ r ∈ w'.answered, r.token.n < s.nextToken) (hk : ∀ x ∈ w'.inbox, (inItem x).isSome) : HMOn w' s where
  facts := m.facts
  fresh := fun it h => m.fresh it (hsub it h)
  fresh_x := fun t h => m.fresh_x t (hx t h)
  fresh_a := ha
  kinds := hk
  ev_run := fun f hf => by
    rcases hkeep _ (m.ev_run f hf) with h | ⟨t, ht, h1, _⟩
    · exact h
    · exact absurd (token_ext h1) (m.cancel_ok t ht f hf)
  ev_paused := fun p hp => by
    rcases hkeep _ (m.ev_paused p hp) with h | ⟨_, _, _, h2⟩
    · exact h
    · exact absurd rfl h2
  ev_wait := fun y hy t ht => by
    rcases hkeep _ (m.ev_wait y hy t ht) with h | ⟨_, _, _, h2⟩
    · exact h
    · exact absurd rfl h2
  cancel_ok := fun t h => m.cancel_ok t (hx t h)

/-! ### What a performed effect does to what is in flight -/

def SameTokens (a b : List PageRec) : Prop := ∀ q ∈ a, ∃ q' ∈ b, q.token = q'.token

theorem setRecord_tokens (w : HistoryWorld) (r : PageRec) (hr : ∃ q ∈ w.answered, q.token = r.token) :
    SameTokens (w.setRecord r).answered w.answered := by
  intro q hq
  simp only [HistoryWorld.setRecord, List.mem_map] at hq
  obtain ⟨q0, hq0, rfl⟩ := hq
  split
  · rename_i h; simp at h
    obtain ⟨q1, hq1, h1⟩ := hr
    exact ⟨q1, hq1, h1.symm⟩
  · exact ⟨q0, hq0, rfl⟩

theorem readCandidates_shape (w : HistoryWorld) (t : Token) (entry : Entry) (closed : Nat × Nat) (ids : List Nat)
    (content : Option Token) : ∃ an cs, SameTokens an w.answered ∧
      w.performEffect (.readCandidates t entry closed ids content) =
        { w with answered := an, inbox := w.inbox ++ [.candidates t cs] } := by
  simp only [HistoryWorld.performEffect]
  split
  · rename_i r hr
    obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
    have hrm := record?_mem hc
    refine ⟨_, _, ?_, rfl⟩
    exact setRecord_tokens w _ ⟨r, hrm.1, rfl⟩
  · exact ⟨w.answered, _, fun q hq => ⟨q, hq, rfl⟩, rfl⟩

theorem confirm_shape (w : HistoryWorld) (t : Token) (entry : Entry) (batch : List Nat) (content : Option Token) :
    ∃ an, SameTokens an w.answered ∧
      w.performEffect (.confirm t entry batch content) =
        { w with answered := an, confirms := w.confirms ++ [(t, content, entry.key.peer, batch)] } := by
  simp only [HistoryWorld.performEffect]
  split
  · rename_i r hr
    obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
    have hrm := record?_mem hc
    refine ⟨_, ?_, rfl⟩
    exact setRecord_tokens w _ ⟨r, hrm.1, rfl⟩
  · exact ⟨w.answered, fun q hq => ⟨q, hq, rfl⟩, rfl⟩

theorem commit_shape (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    ∃ st an r, SameTokens an w.answered ∧
      w.commit t plan = { w with stores := st, answered := an, inbox := w.inbox ++ [.committed t r] } := by
  unfold HistoryWorld.commit
  split
  · exact ⟨w.stores, w.answered, _, fun q hq => ⟨q, hq, rfl⟩, rfl⟩
  · dsimp only
    split
    · split
      · exact ⟨w.stores, _, _, fun q hq => ⟨q, (List.mem_filter.mp hq).1, rfl⟩, rfl⟩
      · exact ⟨_, _, _, fun q hq => ⟨q, (List.mem_filter.mp hq).1, rfl⟩, rfl⟩
    split
    · split
      · exact ⟨_, _, _, fun q hq => ⟨q, (List.mem_filter.mp hq).1, rfl⟩, rfl⟩
      · exact ⟨w.stores, _, _, fun q hq => ⟨q, (List.mem_filter.mp hq).1, rfl⟩, rfl⟩
    · split
      · exact ⟨_, _, _, fun q hq => ⟨q, (List.mem_filter.mp hq).1, rfl⟩, rfl⟩
      · exact ⟨w.stores, _, _, fun q hq => ⟨q, (List.mem_filter.mp hq).1, rfl⟩, rfl⟩

/-- What a performed effect does to what is in flight: it moves the effect's item to where it comes back from, and a
cancel drops the items of its token that are not timers. -/
structure PerformFacts (w : HistoryWorld) (e : History.Effect Token) (w' : HistoryWorld) : Prop where
  core : w'.core = w.core
  effects : w'.effects = w.effects
  answered : SameTokens w'.answered w.answered
  inbox : ∀ x ∈ w'.inbox, x ∈ w.inbox ∨ (inItem x).isSome
  sub : ∀ it ∈ items w', it ∈ items w ∨ effItem e = some it
  keep : ∀ it ∈ items w, it ∈ items w' ∨ ∃ t, e = .cancel t ∧ it.1 = t.n ∧ it.2 ≠ 4
  new : ∀ it, effItem e = some it → it ∈ items w'

theorem perform_facts (w : HistoryWorld) (e : History.Effect Token) : PerformFacts w e (w.performEffect e) := by
  cases e with
  | send t entry b =>
    refine { core := rfl, effects := rfl, answered := fun q hq => ⟨q, hq, rfl⟩, inbox := fun x hx => Or.inl hx,
             sub := ?_, keep := ?_, new := ?_ } <;> simp only [HistoryWorld.performEffect]
    · intro it hit
      rw [mem_items] at hit
      simp only [List.mem_append, List.mem_singleton] at hit
      rcases hit with h | ⟨q, hq | rfl, rfl⟩ | h | h | h
      · exact Or.inl ((mem_items _ _).mpr (Or.inl h))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inl ⟨q, hq, rfl⟩)))
      · exact Or.inr rfl
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl h))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl h)))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr h)))))
    · intro it hit
      left
      rw [mem_items] at hit ⊢
      simp only [List.mem_append, List.mem_singleton]
      rcases hit with h | ⟨q, hq, rfl⟩ | h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl ⟨q, Or.inl hq, rfl⟩)
      · exact Or.inr (Or.inr (Or.inl h))
      · exact Or.inr (Or.inr (Or.inr (Or.inl h)))
      · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
    · intro it hit
      simp only [effItem, Option.some.injEq] at hit; subst hit
      rw [mem_items]; simp
  | startTimer t ms =>
    refine { core := rfl, effects := rfl, answered := fun q hq => ⟨q, hq, rfl⟩, inbox := fun x hx => Or.inl hx,
             sub := ?_, keep := ?_, new := ?_ } <;> simp only [HistoryWorld.performEffect]
    · intro it hit
      rw [mem_items] at hit
      simp only [List.mem_append, List.mem_singleton] at hit
      rcases hit with h | h | h | h | ⟨t', ht' | rfl, rfl⟩
      · exact Or.inl ((mem_items _ _).mpr (Or.inl h))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inl h)))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl h))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl h)))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr ⟨t', ht', rfl⟩)))))
      · exact Or.inr rfl
    · intro it hit
      left
      rw [mem_items] at hit ⊢
      simp only [List.mem_append, List.mem_singleton]
      rcases hit with h | h | h | h | ⟨t', ht', rfl⟩
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (Or.inl h))
      · exact Or.inr (Or.inr (Or.inr (Or.inl h)))
      · exact Or.inr (Or.inr (Or.inr (Or.inr ⟨t', Or.inl ht', rfl⟩)))
    · intro it hit
      simp only [effItem, Option.some.injEq] at hit; subst hit
      rw [mem_items]; simp
  | cancel t =>
    refine { core := rfl, effects := rfl, answered := fun q hq => ⟨q, hq, rfl⟩, inbox := ?_,
             sub := ?_, keep := ?_, new := ?_ } <;> simp only [HistoryWorld.performEffect]
    · intro x hx; exact Or.inl (List.mem_filter.mp hx).1
    · intro it hit
      left
      rw [mem_items] at hit ⊢
      rcases hit with h | ⟨q, hq, rfl⟩ | ⟨q, hq, rfl⟩ | ⟨x, hx, hxi⟩ | h
      · exact Or.inl h
      · exact Or.inr (Or.inl ⟨q, (List.mem_filter.mp hq).1, rfl⟩)
      · exact Or.inr (Or.inr (Or.inl ⟨q, (List.mem_filter.mp hq).1, rfl⟩))
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, (List.mem_filter.mp hx).1, hxi⟩)))
      · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
    · intro it hit
      rw [mem_items] at hit
      rcases hit with h | ⟨q, hq, rfl⟩ | ⟨q, hq, rfl⟩ | ⟨x, hx, hxi⟩ | h
      · exact Or.inl ((mem_items _ _).mpr (Or.inl h))
      · by_cases hqt : q.1 = t
        · exact Or.inr ⟨t, rfl, by simp [hqt], by simp⟩
        · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inl ⟨q, List.mem_filter.mpr ⟨hq, by simp [hqt]⟩, rfl⟩)))
      · by_cases hqt : q.1 = t
        · exact Or.inr ⟨t, rfl, by simp [hqt], by simp⟩
        · exact Or.inl ((mem_items _ _).mpr
            (Or.inr (Or.inr (Or.inl ⟨q, List.mem_filter.mpr ⟨hq, by simp [hqt]⟩, rfl⟩))))
      · cases x with
        | answered t' a | candidates t' a | confirmed t' a | confirmFailed t' a | committed t' a =>
          by_cases hqt : t' = t
          · subst hqt
            simp only [inItem, Option.some.injEq] at hxi
            subst hxi
            first
              | exact Or.inr ⟨t', rfl, rfl, by simp⟩
              | exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl
                  ⟨_, List.mem_filter.mpr ⟨hx, by simp⟩, rfl⟩)))))
          · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl
              ⟨_, List.mem_filter.mpr ⟨hx, by simp [hqt]⟩, hxi⟩)))))
        | timerFired t' =>
          exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl
            ⟨_, List.mem_filter.mpr ⟨hx, by simp⟩, hxi⟩)))))
        | wanted | unwanted | resetPeer => simp [inItem] at hxi
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr h)))))
    · intro it hit; simp [effItem] at hit
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, hst, heq⟩ := readCandidates_shape w t entry closed ids content
    rw [heq]
    refine { core := rfl, effects := rfl, answered := hst, inbox := ?_, sub := ?_, keep := ?_, new := ?_ }
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact Or.inl hx
      · exact Or.inr (by simp [inItem])
    · intro it hit
      rw [mem_items] at hit
      simp only [List.mem_append, List.mem_singleton] at hit
      rcases hit with h | h | h | ⟨x, hx | rfl, hxi⟩ | h
      · exact Or.inl ((mem_items _ _).mpr (Or.inl h))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inl h)))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl h))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl ⟨x, hx, hxi⟩)))))
      · simp only [inItem] at hxi; exact Or.inr (by simp [effItem, hxi])
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr h)))))
    · intro it hit
      left
      rw [mem_items] at hit ⊢
      simp only [List.mem_append, List.mem_singleton]
      rcases hit with h | h | h | ⟨x, hx, hxi⟩ | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (Or.inl h))
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, Or.inl hx, hxi⟩)))
      · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
    · intro it hit
      simp only [effItem, Option.some.injEq] at hit; subst hit
      rw [mem_items]; simp [inItem]
  | confirm t entry batch content =>
    obtain ⟨an, hst, heq⟩ := confirm_shape w t entry batch content
    rw [heq]
    refine { core := rfl, effects := rfl, answered := hst, inbox := fun x hx => Or.inl hx, sub := ?_, keep := ?_,
             new := ?_ }
    · intro it hit
      rw [mem_items] at hit
      simp only [List.mem_append, List.mem_singleton] at hit
      rcases hit with h | h | ⟨q, hq | rfl, rfl⟩ | h | h
      · exact Or.inl ((mem_items _ _).mpr (Or.inl h))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inl h)))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl ⟨q, hq, rfl⟩))))
      · exact Or.inr rfl
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl h)))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr h)))))
    · intro it hit
      left
      rw [mem_items] at hit ⊢
      simp only [List.mem_append, List.mem_singleton]
      rcases hit with h | h | ⟨q, hq, rfl⟩ | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (Or.inl ⟨q, Or.inl hq, rfl⟩))
      · exact Or.inr (Or.inr (Or.inr (Or.inl h)))
      · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
    · intro it hit
      simp only [effItem, Option.some.injEq] at hit; subst hit
      rw [mem_items]; simp
  | commit t plan =>
    obtain ⟨st, an, r, hst, heq⟩ := commit_shape w t plan
    simp only [HistoryWorld.performEffect]
    rw [heq]
    refine { core := rfl, effects := rfl, answered := hst, inbox := ?_, sub := ?_, keep := ?_, new := ?_ }
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact Or.inl hx
      · exact Or.inr (by simp [inItem])
    · intro it hit
      rw [mem_items] at hit
      simp only [List.mem_append, List.mem_singleton] at hit
      rcases hit with h | h | h | ⟨x, hx | rfl, hxi⟩ | h
      · exact Or.inl ((mem_items _ _).mpr (Or.inl h))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inl h)))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl h))))
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl ⟨x, hx, hxi⟩)))))
      · simp only [inItem] at hxi; exact Or.inr (by simp [effItem, hxi])
      · exact Or.inl ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr h)))))
    · intro it hit
      left
      rw [mem_items] at hit ⊢
      simp only [List.mem_append, List.mem_singleton]
      rcases hit with h | h | h | ⟨x, hx, hxi⟩ | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (Or.inl h))
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, Or.inl hx, hxi⟩)))
      · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
    · intro it hit
      simp only [effItem, Option.some.injEq] at hit; subst hit
      rw [mem_items]; simp [inItem]

/-! ### The steps that move items -/

theorem HMOn.perform {w : HistoryWorld} {s : HState} (m : HMOn w s) {i : Nat} {e : History.Effect Token}
    (he : w.effects[i]? = some e) : HMOn ({ w with effects := w.effects.eraseIdx i }.performEffect e) s := by
  have PF := perform_facts { w with effects := w.effects.eraseIdx i } e
  have hem : e ∈ w.effects := List.mem_of_getElem? he
  have h1 : ∀ it ∈ items { w with effects := w.effects.eraseIdx i }, it ∈ items w := by
    intro it hit
    rw [mem_items] at hit ⊢
    rcases hit with ⟨e', he', h⟩ | h
    · exact Or.inl ⟨e', List.mem_of_mem_eraseIdx he', h⟩
    · exact Or.inr h
  have h2 : ∀ it ∈ items w, it ∈ items { w with effects := w.effects.eraseIdx i } ∨ effItem e = some it := by
    intro it hit
    rw [mem_items] at hit
    rcases hit with ⟨e', he', h⟩ | h
    · rcases mem_eraseIdx_or he' he with he' | rfl
      · exact Or.inl ((mem_items _ _).mpr (Or.inl ⟨e', he', h⟩))
      · exact Or.inr h
    · exact Or.inl ((mem_items _ _).mpr (Or.inr h))
  refine m.move ?_ ?_ ?_ ?_ ?_
  · intro it hit
    rcases PF.sub it hit with h | h
    · exact h1 it h
    · exact (mem_items _ _).mpr (Or.inl ⟨e, hem, h⟩)
  · intro it hit
    rcases h2 it hit with h | h
    · rcases PF.keep it h with h' | ⟨t, rfl, h3, h4⟩
      · exact Or.inl h'
      · exact Or.inr ⟨t, hem, h3, h4⟩
    · exact Or.inl (PF.new it h)
  · intro t ht
    rw [PF.effects] at ht
    exact List.mem_of_mem_eraseIdx ht
  · intro r hr
    obtain ⟨q, hq, hqt⟩ := PF.answered r hr
    rw [hqt]; exact m.fresh_a q hq
  · intro x hx
    rcases PF.inbox x hx with h | h
    · exact m.kinds x h
    · exact h

theorem HMOn.answer {w : HistoryWorld} {s : HState} (m : HMOn w s) {i : Nat} {t : Token} {entry : Entry}
    {b : Bounds} {g : Nat} (hq : w.requests[i]? = some (t, entry, b, g)) (rec : PageRec) (hrt : rec.token = t)
    (a : Answer Token) :
    HMOn { w with requests := w.requests.eraseIdx i, answered := w.answered ++ [rec],
                  inbox := w.inbox ++ [.answered t a] } s := by
  have hqm := List.mem_of_getElem? hq
  refine m.move ?_ ?_ (fun t h => h) ?_ ?_
  · intro it hit
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton] at hit
    rcases hit with h | ⟨q, hq', rfl⟩ | h | ⟨x, hx | rfl, hxi⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl ⟨q, List.mem_of_mem_eraseIdx hq', rfl⟩)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, hx, hxi⟩)))
    · simp only [inItem, Option.some.injEq] at hxi
      exact Or.inr (Or.inl ⟨_, hqm, hxi⟩)
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  · intro it hit
    left
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton]
    rcases hit with h | ⟨q, hq', rfl⟩ | h | h | h
    · exact Or.inl h
    · rcases mem_eraseIdx_or hq' hq with hq' | rfl
      · exact Or.inr (Or.inl ⟨q, hq', rfl⟩)
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨_, Or.inr rfl, rfl⟩)))
    · exact Or.inr (Or.inr (Or.inl h))
    · obtain ⟨x, hx, hxi⟩ := h; exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, Or.inl hx, hxi⟩)))
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  · intro r hr
    simp only [List.mem_append, List.mem_singleton] at hr
    rcases hr with hr | rfl
    · exact m.fresh_a r hr
    · rw [hrt]; exact m.fresh _ ((mem_items _ _).mpr (Or.inr (Or.inl ⟨_, hqm, rfl⟩)))
  · intro x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact m.kinds x hx
    · simp [inItem]

theorem HMOn.fail {w : HistoryWorld} {s : HState} (m : HMOn w s) {i : Nat} {t : Token} {entry : Entry}
    {b : Bounds} {g : Nat} (hq : w.requests[i]? = some (t, entry, b, g)) (a : Answer Token) :
    HMOn { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t a] } s := by
  have hqm := List.mem_of_getElem? hq
  refine m.move ?_ ?_ (fun t h => h) m.fresh_a ?_
  · intro it hit
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton] at hit
    rcases hit with h | ⟨q, hq', rfl⟩ | h | ⟨x, hx | rfl, hxi⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl ⟨q, List.mem_of_mem_eraseIdx hq', rfl⟩)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, hx, hxi⟩)))
    · simp only [inItem, Option.some.injEq] at hxi
      exact Or.inr (Or.inl ⟨_, hqm, hxi⟩)
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  · intro it hit
    left
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton]
    rcases hit with h | ⟨q, hq', rfl⟩ | h | h | h
    · exact Or.inl h
    · rcases mem_eraseIdx_or hq' hq with hq' | rfl
      · exact Or.inr (Or.inl ⟨q, hq', rfl⟩)
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨_, Or.inr rfl, rfl⟩)))
    · exact Or.inr (Or.inr (Or.inl h))
    · obtain ⟨x, hx, hxi⟩ := h; exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, Or.inl hx, hxi⟩)))
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  · intro x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact m.kinds x hx
    · simp [inItem]

/-- A confirmation answered or failed: its item moves to the inbox (the page's record may be updated). -/
theorem HMOn.confirmMove {w : HistoryWorld} {s : HState} (m : HMOn w s) {i : Nat} {q : Token × Option Token × Nat × List Nat}
    (hq : w.confirms[i]? = some q) (an : List PageRec) (han : SameTokens an w.answered) (x : History.Input Token)
    (hx : inItem x = some (q.1.n, 2)) :
    HMOn { w with answered := an, confirms := w.confirms.eraseIdx i, inbox := w.inbox ++ [x] } s := by
  have hqm := List.mem_of_getElem? hq
  refine m.move ?_ ?_ (fun t h => h) ?_ ?_
  · intro it hit
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton] at hit
    rcases hit with h | h | ⟨q', hq', rfl⟩ | ⟨y, hy | rfl, hyi⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr (Or.inl ⟨q', List.mem_of_mem_eraseIdx hq', rfl⟩))
    · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨y, hy, hyi⟩)))
    · rw [hx] at hyi; cases hyi
      exact Or.inr (Or.inr (Or.inl ⟨_, hqm, rfl⟩))
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  · intro it hit
    left
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton]
    rcases hit with h | h | ⟨q', hq', rfl⟩ | h | h
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · rcases mem_eraseIdx_or hq' hq with hq' | rfl
      · exact Or.inr (Or.inr (Or.inl ⟨q', hq', rfl⟩))
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨x, Or.inr rfl, hx⟩)))
    · obtain ⟨y, hy, hyi⟩ := h; exact Or.inr (Or.inr (Or.inr (Or.inl ⟨y, Or.inl hy, hyi⟩)))
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  · intro r hr
    obtain ⟨q', hq', hqt⟩ := han r hr
    rw [hqt]; exact m.fresh_a q' hq'
  · intro y hy
    simp only [List.mem_append, List.mem_singleton] at hy
    rcases hy with hy | rfl
    · exact m.kinds y hy
    · simp [hx]

theorem HMOn.fire {w : HistoryWorld} {s : HState} (m : HMOn w s) {i : Nat} {t : Token} (ht : w.timers[i]? = some t) :
    HMOn { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] } s := by
  have htm := List.mem_of_getElem? ht
  refine m.move ?_ ?_ (fun t h => h) m.fresh_a ?_
  · intro it hit
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton] at hit
    rcases hit with h | h | h | ⟨y, hy | rfl, hyi⟩ | ⟨t', ht', rfl⟩
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨y, hy, hyi⟩)))
    · simp only [inItem, Option.some.injEq] at hyi
      exact Or.inr (Or.inr (Or.inr (Or.inr ⟨_, htm, hyi⟩)))
    · exact Or.inr (Or.inr (Or.inr (Or.inr ⟨t', List.mem_of_mem_eraseIdx ht', rfl⟩)))
  · intro it hit
    left
    rw [mem_items] at hit ⊢
    simp only [List.mem_append, List.mem_singleton]
    rcases hit with h | h | h | ⟨y, hy, hyi⟩ | ⟨t', ht', rfl⟩
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨y, Or.inl hy, hyi⟩)))
    · rcases mem_eraseIdx_or ht' ht with ht' | rfl
      · exact Or.inr (Or.inr (Or.inr (Or.inr ⟨t', ht', rfl⟩)))
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨_, Or.inr rfl, rfl⟩)))
  · intro y hy
    simp only [List.mem_append, List.mem_singleton] at hy
    rcases hy with hy | rfl
    · exact m.kinds y hy
    · simp [inItem]

/-! ### A fed input -/

theorem inItem_consumes {f : Fill Token} {x : History.Input Token} (h : inItem x = some (f.token.n, stageKind f.stage)) :
    consumes f x = true := by
  unfold consumes
  cases hs : f.stage <;> cases x <;> simp_all [inItem, stageKind] <;> exact token_ext h

theorem inItem_timer {x : History.Input Token} {n : Nat} (h : inItem x = some (n, 4)) :
    ∃ t, x = .timerFired t ∧ t.n = n := by
  cases x <;> simp_all [inItem]

theorem stageEvid_item {f : Fill Token} {E : List (History.Effect Token)} (h : StageEvid f E) :
    ∃ e ∈ E, effItem e = some (f.token.n, stageKind f.stage) := by
  unfold StageEvid at h
  cases hs : f.stage <;> simp only [hs] at h
  · obtain ⟨b, hb⟩ := h; exact ⟨_, hb, by simp [effItem, stageKind, hs]⟩
  · obtain ⟨a, b, c, d, hb⟩ := h; exact ⟨_, hb, by simp [effItem, stageKind, hs]⟩
  · obtain ⟨a, b, c, hb⟩ := h; exact ⟨_, hb, by simp [effItem, stageKind, hs]⟩
  · obtain ⟨b, hb⟩ := h; exact ⟨_, hb, by simp [effItem, stageKind, hs]⟩

theorem effItem_tok {e : History.Effect Token} {it : Nat × Nat} (h : effItem e = some it) : it.1 = hEffTok e := by
  cases e <;> simp_all [effItem, hEffTok] <;> (subst h; rfl)

theorem feed_some (w : HistoryWorld) (x : History.Input Token) {s : HState} (hc : w.core = some s) :
    w.feed x = { w with core := some (s.step x).state, effects := w.effects ++ (s.step x).effects.toList } := by
  simp [HistoryWorld.feed, hc]

/-- Feeding `x` to the core of `w1`, a world that is `w` with `x` (and nothing else of the inbox) possibly taken out. -/
theorem HMOn.fed {w w1 : HistoryWorld} {s : HState} {x : History.Input Token} (m : HMOn w s)
    (he : w1.effects = w.effects) (hr : w1.requests = w.requests) (hcf : w1.confirms = w.confirms)
    (ht : w1.timers = w.timers) (ha : w1.answered = w.answered) (hi1 : ∀ y ∈ w1.inbox, y ∈ w.inbox)
    (hi2 : ∀ y ∈ w.inbox, y ∈ w1.inbox ∨ y = x) :
    HMOn { w1 with core := some (s.step x).state, effects := w1.effects ++ (s.step x).effects.toList }
      (s.step x).state := by
  have R := rowOk s x m.facts
  generalize s.step x = r at R
  have hold : ∀ it ∈ items w, (∃ y, y = x ∧ inItem y = some it) ∨
      it ∈ items { w1 with core := some r.state, effects := w1.effects ++ r.effects.toList } := by
    intro it hit
    rw [mem_items] at hit
    rcases hit with ⟨e, hem, h⟩ | h | h | ⟨y, hy, hyi⟩ | h
    · exact Or.inr ((mem_items _ _).mpr (Or.inl ⟨e, by simp [he, hem], h⟩))
    · exact Or.inr ((mem_items _ _).mpr (Or.inr (Or.inl (by rw [hr]; exact h))))
    · exact Or.inr ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl (by rw [hcf]; exact h)))))
    · rcases hi2 y hy with hy | rfl
      · exact Or.inr ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl ⟨y, hy, hyi⟩)))))
      · exact Or.inl ⟨y, rfl, hyi⟩
    · exact Or.inr ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr (by rw [ht]; exact h))))))
  have hnew : ∀ e ∈ r.effects.toList, ∀ it, effItem e = some it →
      it ∈ items { w1 with core := some r.state, effects := w1.effects ++ r.effects.toList } :=
    fun e hem it h => (mem_items _ _).mpr (Or.inl ⟨e, by simp [hem], h⟩)
  have htok := R.tok
  refine { facts := R.facts, fresh := ?_, fresh_x := ?_, fresh_a := ?_, kinds := ?_, ev_run := ?_,
           ev_paused := ?_, ev_wait := ?_, cancel_ok := ?_ }
  · intro it hit
    rw [mem_items] at hit
    rcases hit with ⟨e, hem, h⟩ | h | h | ⟨y, hy, hyi⟩ | h
    · simp only [List.mem_append] at hem
      rcases hem with hem | hem
      · rw [he] at hem
        have := m.fresh it ((mem_items _ _).mpr (Or.inl ⟨e, hem, h⟩)); omega
      · rw [effItem_tok h]
        rcases R.eff e hem with ⟨_, h2, _⟩ | ⟨t, rfl, _, _⟩
        · exact h2
        · simp [effItem] at h
    · rw [hr] at h; have := m.fresh it ((mem_items _ _).mpr (Or.inr (Or.inl h))); omega
    · rw [hcf] at h; have := m.fresh it ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inl h)))); omega
    · have := m.fresh it ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inl ⟨y, hi1 y hy, hyi⟩))))); omega
    · rw [ht] at h; have := m.fresh it ((mem_items _ _).mpr (Or.inr (Or.inr (Or.inr (Or.inr h))))); omega
  · intro t hx
    simp only [List.mem_append] at hx
    rcases hx with hx | hx
    · rw [he] at hx; have := m.fresh_x t hx; omega
    · rcases R.eff _ hx with ⟨_, _, h3⟩ | ⟨t', ht', h2, _⟩
      · exact absurd rfl (h3 t)
      · cases ht'; omega
  · intro q hq; rw [ha] at hq; have := m.fresh_a q hq; omega
  · intro y hy; exact m.kinds y (hi1 y hy)
  · intro f hf
    rcases R.run f hf with ⟨hfs, hcons⟩ | ⟨_, _, hev⟩
    · rcases hold _ (m.ev_run f hfs) with ⟨y, rfl, hyi⟩ | h
      · rw [inItem_consumes hyi] at hcons; cases hcons
      · exact h
    · obtain ⟨e, hem, h⟩ := stageEvid_item hev
      exact hnew e hem _ h
  · intro p hp
    rcases R.paused p hp with ⟨hps, hne⟩ | ⟨ms, hms⟩
    · rcases hold _ (m.ev_paused p hps) with ⟨y, rfl, hyi⟩ | h
      · obtain ⟨t, rfl, htn⟩ := inItem_timer hyi
        exact absurd (by rw [token_ext htn]) hne
      · exact h
    · exact hnew _ hms _ (by simp [effItem])
  · intro y hy t hyt
    rcases R.wait y hy t hyt with ⟨hys, hne⟩ | ⟨ms, hms⟩
    · rcases hold _ (m.ev_wait y hys t hyt) with ⟨z, rfl, hzi⟩ | h
      · obtain ⟨t', rfl, htn⟩ := inItem_timer hzi
        exact absurd (by rw [token_ext htn]) hne
      · exact h
    · exact hnew _ hms _ (by simp [effItem])
  · intro t hx f hf
    simp only [List.mem_append] at hx
    rcases hx with hx | hx
    · rw [he] at hx
      rcases R.run f hf with ⟨hfs, _⟩ | ⟨h1, _, _⟩
      · exact m.cancel_ok t hx f hfs
      · intro heq; have := m.fresh_x t hx; rw [heq] at h1; omega
    · rcases R.eff _ hx with ⟨_, _, h3⟩ | ⟨t', ht', _, h4⟩
      · exact absurd rfl (h3 t)
      · cases ht'; exact h4 f hf

/-! ### Every step -/

theorem HMOn.congr {w w' : HistoryWorld} {s : HState} (m : HMOn w s) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (hi : w'.inbox = w.inbox)
    (ht : w'.timers = w.timers) (ha : w'.answered = w.answered) : HMOn w' s := by
  have hit : items w' = items w := by simp only [items, he, hr, hc, hi, ht]
  exact m.move (fun it h => hit ▸ h) (fun it h => Or.inl (hit ▸ h)) (fun t h => he ▸ h)
    (fun r h => m.fresh_a r (ha ▸ h)) (fun x h => m.kinds x (hi ▸ h))

theorem HMInv.congr {w w' : HistoryWorld} (mi : HMInv w) (hco : w'.core = w.core) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (hi : w'.inbox = w.inbox)
    (ht : w'.timers = w.timers) (ha : w'.answered = w.answered) : HMInv w' where
  off := fun h => by
    rw [hco] at h
    obtain ⟨h1, h2, h3, h4, h5, h6⟩ := mi.off h
    exact ⟨he.trans h1, hr.trans h2, hc.trans h3, hi.trans h4, ht.trans h5, ha.trans h6⟩
  on := fun s h => (mi.on s (hco ▸ h)).congr he hr hc hi ht ha

theorem HMInv.feed {w w1 : HistoryWorld} {x : History.Input Token} (mi : HMInv w) (hco : w1.core = w.core)
    (he : w1.effects = w.effects) (hr : w1.requests = w.requests) (hcf : w1.confirms = w.confirms)
    (ht : w1.timers = w.timers) (ha : w1.answered = w.answered) (hi1 : ∀ y ∈ w1.inbox, y ∈ w.inbox)
    (hi2 : ∀ y ∈ w.inbox, y ∈ w1.inbox ∨ y = x) (hsome : w.core.isSome = true) : HMInv (w1.feed x) := by
  obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
  have m := mi.on s hs
  rw [feed_some w1 x (hco.trans hs)]
  refine { off := fun h => by simp at h, on := fun s' h => ?_ }
  simp only [Option.some.injEq] at h
  subst h
  exact m.fed he hr hcf ht ha hi1 hi2

theorem HMInv.next {w w' : HistoryWorld} (mi : HMInv w) {c : HChoice} (h : w.next c = some w') : HMInv w' := by
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have PF := perform_facts { w with effects := w.effects.eraseIdx i } e
    refine { off := fun hc => ?_, on := fun s hc => ?_ }
    · rw [PF.core] at hc
      have := (mi.off hc).1; rw [this] at he; simp at he
    · rw [PF.core] at hc
      exact (mi.on s hc).perform he
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := h
    try replace hq := (filter_some hq).1
    refine { off := fun hc => ?_, on := fun s hc => ?_ }
    · have := (mi.off hc).2.1; rw [this] at hq; simp at hq
    · exact (mi.on s hc).answer hq _ rfl _
  | fail i | refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := h
    try replace hq := (filter_some hq).1
    refine { off := fun hc => ?_, on := fun s hc => ?_ }
    · have := (mi.off hc).2.1; rw [this] at hq; simp at hq
    · exact (mi.on s hc).fail hq _
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, content, peer, batch⟩, hq, rfl⟩ := h
    try replace hq := (filter_some hq).1
    have hoff : w.core = none → False := fun hc => by
      have := (mi.off hc).2.2.1; rw [this] at hq; simp at hq
    dsimp only
    cases hr : content.bind w.record? with
    | none =>
      simp only [hr]
      refine { off := fun hc => absurd hc hoff, on := fun s hc => ?_ }
      refine (mi.on s hc).confirmMove hq w.answered (fun q hq => ⟨q, hq, rfl⟩) _ ?_
      simp [inItem]
    | some r =>
      simp only [hr, Option.map_some, Option.getD_some]
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      refine { off := fun hc => absurd hc hoff, on := fun s hc => ?_ }
      refine (mi.on s hc).confirmMove hq _ ?_ _ ?_
      · exact setRecord_tokens w _ ⟨r, hrm, rfl⟩
      · simp [inItem]
  | confirmFail i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, content, peer, batch⟩, hq, rfl⟩ := h
    try replace hq := (filter_some hq).1
    refine { off := fun hc => ?_, on := fun s hc => ?_ }
    · have := (mi.off hc).2.2.1; rw [this] at hq; simp at hq
    · refine (mi.on s hc).confirmMove hq w.answered (fun q hq => ⟨q, hq, rfl⟩) _ ?_
      simp [inItem]
  | deliver i =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, hx, rfl⟩ := h
      exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => List.mem_of_mem_eraseIdx hy)
        (fun y hy => mem_eraseIdx_or hy hx) hsome
    · cases h
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    refine { off := fun hc => ?_, on := fun s hc => ?_ }
    · have := (mi.off hc).2.2.2.2.1; rw [this] at ht; simp at ht
    · exact (mi.on s hc).fire ht
  | want peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond
      simp only [Bool.and_eq_true] at hcond
      simp only [Option.bind_eq_some_iff] at h
      obtain ⟨e, _, h⟩ := h
      split at h
      · cases h
      · cases h
        exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => hy) (fun y hy => Or.inl hy) hcond.1
    · cases h
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hsome : w.core.isSome = true := by
      cases hc : w.core with
      | some _ => rfl
      | none => simp [HistoryWorld.wanted, hc] at he
    exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => hy) (fun y hy => Or.inl hy) hsome
  | validate peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond
      simp only [Bool.and_eq_true] at hcond
      simp only [Option.bind_eq_some_iff] at h
      obtain ⟨e, _, h⟩ := h
      split at h
      · cases h
      · cases h
        exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => hy) (fun y hy => Or.inl hy) hcond.1.1
    · cases h
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hsome : w.core.isSome = true := by
      cases hc : w.core with
      | some _ => rfl
      | none => simp [HistoryWorld.validations, hc] at he
    exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => hy) (fun y hy => Or.inl hy) hsome
  | viewOn peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
  | viewOff peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · split at h
      · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
      · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | newMessages peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · split at h
      · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
      · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | delete peer id =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
  | resetPastNoTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | resetPast peer top =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | channelReset peer how =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | dialogTop peer ns =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at h
    obtain ⟨c, _, top, _, rfl⟩ := h
    exact mi.congr rfl rfl rfl rfl rfl rfl rfl
  | seed peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
  | retag peer id e =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | clearedTo peer top =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | clear peer th =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | historyStart peer th id =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | sentInPlace peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
    · cases h
  | deliverOwed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, _, h⟩ := h
    split at h
    · cases h
    · cases h; exact mi.congr rfl rfl rfl rfl rfl rfl rfl
  | link peer sp id =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond
      simp only [Bool.and_eq_true] at hcond
      split at h
      · cases h
      · cases h
        exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => hy) (fun y hy => Or.inl hy) hcond.1.1
    · cases h
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hsome : w.core.isSome = true := by
      cases hc : w.core with
      | some _ => rfl
      | none => simp [HistoryWorld.openers, hc] at he
    exact mi.feed rfl rfl rfl rfl rfl rfl (fun y hy => hy) (fun y hy => Or.inl hy) hsome

theorem mfacts_initial : MFacts (History.initial : HState) where
  nodup := by simp [owners, History.initial]
  fresh := by simp [owners, History.initial]
  pausedOnce := by simp [History.initial]
  waitingOnce := by simp [History.initial]
  idle := rfl

/-- The machine invariant holds of every reachable history world. -/
theorem hmInv_always {w : HistoryWorld} (h : HReachable w) : HMInv w := by
  induction h with
  | initial chats nextId _ _ _ =>
    exact { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩, on := fun s hc => by simp at hc }
  | step _ hs ih => exact ih.next hs
  | kill _ _ =>
    exact { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩, on := fun s hc => by simp [HistoryWorld.killed] at hc }
  | launch _ hc ih =>
    obtain ⟨h1, h2, h3, h4, h5, h6⟩ := ih.off hc
    refine { off := fun h => by simp [HistoryWorld.launched] at h, on := fun s hs => ?_ }
    simp only [HistoryWorld.launched, Option.some.injEq] at hs
    subst hs
    refine { facts := mfacts_initial, fresh := ?_, fresh_x := ?_, fresh_a := ?_, kinds := ?_, ev_run := ?_,
             ev_paused := ?_, ev_wait := ?_, cancel_ok := ?_ } <;>
      simp [items, HistoryWorld.launched, h1, h2, h3, h4, h5, h6, History.initial]

end Model
