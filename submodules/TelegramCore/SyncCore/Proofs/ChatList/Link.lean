import Proofs.ChatList.Live
import Proofs.World.Liveness

/-!
The chat list's core runs exactly when the app's does (M4 Task 4): only an M3 kill or launch moves the app's core, and
they move the chat list's with it.
-/

namespace Model

open SyncCore

theorem feed_core_isSome (w : World) (i : Account.Input Unit) : (w.feed i).core.isSome = w.core.isSome := by
  unfold World.feed; split <;> simp_all

theorem chFeed_core (w : World) (i : Channels.Input Unit) : (w.chFeed i).core = w.core := by
  rw [Proofs.chFeed_acct]

theorem chPerform_isSome (w : World) (e : Channels.Effect Unit) :
    (w.chPerformEffect e).core.isSome = w.core.isSome := by
  cases e <;> simp only [World.chPerformEffect] <;> (try split) <;> simp [feed_core_isSome]

theorem extFeed_core (w : World) (i : Account.Input Unit) : (w.extFeed i).core = w.core := by
  unfold World.extFeed; split <;> rfl

theorem extPerform_core (w : World) (e : Account.Effect Unit) : (w.extPerformEffect e).core = w.core := by
  cases e <;> simp [World.extPerformEffect] <;> (try split) <;> simp_all

theorem mutated_core (w : World) (m : Mutation) : (w.mutated m).core = w.core := by
  unfold World.mutated
  simp only
  split
  · split <;> rfl
  · rfl
  · rfl

/-- Every M3 step but a kill and a launch leaves whether the app's core runs. -/
theorem next_core_isSome {w w' : World} {c : Choice} (h : w.next c = some w') (hk : c ≠ .kill) (hl : c ≠ .launch) :
    w'.core.isSome = w.core.isSome := by
  cases c <;> simp only [World.next] at h <;> (repeat (split at h)) <;>
    (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;> (try obtain ⟨_, _, h⟩ := h) <;>
    (try subst h) <;> (try contradiction)
  all_goals simp [mutated_core, feed_core_isSome, chFeed_core, chPerform_isSome, extFeed_core, extPerform_core,
    World.extKilled, Proofs.chFeed_fold_core, Proofs.perform_core]

/-! ### What a chat-list step keeps -/

theorem perform_frame (w : ChatListWorld) (e : ChatList.Effect Token) :
    (w.performEffect e).core = w.core ∧ (w.performEffect e).dialogs = w.dialogs ∧
      (w.performEffect e).nextDate = w.nextDate ∧ (∀ a ∈ (w.performEffect e).answered, a ∈ w.answered) ∧
      (w.performEffect e).viewing = w.viewing := by
  cases e with
  | send t h => exact ⟨rfl, rfl, rfl, fun a ha => ha, rfl⟩
  | startTimer t m => exact ⟨rfl, rfl, rfl, fun a ha => ha, rfl⟩
  | cancel t => exact ⟨rfl, rfl, rfl, fun a ha => (List.mem_filter.mp ha).1, rfl⟩
  | commit t plan =>
    obtain ⟨_, _, _, _, han, _, hc⟩ := perform_commit_shape w t plan
    refine ⟨hc, ?_, ?_, han, ?_⟩ <;>
    · cases hpc : plan.content with
      | none => simp [ChatListWorld.performEffect, hpc]
      | some ct =>
        cases hf : w.answered.find? (·.1 == ct) with
        | none => simp [ChatListWorld.performEffect, hpc, hf]
        | some entry =>
          obtain ⟨_, hole, page⟩ := entry
          by_cases hg : (hole == plan.hole && w.store.holes.contains plan.hole.index) = true
          · simp only [ChatListWorld.performEffect, hpc, hf, hg, ite_true]
          · simp only [ChatListWorld.performEffect, hpc, hf, hg, Bool.false_eq_true, ite_false]

/-- A chat-list step keeps whether the core runs and the view; it answers a page or moves a dialog, or neither. -/
theorem cl_next_frame {w w' : ChatListWorld} {c : ClChoice} (h : w.next c = some w') :
    w'.core.isSome = w.core.isSome ∧
      (∀ e ∈ w'.answered, e ∈ w.answered ∨ ∃ r ∈ w.requests, e = (r.1, r.2, w.pageOf r.2.index)) ∧
      ((w'.dialogs = w.dialogs ∧ w'.nextDate = w.nextDate ∧ (c.quiescent = true → w'.viewing = w.viewing)) ∨
        ∃ peer, c = .move peer ∧ w' = w.moved peer ∧ w.dialogs.any (·.peer == peer) = true) := by
  cases c with
  | perform i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    obtain ⟨h1, h2, h3, h4, h5⟩ := perform_frame { w with effects := w.effects.eraseIdx i } e
    exact ⟨by rw [h1], fun a ha => Or.inl (h4 a ha), Or.inl ⟨h2, h3, fun _ => h5⟩⟩
  | answer i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    refine ⟨rfl, fun a ha => ?_, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
    simp only [List.mem_append, List.mem_singleton] at ha
    rcases ha with ha | rfl
    · exact Or.inl ha
    · exact Or.inr ⟨r, List.mem_of_getElem? hr, rfl⟩
  | fail i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
  | deliver i =>
    simp only [ChatListWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      obtain ⟨s, hc⟩ := Option.isSome_iff_exists.mp hsome
      have hc1 : ({ w with inbox := w.inbox.eraseIdx i } : ChatListWorld).core = some s := hc
      obtain ⟨h1, h2, h3, h4⟩ := feed_fields { w with inbox := w.inbox.eraseIdx i } x
      refine ⟨by rw [feed_core _ x hc1, hc]; rfl, fun a ha => Or.inl (by rw [h3] at ha; exact ha),
        Or.inl ⟨h1, h4, fun _ => ?_⟩⟩
      unfold ChatListWorld.feed; rw [hc1]
    · cases h
  | fire i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, _, rfl⟩ := h
    exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
  | want =>
    simp only [ChatListWorld.next] at h
    split at h
    · split at h
      · cases h
        rename_i core _ hc _ _
        obtain ⟨h1, h2, h3, h4⟩ := feed_fields w (.wanted (ChatListWorld.root _))
        refine ⟨by rw [feed_core _ _ hc, hc]; rfl, fun a ha => Or.inl (by rw [h3] at ha; exact ha),
          Or.inl ⟨h1, h4, fun _ => ?_⟩⟩
        unfold ChatListWorld.feed; rw [hc]
      · cases h
    · cases h
  | unwant =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨hh, hs, rfl⟩ := h
    obtain ⟨h1, h2, h3, h4⟩ := feed_fields w (.unwanted hh)
    have hv : (w.feed (.unwanted hh)).viewing = w.viewing := by unfold ChatListWorld.feed; split <;> rfl
    rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
    · rw [feed_none w _ hc]; exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
    · exact ⟨by rw [feed_core _ _ hc, hc]; rfl, fun a ha => Or.inl (by rw [h3] at ha; exact ha),
        Or.inl ⟨h1, h4, fun _ => hv⟩⟩
  | viewOn =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h
    · cases h; exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun hq => by simp [ClChoice.quiescent] at hq⟩⟩
  | viewOff =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h; exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun hq => by simp [ClChoice.quiescent] at hq⟩⟩
    · cases h
  | move peer =>
    simp only [ChatListWorld.next] at h
    split at h
    · rename_i hany
      cases h; exact ⟨rfl, fun a ha => Or.inl ha, Or.inr ⟨peer, rfl, rfl, hany⟩⟩
    · cases h

/-! ### Every reachable world -/

/-- Every dialog's date is positive and below the next one a move gives. -/
def KeysOk (w : ChatListWorld) : Prop := ∀ d ∈ w.dialogs, 0 < d.key.timestamp ∧ d.key.timestamp < w.nextDate

/-- An answered page's dialog is below its hole, with a positive date. -/
def PagesBelow (w : ChatListWorld) : Prop :=
  ∀ e ∈ w.answered, ∀ p, e.2.2 = some p → e.2.1.index.covers p.key = true ∧ 0 < p.key.timestamp

structure CInv (w : CWorld) : Prop where
  cl : ClInv w.cl
  m : MInv w.cl
  link : w.cl.core.isSome = w.main.core.isSome
  keys : KeysOk w.cl
  pages : PagesBelow w.cl

theorem KeysOk.moved {w : ChatListWorld} (k : KeysOk w) {peer : Nat} (hp : w.dialogs.any (·.peer == peer) = true) :
    KeysOk (w.moved peer) := by
  obtain ⟨d0, hd0, _⟩ := List.any_eq_true.mp hp
  have hpos : 0 < w.nextDate := Nat.lt_of_le_of_lt (Nat.zero_le _) (k d0 hd0).2
  intro d hd
  simp only [ChatListWorld.moved, List.mem_map] at hd
  obtain ⟨d1, hd1, rfl⟩ := hd
  split
  · simp only [ClDialog.movedTo, ChatListWorld.moved]; omega
  · have := k d1 hd1; simp only [ChatListWorld.moved]; omega

theorem pageOf_below {w : ChatListWorld} (k : KeysOk w) (h : ChatList.HoleIndex) :
    ∀ p, w.pageOf h = some p → h.covers p.key = true ∧ 0 < p.key.timestamp := by
  intro p hp
  obtain ⟨hm, hc⟩ := highestDialog_mem hp
  exact ⟨hc, (k p hm).1⟩

theorem MInv.killed (w : ChatListWorld) : MInv w.killed :=
  { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp [ChatListWorld.killed] at hs }

theorem MInv.launched {w : ChatListWorld} (mi : MInv w) (hc : w.core = none) : MInv w.launched := by
  obtain ⟨he, hr, ha, hi, ht⟩ := mi.off hc
  refine { off := fun h0 => by simp [ChatListWorld.launched] at h0, on := fun s hs => ?_ }
  simp only [ChatListWorld.launched, Option.some.injEq] at hs; subst hs
  exact { fresh_e := by simp [ChatListWorld.launched, he], fresh_r := by simp [ChatListWorld.launched, hr],
          fresh_a := by simp [ChatListWorld.launched, ha], fresh_run := by simp [ChatList.initial],
          kinds := by simp [ChatListWorld.launched, hi],
          ev_req := by simp [ChatList.initial], ev_commit := by simp [ChatList.initial],
          ev_wait := by simp [ChatList.initial], cancel_lt := by simp [ChatListWorld.launched, he],
          idle := fun _ => rfl }

theorem MInv.resetHoles {w : ChatListWorld} (mi : MInv w) : MInv w.resetHoles :=
  { off := mi.off, on := fun s hs => (mi.on s hs).congr rfl rfl (fun _ h => h) rfl rfl }

theorem launched_core_isSome (w : World) : w.launched.core.isSome = true := by
  unfold World.launched
  simp only
  split
  · rw [feed_core_isSome]; rfl
  · rw [chFeed_core, feed_core_isSome]; rfl

theorem CInv.step {w w' : CWorld} (ci : CInv w) (hs : CStep w w') : CInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [CWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    have hcl := ci.cl.afterMain w.main c
    by_cases hk : c = .kill
    · subst hk
      simp only [World.next] at hm
      split at hm
      · cases hm
        exact { cl := hcl, m := MInv.killed _, link := by simp [ChatListWorld.afterMain, ChatListWorld.killed, World.killed],
                keys := ci.keys, pages := fun e he => by simp [ChatListWorld.afterMain, ChatListWorld.killed] at he }
      · cases hm
    · by_cases hl : c = .launch
      · subst hl
        simp only [World.next] at hm
        split at hm
        · rename_i hnone
          cases hm
          have hcn : w.cl.core = none := by
            have := ci.link; rw [Option.isNone_iff_eq_none.mp hnone] at this; simpa using this
          exact { cl := hcl, m := ci.m.launched hcn,
                  link := by simp [ChatListWorld.afterMain, ChatListWorld.launched, launched_core_isSome],
                  keys := ci.keys, pages := ci.pages }
        · cases hm
      · have hafter : w.cl.afterMain w.main c = w.cl ∨ w.cl.afterMain w.main c = w.cl.resetHoles := by
          unfold ChatListWorld.afterMain
          split
          · exact absurd rfl hk
          · exact absurd rfl hl
          · split
            · exact Or.inr rfl
            · exact Or.inl rfl
          · exact Or.inl rfl
        have hlink := next_core_isSome hm hk hl
        rcases hafter with he | he <;> rw [he] at hcl ⊢
        · exact { cl := hcl, m := ci.m, link := by rw [hlink]; exact ci.link, keys := ci.keys, pages := ci.pages }
        · exact { cl := hcl, m := ci.m.resetHoles, link := by rw [hlink]; exact ci.link, keys := ci.keys,
                  pages := ci.pages }
  | cl c =>
    simp only [CWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨cl, hcl, rfl⟩ := hc
    obtain ⟨h1, h2, h3⟩ := cl_next_frame hcl
    refine { cl := ci.cl.next hcl, m := ci.m.next hcl, link := by rw [h1]; exact ci.link, keys := ?_, pages := ?_ }
    · rcases h3 with ⟨hd, hn, _⟩ | ⟨peer, _, rfl, hp⟩
      · intro d hd'; rw [hd] at hd'; rw [hn]; exact ci.keys d hd'
      · exact ci.keys.moved hp
    · intro e he p hp
      rcases h2 e he with he | ⟨r, _, rfl⟩
      · exact ci.pages e he p hp
      · exact pageOf_below ci.keys _ p hp

theorem cInv_always {w : CWorld} (h : CReachable w) : CInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit dialogs nextDate _ _ _ hwf hkeys =>
    exact { cl := clInv_always (CReachable.initial shape baseDate limits policy ptsTotalLimit dialogs nextDate
              ‹_› ‹_› ‹_› hwf hkeys),
            m := { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp at hs },
            link := by simp [World.initial],
            keys := hkeys, pages := fun e he => by simp at he }
  | step _ hs ih => exact ih.step hs

end Model
