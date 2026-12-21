import Proofs.One.HistGood

/-!
History's moves read its stores only by chat (phase C4d, Task 4): two worlds alike but for how their stores are listed,
with the same store under every key, move alike (`next_same`). The one world's projection lists its stores by chat, a
move of history's world lists the written one first.
-/

namespace Proofs

set_option linter.unusedSimpArgs false

open Model SyncCore SyncCore.History

/-- `w'` is `w` but for how its stores are listed: the same store under every key. -/
def HSame (w w' : HistoryWorld) : Prop :=
  w' = { w with stores := w'.stores } ∧ ∀ k, w'.store k = w.store k

theorem HSame.refl (w : HistoryWorld) : HSame w w := ⟨rfl, fun _ => rfl⟩

section
variable (w : HistoryWorld) (l : List (Nat × HStore))

theorem feed_withStores (x : History.Input Token) :
    ({ w with stores := l } : HistoryWorld).feed x = { w.feed x with stores := l } := by
  cases hc : w.core <;> simp [HistoryWorld.feed, hc]

theorem setRecord_withStores (r : PageRec) :
    ({ w with stores := l } : HistoryWorld).setRecord r = { w.setRecord r with stores := l } := rfl

theorem closeOk_withStores (r : PageRec) (c : Nat × Nat) :
    ({ w with stores := l } : HistoryWorld).closeOk r c = w.closeOk r c := rfl

theorem staleCloseOk_withStores (r : PageRec) (c : Nat × Nat) :
    ({ w with stores := l } : HistoryWorld).staleCloseOk r c = w.staleCloseOk r c := rfl

theorem fillToTop_withStores (r : PageRec) (p : List Nat) (s : HStore) :
    ({ w with stores := l } : HistoryWorld).fillToTop r p s = w.fillToTop r p s := rfl

theorem chat?_withStores : ({ w with stores := l } : HistoryWorld).chat? = w.chat? := rfl

theorem wanted_withStores : ({ w with stores := l } : HistoryWorld).wanted = w.wanted := rfl

theorem validations_withStores : ({ w with stores := l } : HistoryWorld).validations = w.validations := rfl

theorem core_withStores : ({ w with stores := l } : HistoryWorld).core = w.core := rfl

theorem viewing_withStores : ({ w with stores := l } : HistoryWorld).viewing = w.viewing := rfl

theorem record?_withStores : ({ w with stores := l } : HistoryWorld).record? = w.record? := rfl

variable {w l} (h : ∀ k, ({ w with stores := l } : HistoryWorld).store k = w.store k)
include h

theorem firstHole_withStores (p : Nat) (sp : Space) :
    ({ w with stores := l } : HistoryWorld).firstHole p sp = w.firstHole p sp := by
  simp only [HistoryWorld.firstHole, h]; rfl

theorem validationEntryIn_withStores (p : Nat) (sp : Space) :
    ({ w with stores := l } : HistoryWorld).validationEntryIn p sp = w.validationEntryIn p sp := by
  simp only [HistoryWorld.validationEntryIn, h]; rfl

theorem writeStore_same (p : Nat) (s : HStore) :
    HSame (w.writeStore p s) (({ w with stores := l } : HistoryWorld).writeStore p s) := by
  refine ⟨rfl, fun k => ?_⟩
  by_cases hk : k = p
  · subst hk; simp only [HistoryWorld.writeStore, store_setStore_same]
  · simp only [HistoryWorld.writeStore, store_setStore_other _ _ hk, h]

end

theorem HSame.withStores {w w' : HistoryWorld} (hs : HSame w w') :
    ∀ k, ({ w with stores := w'.stores } : HistoryWorld).store k = w.store k := fun k => by
  have := hs.2 k; rw [hs.1] at this; exact this

theorem HSame.of {w : HistoryWorld} {l} (h : ∀ k, ({ w with stores := l } : HistoryWorld).store k = w.store k) :
    HSame w { w with stores := l } := ⟨rfl, h⟩

theorem HSame.upd {a b : HistoryWorld} (hs : HSame a b) (x : List PageRec) (y : List (History.Input Token)) :
    HSame { a with answered := x, inbox := y } { b with answered := x, inbox := y } := by
  obtain ⟨hw, hk⟩ := hs
  refine ⟨?_, hk⟩
  cases a; cases b; cases hw; rfl

theorem commit_same {w w' : HistoryWorld} (hs : HSame w w') (t : Token) (plan : Plan Token) :
    HSame (w.commit t plan) (w'.commit t plan) := by
  have h := HSame.withStores hs
  rw [hs.1]
  generalize w'.stores = l at h
  unfold HistoryWorld.commit
  simp only [record?_withStores, closeOk_withStores, staleCloseOk_withStores, fillToTop_withStores, h]
  split
  · exact HSame.upd (HSame.of h) w.answered _
  · repeat' split
    all_goals first
      | exact HSame.upd (HSame.of h) _ _
      | exact HSame.upd (writeStore_same h _ _) _ _

theorem feed_same {w w' : HistoryWorld} (hs : HSame w w') (x : History.Input Token) :
    HSame (w.feed x) (w'.feed x) := by
  have h := HSame.withStores hs
  rw [hs.1]
  generalize w'.stores = l at h
  have hst : (w.feed x).stores = w.stores := by cases hc : w.core <;> simp [HistoryWorld.feed, hc]
  have e := feed_withStores w l x
  refine ⟨by rw [e], fun k => ?_⟩
  rw [e]
  have := h k
  simp only [HistoryWorld.store, hst] at this ⊢
  exact this

theorem performEffect_same {w w' : HistoryWorld} (hs : HSame w w') (e : History.Effect Token) :
    HSame (w.performEffect e) (w'.performEffect e) := by
  cases e with
  | commit t p => exact commit_same hs t p
  | _ =>
    have h := HSame.withStores hs
    rw [hs.1]
    generalize w'.stores = l at h
    simp only [HistoryWorld.performEffect, record?_withStores, h]
    try split
    all_goals exact ⟨rfl, h⟩

/-- A quiescent move of history's world moves alike a world alike but for how its stores are listed. -/
theorem next_same {w w' v : HistoryWorld} (hs : HSame w w') {d : HChoice} (hq : d.quiescent)
    (hv : w.next d = some v) : ∃ v', w'.next d = some v' ∧ HSame v v' := by
  have h := HSame.withStores hs
  rw [hs.1]
  generalize w'.stores = l at h
  cases d <;> simp only [HChoice.quiescent, Bool.false_eq_true] at hq
  case perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨e, he, rfl⟩ := hv
    exact ⟨_, ⟨e, he, rfl⟩, performEffect_same (w := { w with effects := w.effects.eraseIdx i })
      (w' := { w with stores := l, effects := w.effects.eraseIdx i }) ⟨rfl, h⟩ e⟩
  case answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, ⟨rfl, h⟩⟩
  case fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, ⟨rfl, h⟩⟩
  case refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, ⟨rfl, h⟩⟩
  case refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, ⟨rfl, h⟩⟩
  case confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff, record?_withStores, h] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    refine ⟨_, ⟨q, hq', rfl⟩, ?_⟩
    split <;> exact ⟨rfl, h⟩
  case deliver i =>
    simp only [HistoryWorld.next] at hv ⊢
    split at hv
    · rename_i hc
      simp only [Option.map_eq_some_iff] at hv
      obtain ⟨q, hq', rfl⟩ := hv
      exact ⟨_, by simp only [hc, ↓reduceIte]; exact Option.map_eq_some_iff.2 ⟨q, hq', rfl⟩,
        feed_same (w := { w with inbox := w.inbox.eraseIdx i }) (w' := { w with stores := l, inbox := w.inbox.eraseIdx i }) ⟨rfl, h⟩ q⟩
    · cases hv
  case unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff, firstHole_withStores h] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, feed_same ⟨rfl, h⟩ _⟩
  case unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, feed_same ⟨rfl, h⟩ _⟩
  case unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, feed_same ⟨rfl, h⟩ _⟩
  case want p sp =>
    simp only [HistoryWorld.next, firstHole_withStores h,
      wanted_withStores] at hv ⊢
    split at hv
    · rename_i hc
      simp only [hc, ↓reduceIte]
      cases he : w.firstHole p sp with
      | none => simp [he] at hv
      | some e =>
        simp only [he, Option.bind_some] at hv ⊢
        split at hv
        · cases hv
        · rename_i hn
          cases hv
          exact ⟨_, by simp only [hn, ↓reduceIte, Bool.false_eq_true], feed_same ⟨rfl, h⟩ _⟩
    · cases hv
  case validate p sp =>
    simp only [HistoryWorld.next, validationEntryIn_withStores h,
      validations_withStores] at hv ⊢
    split at hv
    · rename_i hc
      simp only [hc, ↓reduceIte]
      cases he : w.validationEntryIn p sp with
      | none => simp [he] at hv
      | some e =>
        simp only [he, Option.bind_some] at hv ⊢
        split at hv
        · cases hv
        · rename_i hn
          cases hv
          exact ⟨_, by simp only [hn, ↓reduceIte, Bool.false_eq_true], feed_same ⟨rfl, h⟩ _⟩
    · cases hv
  case deliverOwed p more =>
    simp only [HistoryWorld.next, h, chat?_withStores] at hv ⊢
    cases hc : w.chat? p with
    | none => simp [hc] at hv
    | some c =>
      simp only [hc, Option.bind_some] at hv ⊢
      split at hv
      · cases hv
      · rename_i b rest hb
        cases hv
        exact ⟨_, rfl, writeStore_same h p _⟩

theorem HSame.trans {a b c : HistoryWorld} (h1 : HSame a b) (h2 : HSame b c) : HSame a c := by
  refine ⟨?_, fun k => by rw [h2.2 k, h1.2 k]⟩
  rw [h2.1, h1.1]

theorem HSame.synced {a b : HistoryWorld} (h : HSame a b) : HistorySynced.b b = HistorySynced.b a := by
  unfold HistorySynced.b
  have hv : b.viewing = a.viewing := by rw [h.1]
  simp only [hv, h.2]

/-! ### What a quiescent move keeps -/

/-- What a quiescent move of history's world leaves: the chats, the ids, the epoch, the spaces, the history-clear tops
and what the app's process deleted. -/
structure QFrame (w v : HistoryWorld) : Prop where
  chats : v.chats = w.chats
  nextId : v.nextId = w.nextId
  gaps : v.gaps = w.gaps
  spaces : v.spaces = w.spaces
  cleared : v.cleared = w.cleared
  deleted : v.deleted = w.deleted

theorem QFrame.refl (w : HistoryWorld) : QFrame w w := ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem QFrame.trans {a b c : HistoryWorld} (h1 : QFrame a b) (h2 : QFrame b c) : QFrame a c :=
  ⟨h2.chats.trans h1.chats, h2.nextId.trans h1.nextId, h2.gaps.trans h1.gaps, h2.spaces.trans h1.spaces,
    h2.cleared.trans h1.cleared, h2.deleted.trans h1.deleted⟩

theorem qframe_feed (w : HistoryWorld) (x : History.Input Token) : QFrame w (w.feed x) := by
  cases hc : w.core <;> simp only [HistoryWorld.feed, hc] <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem qframe_commit (w : HistoryWorld) (t : Token) (plan : Plan Token) : QFrame w (w.commit t plan) := by
  unfold HistoryWorld.commit
  split
  · exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
  · repeat' split
    all_goals exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem qframe_performEffect (w : HistoryWorld) (e : History.Effect Token) : QFrame w (w.performEffect e) := by
  cases e with
  | commit t p => exact qframe_commit w t p
  | _ =>
    simp only [HistoryWorld.performEffect]
    try split
    all_goals exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem qframe_next {w v : HistoryWorld} {d : HChoice} (hq : d.quiescent = true) (hn : w.next d = some v) :
    QFrame w v := by
  cases d <;> simp only [HChoice.quiescent, Bool.false_eq_true] at hq <;> simp only [HistoryWorld.next] at hn
  all_goals (try simp only [Option.map_eq_some_iff] at hn)
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  case perform i e _ =>
    obtain ⟨a, b, c, d, e, f⟩ := qframe_performEffect { w with effects := w.effects.eraseIdx i } e
    exact ⟨a, b, c, d, e, f⟩
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try simp only [Option.map_eq_some_iff, Option.bind_eq_some_iff, Option.some.injEq] at hn)
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, _, hn⟩ := hn; split at hn <;> (try cases hn)))
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try subst hn)
  all_goals first
    | exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
    | exact qframe_feed _ _
    | (split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩)
    | (obtain ⟨_, _, h⟩ := hn; cases h)
    | (refine QFrame.trans ?_ (qframe_feed _ _); exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩)

/-- Where a quiescent move writes: a chat it is filling (a page answered for it) or one it has. -/
def WritesAt (w : HistoryWorld) (k : Nat) : Prop := (∃ a ∈ w.answered, a.entry.key.peer = k) ∨ (w.chat? k).isSome

theorem writeStore_other (w : HistoryWorld) {p k : Nat} (s : HStore) (hk : k ≠ p) :
    (w.writeStore p s).store k = w.store k := by
  simp only [HistoryWorld.writeStore, store_setStore_other _ _ hk]

theorem store_commit_other (w : HistoryWorld) (t : Token) (plan : Plan Token) {k : Nat} (hk : ¬ WritesAt w k) :
    (w.commit t plan).store k = w.store k := by
  unfold HistoryWorld.commit
  split
  · rfl
  · rename_i r hr
    have hmem : r ∈ w.answered := by
      cases hc : plan.content with
      | none => rw [hc] at hr; cases hr
      | some x =>
        rw [hc] at hr
        exact List.mem_of_find?_eq_some hr
    have hne : k ≠ r.entry.key.peer := fun he => hk (.inl ⟨r, hmem, he.symm⟩)
    repeat' split
    all_goals first
      | rfl
      | exact writeStore_other w _ hne

theorem store_performEffect_other (w : HistoryWorld) (e : History.Effect Token) {k : Nat} (hk : ¬ WritesAt w k) :
    (w.performEffect e).store k = w.store k := by
  cases e with
  | commit t p => exact store_commit_other w t p hk
  | _ =>
    simp only [HistoryWorld.performEffect]
    try split
    all_goals rfl

/-- A quiescent move writes only where it fills. -/
theorem store_next_other {w v : HistoryWorld} {d : HChoice} (hq : d.quiescent = true) (hn : w.next d = some v)
    {k : Nat} (hk : ¬ WritesAt w k) : v.store k = w.store k := by
  have fs : ∀ (u : HistoryWorld) (x : History.Input Token), u.stores = w.stores → (u.feed x).store k = w.store k :=
    fun u x hu => by simp only [HistoryWorld.store, feed_stores, hu]
  cases d <;> simp only [HChoice.quiescent, Bool.false_eq_true] at hq <;> simp only [HistoryWorld.next] at hn
  all_goals (try simp only [Option.map_eq_some_iff] at hn)
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  case perform i e _ => exact store_performEffect_other { w with effects := w.effects.eraseIdx i } e hk
  case deliverOwed p more =>
    cases hc : w.chat? p with
    | none => rw [hc] at hn; cases hn
    | some c =>
      have hne : k ≠ p := fun he => hk (.inr (by rw [he, hc]; rfl))
      rw [hc] at hn
      simp only [Option.bind_some] at hn
      split at hn
      · cases hn
      · cases hn; exact writeStore_other w _ hne
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try simp only [Option.map_eq_some_iff, Option.bind_eq_some_iff, Option.some.injEq] at hn)
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, _, hn⟩ := hn; split at hn <;> (try cases hn)))
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try subst hn)
  all_goals first
    | rfl
    | exact fs _ _ rfl
    | (split <;> rfl)
    | (obtain ⟨_, _, h⟩ := hn; cases h)

end Proofs
