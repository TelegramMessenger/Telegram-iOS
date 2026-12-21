import Proofs.One.HistSame

/-!
A history world whose chats are a part of another's (phase C4f): the one world's projection without its left channels'
chats against the projection of every chat. Each chat the part has is the whole's, and every chat reads as confirming or
not alike in both (a left channel confirms nothing either way). A quiescent move but a refusal reads no more of the
chats, so it moves the part as it moves the whole.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- `w'` is `w` but for its chats: each it has is `w`'s, each reads as confirming or not alike. -/
structure HChats (w w' : HistoryWorld) : Prop where
  eq : w' = { w with chats := w'.chats }
  recs : ∀ k, w'.reconciles k = w.reconciles k
  sub : ∀ k c, w'.chat? k = some c → w.chat? k = some c

section
variable (w : HistoryWorld) (cs : List HChat)

theorem feed_withChats (x : History.Input Token) :
    ({ w with chats := cs } : HistoryWorld).feed x = { w.feed x with chats := cs } := by
  cases hc : w.core <;> simp [HistoryWorld.feed, hc]

variable {w cs} (hr : ∀ k, ({ w with chats := cs } : HistoryWorld).reconciles k = w.reconciles k)
include hr

theorem firstHole_withChats (p : Nat) (sp : Space) :
    ({ w with chats := cs } : HistoryWorld).firstHole p sp = w.firstHole p sp := by
  have e := hr p
  simp only [HistoryWorld.reconciles] at e
  simp only [HistoryWorld.firstHole, e]; rfl

theorem commit_withChats (t : Token) (plan : Plan Token) :
    ({ w with chats := cs } : HistoryWorld).commit t plan = { w.commit t plan with chats := cs } := by
  have hrec : ({ w with chats := cs } : HistoryWorld).record? = w.record? := rfl
  unfold HistoryWorld.commit
  simp only [HistoryWorld.closeOk, HistoryWorld.staleCloseOk, HistoryWorld.fillToTop, HistoryWorld.fromPage, hr, hrec]
  cases hx : plan.content.bind w.record? with
  | none => rfl
  | some r =>
    dsimp only
    repeat' (split <;> (rename_i hc; try simp only [hc, ↓reduceIte, Bool.false_eq_true]))
    all_goals rfl

theorem performEffect_withChats (e : History.Effect Token) :
    ({ w with chats := cs } : HistoryWorld).performEffect e = { w.performEffect e with chats := cs } := by
  cases e with
  | commit t p => exact commit_withChats hr t p
  | readCandidates t e c y content =>
    have hrec : ({ w with chats := cs } : HistoryWorld).record? = w.record? := rfl
    simp only [HistoryWorld.performEffect, hrec]
    cases content.bind w.record? <;> rfl
  | confirm t e b content =>
    have hrec : ({ w with chats := cs } : HistoryWorld).record? = w.record? := rfl
    simp only [HistoryWorld.performEffect, hrec]
    cases content.bind w.record? <;> rfl
  | _ => rfl

end

/-- A quiescent move but a refusal from the part is the whole's, its chats the part's. -/
theorem next_chats {w w' v' : HistoryWorld} (H : HChats w w') {d : HChoice} (hq : d.quiescent = true)
    (hnr : ∀ i, d ≠ .refuse i ∧ d ≠ .refuseConfirm i) (hv : w'.next d = some v') :
    ∃ v, w.next d = some v ∧ v' = { v with chats := w'.chats } := by
  have hr := H.recs
  have hs := H.sub
  rw [H.eq] at hv hr hs
  generalize w'.chats = cs at hv hr hs ⊢
  cases d <;> simp only [HChoice.quiescent, Bool.false_eq_true] at hq
  case refuse i => exact absurd rfl (hnr i).1
  case refuseConfirm i => exact absurd rfl (hnr i).2
  case perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨e, he, rfl⟩ := hv
    exact ⟨_, ⟨e, he, rfl⟩, performEffect_withChats (w := { w with effects := w.effects.eraseIdx i }) hr e⟩
  case answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    obtain ⟨hq1, hk⟩ := filter_some hq'
    obtain ⟨c, hc⟩ := Option.isSome_iff_exists.mp hk
    have hw := hs _ _ hc
    refine ⟨_, ⟨q, ?_, rfl⟩, ?_⟩
    · simp only [Option.filter, hq1, hw, Option.isSome_some, ↓reduceIte]
    · simp only [HistoryWorld.serverIn, HistoryWorld.nextFor, HistoryWorld.serverIds, hc, hw]; rfl
  case fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, rfl⟩
  case confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨⟨t, content, peer, batch⟩, hq', rfl⟩ := hv
    obtain ⟨hq1, hk⟩ := filter_some hq'
    obtain ⟨c, hc⟩ := Option.isSome_iff_exists.mp hk
    have hcc : ({ w with chats := cs } : HistoryWorld).confirmChat (t, content, peer, batch) =
        w.confirmChat (t, content, peer, batch) := rfl
    rw [hcc] at hc
    have hw := hs _ _ hc
    have hrec : ({ w with chats := cs } : HistoryWorld).record? = w.record? := rfl
    have hsv : ({ w with chats := cs } : HistoryWorld).serverIds (w.confirmChat (t, content, peer, batch)) =
        w.serverIds (w.confirmChat (t, content, peer, batch)) := by
      simp only [HistoryWorld.serverIds, hc, hw]
    simp only [HistoryWorld.confirmChat] at hsv
    refine ⟨_, ⟨(t, content, peer, batch), ?_, rfl⟩, ?_⟩
    · have hq1' : w.confirms[i]? = some (t, content, peer, batch) := hq1
      simp only [Option.filter, hq1', hw, Option.isSome_some, ↓reduceIte]
    · simp only [hrec, hsv]
      cases content.bind w.record? <;> rfl
  case deliver i =>
    simp only [HistoryWorld.next] at hv ⊢
    split at hv
    · rename_i hc
      simp only [Option.map_eq_some_iff] at hv
      obtain ⟨q, hq', rfl⟩ := hv
      exact ⟨_, by simp only [show w.core.isSome = true from hc, ↓reduceIte]; exact Option.map_eq_some_iff.2 ⟨q, hq', rfl⟩,
        feed_withChats { w with inbox := w.inbox.eraseIdx i } cs q⟩
    · cases hv
  case unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff, firstHole_withChats hr] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, feed_withChats w cs _⟩
  case unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, feed_withChats w cs _⟩
  case unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hv ⊢
    obtain ⟨q, hq', rfl⟩ := hv
    exact ⟨_, ⟨q, hq', rfl⟩, feed_withChats w cs _⟩
  case want p sp =>
    simp only [HistoryWorld.next, firstHole_withChats hr] at hv ⊢
    split at hv
    · rename_i hc
      simp only [show (w.core.isSome && w.viewing.contains (p, sp)) = true from hc, ↓reduceIte]
      cases he : w.firstHole p sp with
      | none => simp [he] at hv
      | some e =>
        simp only [he, Option.bind_some] at hv ⊢
        split at hv
        · cases hv
        · rename_i hn
          cases hv
          have hn' : (w.wanted.contains e) = false := Bool.eq_false_iff.mpr hn
          exact ⟨_, by simp only [hn', Bool.false_eq_true, ↓reduceIte],
            feed_withChats w cs _⟩
    · cases hv
  case validate p sp =>
    simp only [HistoryWorld.next] at hv ⊢
    split at hv
    · rename_i hc
      simp only [show (w.core.isSome && w.viewing.contains (p, sp) && sp.validated) = true from hc, ↓reduceIte]
      cases he : w.validationEntryIn p sp with
      | none =>
        have he' : ({ w with chats := cs } : HistoryWorld).validationEntryIn p sp = none := he
        simp [he'] at hv
      | some e =>
        have he' : ({ w with chats := cs } : HistoryWorld).validationEntryIn p sp = some e := he
        simp only [he', Option.bind_some] at hv ⊢
        split at hv
        · cases hv
        · rename_i hn
          cases hv
          have hn' : (w.validations.contains e) = false := Bool.eq_false_iff.mpr hn
          exact ⟨_, by simp only [hn', Bool.false_eq_true, ↓reduceIte],
            feed_withChats w cs _⟩
    · cases hv
  case deliverOwed p more =>
    simp only [HistoryWorld.next] at hv ⊢
    cases hc : ({ w with chats := cs } : HistoryWorld).chat? p with
    | none => rw [hc] at hv; cases hv
    | some c =>
      rw [hc] at hv
      rw [hs _ _ hc]
      simp only [Option.bind_some] at hv ⊢
      split at hv
      · cases hv
      · rename_i b rest hb
        cases hv
        have hb' : (w.store p).behind = b :: rest := hb
        simp only [hb']
        exact ⟨_, rfl, rfl⟩

end Proofs
