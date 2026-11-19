import Proofs.ReadState.Machine
import Proofs.ChatList.Link
import Model.ReadStateWorld

/-!
The read state's safety (M6a Task 3), mirroring M5c's topic lists:

- `rs_step_main`: a read-state step leaves the M3 world as it was; `rs_main_reachable`: the combined world's M3 part is
  reachable in the M3 world, so every M3 theorem holds of it.
- `rs_local_never_lowered`, `rs_server_never_lowered`: no step of the combined world lowers a slot's local mark or the
  server's mark (a push raises the server's to the higher of the two, `readHistory`); every step changes the slots by a
  key-keeping map that lowers no mark (`rs_step_grows`).
- `rs_commit_guarded`: a commit over a local mark above its plan's writes nothing (a newer local read, or a newer read
  update, wins); `rs_commit_never_below_local`: a commit leaves each local mark as it was or raises it to the plan's
  mark from at or below it, so it never writes a server read state below the local mark.
- `rs_owed_always`: in every reachable world a local mark ahead of the server's has its push stored, so a local read is
  never lost (R-1, R-2, R-3 as an invariant).

The invariant `RsInv` (`rsInv_always`): keys distinct; every slot `owed`; every answer the host recorded is at or below
the server's mark of its slot (a commit settles a stored operation only with the server at or past the mark); no
`rejected` commit pending and no definite answer in the inbox (the world's failures are transient, `step_noReject`);
nothing pending while the core is down. The read state's core runs exactly when the app's does (`RInv.link`).
-/

namespace Model

open SyncCore SyncCore.ReadState

theorem rs_ite_pos {α : Type} {c : Prop} [Decidable c] {a b : α} (h : c) : (if c then a else b) = a := by simp [h]

theorem rs_ite_neg {α : Type} {c : Prop} [Decidable c] {a b : α} (h : ¬ c) : (if c then a else b) = b := by simp [h]

/-! ### Slots grow -/

/-- `l'` is `l` with every slot changed by a map that keeps its key and lowers neither mark. -/
def RsGrows (l l' : List RsChat) : Prop :=
  ∃ f : RsChat → RsChat, (∀ c, (f c).key = c.key ∧ c.localMark ≤ (f c).localMark ∧ c.server ≤ (f c).server) ∧
    l' = l.map f

theorem RsGrows.refl (l : List RsChat) : RsGrows l l :=
  ⟨id, fun _ => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩, (List.map_id _).symm⟩

theorem RsGrows.trans {a b c : List RsChat} (h1 : RsGrows a b) (h2 : RsGrows b c) : RsGrows a c := by
  obtain ⟨f, hf, rfl⟩ := h1
  obtain ⟨g, hg, rfl⟩ := h2
  refine ⟨g ∘ f, fun x => ⟨?_, ?_, ?_⟩, by simp⟩
  · simp only [Function.comp]; rw [(hg _).1, (hf _).1]
  · exact Nat.le_trans (hf x).2.1 (hg _).2.1
  · exact Nat.le_trans (hf x).2.2 (hg _).2.2

theorem rsGrows_update (l : List RsChat) (k : Key) (g : RsChat → RsChat)
    (hg : ∀ c, c.key = k → (g c).key = c.key ∧ c.localMark ≤ (g c).localMark ∧ c.server ≤ (g c).server) :
    RsGrows l (l.map fun c => if c.key == k then g c else c) := by
  refine ⟨_, fun c => ?_, rfl⟩
  by_cases h : c.key = k
  · rw [rs_ite_pos (by simp [h])]; exact hg c h
  · rw [rs_ite_neg (by simp [h])]; exact ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩

theorem find?_map_key {l : List RsChat} {f : RsChat → RsChat} (hf : ∀ c, (f c).key = c.key) (k : Key) :
    (l.map f).find? (·.key == k) = (l.find? (·.key == k)).map f := by
  rw [List.find?_map]
  have : ((fun x : RsChat => x.key == k) ∘ f) = (fun x => x.key == k) := by
    funext c; simp [Function.comp, hf c]
  rw [this]

theorem RsGrows.local {l l' : List RsChat} (h : RsGrows l l') (k : Key) :
    ((l.find? (·.key == k)).map (·.localMark)).getD 0 ≤ ((l'.find? (·.key == k)).map (·.localMark)).getD 0 := by
  obtain ⟨f, hf, rfl⟩ := h
  rw [find?_map_key (fun c => (hf c).1)]
  cases l.find? (·.key == k) with
  | none => exact Nat.le_refl _
  | some c => exact (hf c).2.1

theorem RsGrows.server {l l' : List RsChat} (h : RsGrows l l') (k : Key) :
    ((l.find? (·.key == k)).map (·.server)).getD 0 ≤ ((l'.find? (·.key == k)).map (·.server)).getD 0 := by
  obtain ⟨f, hf, rfl⟩ := h
  rw [find?_map_key (fun c => (hf c).1)]
  cases l.find? (·.key == k) with
  | none => exact Nat.le_refl _
  | some c => exact (hf c).2.2

theorem RsGrows.keys {l l' : List RsChat} (h : RsGrows l l') : l'.map (·.key) = l.map (·.key) := by
  obtain ⟨f, hf, rfl⟩ := h
  simp only [List.map_map]
  exact List.map_congr_left fun c _ => (hf c).1

/-- Every slot after is one before, changed: same key, no mark lower. -/
theorem RsGrows.mem {l l' : List RsChat} (h : RsGrows l l') {c' : RsChat} (hc' : c' ∈ l') :
    ∃ c ∈ l, c'.key = c.key ∧ c.localMark ≤ c'.localMark ∧ c.server ≤ c'.server := by
  obtain ⟨f, hf, rfl⟩ := h
  obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
  exact ⟨c, hc, hf c⟩

/-! ### Each step's slots -/

theorem rs_feed_chats (w : ReadStateWorld) (x : Input Token) : (w.feed x).chats = w.chats := by
  unfold ReadStateWorld.feed; split <;> rfl

/-- The write of `settle`: the stored operation settled and, for a validation, the local mark raised. -/
def settleWrite (mark : Nat) (write : Bool) (c : RsChat) : RsChat :=
  { c with localMark := if write then max c.localMark mark else c.localMark, pending := none }

theorem settleWrite_grows (mark : Nat) (write : Bool) (c : RsChat) :
    (settleWrite mark write c).key = c.key ∧ c.localMark ≤ (settleWrite mark write c).localMark ∧
      c.server ≤ (settleWrite mark write c).server := by
  refine ⟨rfl, ?_, Nat.le_refl _⟩
  simp only [settleWrite]; split
  · exact Nat.le_max_left _ _
  · exact Nat.le_refl _

theorem settle_cases (w : ReadStateWorld) (t : Token) (k : Key) (m : Nat) (write : Bool) :
    (w.localOf k ≤ m ∧ w.settle t k m write =
      { w with chats := w.chats.map (fun c => if c.key == k then settleWrite m write c else c),
               inbox := w.inbox ++ [.committed t .applied] }) ∨
    (m < w.localOf k ∧ w.settle t k m write = { w with inbox := w.inbox ++ [.committed t .superseded] }) := by
  unfold ReadStateWorld.settle
  split
  · rename_i h; exact Or.inl ⟨h, rfl⟩
  · rename_i h; exact Or.inr ⟨Nat.lt_of_not_le h, rfl⟩

theorem settleAnswer_cases (w : ReadStateWorld) (t : Token) (k : Key) (m : Nat) (c : Token) (write : Bool) :
    (w.answered.reverse.find? (·.1 == c) = some (c, k, m) ∧ w.settleAnswer t k m c write =
      { w with answered := w.answered.filter (·.1 != c) }.settle t k m write) ∨
    (w.settleAnswer t k m c write =
      { w with answered := w.answered.filter (·.1 != c), inbox := w.inbox ++ [.committed t .superseded] }) := by
  unfold ReadStateWorld.settleAnswer
  split
  · rename_i h; exact Or.inl ⟨h, rfl⟩
  · exact Or.inr rfl

theorem rs_settle_grows (w : ReadStateWorld) (t : Token) (k : Key) (m : Nat) (write : Bool) :
    RsGrows w.chats (w.settle t k m write).chats := by
  rcases settle_cases w t k m write with ⟨_, h⟩ | ⟨_, h⟩ <;> rw [h]
  · exact rsGrows_update _ _ _ fun c _ => settleWrite_grows m write c
  · exact RsGrows.refl _

theorem rs_perform_grows (w : ReadStateWorld) (e : Effect Token) : RsGrows w.chats (w.performEffect e).chats := by
  cases e with
  | send t k r => exact RsGrows.refl _
  | startTimer t ms => exact RsGrows.refl _
  | cancel t => exact RsGrows.refl _
  | commit t p =>
    have sa : ∀ k m c write, RsGrows w.chats (w.settleAnswer t k m c write).chats := by
      intro k m c write
      rcases settleAnswer_cases w t k m c write with ⟨_, h⟩ | h <;> rw [h]
      · exact rs_settle_grows _ _ _ _ _
      · exact RsGrows.refl _
    cases p with
    | pushed k m c => exact sa k m c false
    | validated k m c => exact sa k m c true
    | rejected k m e => exact rs_settle_grows _ _ _ _ _

theorem rs_answer_grows (w : ReadStateWorld) (r : Token × Key × Request) : RsGrows w.chats (w.answerRequest r).chats := by
  unfold ReadStateWorld.answerRequest
  split
  · exact rsGrows_update _ _ _ fun c _ => ⟨rfl, Nat.le_refl _, Nat.le_max_left _ _⟩
  · exact RsGrows.refl _

theorem rs_next_grows {w w' : ReadStateWorld} {c : RsChoice} (h : w.next c = some w') : RsGrows w.chats w'.chats := by
  cases c with
  | perform i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    exact rs_perform_grows _ e
  | answer i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact rs_answer_grows _ r
  | fail i | fire i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact RsGrows.refl _
  | deliver i =>
    simp only [ReadStateWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      rw [rs_feed_chats]; exact RsGrows.refl _
    · cases h
  | want k =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · split at h
        · cases h
        · cases h; rw [rs_feed_chats]; exact RsGrows.refl _
      · cases h
    · cases h
  | readLocal k m =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · cases h
        exact rsGrows_update _ _ _ fun c _ => ⟨rfl, Nat.le_max_left _ _, Nat.le_refl _⟩
      · cases h
    · cases h
  | readElsewhere k m d =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · cases h
        refine rsGrows_update _ _ _ fun c _ => ⟨rfl, ?_, Nat.le_max_left _ _⟩
        split
        · exact Nat.le_max_left _ _
        · exact Nat.le_refl _
      · cases h
    · cases h
  | arrive k =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact rsGrows_update _ _ _ fun c _ => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩
  | askValidate k =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact rsGrows_update _ _ _ fun c _ => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩

theorem rs_resetMarks_grows (w : ReadStateWorld) : RsGrows w.chats w.resetMarks.chats := by
  refine ⟨_, fun c => ?_, rfl⟩
  split
  · exact ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩
  · rename_i h; exact ⟨rfl, Nat.le_of_not_lt h, Nat.le_refl _⟩

theorem rs_afterMain_grows (w : ReadStateWorld) (main : World) (c : Choice) :
    RsGrows w.chats (w.afterMain main c).chats := by
  unfold ReadStateWorld.afterMain
  split
  · exact RsGrows.refl _
  · split <;> exact RsGrows.refl _
  · split
    · exact rs_resetMarks_grows w
    · exact RsGrows.refl _
  · split
    · exact rs_resetMarks_grows w
    · exact RsGrows.refl _
  · exact RsGrows.refl _

/-- Every step of the combined world changes the slots by a key-keeping map that lowers no mark. -/
theorem rs_step_grows {w w' : RWorld} (h : RStep w w') : RsGrows w.rs.chats w'.rs.chats := by
  obtain ⟨c, hc⟩ := h
  cases c with
  | main c =>
    simp only [RWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨_, _, rfl⟩ := hc
    exact rs_afterMain_grows _ _ _
  | rs c =>
    simp only [RWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨_, hn, rfl⟩ := hc
    exact rs_next_grows hn

/-! ### The invariant -/

/-- Every answer the host recorded is at or below the server's mark of its slot. -/
def RsRecords (A : List (Token × Key × Nat)) (l : List RsChat) : Prop :=
  ∀ r ∈ A, ∀ c ∈ l, c.key = r.2.1 → r.2.2 ≤ c.server

structure RsInv (w : ReadStateWorld) : Prop where
  keys : (w.chats.map (·.key)).Nodup
  owed : ∀ c ∈ w.chats, c.owed
  records : RsRecords w.answered w.chats
  noReject : ∀ e ∈ w.effects, e.rejects = false
  inboxOk : ∀ x ∈ w.inbox, x.definite = false
  off : w.core = none → w.effects = [] ∧ w.requests = [] ∧ w.answered = [] ∧ w.inbox = [] ∧ w.timers = []

theorem find_of_mem_keys {l : List RsChat} (hn : (l.map (·.key)).Nodup) {c : RsChat} (hc : c ∈ l) :
    l.find? (·.key == c.key) = some c := by
  induction l with
  | nil => simp at hc
  | cons a rest ih =>
    simp only [List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp hc with rfl | hr
    · simp
    · have hne : a.key ≠ c.key := fun h => hn.1 (List.mem_map.mpr ⟨c, hr, h.symm⟩)
      rw [List.find?_cons_of_neg (by simpa using hne)]
      exact ih hn.2 hr

theorem RsGrows.records {A : List (Token × Key × Nat)} {l l' : List RsChat} (h : RsGrows l l') (hr : RsRecords A l) :
    RsRecords A l' := by
  intro r hrA c' hc' hk
  obtain ⟨c, hc, hkey, _, hs⟩ := h.mem hc'
  exact Nat.le_trans (hr r hrA c hc (hkey ▸ hk)) hs

theorem RsRecords.sub {A A' : List (Token × Key × Nat)} {l : List RsChat} (h : RsRecords A l)
    (hs : ∀ r ∈ A', r ∈ A) : RsRecords A' l := fun r hr => h r (hs r hr)

theorem owed_map {l : List RsChat} (f : RsChat → RsChat) (hl : ∀ c ∈ l, c.owed) (hf : ∀ c ∈ l, c.owed → (f c).owed) :
    ∀ c' ∈ l.map f, c'.owed := by
  intro c' hc'
  obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
  exact hf c hc (hl c hc)

/-- A slot whose server mark went up, its local mark and stored operation as they were, is still owed. -/
theorem owed_server_up {c c' : RsChat} (h : c.owed) (hl : c'.localMark = c.localMark) (hs : c.server ≤ c'.server)
    (hp : c'.pending = c.pending) : c'.owed := by
  intro hlt; rw [hp]; exact h (by omega)

theorem keys_grows {l l' : List RsChat} (h : RsGrows l l') (hn : (l.map (·.key)).Nodup) :
    (l'.map (·.key)).Nodup := by rw [h.keys]; exact hn

theorem definite_input (op : RsOp) (k : Key) (m : Nat) : (op.input k m).definite = false := by
  cases op <;> rfl

theorem RsInv.core_some {w : ReadStateWorld} (hi : RsInv w)
    (hne : w.effects ≠ [] ∨ w.requests ≠ [] ∨ w.timers ≠ []) : ∃ s, w.core = some s := by
  cases hc : w.core with
  | none =>
    obtain ⟨h1, h2, _, _, h5⟩ := hi.off hc
    rcases hne with h | h | h <;> exact absurd ‹_› h
  | some s => exact ⟨s, rfl⟩

theorem ne_nil_of_get? {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) : l ≠ [] := by
  rintro rfl; simp at h

theorem RsInv.feed {w : ReadStateWorld} (hi : RsInv w) (x : Input Token) (hx : x.definite = false) :
    RsInv (w.feed x) := by
  unfold ReadStateWorld.feed
  split
  · rename_i s hs
    have hno := step_noReject s x hx
    exact { keys := hi.keys, owed := hi.owed, records := hi.records,
            noReject := fun e he => by
              simp only [List.mem_append] at he
              rcases he with he | he
              · exact hi.noReject e he
              · exact hno e he,
            inboxOk := hi.inboxOk, off := fun h => by cases h }
  · exact hi

/-- A world with the same slots and recorded answers, its pending work a part of `w`'s, keeps the invariant. -/
theorem RsInv.sub {w w' : ReadStateWorld} (hi : RsInv w) (hc : w'.chats = w.chats) (ha : ∀ r ∈ w'.answered, r ∈ w.answered)
    (he : ∀ e ∈ w'.effects, e ∈ w.effects) (hin : ∀ x ∈ w'.inbox, x ∈ w.inbox ∨ x.definite = false)
    (hoff : w'.core = none → w'.effects = [] ∧ w'.requests = [] ∧ w'.answered = [] ∧ w'.inbox = [] ∧ w'.timers = []) :
    RsInv w' where
  keys := hc ▸ hi.keys
  owed := hc ▸ hi.owed
  records := hc ▸ hi.records.sub ha
  noReject := fun e h => hi.noReject e (he e h)
  inboxOk := fun x h => (hin x h).elim (hi.inboxOk x) id
  off := hoff

theorem settleWrite_owed {w : ReadStateWorld} (hi : RsInv w) {k : Key} {m : Nat} (write : Bool)
    (hl : w.localOf k ≤ m) (hm : ∀ c ∈ w.chats, c.key = k → m ≤ c.server) :
    ∀ c ∈ w.chats, c.owed → (if c.key == k then settleWrite m write c else c).owed := by
  intro c hc ho
  by_cases hk : c.key = k
  · rw [rs_ite_pos (by simp [hk])]
    have hfind : w.chatOf k = some c := by unfold ReadStateWorld.chatOf; rw [← hk]; exact find_of_mem_keys hi.keys hc
    have hcl : c.localMark ≤ m := by unfold ReadStateWorld.localOf at hl; rw [hfind] at hl; exact hl
    have hcs := hm c hc hk
    intro hlt
    simp only [settleWrite] at hlt
    split at hlt <;> omega
  · rw [rs_ite_neg (by simp [hk])]; exact ho

theorem inbox_append {l : List (Input Token)} {y x : Input Token} (hx : x ∈ l ++ [y]) (hy : y.definite = false := by rfl) :
    x ∈ l ∨ x.definite = false := by
  simp only [List.mem_append, List.mem_singleton] at hx
  rcases hx with hx | rfl
  · exact Or.inl hx
  · exact Or.inr hy

theorem rs_settle_core (w : ReadStateWorld) (t : Token) (k : Key) (m : Nat) (write : Bool) :
    (w.settle t k m write).core = w.core := by
  unfold ReadStateWorld.settle; split <;> rfl

theorem rs_perform_core (w : ReadStateWorld) (e : Effect Token) : (w.performEffect e).core = w.core := by
  cases e with
  | commit t p =>
    cases p <;> simp only [ReadStateWorld.performEffect, ReadStateWorld.settleAnswer] <;> (try split) <;>
      simp [rs_settle_core]
  | _ => rfl

theorem RsInv.settle {w : ReadStateWorld} (hi : RsInv w) {s : State} (hs : w.core = some s) (t : Token) (k : Key)
    (m : Nat) (write : Bool) (hm : ∀ c ∈ w.chats, c.key = k → m ≤ c.server) : RsInv (w.settle t k m write) := by
  rcases settle_cases w t k m write with ⟨hl, h⟩ | ⟨_, h⟩ <;> rw [h]
  · have hg := rsGrows_update w.chats k (settleWrite m write) fun c _ => settleWrite_grows m write c
    exact { keys := keys_grows hg hi.keys, owed := owed_map _ hi.owed (settleWrite_owed hi write hl hm),
            records := hg.records hi.records, noReject := hi.noReject,
            inboxOk := fun x hx => by
              simp only [List.mem_append, List.mem_singleton] at hx
              rcases hx with hx | rfl
              · exact hi.inboxOk x hx
              · rfl,
            off := fun h => by simp only at h; rw [hs] at h; cases h }
  · exact hi.sub rfl (fun _ h => h) (fun _ h => h) (fun x hx => inbox_append hx)
      (fun h => by simp only at h; rw [hs] at h; cases h)

theorem mem_of_find_reverse {A : List (Token × Key × Nat)} {c : Token} {r : Token × Key × Nat}
    (h : A.reverse.find? (·.1 == c) = some r) : r ∈ A :=
  List.mem_reverse.mp (List.mem_of_find?_eq_some h)

theorem RsInv.perform {w : ReadStateWorld} (hi : RsInv w) {i : Nat} {e : Effect Token} (he : w.effects[i]? = some e) :
    RsInv ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  obtain ⟨s, hs⟩ := hi.core_some (Or.inl (ne_nil_of_get? he))
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  have hsub : ∀ e' ∈ w.effects.eraseIdx i, e' ∈ w.effects := fun _ h => List.mem_of_mem_eraseIdx h
  have hoff : ∀ {P : Prop}, ({ w with effects := w.effects.eraseIdx i }.performEffect e).core = none → P := by
    intro P h; rw [rs_perform_core] at h; simp only at h; rw [hs] at h; cases h
  have hw0 : RsInv { w with effects := w.effects.eraseIdx i } :=
    hi.sub rfl (fun _ h => h) hsub (fun x h => Or.inl h) (fun h => by simp only at h; rw [hs] at h; cases h)
  cases e with
  | send t k r => exact hw0.sub rfl (fun _ h => h) (fun _ h => h) (fun x h => Or.inl h) hoff
  | startTimer t ms => exact hw0.sub rfl (fun _ h => h) (fun _ h => h) (fun x h => Or.inl h) hoff
  | cancel t => exact hw0.sub rfl (fun _ h => h) (fun _ h => h) (fun x h => Or.inl (List.mem_filter.mp h).1) hoff
  | commit t p =>
    have sa : ∀ k m c write, RsInv ({ w with effects := w.effects.eraseIdx i }.settleAnswer t k m c write) := by
      intro k m c write
      rcases settleAnswer_cases { w with effects := w.effects.eraseIdx i } t k m c write with ⟨hf, h⟩ | h <;> rw [h]
      · have hw1 : RsInv { w with effects := w.effects.eraseIdx i, answered := w.answered.filter (·.1 != c) } :=
          hw0.sub rfl (fun _ h => (List.mem_filter.mp h).1) (fun _ h => h) (fun x h => Or.inl h)
            (fun h => by simp only at h; rw [hs] at h; cases h)
        refine hw1.settle (s := s) hs t k m write fun ch hch hk => ?_
        exact hi.records _ (mem_of_find_reverse hf) ch hch hk
      · exact hw0.sub rfl (fun _ h => (List.mem_filter.mp h).1) (fun _ h => h) (fun x hx => inbox_append hx)
          (fun h => by simp only at h; rw [hs] at h; cases h)
    cases p with
    | pushed k m c => exact sa k m c false
    | validated k m c => exact sa k m c true
    | rejected k m err => exact absurd (hi.noReject _ hmem) (by simp [Effect.rejects, Plan.isRejected])

theorem RsInv.answer {w : ReadStateWorld} (hi : RsInv w) {i : Nat} {r : Token × Key × Request}
    (hr : w.requests[i]? = some r) : RsInv ({ w with requests := w.requests.eraseIdx i }.answerRequest r) := by
  obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inl (ne_nil_of_get? hr)))
  obtain ⟨t, k, q⟩ := r
  unfold ReadStateWorld.answerRequest
  cases q with
  | push m =>
    simp only [ReadStateWorld.update]
    have hg := rsGrows_update w.chats k (fun c => { c with server := max c.server m })
      fun c _ => ⟨rfl, Nat.le_refl _, Nat.le_max_left _ _⟩
    refine { keys := keys_grows hg hi.keys, owed := ?_, records := ?_, noReject := hi.noReject, inboxOk := ?_,
             off := fun h => by simp [hs] at h }
    · refine owed_map _ hi.owed fun c _ ho => ?_
      split
      · exact owed_server_up ho rfl (Nat.le_max_left _ _) rfl
      · exact ho
    · intro x hx c' hc' hk
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hg.records hi.records x hx c' hc' hk
      · obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
        simp only at hk
        split at hk
        · simp only; rw [rs_ite_pos (by assumption)]; exact Nat.le_max_right _ _
        · rename_i hne; exact absurd (by simpa using hk) hne
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.inboxOk x hx
      · rfl
  | validate =>
    refine { keys := hi.keys, owed := hi.owed, records := ?_, noReject := hi.noReject, inboxOk := ?_,
             off := fun h => by simp [hs] at h }
    · intro x hx c hc hk
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.records x hx c hc hk
      · simp only at hk ⊢
        have hfind : w.chatOf k = some c := by
          unfold ReadStateWorld.chatOf; rw [← hk]; exact find_of_mem_keys hi.keys hc
        simp [ReadStateWorld.serverOf, ReadStateWorld.chatOf] at hfind ⊢
        rw [hfind]; exact Nat.le_refl _
    · intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact hi.inboxOk x hx
      · rfl

theorem rs_feed_core_isSome (w : ReadStateWorld) (x : Input Token) : (w.feed x).core.isSome = w.core.isSome := by
  unfold ReadStateWorld.feed; split <;> simp_all

/-- The slots after `update k g` keep the invariant's slot facts when `g` keeps a slot's key and server mark from going
down and keeps it owed. -/
theorem RsInv.update {w : ReadStateWorld} (hi : RsInv w) (k : Key) (g : RsChat → RsChat)
    (hg : ∀ c, c.key = k → (g c).key = c.key ∧ c.localMark ≤ (g c).localMark ∧ c.server ≤ (g c).server)
    (ho : ∀ c ∈ w.chats, c.key = k → c.owed → (g c).owed) : RsInv (w.update k g) := by
  have gr := rsGrows_update w.chats k g hg
  refine { keys := keys_grows gr hi.keys, owed := owed_map _ hi.owed fun c hc hco => ?_,
           records := gr.records hi.records, noReject := hi.noReject, inboxOk := hi.inboxOk, off := hi.off }
  by_cases hk : c.key = k
  · rw [rs_ite_pos (by simp [hk])]; exact ho c hc hk hco
  · rw [rs_ite_neg (by simp [hk])]; exact hco

theorem RsInv.next {w w' : ReadStateWorld} (hi : RsInv w) {c : RsChoice} (h : w.next c = some w') : RsInv w' := by
  cases c with
  | perform i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact hi.perform he
  | answer i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    exact hi.answer hr
  | fail i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inl (ne_nil_of_get? hr)))
    exact hi.sub rfl (fun _ h => h) (fun _ h => h) (fun x hx => inbox_append hx)
      (fun h => by simp only at h; rw [hs] at h; cases h)
  | fire i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    obtain ⟨s, hs⟩ := hi.core_some (Or.inr (Or.inr (ne_nil_of_get? ht)))
    exact hi.sub rfl (fun _ h => h) (fun _ h => h) (fun x hx => inbox_append hx)
      (fun h => by simp only at h; rw [hs] at h; cases h)
  | deliver i =>
    simp only [ReadStateWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, hx, rfl⟩ := h
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
      have hw1 : RsInv { w with inbox := w.inbox.eraseIdx i } :=
        hi.sub rfl (fun _ h => h) (fun _ h => h) (fun y hy => Or.inl (List.mem_of_mem_eraseIdx hy))
          (fun h => by simp only at h; rw [hs] at h; cases h)
      exact hw1.feed x (hi.inboxOk x (List.mem_of_getElem? hx))
    · cases h
  | want k =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · split at h
        · cases h
        · cases h; exact hi.feed _ (definite_input _ _ _)
      · cases h
    · cases h
  | readLocal k m =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · cases h
        exact hi.update k _ (fun c _ => ⟨rfl, Nat.le_max_left _ _, Nat.le_refl _⟩) (fun _ _ _ _ _ => rfl)
      · cases h
    · cases h
  | readElsewhere k m d =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · cases h
        refine hi.update k _ (fun c _ => ⟨rfl, ?_, Nat.le_max_left _ _⟩) (fun c _ _ hco hlt => ?_)
        · split
          · exact Nat.le_max_left _ _
          · exact Nat.le_refl _
        · simp only at hlt ⊢
          apply hco
          split at hlt
          · have := Nat.le_max_right c.server m
            have := Nat.le_max_left c.server m
            have : max c.localMark m = c.localMark := by omega
            omega
          · omega
      · cases h
    · cases h
  | arrive k =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.update k _ (fun c _ => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩) (fun _ _ _ hco => hco)
  | askValidate k =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    refine hi.update k _ (fun c _ => ⟨rfl, Nat.le_refl _, Nat.le_refl _⟩) (fun c _ _ hco hlt => ?_)
    simp only at hlt ⊢
    rw [hco hlt]; rfl

theorem RsInv.killed {w : ReadStateWorld} (hi : RsInv w) : RsInv w.killed where
  keys := hi.keys
  owed := hi.owed
  records := by simp [ReadStateWorld.killed, RsRecords]
  noReject := by simp [ReadStateWorld.killed]
  inboxOk := by simp [ReadStateWorld.killed]
  off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem RsInv.launched {w : ReadStateWorld} (hi : RsInv w) : RsInv w.launched where
  keys := hi.keys
  owed := hi.owed
  records := hi.records
  noReject := hi.noReject
  inboxOk := hi.inboxOk
  off := fun h => by simp [ReadStateWorld.launched] at h

theorem RsInv.resetMarks {w : ReadStateWorld} (hi : RsInv w) : RsInv w.resetMarks := by
  have gr := rs_resetMarks_grows w
  refine { keys := keys_grows gr hi.keys, owed := owed_map _ hi.owed fun c _ _ => ?_, records := gr.records hi.records,
           noReject := hi.noReject, inboxOk := hi.inboxOk, off := hi.off }
  split
  · intro _; rfl
  · intro h; simp only at h; omega

theorem RsInv.afterMain {w : ReadStateWorld} (hi : RsInv w) (main : World) (c : Choice) : RsInv (w.afterMain main c) := by
  unfold ReadStateWorld.afterMain
  split
  · exact hi.killed
  · split
    · exact hi.launched
    · exact hi
  · split
    · exact hi.resetMarks
    · exact hi
  · split
    · exact hi.resetMarks.launched
    · exact hi
  · exact hi

theorem rs_next_core_isSome {w w' : ReadStateWorld} {c : RsChoice} (h : w.next c = some w') :
    w'.core.isSome = w.core.isSome := by
  cases c <;> simp only [ReadStateWorld.next] at h <;> (repeat (split at h)) <;>
    (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;> (try obtain ⟨_, _, h⟩ := h) <;>
    (try subst h) <;> (try contradiction)
  all_goals first
    | simp [rs_feed_core_isSome, rs_perform_core, ReadStateWorld.update]
    | (unfold ReadStateWorld.answerRequest; split <;> rfl)

/-- A read-state step leaves the M3 world as it was. -/
theorem rs_step_main {w w' : RWorld} {c : RsChoice} (h : w.next (.rs c) = some w') : w'.main = w.main := by
  simp only [RWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨rs, _, rfl⟩ := h; rfl

theorem rs_main_reachable {w : RWorld} (h : RReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit chats hn hd hc _ _ =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage chats hn hd hc _ _ =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [RWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | rs c => rw [rs_step_main hc]; exact ih

/-- The read state's invariant, and its core running exactly when the app's does and the store has a state (M8a). -/
structure RInv (w : RWorld) : Prop where
  rs : RsInv w.rs
  link : w.rs.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)

theorem RInv.step {w w' : RWorld} (ti : RInv w) (inv : Proofs.Inv w.main) (hs : RStep w w') : RInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [RWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    refine ⟨ti.rs.afterMain w.main c, ?_⟩
    by_cases hk : c = .kill
    · subst hk
      simp only [World.next] at hm
      split at hm
      · cases hm; simp [ReadStateWorld.afterMain, ReadStateWorld.killed, World.killed]
      · cases hm
    · by_cases hl : c = .launch
      · subst hl
        simp only [World.next] at hm
        split at hm
        · rename_i hnone'
          cases hm
          have hcn : w.rs.core = none := by
            have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone'] at this; simpa using this
          by_cases hst : w.main.store.state.isSome = true
          · simp [ReadStateWorld.afterMain, ReadStateWorld.launched, launched_core_isSome, Proofs.launched_store, hst]
          · simp [ReadStateWorld.afterMain, hcn, Proofs.launched_store, hst]
        · cases hm
      · by_cases hfl : ∃ i, c = .commitFirstLaunch i
        · obtain ⟨i, rfl⟩ := hfl
          obtain ⟨hx, hwr, hskip⟩ := commitFirstLaunch_state hm
          have hcore' := commitFirstLaunch_core hm
          by_cases hn : w.main.store.state = none
          · have hcm : w.main.core.isSome = true := by
              cases hco : w.main.core with
              | some _ => rfl
              | none => have := (inv.resets.firstIdle hco).2; rw [this] at hx; simp at hx
            simp [ReadStateWorld.afterMain, ReadStateWorld.launched, hx, hn, hcore', hcm, hwr hn]
          · have hafter : w.rs.afterMain w.main (.commitFirstLaunch i) = w.rs := by
              simp [ReadStateWorld.afterMain, hn]
            simp only; rw [hafter, hcore', hskip hn]; exact ti.link
        · have hcore : (w.rs.afterMain w.main c).core = w.rs.core := by
            unfold ReadStateWorld.afterMain
            split
            · exact absurd rfl hk
            · exact absurd rfl hl
            · split <;> rfl
            · exact absurd ⟨_, rfl⟩ hfl
            · rfl
          simp only; rw [hcore, next_link inv hm hk hl (fun i h => hfl ⟨i, h⟩)]; exact ti.link
  | rs c =>
    simp only [RWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨rs, hrs, rfl⟩ := hc
    exact ⟨ti.rs.next hrs, by simp only; rw [rs_next_core_isSome hrs]; exact ti.link⟩

theorem rInv_always {w : RWorld} (h : RReachable w) : RInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit chats _ _ _ hk ho =>
    exact { rs := { keys := hk, owed := ho, records := by simp [RsRecords], noReject := by simp, inboxOk := by simp,
                    off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩ },
            link := by simp [World.initial] }
  | fresh shape baseDate limits policy ptsTotalLimit resetPage chats _ _ _ hk ho =>
    exact { rs := { keys := hk, owed := ho, records := by simp [RsRecords], noReject := by simp, inboxOk := by simp,
                    off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩ },
            link := by simp [World.fresh, World.initial] }
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (rs_main_reachable hr)) hs

theorem rsInv_always {w : RWorld} (h : RReachable w) : RsInv w.rs := (rInv_always h).rs

/-- The read state's machine has not started while the store has no state (M8a). -/
theorem rs_silent_before_state {w : RWorld} (h : RReachable w) : w.main.store.state = none → w.rs.core = none := by
  intro hn; have := (rInv_always h).link; rw [hn] at this; simpa using this

/-! ### The theorems -/

/-- No step lowers a slot's local mark. -/
theorem rs_local_never_lowered {w w' : RWorld} (h : RStep w w') (k : Key) : w.rs.localOf k ≤ w'.rs.localOf k :=
  (rs_step_grows h).local k

/-- No step lowers the server's read mark of a slot: a push raises it to the higher of the two (`readHistory`). -/
theorem rs_server_never_lowered {w w' : RWorld} (h : RStep w w') (k : Key) : w.rs.serverOf k ≤ w'.rs.serverOf k :=
  (rs_step_grows h).server k

/-- A commit over a local mark above its plan's writes nothing to the slots. -/
theorem rs_commit_guarded (w : ReadStateWorld) (t : Token) (p : Plan Token) (hg : p.mark < w.localOf p.key) :
    (w.performEffect (.commit t p)).chats = w.chats := by
  have st : ∀ (v : ReadStateWorld) k m write, v.chats = w.chats → m < w.localOf k →
      (v.settle t k m write).chats = w.chats := by
    intro v k m write hv hlt
    have hlv : v.localOf k = w.localOf k := by unfold ReadStateWorld.localOf ReadStateWorld.chatOf; rw [hv]
    rcases settle_cases v t k m write with ⟨hl, _⟩ | ⟨_, h⟩
    · omega
    · rw [h]; exact hv
  have sa : ∀ k m c write, m < w.localOf k → (w.settleAnswer t k m c write).chats = w.chats := by
    intro k m c write hlt
    rcases settleAnswer_cases w t k m c write with ⟨_, h⟩ | h <;> rw [h]
    exact st _ k m write rfl hlt
  cases p with
  | pushed k m c => exact sa k m c false hg
  | validated k m c => exact sa k m c true hg
  | rejected k m e => exact st w k m false rfl hg

/-- After `settle`'s write: the slot `kk`'s local mark as `settleWrite` leaves it, every other one as it was. -/
theorem localOf_settleWrite (v : ReadStateWorld) (kk k : Key) (m : Nat) (write : Bool) (x : List (Input Token)) :
    ({ v with chats := v.chats.map (fun c => if c.key == kk then settleWrite m write c else c), inbox := x } :
      ReadStateWorld).localOf k =
      ((v.chatOf k).map fun c => (if c.key == kk then settleWrite m write c else c).localMark).getD 0 := by
  unfold ReadStateWorld.localOf ReadStateWorld.chatOf
  simp only
  rw [find?_map_key (fun c => by split <;> rfl)]
  cases v.chats.find? (·.key == k) <;> rfl

/-- A commit leaves every local mark as it was, or raises its slot's to the plan's mark from at or below it: it never
writes a server read state below the local mark. -/
theorem rs_commit_never_below_local (w : ReadStateWorld) (t : Token) (p : Plan Token) (k : Key) :
    (w.performEffect (.commit t p)).localOf k = w.localOf k ∨
      (k = p.key ∧ w.localOf k ≤ p.mark ∧ (w.performEffect (.commit t p)).localOf k = p.mark) := by
  have st : ∀ (v : ReadStateWorld) kk m write, v.chats = w.chats →
      (v.settle t kk m write).localOf k = w.localOf k ∨
        (k = kk ∧ w.localOf k ≤ m ∧ (v.settle t kk m write).localOf k = m) := by
    intro v kk m write hv
    have hlv : ∀ k', v.localOf k' = w.localOf k' := by
      intro k'; unfold ReadStateWorld.localOf ReadStateWorld.chatOf; rw [hv]
    have hcv : v.chatOf k = w.chatOf k := by unfold ReadStateWorld.chatOf; rw [hv]
    rcases settle_cases v t kk m write with ⟨hl, h⟩ | ⟨_, h⟩ <;> rw [h]
    · rw [localOf_settleWrite]
      cases hf : v.chatOf k with
      | none =>
        left
        have : w.chatOf k = none := hcv ▸ hf
        simp [ReadStateWorld.localOf, this]
      | some c =>
        have hck : c.key = k := by
          unfold ReadStateWorld.chatOf at hf; simpa using List.find?_some hf
        have hcl : w.localOf k = c.localMark := by
          rw [← hlv]; simp [ReadStateWorld.localOf, hf]
        simp only [Option.map_some, Option.getD_some]
        by_cases hk : k = kk
        · subst hk
          rw [rs_ite_pos (by simp [hck])]
          rw [hlv, hcl] at hl
          simp only [settleWrite]
          cases write
          · left; rw [hcl]; rfl
          · right; refine ⟨trivial, by rw [hcl]; exact hl, ?_⟩; simp only [ite_true]; omega
        · left; rw [rs_ite_neg (by simp [hck, hk]), hcl]
    · left; exact hlv k
  have sa : ∀ kk m c write, (w.settleAnswer t kk m c write).localOf k = w.localOf k ∨
      (k = kk ∧ w.localOf k ≤ m ∧ (w.settleAnswer t kk m c write).localOf k = m) := by
    intro kk m c write
    rcases settleAnswer_cases w t kk m c write with ⟨_, h⟩ | h <;> rw [h]
    · exact st _ kk m write rfl
    · left; rfl
  cases p with
  | pushed kk m c => exact sa kk m c false
  | validated kk m c => exact sa kk m c true
  | rejected kk m e => exact st w kk m false rfl

/-- In every reachable world a local mark ahead of the server's has its push stored: a local read is never lost. -/
theorem rs_owed_always {w : RWorld} (h : RReachable w) : ∀ c ∈ w.rs.chats, c.owed := (rsInv_always h).owed

/-- The notification extension's steps leave the read state as it was. -/
theorem ext_leaves_readState (w : World) (rs : ReadStateWorld) :
    ∀ c ∈ [Choice.extLaunch, .extKill], rs.afterMain w c = rs := by
  intro c hc; simp at hc; rcases hc with rfl | rfl <;> rfl

end Model
