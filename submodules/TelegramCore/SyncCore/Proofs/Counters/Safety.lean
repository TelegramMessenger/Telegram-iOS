import Proofs.Counters.Machine
import Proofs.Counters.Index
import Proofs.ChatList.Link
import Model.CounterWorld

/-!
The unread counters' safety (unread counters plan 3, Task 4), the read state's way:

- `ct_step_main`: a counters step leaves the M3 world as it was; `ct_main_reachable`: the combined world's M3 part is
  reachable in the M3 world, so every M3 theorem holds of it.
- `ct_silent_before_state`: the counters machine has not started while the store has no state (M8a): it runs exactly
  when the app's core does and the store has a state (`UInv.link`).
- `counters_consistent_always`: every key's index keeps Postbox's invariants (`CounterIndex.Inv`) in every reachable
  world: every change of a key's index is one of the index's operations (`Proofs/Counters/Index.lean`).
-/

namespace Model

open SyncCore SyncCore.Counters

/-- A key's index, when it has one, keeps its invariants. -/
def CtChat.Ok (c : CtChat) : Prop := ∀ i, c.index = some i → i.Inv

/-- Every key's index keeps its invariants. -/
def CtChatsOk (l : List CtChat) : Prop := ∀ c ∈ l, c.Ok

namespace CtChat

theorem withIndex_ok {c : CtChat} (h : c.Ok) {g : CounterIndex → CounterIndex} (hg : ∀ i, i.Inv → (g i).Inv) :
    (c.withIndex g).Ok := by
  intro i hi
  simp only [withIndex, Option.map_eq_some_iff] at hi
  obtain ⟨j, hj, rfl⟩ := hi
  exact hg j (h j hj)

theorem resetTo_ok (c : CtChat) (count top : Nat) (topCounted : Bool) (answeredAt : Nat) :
    (c.resetTo count top topCounted answeredAt).Ok := by
  intro i hi
  simp only [resetTo, Option.some.injEq] at hi
  subst hi
  exact CounterIndex.resetFrom_inv _ _ _ _ _

theorem writeAnswer_ok {c : CtChat} (h : c.Ok) (kind : WriteKind) (count top : Nat) (topCounted : Bool)
    (answeredAt : Nat) : (c.writeAnswer kind count top topCounted answeredAt).Ok := by
  unfold writeAnswer
  split
  · exact h
  · split
    · exact withIndex_ok h (fun i hi => CounterIndex.setConfirmed_inv hi _)
    · split
      · split
        · exact withIndex_ok h (fun i hi => CounterIndex.setConfirmed_inv hi _)
        · exact resetTo_ok _ _ _ _ _
      · exact resetTo_ok _ _ _ _ _

theorem touch_ok {c : CtChat} (h : c.Ok) (ids : List Nat) (seq : Nat) : (c.touch ids seq).Ok := h

/-- A key whose index is another's keeps its invariants. -/
theorem ok_of_index {c d : CtChat} (he : d.index = c.index) (h : c.Ok) : d.Ok := by
  intro i hi; rw [he] at hi; exact h i hi

/-- A key whose index is another's, changed by an operation that keeps the invariants, keeps them. -/
theorem ok_of_index_map {c d : CtChat} {g : CounterIndex → CounterIndex} (he : d.index = c.index.map g)
    (hg : ∀ i, i.Inv → (g i).Inv) (h : c.Ok) : d.Ok := by
  intro i hi
  rw [he] at hi
  simp only [Option.map_eq_some_iff] at hi
  obtain ⟨j, hj, rfl⟩ := hi
  exact hg j (h j hj)

end CtChat

theorem ctChatsOk_map {l : List CtChat} (h : CtChatsOk l) {g : CtChat → CtChat} (hg : ∀ c ∈ l, c.Ok → (g c).Ok) :
    CtChatsOk (l.map g) := by
  intro c hc
  obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc
  exact hg d hd (h d hd)

namespace CounterWorld

/-! ### What each change keeps -/

theorem update_core (w : CounterWorld) (k : Key) (f : CtChat → CtChat) : (w.update k f).core = w.core := rfl

theorem update_ok {w : CounterWorld} (h : CtChatsOk w.chats) (k : Key) {f : CtChat → CtChat}
    (hf : ∀ c, c.Ok → (f c).Ok) : CtChatsOk (w.update k f).chats := by
  unfold update
  exact ctChatsOk_map h (fun c _ hc => by split <;> first | exact hf c hc | exact hc)

theorem changeChat_parts (w : CounterWorld) (k : Key) (f : CtChat → CtChat) :
    (w.changeChat k f).core = w.core ∧
      (w.changeChat k f).chats = (w.update k fun c =>
        { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) }).chats ∧
      (w.changeChat k f).effects = w.effects ∧ (w.changeChat k f).requests = w.requests ∧
      (w.changeChat k f).answered = w.answered ∧ (w.changeChat k f).inbox = w.inbox ∧
      (w.changeChat k f).timers = w.timers ∧ (w.changeChat k f).pushes = w.pushes ∧
      (w.changeChat k f).visible = w.visible ∧ (w.changeChat k f).told = w.told := by
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem changeChat_core (w : CounterWorld) (k : Key) (f : CtChat → CtChat) : (w.changeChat k f).core = w.core :=
  (changeChat_parts w k f).1

theorem changeChat_ok {w : CounterWorld} (h : CtChatsOk w.chats) (k : Key) {f : CtChat → CtChat}
    (hf : ∀ c, c.Ok → (f c).Ok) : CtChatsOk (w.changeChat k f).chats := by
  rw [(changeChat_parts w k f).2.1]
  exact update_ok h k (fun c hc => hf c hc)

theorem committed_core (w : CounterWorld) (t : Token) (r : CommitResult) : (w.committed t r).core = w.core := rfl

theorem committed_chats (w : CounterWorld) (t : Token) (r : CommitResult) : (w.committed t r).chats = w.chats := rfl

theorem writePage_core (w : CounterWorld) (k : Key) (count top : Nat) (topCounted : Bool) (answeredAt : Nat) :
    (w.writePage k count top topCounted answeredAt).core = w.core := changeChat_core _ _ _

theorem writePage_ok {w : CounterWorld} (h : CtChatsOk w.chats) (k : Key) (count top : Nat) (topCounted : Bool)
    (answeredAt : Nat) : CtChatsOk (w.writePage k count top topCounted answeredAt).chats := by
  unfold writePage
  apply changeChat_ok h k
  intro c hc
  have hw := CtChat.writeAnswer_ok hc .page count top topCounted answeredAt
  dsimp only
  split
  · split
    · exact hw
    · exact hw
  · exact hw

theorem foldl_core {α : Type} (f : CounterWorld → α → CounterWorld) (hf : ∀ acc x, (f acc x).core = acc.core) :
    ∀ (l : List α) (acc : CounterWorld), (l.foldl f acc).core = acc.core
  | [], _ => rfl
  | x :: xs, acc => by simp only [List.foldl_cons]; rw [foldl_core f hf xs, hf]

theorem foldl_ok {α : Type} (f : CounterWorld → α → CounterWorld)
    (hf : ∀ acc x, CtChatsOk acc.chats → CtChatsOk (f acc x).chats) :
    ∀ (l : List α) (acc : CounterWorld), CtChatsOk acc.chats → CtChatsOk (l.foldl f acc).chats
  | [], _, h => h
  | x :: xs, acc, h => by simp only [List.foldl_cons]; exact foldl_ok f hf xs _ (hf acc x h)

theorem commitConfirm_core (w : CounterWorld) (t : Token) (rows : List CtRow) :
    (w.commitConfirm t rows).core = w.core := by
  unfold commitConfirm committed
  dsimp only
  exact foldl_core _ (fun acc r => by split <;> first | rfl | exact writePage_core ..) rows w

theorem commitConfirm_ok {w : CounterWorld} (h : CtChatsOk w.chats) (t : Token) (rows : List CtRow) :
    CtChatsOk (w.commitConfirm t rows).chats := by
  unfold commitConfirm committed
  dsimp only
  exact foldl_ok _ (fun acc r ha => by
    split
    · exact ha
    · exact writePage_ok ha r.key r.count r.top r.topCounted r.answeredAt) rows w h

theorem commitFill_core (w : CounterWorld) (t : Token) (k : Key) (lo hi : Nat) (page : List Nat) (count : Nat)
    (answeredAt : Nat) (version : Option Nat) : (w.commitFill t k lo hi page count answeredAt version).core = w.core := by
  unfold commitFill
  split
  · rfl
  · split <;> rfl

theorem commitFill_ok {w : CounterWorld} (h : CtChatsOk w.chats) (t : Token) (k : Key) (lo hi : Nat) (page : List Nat)
    (count : Nat) (answeredAt : Nat) (version : Option Nat) :
    CtChatsOk (w.commitFill t k lo hi page count answeredAt version).chats := by
  unfold commitFill
  split
  · exact h
  · split
    · exact h
    · rw [committed_chats]
      apply changeChat_ok h k
      intro c hc
      exact CtChat.withIndex_ok hc (fun i hi => CounterIndex.fill_inv hi _ _ _ _)

theorem commitRead_core (w : CounterWorld) (t : Token) (k : Key) (version : Nat) :
    (w.commitRead t k version).core = w.core := by
  unfold commitRead
  split <;> rfl

theorem commitRead_ok {w : CounterWorld} (h : CtChatsOk w.chats) (t : Token) (k : Key) (version : Nat) :
    CtChatsOk (w.commitRead t k version).chats := by
  unfold commitRead
  split
  · exact h
  · rw [committed_chats]
    apply changeChat_ok h k
    intro c hc
    have h1 : (if c.version == some version then c.withIndex (·.setConfirmed true) else c).Ok := by
      split
      · exact CtChat.withIndex_ok hc (fun i hi => CounterIndex.setConfirmed_inv hi _)
      · exact hc
    exact CtChat.withIndex_ok h1 (fun i hi => CounterIndex.touch_inv hi)

theorem commitAnswer_core (w : CounterWorld) (t : Token) (content : Token) :
    (w.commitAnswer t content).core = w.core := by
  unfold commitAnswer
  dsimp only
  split
  · exact commitConfirm_core ..
  · exact commitFill_core ..
  · exact commitRead_core ..
  · rfl

theorem commitAnswer_ok {w : CounterWorld} (h : CtChatsOk w.chats) (t : Token) (content : Token) :
    CtChatsOk (w.commitAnswer t content).chats := by
  unfold commitAnswer
  dsimp only
  split
  · apply commitConfirm_ok; exact h
  · apply commitFill_ok; exact h
  · apply commitRead_ok; exact h
  · exact h

theorem performEffect_core (w : CounterWorld) (e : Effect Token) : (w.performEffect e).core = w.core := by
  cases e with
  | send t r => rfl
  | commit t plan => cases plan <;> simp only [performEffect, commitAnswer_core, committed_core]
  | startTimer t m => rfl
  | cancel t => rfl

theorem performEffect_ok {w : CounterWorld} (h : CtChatsOk w.chats) (e : Effect Token) :
    CtChatsOk (w.performEffect e).chats := by
  cases e with
  | send t r => exact h
  | commit t plan =>
    cases plan <;> simp only [performEffect]
    all_goals first | exact commitAnswer_ok h _ _ | exact h
  | startTimer t m => exact h
  | cancel t => exact h

theorem answerRequest_core (w : CounterWorld) (r : Token × Request × List (Key × Option Nat)) :
    (w.answerRequest r).core = w.core := by
  unfold answerRequest
  split <;> rfl

theorem answerRequest_ok {w : CounterWorld} (h : CtChatsOk w.chats) (r : Token × Request × List (Key × Option Nat)) :
    CtChatsOk (w.answerRequest r).chats := by
  unfold answerRequest
  split
  · exact h
  · exact h
  · exact update_ok h _ (fun c hc => CtChat.ok_of_index rfl hc)

theorem feed_core_isSome (w : CounterWorld) (x : Input Token) : (w.feed x).core.isSome = w.core.isSome := by
  unfold feed
  split <;> simp_all

theorem feed_chats (w : CounterWorld) (x : Input Token) : (w.feed x).chats = w.chats := by
  unfold feed
  split <;> rfl

theorem event_core (w : CounterWorld) (k : Key) (id : Nat) (kind : PushKind) (delivered : Bool)
    (server : List Nat → List Nat) : (w.event k id kind delivered server).core = w.core := by
  unfold event
  dsimp only
  split <;> rfl

theorem event_ok {w : CounterWorld} (h : CtChatsOk w.chats) (k : Key) (id : Nat) (kind : PushKind) (delivered : Bool)
    (server : List Nat → List Nat) : CtChatsOk (w.event k id kind delivered server).chats := by
  unfold event
  dsimp only
  split <;> exact update_ok h _ (fun c hc => CtChat.ok_of_index rfl hc)

theorem applyPush_ok {c : CtChat} (h : c.Ok) (p : CtPush) : (applyPush c p).Ok := by
  unfold applyPush
  dsimp only
  have h' : (if c.index.isNone || staleFor c p then
      { c with excused := excuseAll c.excused [p.id] } else c).Ok := by
    split
    · exact h
    · exact h
  generalize (if c.index.isNone || staleFor c p then { c with excused := excuseAll c.excused [p.id] } else c) = d at h' ⊢
  generalize (if keptOut c p then PushKind.seen else p.kind) = kind
  have h2 : (match kind with
      | .member => d.withIndex (·.setMember p.id true)
      | .seen => d.withIndex (·.setMember p.id false)
      | .deleted => d.withIndex (·.delete p.id)).Ok := by
    cases kind
    · exact CtChat.withIndex_ok h' (fun i hi => CounterIndex.setMember_inv hi _ _)
    · exact CtChat.withIndex_ok h' (fun i hi => CounterIndex.setMember_inv hi _ _)
    · exact CtChat.withIndex_ok h' (fun i hi => CounterIndex.delete_inv hi _)
  split
  · exact CtChat.withIndex_ok h2 (fun i hi => CounterIndex.setConfirmed_inv (CounterIndex.touch_inv hi) _)
  · exact h2

theorem resetKey_core (w : CounterWorld) (k : Key) : (w.resetKey k).core = w.core := changeChat_core _ _ _

theorem resetKey_ok {w : CounterWorld} (h : CtChatsOk w.chats) (k : Key) : CtChatsOk (w.resetKey k).chats :=
  changeChat_ok h _ (fun d hd => CtChat.writeAnswer_ok hd _ _ _ _ _)

theorem unconfirmKey_core (w : CounterWorld) (k : Key) : (w.unconfirmKey k).core = w.core := changeChat_core _ _ _

theorem unconfirmKey_ok {w : CounterWorld} (h : CtChatsOk w.chats) (k : Key) : CtChatsOk (w.unconfirmKey k).chats :=
  changeChat_ok h _ (fun _ hd => CtChat.withIndex_ok hd (fun _ hi => CounterIndex.setConfirmed_inv hi _))

theorem resetListed_core (w : CounterWorld) (peers : List PeerId) : (w.resetListed peers).core = w.core := by
  unfold resetListed
  apply foldl_core
  intro acc c
  split
  · exact resetKey_core _ _
  · exact unconfirmKey_core _ _

theorem resetListed_ok {w : CounterWorld} (h : CtChatsOk w.chats) (peers : List PeerId) :
    CtChatsOk (w.resetListed peers).chats := by
  unfold resetListed
  refine foldl_ok _ (fun acc c ha => ?_) _ _ h
  split
  · exact resetKey_ok ha _
  · exact unconfirmKey_ok ha _

/-- A launch starts the machine, and its feed of the shown keys changes no key. -/
theorem launched_core (w : CounterWorld) : w.launched.core.isSome = true := by
  unfold launched
  dsimp only
  split
  · rfl
  · rw [feed_core_isSome]; rfl

theorem launched_chats (w : CounterWorld) : w.launched.chats = w.chats := by
  unfold launched
  dsimp only
  split
  · rfl
  · rw [feed_chats]

theorem lose_ok {w : CounterWorld} (h : CtChatsOk w.chats) (i : Nat) (p : CtPush) :
    CtChatsOk (({ w with pushes := w.pushes.eraseIdx i } : CounterWorld).update p.key fun c =>
      { c with excused := excuseAll c.excused [p.id] }).chats :=
  update_ok h _ (fun c hc => CtChat.ok_of_index rfl hc)

/-- A counters move keeps the machine running or stopped. -/
theorem next_core_isSome {w w' : CounterWorld} {c : CtChoice} (h : w.next c = some w') :
    w'.core.isSome = w.core.isSome := by
  cases c <;> simp only [next] at h <;> (repeat (split at h)) <;>
    (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;> (try obtain ⟨_, _, h⟩ := h) <;>
    (try subst h) <;> (try contradiction)
  all_goals first
    | rfl
    | simp only [feed_core_isSome]
    | (rw [performEffect_core])
    | (rw [answerRequest_core])
    | (rw [changeChat_core])
    | (rw [event_core])
    | (rw [writePage_core])
    | (rw [resetKey_core])
    | simp [feed_core_isSome, update]

/-- A local read-all's key: zeroed (or, without stats, a zero), its read-all stored. -/
theorem zeroChat_ok {c : CtChat} (h : c.Ok) :
    ({ c with index := some (match c.index with
                              | some i => i.zeroed
                              | none => CounterIndex.resetFrom 0 0 0 false []),
              readAll := some (match c.index with
                              | some i => i.zeroed
                              | none => CounterIndex.resetFrom 0 0 0 false []).version } : CtChat).Ok := by
  intro i hi
  simp only [Option.some.injEq] at hi
  subst hi
  split
  · rename_i j hj; exact CounterIndex.zeroed_inv (h j hj)
  · exact CounterIndex.resetFrom_inv _ _ _ _ _

/-- A counters move keeps every key's index's invariants. -/
theorem next_ok {w w' : CounterWorld} (h : CtChatsOk w.chats) {c : CtChoice} (hn : w.next c = some w') :
    CtChatsOk w'.chats := by
  cases c <;> simp only [next] at hn <;> (repeat (split at hn)) <;>
    (try simp only [Option.map_eq_some_iff, Option.some.injEq] at hn) <;> (try obtain ⟨_, _, hn⟩ := hn) <;>
    (try subst hn) <;> (try contradiction)
  all_goals first
    | exact h
    | (rw [feed_chats]; exact h)
    | (apply performEffect_ok; exact h)
    | (apply answerRequest_ok; exact h)
    | (apply event_ok; exact h)
    | (apply writePage_ok; exact h)
    | (refine changeChat_ok ?_ _ (fun c hc => applyPush_ok hc _); exact h)
    | (apply changeChat_ok h; intro c hc;
       exact CtChat.ok_of_index_map rfl (fun i hi => CounterIndex.setMember_inv hi _ _) hc)
    | (apply update_ok h; intro c hc; exact CtChat.ok_of_index_map rfl (fun i hi => CounterIndex.touch_inv hi) hc)
    | (apply update_ok h; intro c hc; exact zeroChat_ok hc)
    | exact resetKey_ok h _
    | exact lose_ok h _ _
    | skip

theorem killed_ok {w : CounterWorld} (h : CtChatsOk w.chats) : CtChatsOk w.killed.chats := h

theorem launched_ok {w : CounterWorld} (h : CtChatsOk w.chats) : CtChatsOk w.launched.chats := by
  rw [launched_chats]; exact h

theorem afterMain_ok {w : CounterWorld} (h : CtChatsOk w.chats) (main : World) (c : Choice) :
    CtChatsOk (w.afterMain main c).chats := by
  unfold afterMain
  split
  · exact h
  · split
    · exact launched_ok h
    · exact h
  · split
    · split
      · exact resetListed_ok h _
      · exact h
    · exact h
  · split
    · split
      · exact launched_ok (resetListed_ok h _)
      · exact h
    · exact h
  · exact h

end CounterWorld

/-! ### The combined world -/

/-- A counters step leaves the M3 world as it was. -/
theorem ct_step_main {w w' : UWorld} {c : CtChoice} (h : w.next (.ct c) = some w') : w'.main = w.main := by
  simp only [UWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨ct, _, rfl⟩ := h; rfl

theorem ct_main_reachable {w : UWorld} (h : UReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit chats hn hd hc _ _ =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage chats hn hd hc _ _ =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [UWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | ct c => rw [ct_step_main hc]; exact ih

/-- The counters' invariant: every key's index keeps its invariants, and the machine runs exactly when the app's core
does and the store has a state (M8a). -/
structure UInv (w : UWorld) : Prop where
  chats : CtChatsOk w.ct.chats
  link : w.ct.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)

theorem UInv.step {w w' : UWorld} (ti : UInv w) (inv : Proofs.Inv w.main) (hs : UStep w w') : UInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    refine ⟨CounterWorld.afterMain_ok ti.chats w.main c, ?_⟩
    show (w.ct.afterMain w.main c).core.isSome = (m.core.isSome && m.store.state.isSome)
    by_cases hk : c = .kill
    · subst hk
      simp only [World.next] at hm
      split at hm
      · cases hm; simp [CounterWorld.afterMain, CounterWorld.killed, World.killed]
      · cases hm
    · by_cases hl : c = .launch
      · subst hl
        simp only [World.next] at hm
        split at hm
        · rename_i hnone'
          cases hm
          have hcn : w.ct.core = none := by
            have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone'] at this; simpa using this
          by_cases hst : w.main.store.state.isSome = true
          · simp [CounterWorld.afterMain, CounterWorld.launched_core, launched_core_isSome, Proofs.launched_store, hst]
          · simp [CounterWorld.afterMain, hcn, Proofs.launched_store, hst]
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
            obtain ⟨a, ha⟩ := Option.isSome_iff_exists.mp hx
            simp [CounterWorld.afterMain, ha, CounterWorld.launched_core, hn, hcore', hcm, hwr hn]
          · have hafter : w.ct.afterMain w.main (.commitFirstLaunch i) = w.ct := by
              obtain ⟨a, ha⟩ := Option.isSome_iff_exists.mp hx
              simp [CounterWorld.afterMain, ha, hn]
            rw [hafter, hcore', hskip hn]; exact ti.link
        · have hcore : (w.ct.afterMain w.main c).core = w.ct.core := by
            unfold CounterWorld.afterMain
            split
            · exact absurd rfl hk
            · exact absurd rfl hl
            · split
              · split
                · exact CounterWorld.resetListed_core _ _
                · rfl
              · rfl
            · exact absurd ⟨_, rfl⟩ hfl
            · rfl
          rw [hcore, next_link inv hm hk hl (fun i h => hfl ⟨i, h⟩)]; exact ti.link
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    refine ⟨CounterWorld.next_ok (w' := ct0) ti.chats hct0, ?_⟩
    show ct0.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)
    rw [CounterWorld.next_core_isSome hct0]; exact ti.link

theorem initial_ok {chats : List CtChat} (hc : ∀ c ∈ chats, c.Initial) : CtChatsOk chats := by
  intro c hmem i hi
  rw [(hc c hmem).2.2.1] at hi
  cases hi

theorem uInv_always {w : UWorld} (h : UReachable w) : UInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit chats _ _ _ _ hc =>
    exact { chats := initial_ok hc, link := by simp [World.initial] }
  | fresh shape baseDate limits policy ptsTotalLimit resetPage chats _ _ _ _ hc =>
    exact { chats := initial_ok hc, link := by simp [World.fresh, World.initial] }
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (ct_main_reachable hr)) hs

/-- The counters machine has not started while the store has no state (M8a). -/
theorem ct_silent_before_state {w : UWorld} (h : UReachable w) : w.main.store.state = none → w.ct.core = none := by
  intro hn; have := (uInv_always h).link; rw [hn] at this; simpa using this

/-- Every key's index keeps Postbox's invariants in every reachable world. -/
theorem counters_consistent_always {w : UWorld} (h : UReachable w) :
    ∀ c ∈ w.ct.chats, ∀ i, c.index = some i → i.Inv :=
  (uInv_always h).chats

end Model
