import Proofs.Refs.Machine
import Model.RefsWorld
import Proofs.World.Safety
import Proofs.World.ChannelSafety

/-!
The reference follow-ups' safety (M7b Task 3; never trails):

- Every follow-up move leaves the M3 world as it was (`rf_step_main`), so `FReachable w` gives `Reachable w.main`
  (`rf_main_reachable`) and every M3 safety theorem holds of the combined world as it is: `rf_agrees_always`,
  `rf_pts_monotone`, `rf_deletes_only_known`, `rf_channel_agrees_always`, `rf_extension_never_resets`; the extension's
  moves leave the follow-ups as they were (`ext_runs_no_refs`).
- `refs_registered`: in every reachable world a key registered beyond what is settled has its want persisted: a
  reference a commit stored first is never lost to a kill, a failure or a newer registration.
- `refs_never_resurrect`: no target the app deleted lately has a stored copy: a follow-up never stores it again.
- `refs_no_overwrite`: no commit writes over a stored copy (absent-only writes), so no resolve result overwrites a newer
  stored state; `refs_settled_never_lowered`, `refs_gen_never_lowered`.
- `refs_at_most_three`: the machine never runs more than `limit` requests and commits at once.
-/

namespace Model

open SyncCore SyncCore.Refs

/-! ### Every step maps the keys one by one -/

def RfChatsP (P : RfChat → Prop) (w : RefsWorld) : Prop := ∀ c ∈ w.chats, P c

theorem rf_update_pres {P : RfChat → Prop} {w : RefsWorld} (hw : RfChatsP P w) (k : Key) {f : RfChat → RfChat}
    (hf : ∀ c, P c → P (f c)) : RfChatsP P (w.update k f) := by
  intro c hc
  simp only [RefsWorld.update, List.mem_map] at hc
  obtain ⟨d, hd, rfl⟩ := hc
  split
  · exact hf d (hw d hd)
  · exact hw d hd

theorem rf_feed_chats (w : RefsWorld) (i : Input Token) : (w.feed i).chats = w.chats := by
  unfold RefsWorld.feed; split <;> rfl

theorem rf_feed_core_isSome (w : RefsWorld) (i : Input Token) : (w.feed i).core.isSome = w.core.isSome := by
  unfold RefsWorld.feed; split <;> simp_all

/-- What a property needs to hold of every key in every world. -/
structure RfPres (P : RfChat → Prop) : Prop where
  write : ∀ c g snap, P c → P (c.write g snap)
  settle : ∀ c g, P c → P (c.settleTo g)
  register : ∀ (c : RfChat) (id : Nat) (present visible : Bool), P c →
    P { c with gen := c.gen + 1,
               targets := c.targets ++ [{ id, gen := c.gen + 1, server := if present then some 0 else none }],
               pending := some (if visible || c.pending == some RfOp.visible then RfOp.visible else RfOp.refs) }
  target : ∀ (c : RfChat) (id : Nat) (f : RfTarget → RfTarget),
    (∀ t, (t.deleted = true → t.stored = none) → (f t).deleted = true → (f t).stored = none) →
    (∀ t, (f t).gen = t.gen) → P c → P { c with targets := c.targets.map fun t => if t.id == id then f t else t }

theorem rf_settleAnswer_pres {P : RfChat → Prop} (hp : RfPres P) {w : RefsWorld} (hw : RfChatsP P w) (t : Token) (k : Key)
    (g : Nat) (content : Token) : RfChatsP P (w.settleAnswer t k g content) := by
  unfold RefsWorld.settleAnswer
  have hw' : RfChatsP P { w with answered := w.answered.filter (·.1 != content) } := hw
  split
  · split
    · exact rf_update_pres hw' k (fun c hc => hp.write c g _ hc)
    · exact hw'
  · exact hw'

theorem rf_performEffect_pres {P : RfChat → Prop} (hp : RfPres P) {w : RefsWorld} (hw : RfChatsP P w) (e : Effect Token) :
    RfChatsP P (w.performEffect e) := by
  cases e with
  | send t k r => exact hw
  | commit t plan =>
    cases plan with
    | resolved k g content => exact rf_settleAnswer_pres hp hw t k g content
    | rejected k g err => exact rf_update_pres hw k (fun c hc => hp.settle c g hc)
  | startTimer t m => exact hw
  | cancel t => exact hw

theorem rf_answerRequest_chats (w : RefsWorld) (r : Token × Key × Request) : (w.answerRequest r).chats = w.chats := rfl

theorem rf_next_pres {P : RfChat → Prop} (hp : RfPres P) {w w' : RefsWorld} (hw : RfChatsP P w) {c : RfChoice}
    (h : w.next c = some w') : RfChatsP P w' := by
  cases c with
  | perform i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    exact rf_performEffect_pres hp (w := { w with effects := w.effects.eraseIdx i }) hw e
  | answer i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact hw
  | fail i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact hw
  | refuse i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact hw
  | deliver i =>
    simp only [RefsWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      intro c hc; rw [rf_feed_chats] at hc; exact hw c hc
    · cases h
  | fire i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact hw
  | want k =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · split at h
        · cases h
        · cases h; intro c hc; rw [rf_feed_chats] at hc; exact hw c hc
      · cases h
    · cases h
  | register k id present visible =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h; exact rf_update_pres hw k (fun c hc => hp.register c id present visible hc)
    · cases h
  | serverDelete k id =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · cases h
        exact rf_update_pres hw k (fun c hc => hp.target c id _ (fun t h => by simpa using h) (fun _ => rfl) hc)
      · cases h
    · cases h
  | serverEdit k id =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · cases h
        exact rf_update_pres hw k (fun c hc => hp.target c id _ (fun t h => by simpa using h) (fun _ => rfl) hc)
      · cases h
    · cases h
  | appDelete k id =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · cases h
        exact rf_update_pres hw k (fun c hc => hp.target c id _ (fun t _ _ => rfl) (fun _ => rfl) hc)
      · cases h
    · cases h
  | storeElsewhere k id =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · split at h
        · cases h
        · cases h
          refine rf_update_pres hw k (fun c hc => hp.target c id _ (fun t ht => ?_) (fun t => ?_) hc)
          · split
            · exact ht
            · rename_i hn; intro hd; simp only at hd; simp_all
          · split <;> rfl
      · cases h
    · cases h

theorem rf_afterMain_chats (w : RefsWorld) (main : World) (c : Choice) : (w.afterMain main c).chats = w.chats := by
  unfold RefsWorld.afterMain; split <;> (try split) <;> rfl

/-- A property kept by every follow-up move holds of every key in every reachable world. -/
theorem rf_chatsP_always {P : RfChat → Prop} (hp : RfPres P) (h0 : ∀ k : Key, P { key := k, settled := 0, gen := 0 })
    {w : FWorld} (h : FReachable w) : RfChatsP P w.rf := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit keys _ _ _ _ =>
    intro c hc
    simp only [List.mem_map] at hc
    obtain ⟨k, _, rfl⟩ := hc
    exact h0 k
  | fresh shape baseDate limits policy ptsTotalLimit resetPage keys _ _ _ _ =>
    intro c hc
    simp only [List.mem_map] at hc
    obtain ⟨k, _, rfl⟩ := hc
    exact h0 k
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [FWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      intro d hd; rw [rf_afterMain_chats] at hd; exact ih d hd
    | rf c =>
      simp only [FWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨rf, hrf, rfl⟩ := hc
      exact rf_next_pres hp ih hrf

/-! ### refs_registered -/

theorem rf_owed_pres : RfPres RfChat.owed where
  write := by
    intro c g snap hc
    unfold RfChat.owed RfChat.write RfChat.settleTo at *
    simp only
    intro hl
    split
    · omega
    · exact hc (by omega)
  settle := by
    intro c g hc
    unfold RfChat.owed RfChat.settleTo at *
    simp only
    intro hl
    split
    · omega
    · exact hc (by omega)
  register := by
    intro c id present visible _
    unfold RfChat.owed; intro _; rfl
  target := by
    intro c id f _ _ hc
    exact hc

/-- In every reachable world a key registered beyond what is settled has its want persisted. -/
theorem refs_registered {w : FWorld} (h : FReachable w) : ∀ c ∈ w.rf.chats, c.settled < c.gen → c.pending.isSome = true :=
  rf_chatsP_always rf_owed_pres (fun k => by unfold RfChat.owed; intro h; simp at h) h

/-! ### refs_never_resurrect -/

theorem rf_fill_clean (t : RfTarget) (copy : Option Nat) (hd : t.deleted = true → t.stored = none) :
    (t.fill copy).deleted = true → (t.fill copy).stored = none := by
  unfold RfTarget.fill
  split
  · split
    · exact hd
    · intro h; simp at h; simp_all
  · exact hd

theorem rf_clean_pres : RfPres RfChat.clean where
  write := by
    intro c g snap hc t ht
    unfold RfChat.write RfChat.settleTo at ht
    simp only [List.mem_map] at ht
    obtain ⟨u, hu, rfl⟩ := ht
    split
    · exact rf_fill_clean u _ (hc u hu)
    · exact hc u hu
  settle := by
    intro c g hc t ht
    exact hc t ht
  register := by
    intro c id present visible hc t ht
    simp only [List.mem_append, List.mem_singleton] at ht
    rcases ht with ht | rfl
    · exact hc t ht
    · intro h; simp at h
  target := by
    intro c id f hf _ hc t ht
    simp only [List.mem_map] at ht
    obtain ⟨u, hu, rfl⟩ := ht
    split
    · exact hf u (hc u hu)
    · exact hc u hu

/-- In every reachable world no target the app deleted lately has a stored copy: a follow-up never stores it again. -/
theorem refs_never_resurrect {w : FWorld} (h : FReachable w) :
    ∀ c ∈ w.rf.chats, ∀ t ∈ c.targets, t.deleted = true → t.stored = none :=
  rf_chatsP_always rf_clean_pres (fun k t ht => by simp at ht) h

/-! ### refs_no_overwrite -/

/-- A target's stored copy is kept by `f`'s image of its key. -/
def RfKeeps (c c' : RfChat) : Prop :=
  c'.key = c.key ∧ ∀ t ∈ c.targets, ∀ v, t.stored = some v → ∃ t' ∈ c'.targets, t'.id = t.id ∧ t'.stored = some v

theorem rfKeeps_refl (c : RfChat) : RfKeeps c c := ⟨rfl, fun t ht v hv => ⟨t, ht, rfl, hv⟩⟩

theorem rf_fill_keeps (t : RfTarget) (copy : Option Nat) (v : Nat) (h : t.stored = some v) :
    (t.fill copy).id = t.id ∧ (t.fill copy).stored = some v := by
  simp [RfTarget.fill, h]

theorem rf_write_keeps (c : RfChat) (g : Nat) (snap : RfSnapshot) : RfKeeps c (c.write g snap) := by
  refine ⟨rfl, fun t ht v hv => ?_⟩
  unfold RfChat.write RfChat.settleTo
  simp only [List.mem_map]
  let copy := (snap.find? (·.1 == t.id)).bind (·.2)
  by_cases hg : t.gen ≤ g
  · exact ⟨t.fill copy, ⟨t, ht, by simp [hg, copy]⟩, (rf_fill_keeps t copy v hv).1, (rf_fill_keeps t copy v hv).2⟩
  · exact ⟨t, ⟨t, ht, by simp [hg]⟩, rfl, hv⟩

theorem rf_settle_keeps (c : RfChat) (g : Nat) : RfKeeps c (c.settleTo g) :=
  ⟨rfl, fun t ht v hv => ⟨t, ht, rfl, hv⟩⟩

/-- Every key's stored copies are kept by the move's image of the key. -/
def RfKeepsAll (w w' : RefsWorld) : Prop := ∀ c ∈ w.chats, ∃ c' ∈ w'.chats, RfKeeps c c'

theorem rfKeepsAll_of_eq {w w' : RefsWorld} (h : w'.chats = w.chats) : RfKeepsAll w w' :=
  fun c hc => ⟨c, h ▸ hc, rfKeeps_refl c⟩

theorem rfKeepsAll_update (w : RefsWorld) (k : Key) {f : RfChat → RfChat} (hf : ∀ c, RfKeeps c (f c)) :
    RfKeepsAll w (w.update k f) := by
  intro c hc
  refine ⟨if c.key == k then f c else c, ?_, ?_⟩
  · simp only [RefsWorld.update, List.mem_map]; exact ⟨c, hc, rfl⟩
  · split
    · exact hf c
    · exact rfKeeps_refl c

theorem rf_settleAnswer_keeps (w : RefsWorld) (t : Token) (k : Key) (g : Nat) (content : Token) :
    RfKeepsAll w (w.settleAnswer t k g content) := by
  unfold RefsWorld.settleAnswer
  split
  · split
    · intro c hc
      exact rfKeepsAll_update { w with answered := w.answered.filter (·.1 != content) } k
        (fun c => rf_write_keeps c g _) c hc
    · exact rfKeepsAll_of_eq rfl
  · exact rfKeepsAll_of_eq rfl

/-- No commit writes over a stored copy: a follow-up writes a target only where the store has none, so no resolve
result overwrites a newer stored state. -/
theorem refs_no_overwrite (w : RefsWorld) (e : Effect Token) : RfKeepsAll w (w.performEffect e) := by
  cases e with
  | send t k r => exact rfKeepsAll_of_eq rfl
  | commit t plan =>
    cases plan with
    | resolved k g content => exact rf_settleAnswer_keeps w t k g content
    | rejected k g err =>
      intro c hc
      exact rfKeepsAll_update w k (fun c => rf_settle_keeps c g) c hc
  | startTimer t m => exact rfKeepsAll_of_eq rfl
  | cancel t => exact rfKeepsAll_of_eq rfl

/-! ### Generations never go down -/

def RfGrows (c c' : RfChat) : Prop := c'.key = c.key ∧ c.gen ≤ c'.gen ∧ c.settled ≤ c'.settled

theorem rf_grows_all {w w' : FWorld} (s : FStep w w') : ∀ c ∈ w.rf.chats, ∃ c' ∈ w'.rf.chats, RfGrows c c' := by
  have upd : ∀ (v : RefsWorld) (k : Key) (f : RfChat → RfChat), (∀ c, RfGrows c (f c)) →
      ∀ c ∈ v.chats, ∃ c' ∈ (v.update k f).chats, RfGrows c c' := by
    intro v k f hf c hc
    refine ⟨if c.key == k then f c else c, ?_, ?_⟩
    · simp only [RefsWorld.update, List.mem_map]; exact ⟨c, hc, rfl⟩
    · split
      · exact hf c
      · exact ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩
  have same : ∀ (v v' : RefsWorld), v'.chats = v.chats → ∀ c ∈ v.chats, ∃ c' ∈ v'.chats, RfGrows c c' :=
    fun v v' h c hc => ⟨c, h ▸ hc, rfl, Nat.le_refl _, Nat.le_refl _⟩
  have settle : ∀ c g, RfGrows c (RfChat.settleTo c g) := fun c g => ⟨rfl, Nat.le_refl _, by simp [RfChat.settleTo]; omega⟩
  have write : ∀ c g snap, RfGrows c (RfChat.write c g snap) :=
    fun c g snap => ⟨rfl, Nat.le_refl _, by simp [RfChat.write, RfChat.settleTo]; omega⟩
  have perform : ∀ (v : RefsWorld) (e : Effect Token), ∀ c ∈ v.chats, ∃ c' ∈ (v.performEffect e).chats, RfGrows c c' := by
    intro v e
    cases e with
    | send t k r => exact same v _ rfl
    | commit t plan =>
      cases plan with
      | resolved k g content =>
        show ∀ c ∈ v.chats, ∃ c' ∈ (v.settleAnswer t k g content).chats, RfGrows c c'
        unfold RefsWorld.settleAnswer
        split
        · split
          · exact upd { v with answered := v.answered.filter (·.1 != content) } k _ (fun c => write c g _)
          · exact same v _ rfl
        · exact same v _ rfl
      | rejected k g err => exact upd v k _ (fun c => settle c g)
    | startTimer t m => exact same v _ rfl
    | cancel t => exact same v _ rfl
  obtain ⟨c, hc⟩ := s
  cases c with
  | main c =>
    simp only [FWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, _, rfl⟩ := hc
    exact same w.rf _ (rf_afterMain_chats w.rf w.main c)
  | rf c =>
    simp only [FWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨rf, h, rfl⟩ := hc
    cases c with
    | perform i =>
      simp only [RefsWorld.next, Option.map_eq_some_iff] at h
      obtain ⟨e, _, rfl⟩ := h
      exact perform { w.rf with effects := w.rf.effects.eraseIdx i } e
    | answer i =>
      simp only [RefsWorld.next, Option.map_eq_some_iff] at h
      obtain ⟨r, _, rfl⟩ := h; exact same _ _ rfl
    | fail i =>
      simp only [RefsWorld.next, Option.map_eq_some_iff] at h
      obtain ⟨r, _, rfl⟩ := h; exact same _ _ rfl
    | refuse i =>
      simp only [RefsWorld.next, Option.map_eq_some_iff] at h
      obtain ⟨r, _, rfl⟩ := h; exact same _ _ rfl
    | deliver i =>
      simp only [RefsWorld.next] at h
      split at h
      · simp only [Option.map_eq_some_iff] at h
        obtain ⟨x, _, rfl⟩ := h; exact same _ _ (rf_feed_chats _ _)
      · cases h
    | fire i =>
      simp only [RefsWorld.next, Option.map_eq_some_iff] at h
      obtain ⟨r, _, rfl⟩ := h; exact same _ _ rfl
    | want k =>
      simp only [RefsWorld.next] at h
      split at h
      · split at h
        · split at h
          · cases h
          · cases h; exact same _ _ (rf_feed_chats _ _)
        · cases h
      · cases h
    | register k id present visible =>
      simp only [RefsWorld.next] at h
      split at h
      · split at h
        · cases h
        · cases h; exact upd _ k _ (fun c => ⟨rfl, Nat.le_succ _, Nat.le_refl _⟩)
      · cases h
    | serverDelete k id | serverEdit k id | appDelete k id =>
      simp only [RefsWorld.next] at h
      split at h
      · split at h
        · cases h; exact upd _ k _ (fun c => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩)
        · cases h
      · cases h
    | storeElsewhere k id =>
      simp only [RefsWorld.next] at h
      split at h
      · split at h
        · split at h
          · cases h
          · cases h; exact upd _ k _ (fun c => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩)
        · cases h
      · cases h

/-! ### The M3 world, and the extension -/

theorem rf_step_main {w w' : FWorld} {c : RfChoice} (h : w.next (.rf c) = some w') : w'.main = w.main := by
  simp only [FWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨rf, _, rfl⟩ := h; rfl

theorem rf_main_reachable {w : FWorld} (h : FReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit keys hn hd hc _ =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage keys hn hd hc _ =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [FWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | rf c => rw [rf_step_main hc]; exact ih

theorem rf_agrees_always {w : FWorld} (h : FReachable w) : Agrees w.main.store w.main.server :=
  Proofs.agrees_always (rf_main_reachable h)

theorem rf_channel_agrees_always {w : FWorld} (h : FReachable w) :
    ∀ c ∈ w.main.server.channels, ChannelAgrees w.main.store w.main.server w.main.chan.left c.id :=
  Proofs.channel_agrees_always (rf_main_reachable h)

theorem rf_pts_monotone {w w' : FWorld} (h : FReachable w) (s : FStep w w') :
    w.main.store.pts ≤ w'.main.store.pts ∨
      ∃ x ∈ w.main.accountResetAnswers, w'.main.store.acct = (w.main.store.resetTo x.2.2 x.2.1).acct ∧
        w'.main.store.pts = x.2.1 := by
  obtain ⟨c, hc⟩ := s
  cases c with
  | main c =>
    have hc' := hc
    simp only [FWorld.next, Option.map_eq_some_iff] at hc'
    obtain ⟨m, hm, rfl⟩ := hc'
    exact Proofs.pts_monotone (rf_main_reachable h) (Step.next c hm)
  | rf c => rw [rf_step_main hc]; exact .inl (Nat.le_refl _)

theorem rf_deletes_only_known {w w' : FWorld} (h : FReachable w) (s : FStep w w') (id : Nat) {m : StoredMessage}
    (before : w.main.store.message id = some m) (after : w'.main.store.message id = none) :
    w'.main.server.record id = none ∨
      ∃ x ∈ w.main.accountResetAnswers, w'.main.store.acct = (w.main.store.resetTo x.2.2 x.2.1).acct ∧
        ∃ t ∈ x.2.2, t.peer = m.peer ∧ t.top.all (· < id) = true := by
  obtain ⟨c, hc⟩ := s
  cases c with
  | main c =>
    have hc' := hc
    simp only [FWorld.next, Option.map_eq_some_iff] at hc'
    obtain ⟨m', hm, rfl⟩ := hc'
    exact Proofs.deletes_only_known (rf_main_reachable h) (Step.next c hm) id before after
  | rf c => rw [rf_step_main hc, before] at after; cases after

theorem rf_extension_never_resets {w : FWorld} (h : FReachable w) :
    (∀ c, w.main.ext = some c → SyncCore.Account.ExtensionProofs.RF c) ∧ ∀ e ∈ w.main.extEffects, e.isReset = false :=
  Proofs.extension_never_resets (rf_main_reachable h)

/-- The notification extension's moves leave the follow-ups as they were: the extension runs no follow-up machine. -/
theorem ext_runs_no_refs (rf : RefsWorld) (main : World) :
    ∀ c ∈ [Choice.extLaunch, .extKill], rf.afterMain main c = rf := by
  intro c hc; simp at hc; rcases hc with rfl | rfl <;> rfl

end Model
