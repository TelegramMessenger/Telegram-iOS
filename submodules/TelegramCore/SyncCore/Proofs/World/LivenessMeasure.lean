import Proofs.World.LivenessExt

/-! The measure of `quiescent_bounded`: the quiescent steps the pending work can still cause. A core's running head
is priced with the one item on its way for it (`LInbox.one`; the extension's `LExt.shape`), its poll phases with the
gap: `64` per pts of the gap to the floor (the app's) or to the store (the extension's), which pays both the core's
own cycles and the other writer's rejections. A head whose commit will find the store moved is stale and carries the
restart's surcharge (`48` the app's, which also covers a reset path; `26` the extension's). A write that leaves the
pts (a top write, differenceEmpty) is a poll's last commit, whose cheap result pays the other writer's flip; the
reset's path carries the extension's rise to the reply pts and its flip (`LRP`: a reset in flight carries its head's
own reply pts). The extension's poll is priced with server pts `0`: its differenceTooLong ends the poll. Every
quiescent step lowers the measure (`measure_step`), which is at most `World.acctBound` (`measure_le_bound`). -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-- The one item on its way for a core. -/
inductive Item where
  | eff (e : Effect Unit)
  | req (r : Request)
  | inp (i : Input Unit)
  | timer
  | rst (P : Nat)
  | rans (P : Nat)
  /-- A first launch's batch whose state the server answered (M8b), its pages to come. -/
  | fst
  | fans
  | none
  deriving Inhabited

def itemOf (effects : List (Effect Unit)) (requests : List (Token × Request)) (inbox : List (Input Unit))
    (timers : List Token) (resets : List (Token × Nat)) (answers : List (Token × Nat × List ResetTop))
    (firsts : List (Token × AccountState)) (firstAnswers : List (Token × AccountState × List ResetTop)) : Item :=
  match effects.find? (·.token?.isSome) with
  | some e => .eff e
  | none =>
    match requests with
    | r :: _ => .req r.2
    | [] =>
      match inbox with
      | i :: _ => .inp i
      | [] =>
        match timers with
        | _ :: _ => .timer
        | [] =>
          match resets with
          | x :: _ => .rst x.2
          | [] =>
            match answers with
            | x :: _ => .rans x.2.1
            | [] =>
              match firsts with
              | _ :: _ => .fst
              | [] =>
                match firstAnswers with
                | _ :: _ => .fans
                | [] => .none

def _root_.Model.World.appItem (w : World) : Item :=
  itemOf w.effects w.requests w.inbox w.timers w.accountResets w.accountResetAnswers w.firstLaunches
    w.firstLaunchAnswers

def _root_.Model.World.extItem (w : World) : Item :=
  itemOf w.extEffects w.extRequests w.extInbox w.extTimers [] [] [] []

/-- The gap the app's work is priced on (to the floor) and the extension's (to the store). -/
def _root_.Model.World.gapF (w : World) : Nat := w.server.pts - w.floor
def _root_.Model.World.gapS (w : World) : Nat := w.server.pts - w.store.pts

def staleOf (store : Option AccountState) (b : AccountState) (S : Nat) : Nat := if some b = store then 0 else S

def ansExtra (spts : Nat) : Answer Unit → Nat
  | .failed _ => 6
  -- a first launch's batch's answer to a difference's request (no world reaches it): retried, as a failure
  | .firstPage _ => 6
  | .differenceTooLong P => 64 * (spts - P)
  | _ => 0

/-- After the reset's write: the poll from `P`. -/
def afterReset (spts P : Nat) : Nat := 66 + 64 * (spts - P)

/-- A reset's path from its wait: the reset, its write with what it pays (the extension's rise to `P` and its
flip), the poll from `P`. -/
def resetPath (spts P : Nat) : Nat := afterReset spts P + 64 * (spts - P) + 26

/-- What a request phase's item adds. -/
def reqItem (spts : Nat) : Item → Nat
  | .eff _ => 3
  | .req _ => 2
  -- a batch's state (M8b) under a difference's request: no world reaches it, priced above its answer
  | .fst => 8
  | .inp (.answered _ a) => 1 + ansExtra spts a
  | _ => 0

/-- What the first launch's batch's item adds (M8b): its send, the request, its state answered (`fst`), the answer
with its pages; a failure pays its retry. -/
def batchItem : Item → Nat
  | .eff _ => 4
  | .req _ => 3
  | .fst => 2
  | .inp (.answered _ (.failed _)) => 8
  | .inp (.answered _ _) => 1
  | _ => 0

/-- What a timer's item adds: its start, the timer, its firing. -/
def timerItem : Item → Nat
  | .eff _ => 3
  | .timer => 2
  | .inp _ => 1
  | _ => 0

/-- What an item that comes back as one input adds: the effect, the input. -/
def backItem : Item → Nat
  | .eff _ => 2
  | .inp _ => 1
  | _ => 0

/-- What a getState path's head adds over a store that already has a state (a branch no reachable world takes, M8a: a
first launch's write is what installs a state). -/
def withState (store : Option AccountState) (n : Nat) : Nat := if store.isSome then n else 0

/-- A poll head's cost: `X` the gap's part, `S` the stale surcharge, `fin` a final commit's result (it pays the other
writer's flip: what is left of `52` past it), `spts` the server's pts. -/
def pollCost (X S fin spts : Nat) (store : Option AccountState) (r : Running Unit) (it : Item) : Nat :=
  match r with
  | .readInputs _ =>
    X + 56 + (match it with
      | .eff _ => 2
      | .inp (.pollInputs _ inp) => 1 + (if inp.stored = store then 0 else S)
      | _ => 0)
  | .request _ (.getDifference b _) _ => X + 52 + staleOf store b S + reqItem spts it
  | .request _ (.firstPage ..) _ => X + 50 + withState store 40 + batchItem it
  | .retry _ (.getDifference b _) _ => X + 55 + staleOf store b S + timerItem it
  | .retry _ (.firstPage ..) _ => X + 54 + withState store 40 + timerItem it
  | .commit _ (.difference isSlice _ _) =>
    match it with
    | .eff (.commit _ p) => X + 52 + (if p.guard.holds store then 0 else 25)
    | .inp (.committed _ (.applied _ _)) => if isSlice then X + 62 else X + fin
    | .inp (.committed _ _) => X + 75
    | _ => X + 50
  | .resetWait _ P => resetPath spts P + 4 + timerItem it
  | .reset _ _ =>
    match it with
    | .eff (.resetAccount _ P) => resetPath spts P + 4
    | .rst P => resetPath spts P + 3
    | .rans P => resetPath spts P + 2
    -- a stray first launch's item (M8a) pays its moves
    | .eff (.firstLaunchCommit _ _ _) => X + 70
    | .fst => X + 69
    | .fans => X + 68
    | _ => X + 67
  -- a first launch's reset (M8a): taken, answered, its result. Its write raises the floor from 0 to getState's pts,
  -- which pays the poll after it; a stray reset item pays its moves (no reset's write meets this head: `LRP`)
  | .firstLaunchCommit _ _ _ _ =>
    match it with
    | .eff (.firstLaunchCommit _ _ _) => X + 48 + withState store 20
    | .fst => X + 47 + withState store 20
    | .fans => X + 46 + withState store 20
    | .inp (.resetDone _ none) => X + 58 + withState store 40
    | .eff (.resetAccount _ P) => resetPath spts P + 4
    | .rst P => resetPath spts P + 3
    | .rans P => resetPath spts P + 2
    | _ => X + 61
  | .endChain _ _ => 15 + backItem it
  | _ => 0

/-- An app entry's cost, `X` the gap's part, `it` the app's item (the running head's). An idle entry carries `6` more
than it costs once started: what pays a barrier's step aside, which waits for an entry to start. -/
def appEntry (X spts : Nat) (store : Option AccountState) (it : Item) (x : Entry Unit) : Nat :=
  match x.op, x.running with
  | .fetchDifference _, none => X + 66
  | .fetchDifference _, some r => pollCost X 48 20 spts store r it
  | .gapWait, none => X + 76
  | .gapWait, some _ => X + 67 + timerItem it
  | .batchUpdates .., none => X + 113
  | .batchUpdates .., some _ => X + 104 + timerItem it
  | .processBatch .., none => X + 106
  | .processBatch .., some _ => X + 98 + backItem it
  | .dispatchEvents _, none => 12
  | .dispatchEvents _, some _ => 1 + backItem it
  | .custom _, none => 10
  | .custom _, some _ => 1 + backItem it
  | .replayPrebuilt _, none => 21
  | .replayPrebuilt _, some _ => 13 + backItem it
  | .stateBarrier .., none => 4
  | .stateBarrier .., some _ => 1 + backItem it

def _root_.Model.World.appCost (w : World) : Nat :=
  match w.core with
  | none => 64 * w.gapF + 72
  | some c => (c.queue.map (appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem)).sum

def _root_.Model.World.extCost (w : World) : Nat :=
  match w.ext with
  | none => 0
  | some c =>
    (c.queue.map fun x => match x.running with
      | none => 64 * w.gapS + 60
      | some r => pollCost (64 * w.gapS) 26 2 0 w.store.state r w.extItem).sum

/-- The effects that come back as nothing (a status, a barrier passed). -/
def quiet (effects : List (Effect Unit)) : Nat := (effects.filter (·.token?.isNone)).length

def _root_.Model.World.measure (w : World) : Nat :=
  w.appCost + w.extCost + (w.pushes.length + w.owedResets) * (64 * w.gapF + 144) + quiet w.effects +
    quiet w.extEffects

/-! ### The one item -/

theorem find_tokenless {l : List (Effect Unit)} (h : ∀ e ∈ l, e.token? = none) :
    l.find? (·.token?.isSome) = none := by
  rw [List.find?_eq_none]; intro e he; simp [h e he]

theorem tokenless_of_filterMap {l : List (Effect Unit)} (h : l.filterMap Effect.item? = []) :
    ∀ e ∈ l, e.token? = none := by
  intro e he
  have := List.filterMap_eq_nil_iff.mp h e he
  cases e <;> simp_all [Effect.item?, Effect.token?]

/-- With nothing on its way, the item is none. -/
theorem itemOf_nil {E : List (Effect Unit)} {R : List (Token × Request)} {I : List (Input Unit)} {T : List Token}
    {S : List (Token × Nat)} {A : List (Token × Nat × List ResetTop)} {F : List (Token × AccountState)}
    {FA : List (Token × AccountState × List ResetTop)} (hE : E.filterMap Effect.item? = []) (hR : R = [])
    (hI : I.filterMap Input.item? = []) (hT : T = []) (hS : S = []) (hA : A = []) (hF : F = []) (hFA : FA = [])
    (hInp : ∀ i ∈ I, i.item?.isSome) : itemOf E R I T S A F FA = .none := by
  have hI' : I = [] := by
    cases I with
    | nil => rfl
    | cons i rest =>
      have := hInp i (List.mem_cons_self ..)
      obtain ⟨x, hx⟩ := Option.isSome_iff_exists.mp this
      simp [List.filterMap_cons, hx] at hI
  simp [itemOf, find_tokenless (tokenless_of_filterMap hE), hR, hI', hT, hS, hA, hF, hFA]

theorem itemOf_eff {E : List (Effect Unit)} {e : Effect Unit} (h : E.find? (·.token?.isSome) = some e)
    (R : List (Token × Request)) (I : List (Input Unit)) (T : List Token) (S : List (Token × Nat))
    (A : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E R I T S A F FA = .eff e := by
  simp [itemOf, h]

theorem itemOf_req {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (r : Token × Request)
    (R : List (Token × Request)) (I : List (Input Unit)) (T : List Token) (S : List (Token × Nat))
    (A : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E (r :: R) I T S A F FA = .req r.2 := by
  simp [itemOf, find_tokenless hE]

theorem itemOf_inp {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (i : Input Unit) (I : List (Input Unit))
    (T : List Token) (S : List (Token × Nat)) (A : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E [] (i :: I) T S A F FA = .inp i := by
  simp [itemOf, find_tokenless hE]

theorem itemOf_timer {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (t : Token) (T : List Token)
    (S : List (Token × Nat)) (A : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E [] [] (t :: T) S A F FA = .timer := by
  simp [itemOf, find_tokenless hE]

theorem itemOf_rst {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (x : Token × Nat) (S : List (Token × Nat))
    (A : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E [] [] [] (x :: S) A F FA = .rst x.2 := by
  simp [itemOf, find_tokenless hE]

theorem itemOf_rans {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (x : Token × Nat × List ResetTop)
    (A : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E [] [] [] [] (x :: A) F FA = .rans x.2.1 := by
  simp [itemOf, find_tokenless hE]

theorem itemOf_fst {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (x : Token × AccountState)
    (F : List (Token × AccountState)) (FA : List (Token × AccountState × List ResetTop)) :
    itemOf E [] [] [] [] [] (x :: F) FA = .fst := by
  simp [itemOf, find_tokenless hE]

theorem itemOf_fans {E : List (Effect Unit)} (hE : ∀ e ∈ E, e.token? = none) (x : Token × AccountState × List ResetTop)
    (FA : List (Token × AccountState × List ResetTop)) : itemOf E [] [] [] [] [] [] (x :: FA) = .fans := by
  simp [itemOf, find_tokenless hE]

theorem item_isSome (e : Effect Unit) : e.item?.isSome = e.token?.isSome := by cases e <;> rfl

/-- The one effect with a token is what `find?` finds. -/
theorem find_single {E : List (Effect Unit)} {e : Effect Unit} (he : e ∈ E) (ht : e.token?.isSome = true)
    (hone : (E.filterMap Effect.item?).length ≤ 1) : E.find? (·.token?.isSome) = some e := by
  induction E with
  | nil => cases he
  | cons x E ih =>
    rcases List.mem_cons.mp he with rfl | he
    · simp [List.find?_cons, ht]
    · have hxn : x.token?.isSome = false := by
        cases hc : x.token?.isSome
        · rfl
        · exfalso
          obtain ⟨k', hk'⟩ := Option.isSome_iff_exists.mp ((item_isSome x).trans hc)
          obtain ⟨k, hk⟩ := Option.isSome_iff_exists.mp ((item_isSome e).trans ht)
          have : 1 ≤ (E.filterMap Effect.item?).length := one_le_length (List.mem_filterMap.mpr ⟨e, he, hk⟩)
          rw [List.filterMap_cons, hk'] at hone; simp only [List.length_cons] at hone; omega
      have hxi : x.item? = none := by
        cases hxi : x.item? with
        | none => rfl
        | some k => have h1 := item_isSome x; rw [hxi, hxn] at h1; simp at h1
      have hone' : (E.filterMap Effect.item?).length ≤ 1 := by rw [List.filterMap_cons, hxi] at hone; exact hone
      rw [List.find?_cons, hxn]; exact ih he hone'

/-! ### The floor -/

/-- The reply pts in flight, as the floor reads them. -/
def _root_.Model.World.replies (w : World) : List Nat :=
  ((w.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts).getD []) ++
    w.effects.filterMap effectReplyPts ++ w.inbox.filterMap inputReplyPts ++ w.accountResets.map (·.2) ++
    w.accountResetAnswers.map (·.2.1) ++ w.firstLaunches.map (·.2.pts) ++ w.firstLaunchAnswers.map (·.2.1.pts)

theorem floor_eq (w : World) : w.floor = w.replies.foldl min w.store.pts := rfl

theorem mem_replies {w : World} {P : Nat} : P ∈ w.replies ↔
    P ∈ (w.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts).getD [] ∨
    P ∈ w.effects.filterMap effectReplyPts ∨ P ∈ w.inbox.filterMap inputReplyPts ∨
    P ∈ w.accountResets.map (·.2) ∨ P ∈ w.accountResetAnswers.map (·.2.1) ∨
    P ∈ w.firstLaunches.map (·.2.pts) ∨ P ∈ w.firstLaunchAnswers.map (·.2.1.pts) := by
  simp only [World.replies, List.mem_append, or_assoc]

theorem foldl_min_le_init (l : List Nat) (a : Nat) : l.foldl min a ≤ a := by
  induction l generalizing a with
  | nil => exact Nat.le_refl _
  | cons x l ih => simp only [List.foldl_cons]; exact Nat.le_trans (ih _) (Nat.min_le_left _ _)

theorem foldl_min_le_mem {l : List Nat} {x : Nat} (h : x ∈ l) (a : Nat) : l.foldl min a ≤ x := by
  induction l generalizing a with
  | nil => cases h
  | cons y l ih =>
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp h with rfl | h
    · exact Nat.le_trans (foldl_min_le_init _ _) (Nat.min_le_right _ _)
    · exact ih h _

theorem foldl_min_cases (l : List Nat) (a : Nat) : l.foldl min a = a ∨ l.foldl min a ∈ l := by
  induction l generalizing a with
  | nil => exact .inl rfl
  | cons x l ih =>
    simp only [List.foldl_cons]
    rcases ih (min a x) with h | h
    · rw [h]
      rcases Nat.le_total a x with hle | hle
      · exact .inl (Nat.min_eq_left hle)
      · exact .inr (by rw [Nat.min_eq_right hle]; exact List.mem_cons_self ..)
    · exact .inr (List.mem_cons_of_mem _ h)

theorem floor_le_store (w : World) : w.floor ≤ w.store.pts := foldl_min_le_init _ _

theorem floor_le_reply {w : World} {P : Nat} (h : P ∈ w.replies) : w.floor ≤ P := foldl_min_le_mem h _

/-- The floor does not drop when the store does not go below it and no reply in flight is below it. -/
theorem floor_mono {w w' : World} (hs : w.floor ≤ w'.store.pts) (hr : ∀ P ∈ w'.replies, w.floor ≤ P) :
    w.floor ≤ w'.floor := by
  rw [floor_eq w']
  rcases foldl_min_cases w'.replies w'.store.pts with h | h
  · rw [h]; exact hs
  · exact hr _ h

/-! ### Where the app's one item is -/

theorem items_len (w : World) : w.items.length = (w.effects.filterMap Effect.item?).length + w.requests.length +
    (w.inbox.filterMap Input.item?).length + w.timers.length + w.accountResets.length +
    w.accountResetAnswers.length + w.firstLaunches.length + w.firstLaunchAnswers.length := by
  simp only [World.items, List.length_append, List.length_map]

theorem inbox_nil_of_items {w : World} (inv : Inv w) (h : (w.inbox.filterMap Input.item?).length = 0) :
    w.inbox = [] := by
  cases hi : w.inbox with
  | nil => rfl
  | cons i rest =>
    exfalso
    have hm : i ∈ w.inbox := by rw [hi]; exact List.mem_cons_self ..
    obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (inv.app.tokens i hm)
    obtain ⟨k, hk⟩ := item_of_token ht
    have := one_le_length (List.mem_filterMap.mpr ⟨i, hm, hk⟩); omega

theorem length_filterMap_all {α β : Type} {f : α → Option β} {l : List α} (h : ∀ x ∈ l, (f x).isSome = true) :
    (l.filterMap f).length = l.length := by
  induction l with
  | nil => rfl
  | cons x l ih =>
    obtain ⟨y, hy⟩ := Option.isSome_iff_exists.mp (h x (List.mem_cons_self ..))
    simp only [List.filterMap_cons, hy, List.length_cons]
    rw [ih (fun z hz => h z (List.mem_cons_of_mem _ hz))]

theorem inbox_items_len {w : World} (inv : Inv w) : (w.inbox.filterMap Input.item?).length = w.inbox.length :=
  length_filterMap_all fun j hj => by
    obtain ⟨t', ht'⟩ := Option.isSome_iff_exists.mp (inv.app.tokens j hj)
    obtain ⟨k', hk'⟩ := item_of_token ht'; rw [hk']; rfl

theorem len_one {α : Type} {l : List α} {x : α} (hx : x ∈ l) (h : l.length ≤ 1) : l = [x] := by
  rcases l with _ | ⟨a, _ | ⟨b, l⟩⟩
  · cases hx
  · simp at hx; rw [hx]
  · simp at h

theorem tokenless_of_len {l : List (Effect Unit)} (h : (l.filterMap Effect.item?).length = 0) :
    ∀ e ∈ l, e.token? = none := tokenless_of_filterMap (List.eq_nil_of_length_eq_zero h)

theorem appItem_eff {w : World} (B : LInbox w) {e : Effect Unit} (he : e ∈ w.effects) (ht : e.token?.isSome = true) :
    w.appItem = .eff e := by
  have h1 := B.one; rw [items_len] at h1
  exact itemOf_eff (find_single he ht (by omega)) _ _ _ _ _ _ _

theorem appItem_req {w : World} (inv : Inv w) (B : LInbox w) {x : Token × Request} (hx : x ∈ w.requests) :
    w.appItem = .req x.2 ∧ w.requests = [x] := by
  have h1 := B.one; rw [items_len] at h1
  have hr := one_le_length hx
  have hreq := len_one hx (by omega)
  have hE := tokenless_of_len (l := w.effects) (by omega)
  refine ⟨?_, hreq⟩
  unfold World.appItem; rw [hreq]; exact itemOf_req hE x [] _ _ _ _ _ _

theorem appItem_inp {w : World} (inv : Inv w) (B : LInbox w) {i : Input Unit} (hi : i ∈ w.inbox) :
    w.appItem = .inp i ∧ w.inbox = [i] ∧ w.requests = [] := by
  have h1 := B.one; rw [items_len] at h1
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (inv.app.tokens i hi)
  obtain ⟨k, hk⟩ := item_of_token ht
  have hm := one_le_length (List.mem_filterMap.mpr ⟨i, hi, hk⟩)
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hR : w.requests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.inbox = [i] := by
    apply len_one hi
    have := inbox_items_len inv
    omega
  refine ⟨?_, hI, hR⟩
  unfold World.appItem; rw [hR, hI]; exact itemOf_inp hE i [] _ _ _ _ _

/-! ### A queue's cost -/

/-- The app queue's cost with `it` its head's item. -/
def qcost (X spts : Nat) (store : Option AccountState) (it : Item) (q : List (Entry Unit)) : Nat :=
  (q.map (appEntry X spts store it)).sum

/-- An idle entry's cost: by its op and the gap alone. -/
def idleCost (X : Nat) (x : Entry Unit) : Nat := appEntry X 0 none .none ⟨x.op, none⟩

theorem appEntry_idle {X spts : Nat} {store : Option AccountState} {it : Item} {x : Entry Unit} (h : x.running = none) :
    appEntry X spts store it x = idleCost X x := by
  obtain ⟨op, r⟩ := x; simp only at h; subst h; cases op <;> rfl

theorem qcost_idle {X spts : Nat} {store : Option AccountState} {it : Item} {q : List (Entry Unit)} (h : Idle q) :
    qcost X spts store it q = (q.map (idleCost X)).sum := by
  unfold qcost; congr 1; apply List.map_congr_left; intro x hx; exact appEntry_idle (h x hx)

theorem qcost_cons (X spts : Nat) (store : Option AccountState) (it : Item) (x : Entry Unit) (q : List (Entry Unit)) :
    qcost X spts store it (x :: q) = appEntry X spts store it x + qcost X spts store it q := by
  simp [qcost]

theorem qcost_append (X spts : Nat) (store : Option AccountState) (it : Item) (a b : List (Entry Unit)) :
    qcost X spts store it (a ++ b) = qcost X spts store it a + qcost X spts store it b := by
  simp [qcost]

/-- The item of a step's effects (what the head waits for once they are out). -/
def itemOfE (E : List (Effect Unit)) : Item := itemOf E [] [] [] [] [] [] []

theorem idleCost_le (X : Nat) (x : Entry Unit) : idleCost X x ≤ X + 113 := by
  obtain ⟨op, r⟩ := x; cases op <;> simp [idleCost, appEntry] <;> omega

theorem quiet_announce (c : State Unit) : quiet (announce c).toList ≤ 1 := by
  unfold announce quiet; split <;> simp [Effect.token?]

theorem itemOfE_announce (c : State Unit) (e : Effect Unit) (he : e.token?.isSome = true) :
    itemOfE ((announce c).toList ++ [e]) = .eff e := by
  have hs : ∀ st : SyncStatus, (Effect.status st : Effect Unit).token? = none := fun _ => rfl
  unfold itemOfE itemOf announce
  by_cases h : (c.status == .idle) = true <;> simp only [h, ite_true, ite_false, Bool.false_eq_true] <;>
    simp [List.find?_cons, hs, he]

theorem quiet_append (a b : List (Effect Unit)) : quiet (a ++ b) = quiet a + quiet b := by
  simp [quiet, List.filter_append]

theorem quiet_tok {e : Effect Unit} (h : e.token?.isSome = true) : quiet [e] = 0 := by
  have : e.token?.isNone = false := by cases h' : e.token? <;> simp_all
  simp [quiet, List.filter_cons, this]

theorem quiet_nil : quiet [] = 0 := rfl

theorem itemOfE_single (e : Effect Unit) (he : e.token?.isSome = true) : itemOfE [e] = .eff e := by
  simp [itemOfE, itemOf, List.find?_cons, he]

/-- Starting a plain head never raises the queue's cost: its idle cost becomes its running cost with the item it
sends, and the status it may announce. -/
theorem startPlain_cost {s : State Unit} (X spts : Nat) (store : Option AccountState) (hidle : Idle s.queue)
    (hpoll : s.stored = none → ∀ x rest, s.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev) :
    qcost X spts store (itemOfE s.startPlain.effects.toList) s.startPlain.state.queue +
      quiet s.startPlain.effects.toList + (match s.queue with
        | x :: _ => if x.isBarrier then 0 else 6
        | [] => 0) ≤ qcost X spts store .none s.queue := by
  cases hq : s.queue with
  | nil => unfold State.startPlain; rw [hq]; simp [qcost, quiet, Stepped.none, hq]
  | cons x rest =>
    have hx : x.running = none := hidle x (by rw [hq]; exact List.mem_cons_self ..)
    have hrest : Idle rest := fun y hy => hidle y (by rw [hq]; exact List.mem_cons_of_mem _ hy)
    obtain ⟨op, r⟩ := x; simp only at hx; subst hx
    simp only [Entry.isBarrier]
    have tail : ∀ it it', qcost X spts store it rest = qcost X spts store it' rest := by
      intro it it'; rw [qcost_idle hrest, qcost_idle hrest]
    cases op with
    | fetchDifference ev =>
      rw [startPlain_fetch hq]
      simp only [qcost_cons, Array.toList_append]
      rw [itemOfE_announce _ _ rfl, tail _ .none, quiet_append, quiet_tok rfl]
      have := quiet_announce s
      simp only [appEntry, pollCost, Bool.false_eq_true, ite_false]
      omega
    | batchUpdates gs src =>
      rw [startPlain_batchUpdates hq]
      simp only [qcost_cons]; rw [itemOfE_single _ rfl, tail _ .none]
      rw [quiet_tok rfl]; simp [appEntry, timerItem]; omega
    | gapWait =>
      rw [startPlain_gapWait hq]
      simp only [qcost_cons]; rw [itemOfE_single _ rfl, tail _ .none]
      rw [quiet_tok rfl]; simp [appEntry, timerItem]; omega
    | processBatch gs src =>
      obtain ⟨b, hb⟩ : ∃ b, s.stored = some b := by
        cases hs : s.stored with
        | some b => exact ⟨b, rfl⟩
        | none => obtain ⟨ev, h⟩ := hpoll hs _ _ hq; cases h
      rw [startPlain_processBatch hq hb]
      simp only [qcost_cons]; rw [itemOfE_single _ rfl, tail _ .none]
      rw [quiet_tok rfl]; simp [appEntry, backItem]; omega
    | dispatchEvents ev =>
      rw [startPlain_dispatch hq]
      simp only [qcost_cons]; rw [itemOfE_single _ rfl, tail _ .none]
      rw [quiet_tok rfl]; simp [appEntry, backItem]; omega
    | custom id =>
      rw [startPlain_custom hq]
      simp only [qcost_cons]; rw [itemOfE_single _ rfl, tail _ .none]
      rw [quiet_tok rfl]; simp [appEntry, backItem]; omega
    | replayPrebuilt f =>
      rw [startPlain_prebuilt hq]
      simp only [qcost_cons]; rw [itemOfE_single _ rfl, tail _ .none]
      rw [quiet_tok rfl]; simp [appEntry, backItem]; omega
    | stateBarrier subs inc =>
      have : s.startPlain = Stepped.none s := by unfold State.startPlain; rw [hq]
      rw [this]
      simp only [Stepped.none, Array.toList_empty, quiet_nil, Nat.add_zero, ite_true]
      have hidle' : Idle (⟨.stateBarrier subs inc, none⟩ :: rest) := hq ▸ hidle
      rw [hq, qcost_idle hidle', qcost_idle hidle']
      try exact Nat.le_refl _

/-- What starting the head saves: `6` for a plain head (or the one after a barrier stepping aside), `1` for a
barrier alone. -/
def startGain : List (Entry Unit) → Nat
  | [] => 0
  | [x] => if x.isBarrier then 1 else 6
  | _ :: _ :: _ => 6

/-- Starting the head never raises the queue's cost, and lowers it by `startGain` (a barrier alone probes, one with
entries behind steps aside and the next starts). -/
theorem start_cost {s : State Unit} (X spts : Nat) (store : Option AccountState) (hidle : Idle s.queue)
    (hbar : (s.queue.filter Entry.isBarrier).length ≤ 1)
    (hpoll : s.stored = none → ∀ x rest, s.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev) :
    qcost X spts store (itemOfE s.start.effects.toList) s.start.state.queue + quiet s.start.effects.toList +
      startGain s.queue ≤ qcost X spts store .none s.queue := by
  cases hq : s.queue with
  | nil => rw [start_nil hq]; simp [qcost, quiet, Stepped.none, hq, startGain]
  | cons x rest =>
    have hx : x.running = none := hidle x (by rw [hq]; exact List.mem_cons_self ..)
    by_cases hb : x.isBarrier = true
    · obtain ⟨op, r⟩ := x; simp only at hx; subst hx
      obtain ⟨subs, inc, rfl⟩ : ∃ subs inc, op = .stateBarrier subs inc := by
        cases op <;> simp [Entry.isBarrier] at hb ⊢
      cases rest with
      | nil =>
        rw [start_barrier_alone hq]
        simp only [qcost_cons, qcost, List.map_nil, List.sum_nil, Array.toList, startGain, Entry.isBarrier, ite_true]
        rw [itemOfE_single _ rfl, quiet_tok rfl]; simp [appEntry, backItem]
      | cons y rest' =>
        rw [start_barrier_rest hq]
        have hidle' : Idle (y :: rest' ++ [⟨.stateBarrier subs inc, none⟩]) := by
          intro z hz
          rcases List.mem_append.mp hz with hz | hz
          · exact hidle z (by rw [hq]; exact List.mem_cons_of_mem _ hz)
          · simp at hz; rw [hz]
        have hyb : y.isBarrier = false := by
          rw [hq] at hbar
          cases hyb : y.isBarrier
          · rfl
          · exfalso
            rw [List.filter_cons_of_pos (by rfl), List.filter_cons_of_pos hyb] at hbar
            simp only [List.length_cons] at hbar; omega
        generalize hs' : ({ s with queue := y :: rest' ++ [⟨.stateBarrier subs inc, none⟩] } : State Unit) = s'
        have hs'q : s'.queue = y :: (rest' ++ [⟨.stateBarrier subs inc, none⟩]) := by rw [← hs']; rfl
        have h := startPlain_cost (s := s') X spts store (by rw [hs'q]; simpa using hidle') (fun hn x' r' h' => by
            have hn' : s.stored = none := by rw [← hs'] at hn; exact hn
            obtain ⟨ev, hev⟩ := hpoll hn' _ _ hq; cases hev)
        rw [hs'q] at h; simp only [hyb, Bool.false_eq_true, ite_false] at h
        have hidleS : Idle (⟨.stateBarrier subs inc, none⟩ :: y :: rest') := hq ▸ hidle
        have heq : qcost X spts store .none (y :: (rest' ++ [⟨.stateBarrier subs inc, none⟩])) =
            qcost X spts store .none (⟨.stateBarrier subs inc, none⟩ :: y :: rest') := by
          rw [qcost_idle (by simpa using hidle'), qcost_idle hidleS]
          simp only [List.map_cons, List.map_append, List.map_nil, List.sum_cons, List.sum_append, List.sum_nil]
          omega
        simp only [startGain]
        omega
    · have hnb : x.isBarrier = false := by simpa using hb
      rw [start_plain hq (.inl hnb)]
      have h : qcost X spts store (itemOfE s.startPlain.effects.toList) s.startPlain.state.queue +
          quiet s.startPlain.effects.toList + 6 ≤ qcost X spts store .none (x :: rest) := by
        have := startPlain_cost (s := s) X spts store hidle hpoll
        rw [hq] at this; simpa [hnb] using this
      have hg : startGain (x :: rest) ≤ 6 := by
        cases rest with
        | nil => simp [startGain, hnb]
        | cons => simp [startGain]
      omega

/-! ### The gap's part only rises with the gap -/

theorem pollCost_mono {X X' : Nat} (h : X ≤ X') (S fin spts : Nat) (store : Option AccountState) (r : Running Unit)
    (it : Item) : pollCost X S fin spts store r it ≤ pollCost X' S fin spts store r it := by
  unfold pollCost
  split <;> (try split) <;> (try split) <;> (try split) <;> omega

theorem appEntry_mono {X X' : Nat} (h : X ≤ X') (spts : Nat) (store : Option AccountState) (it : Item) (x : Entry Unit) :
    appEntry X spts store it x ≤ appEntry X' spts store it x := by
  obtain ⟨op, r⟩ := x
  cases op <;> cases r <;> simp only [appEntry] <;> try omega
  rename_i ev ρ
  have := pollCost_mono h 48 20 spts store ρ it; omega

theorem qcost_mono {X X' : Nat} (h : X ≤ X') (spts : Nat) (store : Option AccountState) (it : Item)
    (q : List (Entry Unit)) : qcost X spts store it q ≤ qcost X' spts store it q := by
  induction q with
  | nil => exact Nat.le_refl _
  | cons x q ih => rw [qcost_cons, qcost_cons]; have := appEntry_mono h spts store it x; omega

theorem appCost_some {w : World} {c : State Unit} (h : w.core = some c) :
    w.appCost = qcost (64 * w.gapF) w.server.pts w.store.state w.appItem c.queue := by
  simp [World.appCost, h, qcost]

/-! ### A step through the app's core -/

theorem quiet_fed (w : World) (E : List (Effect Unit)) : quiet (w.effects ++ E) = quiet w.effects + quiet E :=
  quiet_append _ _

theorem gapF_le {w W : World} (hs : W.server.pts = w.server.pts) (hf : w.floor ≤ W.floor) : W.gapF ≤ w.gapF := by
  unfold World.gapF; omega

/-- The app's core takes an input: what changes is the app's queue and item, its effects, the pushes; the floor
does not drop. -/
theorem measure_core_step {w : World} {c : State Unit} (hcore : w.core = some c) (i : Input Unit)
    (I' : List (Input Unit)) (P' : List (Array (UpdateGroup Unit))) (o n : Nat) (it : Item)
    (hitem : (fedWorld w I' P' o n (c.step i)).appItem = it)
    (hfloor : w.floor ≤ (fedWorld w I' P' o n (c.step i)).floor)
    (hcost : qcost (64 * w.gapF) w.server.pts w.store.state it (c.step i).state.queue +
      quiet (c.step i).effects.toList + (P'.length + o) * (64 * w.gapF + 144) <
      w.appCost + (w.pushes.length + w.owedResets) * (64 * w.gapF + 144)) :
    (fedWorld w I' P' o n (c.step i)).measure < w.measure := by
  have hg : (fedWorld w I' P' o n (c.step i)).gapF ≤ w.gapF := gapF_le rfl hfloor
  have happ : (fedWorld w I' P' o n (c.step i)).appCost ≤
      qcost (64 * w.gapF) w.server.pts w.store.state it (c.step i).state.queue := by
    rw [appCost_some (c := (c.step i).state) rfl, hitem]
    exact qcost_mono (Nat.mul_le_mul_left _ hg) _ _ _ _
  have hext : (fedWorld w I' P' o n (c.step i)).extCost = w.extCost := rfl
  have hpush : (P'.length + o) * (64 * (fedWorld w I' P' o n (c.step i)).gapF + 144) ≤
      (P'.length + o) * (64 * w.gapF + 144) := Nat.mul_le_mul_left _ (by omega)
  unfold World.measure
  simp only [hext]
  show _ + _ + (P'.length + o) * _ + quiet (w.effects ++ (c.step i).effects.toList) + quiet w.extEffects < _
  rw [quiet_fed]
  omega

/-! ### A delivered input -/

/-- The reply pts a queue's running entries hold. -/
def queueReplies (q : List (Entry Unit)) : List Nat := q.filterMap fun e => e.running.bind runningReplyPts

theorem appItem_fed {w : World} (inv : Inv w) {I' : List (Input Unit)} (hsub : ∀ x ∈ I', x ∈ w.inbox)
    (hnil : ({ w with inbox := I' } : World).items = []) (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (st : Stepped Unit) : (fedWorld w I' P' o n st).appItem = itemOfE st.effects.toList := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := items_nil_parts hnil
  have hI : I' = [] := by
    cases hI : I' with
    | nil => rfl
    | cons i rest =>
      exfalso
      have hm : i ∈ w.inbox := hsub i (by rw [hI]; exact List.mem_cons_self ..)
      obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (inv.app.tokens i hm)
      obtain ⟨k, hk⟩ := item_of_token ht
      have h3' : I'.filterMap Input.item? = [] := h3
      rw [hI, List.filterMap_cons, hk] at h3'; cases h3'
  have hE : w.effects.find? (·.token?.isSome) = none := find_tokenless (tokenless_of_filterMap h1)
  have h2' : w.requests = [] := h2
  have h4' : w.timers = [] := h4
  have h5' : w.accountResets = [] := by simpa using h5
  have h6' : w.accountResetAnswers = [] := by simpa using h6
  have h7' : w.firstLaunches = [] := by simpa using h7
  have h8' : w.firstLaunchAnswers = [] := by simpa using h8
  simp only [World.appItem, fedWorld, itemOfE, itemOf, List.find?_append, hE, Option.none_or, h2', hI, h4', h5', h6',
    h7', h8']

theorem replies_fed {w : World} {I' : List (Input Unit)} (hsub : ∀ x ∈ I', x ∈ w.inbox)
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat) {st : Stepped Unit}
    (hP : ∀ P ∈ queueReplies st.state.queue ++ st.effects.toList.filterMap effectReplyPts, w.floor ≤ P) :
    ∀ P ∈ (fedWorld w I' P' o n st).replies, w.floor ≤ P := by
  intro P hP'
  rcases mem_replies.mp hP' with h | h | h | h | h | h | h
  · simp only [fedWorld, Option.map_some, Option.getD_some] at h
    exact hP P (List.mem_append_left _ h)
  · simp only [fedWorld, List.filterMap_append, List.mem_append] at h
    rcases h with h | h
    · exact floor_le_reply (mem_replies.mpr (.inr (.inl h)))
    · exact hP P (List.mem_append_right _ h)
  · obtain ⟨i, hi, hiP⟩ := List.mem_filterMap.mp h
    exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨i, hsub i hi, hiP⟩)))))
  · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inl h)))))
  · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h))))))
  · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl h)))))))
  · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr h)))))))

theorem floor_fed {w : World} {I' : List (Input Unit)} (hsub : ∀ x ∈ I', x ∈ w.inbox)
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat) {st : Stepped Unit}
    (hP : ∀ P ∈ queueReplies st.state.queue ++ st.effects.toList.filterMap effectReplyPts, w.floor ≤ P) :
    w.floor ≤ (fedWorld w I' P' o n st).floor :=
  floor_mono (floor_le_store w) (replies_fed hsub P' o n hP)

/-- A queue whose only running entry is not a reset's holds no reply pts. -/
theorem queueReplies_nil {s : State Unit} (hwf : WF s)
    (h : ∀ t P, s.running? ≠ some (.resetWait t P) ∧ s.running? ≠ some (.reset t P) ∧
      ∀ b st f, s.running? ≠ some (.firstLaunchCommit t b st f)) : queueReplies s.queue = [] := by
  cases hq : s.queue with
  | nil => rfl
  | cons x rest =>
    have hidle : Idle rest := by unfold WF QueueWF at hwf; rw [hq] at hwf; exact hwf
    have hr : x.running = s.running? := by unfold State.running?; rw [hq]; rfl
    simp only [queueReplies, List.filterMap_cons]
    have hx : x.running.bind runningReplyPts = none := by
      cases hxr : x.running with
      | none => rfl
      | some ρ =>
        rw [hxr] at hr
        cases ρ with
        | resetWait t P => exact absurd hr.symm (h t P).1
        | reset t P => exact absurd hr.symm (h t P).2.1
        | firstLaunchCommit t b st f => exact absurd hr.symm ((h t 0).2.2 b st f)
        | _ => rfl
    rw [hx]
    simp only
    rw [List.filterMap_eq_nil_iff]; intro y hy; rw [hidle y hy]; rfl

theorem effectReplies_nil {E : List (Effect Unit)} (h : ∀ t P, Effect.resetAccount t P ∉ E)
    (hf : ∀ t b st, Effect.firstLaunchCommit t b st ∉ E) : E.filterMap effectReplyPts = [] := by
  rw [List.filterMap_eq_nil_iff]; intro e he
  cases e with
  | resetAccount t P => exact absurd he (h t P)
  | firstLaunchCommit t b st => exact absurd he (hf t b st)
  | _ => rfl

/-- The app's core takes the input on its way: the queue's cost (its new head priced with the step's own effect)
and the new effects' quiet part are below the queue's cost with the input as its item. -/
theorem measure_deliver {w : World} (L : LInv w) (B : LInbox w) {c : State Unit} (hcore : w.core = some c) {k : Nat}
    {inp : Input Unit} (hk : w.inbox[k]? = some inp)
    (hP : ∀ P ∈ queueReplies (c.step inp).state.queue ++ (c.step inp).effects.toList.filterMap effectReplyPts,
      w.floor ≤ P)
    (hcost : qcost (64 * w.gapF) w.server.pts w.store.state (itemOfE (c.step inp).effects.toList)
      (c.step inp).state.queue + quiet (c.step inp).effects.toList <
      qcost (64 * w.gapF) w.server.pts w.store.state (.inp inp) c.queue) :
    ({ w with inbox := w.inbox.eraseIdx k }.feed inp).measure < w.measure := by
  have hmem : inp ∈ w.inbox := List.mem_of_getElem? hk
  have hfeed : ({ w with inbox := w.inbox.eraseIdx k }.feed inp) =
      fedWorld w (w.inbox.eraseIdx k) w.pushes w.owedResets w.nextLegacyId (c.step inp) := by
    simp only [World.feed, hcore, fedWorld]
  rw [hfeed]
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens inp hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hnil : ({ w with inbox := w.inbox.eraseIdx k } : World).items = [] := by
    have := itemsLen_deliver hk hitem; have := B.one
    exact List.eq_nil_of_length_eq_zero (by omega)
  have hsub : ∀ x ∈ w.inbox.eraseIdx k, x ∈ w.inbox := fun x hx => mem_eraseIdx hx
  refine measure_core_step hcore inp _ _ _ _ _ (appItem_fed L.inv hsub hnil _ _ _ _) (floor_fed hsub _ _ _ hP) ?_
  rw [appCost_some hcore, (appItem_inp L.inv B hmem).1]
  omega

/-- No reset, running or sent (nor a first launch's, M8a). -/
def NoResetHead (s : Stepped Unit) : Prop :=
  (∀ t P, s.state.running? ≠ some (.resetWait t P) ∧ s.state.running? ≠ some (.reset t P) ∧
    ∀ b st f, s.state.running? ≠ some (.firstLaunchCommit t b st f)) ∧
    (∀ t P, Effect.resetAccount t P ∉ s.effects.toList) ∧ ∀ t b st, Effect.firstLaunchCommit t b st ∉ s.effects.toList

theorem noResetHead_effect {s : State Unit} {x : Entry Unit} {rest : List (Entry Unit)} (hq : s.queue = x :: rest)
    {r : Running Unit} (hr : ∀ t P, r ≠ .resetWait t P ∧ r ≠ .reset t P ∧ ∀ b st f, r ≠ .firstLaunchCommit t b st f)
    {e : Effect Unit} (he : ∀ t P, e ≠ .resetAccount t P) (hf : ∀ t b st, e ≠ .firstLaunchCommit t b st) :
    NoResetHead (s.effectForHead r e) := by
  have hrun : (s.effectForHead r e).state.running? = some r := by
    simp [State.effectForHead, State.runHead, State.bump, State.running?, hq]
  refine ⟨fun t P => ?_, fun t P h => ?_, fun t b st h => ?_⟩
  · rw [hrun]
    exact ⟨fun h => (hr t P).1 (Option.some.inj h), fun h => (hr t P).2.1 (Option.some.inj h),
      fun b st f h => (hr t P).2.2 b st f (Option.some.inj h)⟩
  · simp [State.effectForHead] at h; exact he t P h.symm
  · simp [State.effectForHead] at h; exact hf t b st h.symm

theorem noResetHead_none (s : State Unit) (h : ∀ t P, s.running? ≠ some (.resetWait t P) ∧
    s.running? ≠ some (.reset t P) ∧ ∀ b st f, s.running? ≠ some (.firstLaunchCommit t b st f)) :
    NoResetHead (Stepped.none s) :=
  ⟨h, fun t P hm => by simp [Stepped.none] at hm, fun t b st hm => by simp [Stepped.none] at hm⟩

theorem startPlain_noReset {s : State Unit} (hidle : Idle s.queue)
    (hpoll : s.stored = none → ∀ x rest, s.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev) :
    NoResetHead s.startPlain := by
  cases hq : s.queue with
  | nil =>
    unfold State.startPlain; rw [hq]
    exact noResetHead_none s (fun t P => by unfold State.running?; rw [hq]; simp)
  | cons x rest =>
    have hx : x.running = none := hidle x (by rw [hq]; exact List.mem_cons_self ..)
    obtain ⟨op, r⟩ := x; simp only at hx; subst hx
    cases op with
    | fetchDifference ev =>
      rw [startPlain_fetch hq]
      refine ⟨fun t P => by simp [State.running?], fun t P h => ?_, fun t b st h => ?_⟩
      · simp only [Array.toList_append, List.mem_append] at h
        rcases h with h | h
        · unfold announce at h; split at h <;> simp at h
        · simp at h
      · simp only [Array.toList_append, List.mem_append] at h
        rcases h with h | h
        · unfold announce at h; split at h <;> simp at h
        · simp at h
    | batchUpdates gs src => rw [startPlain_batchUpdates hq]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
    | gapWait => rw [startPlain_gapWait hq]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
    | processBatch gs src =>
      obtain ⟨b, hb⟩ : ∃ b, s.stored = some b := by
        cases hs : s.stored with
        | some b => exact ⟨b, rfl⟩
        | none => obtain ⟨ev, h⟩ := hpoll hs _ _ hq; cases h
      rw [startPlain_processBatch hq hb]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
    | dispatchEvents ev => rw [startPlain_dispatch hq]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
    | custom id => rw [startPlain_custom hq]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
    | replayPrebuilt f => rw [startPlain_prebuilt hq]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
    | stateBarrier subs inc =>
      have : s.startPlain = Stepped.none s := by unfold State.startPlain; rw [hq]
      rw [this]; exact noResetHead_none s (fun t P => by unfold State.running?; rw [hq]; simp)

theorem start_noReset {s : State Unit} (hidle : Idle s.queue)
    (hpoll : s.stored = none → ∀ x rest, s.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev) :
    NoResetHead s.start := by
  cases hq : s.queue with
  | nil => rw [start_nil hq]; exact noResetHead_none s (fun t P => by unfold State.running?; rw [hq]; simp)
  | cons x rest =>
    have hx : x.running = none := hidle x (by rw [hq]; exact List.mem_cons_self ..)
    by_cases hb : x.isBarrier = true
    · obtain ⟨op, r⟩ := x; simp only at hx; subst hx
      obtain ⟨subs, inc, rfl⟩ : ∃ subs inc, op = .stateBarrier subs inc := by
        cases op <;> simp [Entry.isBarrier] at hb ⊢
      cases rest with
      | nil =>
        rw [start_barrier_alone hq]; exact ⟨fun t P => by simp [State.running?], by simp, by simp⟩
      | cons y rest' =>
        rw [start_barrier_rest hq]
        refine startPlain_noReset ?_ (fun hn x' r' h' => ?_)
        · intro z hz
          rcases List.mem_append.mp hz with hz | hz
          · exact hidle z (by rw [hq]; exact List.mem_cons_of_mem _ hz)
          · simp only [List.mem_singleton] at hz; rw [hz]
        · have hn' : s.stored = none := hn
          obtain ⟨ev, hev⟩ := hpoll hn' _ _ hq; cases hev
    · rw [start_plain hq (.inl (by simpa using hb))]
      exact startPlain_noReset hidle hpoll

/-- After a step that starts no reset, the new queue and effects hold no reply pts. -/
theorem replies_noReset {s : Stepped Unit} (hwf : WF s.state) (h : NoResetHead s) :
    queueReplies s.state.queue ++ s.effects.toList.filterMap effectReplyPts = [] := by
  rw [queueReplies_nil hwf h.1, effectReplies_nil h.2.1 h.2.2]; rfl

/-! ### The first launch's batch is answered with its state or a failure -/

/-- While the app's head waits on the first launch's batch, an answer to it in the inbox is the batch's (its state) or
a failure (M8b). -/
def LGS (w : World) : Prop :=
  ∀ c, w.core = some c → ∀ t a f rl al, Input.answered t a ∈ w.inbox →
    c.running? = some (.request t (.firstPage rl al) f) → (∃ st, a = .firstPage st) ∨ ∃ e, a = .failed e

theorem answerOf_getState {w : World} {s' : Server} {a : Answer Unit} {rl al : Nat}
    (h : w.answerOf (.firstPage rl al) = some (s', a)) : ∃ st, a = .firstPage st := by
  unfold World.answerOf at h
  simp [Request.wire, Server.answer, WireAnswer.toAnswer] at h
  exact ⟨_, h.2.symm⟩

theorem lgs_inbox {w W : World} (G : LGS w) (hc : W.core = w.core)
    (hi : ∀ t a, Input.answered t a ∈ W.inbox → Input.answered t a ∈ w.inbox) : LGS W :=
  fun c h t a f rl al ha hr => G c (hc ▸ h) t a f rl al (hi t a ha) hr

/-- No answer in the inbox: nothing to say. -/
theorem lgs_noAnswer {W : World} (h : ∀ t a, Input.answered t a ∉ W.inbox) : LGS W :=
  fun _ _ t a _ _ _ ha _ => absurd ha (h t a)

theorem lgs_reply {w : World} (inv : Inv w) (G : LGS w) {i : Nat} {t : Token} {r : Request}
    (hr : w.requests[i]? = some (t, r)) {s' : Server} {a : Answer Unit}
    (ha : ∀ rl al, r = .firstPage rl al → (∃ st, a = .firstPage st) ∨ ∃ e, a = .failed e) :
    LGS ({ w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [Input.answered t a] } : World) := by
  intro c h t' a' f rl al hm hrun
  rcases mem_append_one hm with hm | hm
  · exact G c h t' a' f rl al hm hrun
  · simp only [Input.answered.injEq] at hm; obtain ⟨rfl, rfl⟩ := hm
    have hreq := (inv.app.inv c h).requests _ r (List.mem_of_getElem? hr) (.firstPage rl al) f hrun
    exact ha _ _ hreq

/-- A feed whose input the running head does not wait for keeps the head; with nothing running, no answer waits. -/
theorem lgs_feedOther {w : World} (L : LInv w) (G : LGS w) {c : State Unit} (hcore : w.core = some c)
    (i : Input Unit) (hna : ∀ ρ, ¬ Addressed ρ i) (P' : List (Array (UpdateGroup Unit))) (o n : Nat) :
    LGS ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
  have hfeed : ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) =
      fedWorld w w.inbox P' o n (c.step i) := by simp only [World.feed, hcore, fedWorld]
  rw [hfeed]
  cases hr : c.running? with
  | none =>
    have hnil := items_nil_of_idle (L.core c hcore) hr
    exact lgs_noAnswer fun t a ha => no_answer_of_items_nil hnil t a ha
  | some ρ =>
    have hk := (step_keeps_running (L.inv.app.inv c hcore).wf hr i (hna ρ)).1
    intro c' h t a f rl al ha hrun
    have h' : some (c.step i).state = some c' := h; cases h'
    rw [hk] at hrun
    exact G c hcore t a f rl al ha (hr.trans hrun)

theorem feed_withChan (w : World) (cw : ChannelWorld) (i : Input Unit) :
    ({ w with chan := cw } : World).feed i = { w.feed i with chan := cw } := by
  cases h : w.core <;> simp [World.feed, h]

theorem lgs_step {w w' : World} (L : LInv w) (B : LInbox w) (G : LGS w) (s : Step w w') : LGS w' := by
  obtain ⟨ch, h⟩ := s
  have same : ∀ W : World, W.core = w.core → (∀ t a, Input.answered t a ∈ W.inbox → Input.answered t a ∈ w.inbox) →
      LGS W := fun W hc hi => lgs_inbox G hc hi
  have notAddr : ∀ (i : Input Unit), (∀ t a, i ≠ .pollInputs t a) → (∀ t a, i ≠ .answered t a) →
      (∀ t a, i ≠ .committed t a) → (∀ t, i ≠ .timerFired t) → (∀ t a, i ≠ .resetDone t a) →
      (∀ t a, i ≠ .dispatched t a) → (∀ t a, i ≠ .chainEnded t a) → (∀ t, i ≠ .customDone t) → (∀ t, i ≠ .probed t) →
      ∀ ρ, ¬ Addressed ρ i := by
    intro i h1 h2 h3 h4 h5 h6 h7 h8 h9 ρ ha
    cases ρ <;> cases i <;> simp [Addressed] at ha <;> simp_all
  cases ch with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact same _ rfl (fun _ _ h => h)
  | duplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h; subst h; exact same _ rfl (fun _ _ h => h)
  | deliverPush i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨p, _, rfl⟩ := h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) _ _ _
    · cases h
  | deliverReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) _ _ _
    · cases h
  | deliverCoveredReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨_, c, _, _, _, _, hcore, _, _⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) _ _ _
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e with
    | endChain t ev =>
      obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
      rw [heq]; exact same _ rfl (fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha)
    | firstLaunchCommit t b st =>
      obtain ⟨tops, ps, s', rd, _, heq⟩ :=
        performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      rw [heq]; exact same _ rfl (fun _ _ h => h)
    | _ =>
      refine same _ rfl ?_
      intro t a ha; simp only [World.performEffect] at ha
      first | exact ha | (rcases mem_append_one ha with ha | ha; exact ha; cases ha)
  | answer i =>
    simp only [World.next] at h; split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h; obtain ⟨⟨s', a⟩, hans, h⟩ := h
      split at h
      · subst h; exact same _ rfl (fun _ _ h => h)
      · subst h
        exact lgs_inbox (lgs_reply (s' := s') L.inv G hr (fun _ _ hgs => .inl (answerOf_getState (hgs ▸ hans)))) rfl
          (fun _ _ h => h)
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨⟨t, r⟩, hr, rfl⟩ := h
    exact lgs_reply L.inv G hr (fun _ _ _ => .inr ⟨_, rfl⟩)
  | deliver i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨input, hinput, rfl⟩ := h
      have hmem : input ∈ w.inbox := List.mem_of_getElem? hinput
      obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens input hmem)
      obtain ⟨cls, hitem⟩ := item_of_token ht
      have hnil : ({ w with inbox := w.inbox.eraseIdx i } : World).items = [] := by
        have := itemsLen_deliver hinput hitem; have := B.one
        exact List.eq_nil_of_length_eq_zero (by omega)
      have hfeed : ({ w with inbox := w.inbox.eraseIdx i }.feed input) =
          fedWorld w (w.inbox.eraseIdx i) w.pushes w.owedResets w.nextLegacyId (c.step input) := by
        simp only [World.feed, hcore, fedWorld]
      rw [hfeed]
      exact lgs_noAnswer fun t a ha => no_answer_of_items_nil hnil t a ha
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h
    exact same _ rfl (fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha)
  | kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact fun c h => by simp [World.killed] at h
    · cases h
  | launch =>
    simp only [World.next] at h; split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      have hnil := items_nil_of_down L.inv (by simpa using hcn)
      obtain ⟨cw, hl⟩ := launched_shape w
      rw [hl]
      refine lgs_noAnswer fun t a ha => ?_
      have ha' : Input.answered t a ∈ w.inbox := ha
      exact no_answer_of_items_nil hnil t a ha'
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    have key : ∀ v : World, (v.core = w.core ∧ ∀ t a, Input.answered t a ∈ v.inbox → Input.answered t a ∈ w.inbox) →
        LGS v := fun v hv => same v hv.1 hv.2
    apply key
    split
    · exact fold_ite_keeps (fun v : World => v.core = w.core ∧
          ∀ t a, Input.answered t a ∈ v.inbox → Input.answered t a ∈ w.inbox) (fun _ _ h => h) _ _ _
        ⟨rfl, fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha⟩
    · exact ⟨rfl, fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha⟩
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    have key : ∀ v : World, (v.core = w.core ∧ ∀ t a, Input.answered t a ∈ v.inbox → Input.answered t a ∈ w.inbox) →
        LGS v := fun v hv => same v hv.1 hv.2
    apply key
    split
    · refine fold_ite_keeps (fun v : World => v.core = w.core ∧
          ∀ t a, Input.answered t a ∈ v.inbox → Input.answered t a ∈ w.inbox) (fun _ _ h => h) _ _ _ ?_
      split
      · exact ⟨rfl, fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha⟩
      · exact channelsStarted_keeps (fun v : World => v.core = w.core ∧
            ∀ t a, Input.answered t a ∈ v.inbox → Input.answered t a ∈ w.inbox) (fun _ _ h => h)
          ⟨rfl, fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha⟩
    · exact ⟨rfl, fun t a ha => by rcases mem_append_one ha with ha | ha; exact ha; cases ha⟩
  | extLaunch =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      have h := extFeed_app { w with ext := some (Account.initial { kind := .notificationExtension }) } .launched
      exact same _ h.1 (fun t a ha => by rw [h.2.2.2.1] at ha; exact ha)
    · cases h
  | extKill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact same _ rfl (fun _ _ h => h)
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    refine same _ ?_ ?_ <;> cases e <;> first | rfl | exact fun _ _ h => h
  | extAnswer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | extDeliver i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨input, _, rfl⟩ := h
      have h := extFeed_app { w with extInbox := w.extInbox.eraseIdx i } input
      exact same _ h.1 (fun t a ha => by rw [h.2.2.2.1] at ha; exact ha)
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | foreground =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addCustom =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) _ _ _
    · cases h
  | addBarrier =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) _ _ _
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lgs_feedOther L G hcore _ (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled =>
      show LGS (World.feed _ (.channelResetsEnded none))
      rw [feed_withChan]
      cases hcore : w.core with
      | none =>
        exact same _ (by simp only [World.feed, hcore]) (fun t a ha => by
          simp only [World.feed, hcore] at ha; exact ha)
      | some c =>
        exact lgs_inbox (lgs_feedOther L G hcore (.channelResetsEnded none)
          (notAddr _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
          w.pushes w.owedResets w.nextLegacyId) rfl (fun _ _ h => h)
    | _ => exact same _ rfl (fun _ _ h => h)
  | answerFirstPages i =>
    -- The batch's answer goes in (M8b): its state.
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    intro c hc t a f rl al ha hr
    rcases mem_append_one ha with ha | ha
    · exact G c hc t a f rl al ha hr
    · simp only [Input.answered.injEq] at ha; obtain ⟨_, rfl⟩ := ha; exact .inl ⟨_, rfl⟩
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; rw [chFeed_chan]; exact same _ rfl (fun _ _ h => h))
      | (subst h; exact same _ rfl (fun _ _ h => h))
      | cases h

theorem lgs_of_reachable {w : World} (h : Reachable w) : LGS w := by
  induction h with
  | initial => exact fun c h => by simp [World.initial] at h
  | fresh => exact fun c h => by simp [World.fresh, World.initial] at h
  | step hr s ih =>
    have L := linv_of_reachable hr
    exact lgs_step L.1 L.2 ih s

/-! ### Queue operations' costs (on idle queues) -/

def isum (X : Nat) (q : List (Entry Unit)) : Nat := (q.map (idleCost X)).sum

theorem isum_cons (X : Nat) (x : Entry Unit) (q : List (Entry Unit)) : isum X (x :: q) = idleCost X x + isum X q := by
  simp [isum]

theorem isum_append (X : Nat) (a b : List (Entry Unit)) : isum X (a ++ b) = isum X a + isum X b := by
  simp [isum]

theorem qcost_eq_isum {X spts : Nat} {store : Option AccountState} {it : Item} {q : List (Entry Unit)} (h : Idle q) :
    qcost X spts store it q = isum X q := qcost_idle h

theorem isum_insertBefore (X : Nat) (e : Entry Unit) :
    ∀ q : List (Entry Unit), isum X (insertBefore e q) = isum X q + idleCost X e
  | [] => by simp [insertBefore, isum]
  | y :: rest => by
    unfold insertBefore; split
    · rw [isum_cons, isum_cons, isum_insertBefore X e rest]; omega
    · rw [isum_cons, isum_cons]; omega

theorem isum_insertEvents (X : Nat) (s : State Unit) (ev : Array Unit) :
    isum X (s.insertEvents ev).queue ≤ isum X s.queue + 12 := by
  unfold State.insertEvents; split
  · omega
  · simp only; rw [isum_insertBefore]; simp [idleCost, appEntry]

theorem idleCost_barrier (X : Nat) {x : Entry Unit} (h : x.isBarrier = true) : idleCost X x = 4 := by
  obtain ⟨op, r⟩ := x; cases op <;> simp_all [Entry.isBarrier, idleCost, appEntry]

/-- What a replace keeps of an idle queue costs at most what the queue did, barriers counted `4` each. -/
theorem replace_parts (X : Nat) : ∀ q : List (Entry Unit), Idle q →
    isum X (q.filter Entry.keptQueued) + isum X (q.filter Entry.queuedPrebuilt) +
      isum X (q.filter Entry.queuedDispatch) + isum X (q.filter Entry.queuedCustom) +
      4 * (q.filter Entry.isBarrier).length ≤ isum X q
  | [], _ => by simp [isum]
  | x :: q, h => by
    have ih := replace_parts X q (fun y hy => h y (List.mem_cons_of_mem _ hy))
    have hx : x.running = none := h x (List.mem_cons_self ..)
    obtain ⟨op, r⟩ := x; simp only at hx; subst hx
    cases op <;> simp [List.filter_cons, Entry.keptQueued, Entry.queuedPrebuilt, Entry.queuedDispatch,
      Entry.queuedCustom, Entry.isBarrier, isum_cons, idleCost, appEntry] <;> omega

theorem merged_le (X : Nat) (q : List (Entry Unit)) : isum X (mergedBarrier q) ≤ 4 := by
  unfold mergedBarrier; dsimp only; split <;> simp [isum, idleCost, appEntry]

theorem merged_nil {q : List (Entry Unit)} (h : ∀ x ∈ q, x.isBarrier = false) : mergedBarrier q = [] := by
  have hi : ∀ acc : Array Unit, q.foldl (fun acc e => acc ++ e.barrierIncoming) acc = acc := by
    intro acc
    induction q generalizing acc with
    | nil => rfl
    | cons y ys ih' =>
      have hy : y.barrierIncoming = #[] := by
        obtain ⟨op, r⟩ := y; have := h _ (List.mem_cons_self ..)
        cases r <;> cases op <;> simp_all [Entry.barrierIncoming, Entry.isBarrier]
      simp only [List.foldl_cons, hy, Array.append_empty]
      apply ih'; exact fun z hz => h z (List.mem_cons_of_mem _ hz)
  have hs : q.flatMap Entry.barrierSubscribers = [] := by
    rw [List.flatMap_eq_nil_iff]; intro x hx
    obtain ⟨op, r⟩ := x; have := h _ hx; cases r <;> cases op <;> simp_all [Entry.barrierSubscribers, Entry.isBarrier]
  unfold mergedBarrier; dsimp only; rw [hs, hi]; simp

theorem merged_cost (X : Nat) (q : List (Entry Unit)) :
    isum X (mergedBarrier q) ≤ 4 * (q.filter Entry.isBarrier).length := by
  by_cases hb : (q.filter Entry.isBarrier).length = 0
  · rw [merged_nil (fun x hx => by
      have := List.filter_eq_nil_iff.mp (List.eq_nil_of_length_eq_zero hb) x hx; simpa using this)]
    simp [isum]
  · have := merged_le X q; omega

theorem isum_replaceWith (X : Nat) (s : State Unit) (ev : Array Unit) (h : Idle s.queue) :
    isum X (s.replaceWith (.fetchDifference ev)).queue ≤ isum X s.queue + X + 66 := by
  have hp := replace_parts X s.queue h
  have hm := merged_cost X s.queue
  unfold State.replaceWith
  simp only [filter_running_of_idle h, List.nil_append, isum_append, isum_cons, isum]
  simp only [isum] at hp hm
  simp [idleCost, appEntry]
  omega

/-! ### The rows' costs: an input that pops the head -/

theorem qcost_head (X spts : Nat) (store : Option AccountState) (it : Item) {c : State Unit} {x : Entry Unit}
    {rest : List (Entry Unit)} (hq : c.queue = x :: rest) (hidle : Idle rest) :
    qcost X spts store it c.queue = appEntry X spts store it x + isum X rest := by
  rw [hq, qcost_cons, qcost_eq_isum hidle]

theorem start_cost' {s : State Unit} (X spts : Nat) (store : Option AccountState) (hidle : Idle s.queue)
    (hbar : (s.queue.filter Entry.isBarrier).length ≤ 1) (hsome : ∃ b, s.stored = some b) :
    qcost X spts store (itemOfE s.start.effects.toList) s.start.state.queue + quiet s.start.effects.toList ≤
      isum X s.queue := by
  have := start_cost X spts store hidle hbar (fun hn => by obtain ⟨b, hb⟩ := hsome; rw [hb] at hn; cases hn)
  rw [qcost_eq_isum hidle] at this; omega

theorem rowc_customDone {c : State Unit} (hwf : WF c) {id : Nat} {t : Token} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.custom id, some (.custom t)⟩ :: rest) (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1)
    (hsome : ∃ b, c.stored = some b) (X spts : Nat) (store : Option AccountState) :
    qcost X spts store (itemOfE c.onCustomDone.effects.toList) c.onCustomDone.state.queue +
      quiet c.onCustomDone.effects.toList < qcost X spts store (.inp (.customDone t)) c.queue := by
  have heq : c.onCustomDone = c.pop.start := by unfold State.onCustomDone; rw [hq]
  have hidle := idle_rest hwf hq
  rw [heq, qcost_head X spts store _ hq hidle]
  have := start_cost' (s := c.pop) X spts store (by rw [pop_queue hq]; exact hidle)
    (by rw [pop_queue hq]; exact barrierCount_pop hq hbar) (by simpa [State.pop] using hsome)
  rw [pop_queue hq] at this
  simp only [appEntry, backItem]; omega

theorem isum_withIncoming (X : Nat) (inc : Array Unit) (q : List (Entry Unit)) :
    isum X (q.map (Entry.withIncoming inc)) = isum X q := by
  induction q with
  | nil => rfl
  | cons x q ih =>
    simp only [List.map_cons, isum_cons, ih]
    obtain ⟨op, r⟩ := x; cases op <;> rfl

theorem rowc_dispatched {c : State Unit} (hwf : WF c) {ev : Array Unit} {t : Token} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.dispatchEvents ev, some (.dispatch t)⟩ :: rest) (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1)
    (hsome : ∃ b, c.stored = some b) (inc : Option Unit) (X spts : Nat) (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onDispatched inc).effects.toList) (c.onDispatched inc).state.queue +
      quiet (c.onDispatched inc).effects.toList < qcost X spts store (.inp (.dispatched t inc)) c.queue := by
  have heq : c.onDispatched inc =
      ({ c.pop with queue := rest.map (Entry.withIncoming inc.toArray) } : State Unit).start := by
    unfold State.onDispatched; rw [hq]; simp [pop_queue hq]
  have hidle := idle_rest hwf hq
  rw [heq, qcost_head X spts store _ hq hidle]
  have hidle' : Idle (rest.map (Entry.withIncoming inc.toArray)) := by
    intro y hy; obtain ⟨z, hz, rfl⟩ := List.mem_map.mp hy; rw [withIncoming_running]; exact hidle z hz
  have hbar' : ((rest.map (Entry.withIncoming inc.toArray)).filter Entry.isBarrier).length ≤ 1 := by
    rw [List.filter_map, List.length_map]
    have : (Entry.isBarrier ∘ Entry.withIncoming inc.toArray) = Entry.isBarrier := by
      funext e; exact isBarrier_withIncoming _ e
    rw [this]; exact barrierCount_pop hq hbar
  have := start_cost' (s := ({ c.pop with queue := rest.map (Entry.withIncoming inc.toArray) } : State Unit))
    X spts store hidle' hbar' (by simpa [State.pop] using hsome)
  simp only [isum_withIncoming] at this
  simp only [appEntry, backItem]; omega

theorem rowc_probed {c : State Unit} (hwf : WF c) {subs : List Nat} {inc : Array Unit} {t : Token}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨.stateBarrier subs inc, some (.probe t)⟩ :: rest)
    (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1) (hsome : ∃ b, c.stored = some b) (X spts : Nat)
    (store : Option AccountState) :
    qcost X spts store (itemOfE c.onProbed.effects.toList) c.onProbed.state.queue + quiet c.onProbed.effects.toList <
      qcost X spts store (.inp (.probed t)) c.queue := by
  have hidle := idle_rest hwf hq
  have hrestBar : (rest.filter Entry.isBarrier).length = 0 := by
    have := hbar; rw [hq, List.filter_cons_of_pos (by rfl)] at this; simp only [List.length_cons] at this; omega
  rw [qcost_head X spts store _ hq hidle]
  cases rest with
  | nil =>
    have heq : c.onProbed = { state := c.pop, effects := #[.barrierPassed subs.toArray inc] } := by
      unfold State.onProbed; rw [hq]; rfl
    rw [heq]; simp [qcost, pop_queue hq, quiet, appEntry, backItem, isum, Effect.token?]
  | cons y rest' =>
    have heq : c.onProbed = (c.pop.append (.stateBarrier subs inc)).start := by unfold State.onProbed; rw [hq]; rfl
    rw [heq]
    have hsq : (c.pop.append (.stateBarrier subs inc)).queue = y :: rest' ++ [⟨.stateBarrier subs inc, none⟩] := by
      simp [State.append, pop_queue hq]
    have h := start_cost X spts store (s := c.pop.append (.stateBarrier subs inc)) (by rw [hsq]; exact idle_append hidle rfl)
      (by rw [hsq, List.filter_append, List.length_append, hrestBar]; simp [List.filter_cons, Entry.isBarrier])
      (fun hn => by obtain ⟨b, hb⟩ := hsome; simp [State.append, State.pop, hb] at hn)
    rw [hsq, qcost_eq_isum (idle_append hidle rfl)] at h
    have hg : startGain (y :: rest' ++ [⟨.stateBarrier subs inc, none⟩]) = 6 := by
      cases rest' <;> simp [startGain]
    have hs : isum X (y :: rest' ++ [⟨.stateBarrier subs inc, none⟩]) = isum X (y :: rest') + 4 := by
      rw [isum_append]; simp [isum, idleCost, appEntry]
    rw [hg, hs] at h
    have hb : appEntry X spts store (.inp (.probed t)) ⟨.stateBarrier subs inc, some (.probe t)⟩ = 2 := by
      simp [appEntry, backItem]
    rw [hb]; omega

theorem itemOfE_status_cons (st : SyncStatus) (E : List (Effect Unit)) :
    itemOfE (Effect.status st :: E) = itemOfE E := by
  simp [itemOfE, itemOf, List.find?_cons, Effect.token?]

theorem quiet_status_cons (st : SyncStatus) (E : List (Effect Unit)) : quiet (Effect.status st :: E) = 1 + quiet E := by
  simp [quiet, List.filter_cons, Effect.token?]; omega

theorem rowc_chainEnded {c : State Unit} (hwf : WF c) {ev0 evs : Array Unit} {t : Token} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev0, some (.endChain t evs)⟩ :: rest)
    (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1) (hsome : ∃ b, c.stored = some b) (taken : Bool) (X spts : Nat)
    (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onChainEnded taken).effects.toList) (c.onChainEnded taken).state.queue +
      quiet (c.onChainEnded taken).effects.toList < qcost X spts store (.inp (.chainEnded t taken)) c.queue := by
  have hidle := idle_rest hwf hq
  have hpq := pop_queue hq
  have hbar' := barrierCount_pop hq hbar
  rw [qcost_head X spts store _ hq hidle]
  have hhead : appEntry X spts store (.inp (.chainEnded t taken)) ⟨.fetchDifference ev0, some (.endChain t evs)⟩ = 16 := by
    simp [appEntry, pollCost, backItem]
  rw [hhead]
  -- the cycle ends: its events go in, the status goes idle, the next starts
  have finishCost : ∀ (s0 : State Unit) (ev : Array Unit), s0.queue = rest → (∃ b, s0.stored = some b) →
      qcost X spts store (itemOfE ((s0.finish ev).andThen State.start).effects.toList)
        ((s0.finish ev).andThen State.start).state.queue + quiet ((s0.finish ev).andThen State.start).effects.toList ≤
        isum X rest + 13 := by
    intro s0 ev hs0 hs0st
    rw [finish_andThen]
    obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue s0 ev
    have hidle' := idle_insertEvents s0 ev (hs0 ▸ hidle)
    have hst := start_cost' (s := ({ s0.insertEvents ev with status := .idle } : State Unit)) X spts store hidle'
      (by simp only; rw [hcnt, hs0]; exact hbar') (by simp only; rw [hsst]; exact hs0st)
    have hqe : ({ s0.insertEvents ev with status := .idle } : State Unit).queue = (s0.insertEvents ev).queue := rfl
    rw [hqe] at hst
    have hins := isum_insertEvents X s0 ev
    rw [hs0] at hins
    have hl : (#[Effect.status SyncStatus.idle] ++
        ({ s0.insertEvents ev with status := .idle } : State Unit).start.effects).toList =
        Effect.status .idle :: ({ s0.insertEvents ev with status := .idle } : State Unit).start.effects.toList := by
      simp
    rw [hl, itemOfE_status_cons, quiet_status_cons]
    dsimp only at hst ⊢
    omega
  obtain ⟨b, hb⟩ := hsome
  cases taken with
  | false =>
    have heq : c.onChainEnded false = (c.pop.finish evs).andThen State.start := by unfold State.onChainEnded; rw [hq]; rfl
    rw [heq]; exact Nat.lt_of_le_of_lt (finishCost c.pop evs hpq ⟨b, by simpa [State.pop] using hb⟩) (by omega)
  | true =>
    cases hcr : c.channelResets with
    | endedEarly ended =>
      have heq : c.onChainEnded true =
          (({ c.pop with channelResets := .none } : State Unit).finish (evs ++ ended.toArray)).andThen State.start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq]; exact Nat.lt_of_le_of_lt (finishCost _ (evs ++ ended.toArray) hpq ⟨b, by simpa [State.pop] using hb⟩) (by omega)
    | none =>
      -- the chain's events go in now; the cycle ends when the context does
      have heq : c.onChainEnded true = (({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs).start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq]
      obtain ⟨_, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have := start_cost' (s := ({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs) X spts store
        (idle_insertEvents _ evs (by simpa [hpq] using hidle)) (by rw [hcnt]; simpa [hpq] using hbar')
        (by rw [hsst]; exact ⟨b, by simpa [State.pop] using hb⟩)
      have hins := isum_insertEvents X ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have hqe : ({ c.pop with channelResets := .awaiting } : State Unit).queue = rest := by simp [hpq]
      rw [hqe] at hins
      omega
    | awaiting =>
      -- the chain's events go in now; the cycle ends when the context does
      have heq : c.onChainEnded true = (({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs).start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq]
      obtain ⟨_, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have := start_cost' (s := ({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs) X spts store
        (idle_insertEvents _ evs (by simpa [hpq] using hidle)) (by rw [hcnt]; simpa [hpq] using hbar')
        (by rw [hsst]; exact ⟨b, by simpa [State.pop] using hb⟩)
      have hins := isum_insertEvents X ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have hqe : ({ c.pop with channelResets := .awaiting } : State Unit).queue = rest := by simp [hpq]
      rw [hqe] at hins
      omega

/-! ### The rows' costs: the poll's head -/

theorem effectForHead_queue {c : State Unit} {op : Op Unit} {r0 : Option (Running Unit)} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨op, r0⟩ :: rest) (r : Running Unit) (e : Effect Unit) :
    (c.effectForHead r e).state.queue = ⟨op, some r⟩ :: rest ∧ (c.effectForHead r e).effects.toList = [e] := by
  simp [State.effectForHead, State.runHead, State.bump, hq]

/-- A row that leaves the head's op and runs `r` on it with effect `e` (a token's): the head's cost changes. -/
theorem rowc_effect {c c' : State Unit} {op : Op Unit} {r0 : Option (Running Unit)} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨op, r0⟩ :: rest) (hq' : c'.queue = c.queue) (hidle : Idle rest) (r : Running Unit) (e : Effect Unit)
    (he : e.token?.isSome = true) (X spts : Nat) (store : Option AccountState) (it : Item)
    (hlt : appEntry X spts store (.eff e) ⟨op, some r⟩ < appEntry X spts store it ⟨op, r0⟩) :
    qcost X spts store (itemOfE (c'.effectForHead r e).effects.toList) (c'.effectForHead r e).state.queue +
      quiet (c'.effectForHead r e).effects.toList < qcost X spts store it c.queue := by
  obtain ⟨h1, h2⟩ := effectForHead_queue (hq' ▸ hq) r e
  rw [h1, h2, itemOfE_single e he, quiet_tok he, qcost_head X spts store _ hq hidle, qcost_cons,
    qcost_eq_isum hidle]
  omega

theorem pollCost_inp_readInputs (X S fin spts : Nat) (store : Option AccountState) (t t' : Token) (inp : PollInputs) :
    pollCost X S fin spts store (.readInputs t) (.inp (.pollInputs t' inp)) =
      X + 57 + (if inp.stored = store then 0 else S) := by
  simp [pollCost]; omega

theorem rowc_read {c : State Unit} (hwf : WF c) {ev0 : Array Unit} {t : Token} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev0, some (.readInputs t)⟩ :: rest) {inp : PollInputs} {st0 : AccountState}
    (hst : inp.stored = some st0) (X spts : Nat) (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onPollInputs inp).effects.toList) (c.onPollInputs inp).state.queue +
      quiet (c.onPollInputs inp).effects.toList < qcost X spts store (.inp (.pollInputs t inp)) c.queue := by
  have heq : c.onPollInputs inp = ({ c with stored := inp.stored } : State Unit).effectForHead
      (.request c.token (.getDifference st0 inp.ptsTotalLimit) 0) (.send c.token (.getDifference st0 inp.ptsTotalLimit)) := by
    unfold State.onPollInputs; rw [hq]; simp only [hst]; rfl
  rw [heq]
  refine rowc_effect (c' := { c with stored := inp.stored }) hq rfl (idle_rest hwf hq)
    (.request c.token (.getDifference st0 inp.ptsTotalLimit) 0) (.send c.token (.getDifference st0 inp.ptsTotalLimit))
    rfl X spts store _ ?_
  simp only [appEntry, pollCost_inp_readInputs, hst]
  simp [pollCost, staleOf, reqItem]; split <;> omega

/-- The poll's read found no state (M8a): it sends the first launch's batch (M8b). -/
theorem rowc_readNone {c : State Unit} (hwf : WF c) {ev0 : Array Unit} {t : Token} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev0, some (.readInputs t)⟩ :: rest) {inp : PollInputs}
    (hst : inp.stored = none) (X spts : Nat) (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onPollInputs inp).effects.toList) (c.onPollInputs inp).state.queue +
      quiet (c.onPollInputs inp).effects.toList < qcost X spts store (.inp (.pollInputs t inp)) c.queue := by
  have heq : c.onPollInputs inp = ({ c with stored := inp.stored } : State Unit).effectForHead
      (.request c.token .firstLaunchBatch 0) (.send c.token .firstLaunchBatch) := by
    unfold State.onPollInputs; rw [hq]; simp only [hst]; rfl
  rw [heq]
  refine rowc_effect (c' := { c with stored := inp.stored }) hq rfl (idle_rest hwf hq)
    (.request c.token .firstLaunchBatch 0) (.send c.token .firstLaunchBatch) rfl X spts store _ ?_
  simp only [appEntry, pollCost_inp_readInputs, hst]
  simp only [pollCost, batchItem, withState, Request.firstLaunchBatch]
  cases store <;> simp <;> omega

theorem rowc_resetDone {c : State Unit} (hwf : WF c) {ev0 : Array Unit} {t : Token} {P : Nat} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev0, some (.reset t P)⟩ :: rest)
    (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1) (st : Option AccountState)
    (X spts : Nat) (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onResetDone st).effects.toList) (c.onResetDone st).state.queue +
      quiet (c.onResetDone st).effects.toList < qcost X spts store (.inp (.resetDone t st)) c.queue := by
  have hidle := idle_rest hwf hq
  have heq : c.onResetDone st =
      (({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents)).start := by
    unfold State.onResetDone; rw [hq]
  rw [heq, qcost_head X spts store _ hq hidle]
  have hsq : (({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents)).queue =
      ⟨.fetchDifference c.headEvents, none⟩ :: rest := by simp [State.pushFront, pop_queue hq]
  have h := start_cost X spts store (s := ({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents))
    (by rw [hsq]; exact idle_cons rfl hidle)
    (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq hbar))
    (fun _ x rest' h => by rw [hsq] at h; cases h; exact ⟨_, rfl⟩)
  rw [hsq, qcost_eq_isum (idle_cons rfl hidle), isum_cons] at h
  have hg : startGain (⟨.fetchDifference c.headEvents, none⟩ :: rest) = 6 := by cases rest <;> simp [startGain, Entry.isBarrier]
  rw [hg] at h
  have hb : appEntry X spts store (.inp (.resetDone t st)) ⟨.fetchDifference ev0, some (.reset t P)⟩ = X + 67 := by
    simp [appEntry, pollCost]
  rw [hb]; simp only [idleCost, appEntry] at h
  exact Nat.lt_of_le_of_lt (Nat.le_trans (Nat.le_add_right _ 6) h) (by omega)

/-- A first launch's commit ended (M8a): with a state, the poll from it starts; with none, the batch's retry waits. -/
theorem rowc_firstLaunchDone {c : State Unit} (hwf : WF c) {ev0 : Array Unit} {t b0 : Token} {st0 : AccountState}
    {f : Nat} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev0, some (.firstLaunchCommit t b0 st0 f)⟩ :: rest)
    (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1) (st : Option AccountState)
    (X spts : Nat) (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onResetDone st).effects.toList) (c.onResetDone st).state.queue +
      quiet (c.onResetDone st).effects.toList < qcost X spts store (.inp (.resetDone t st)) c.queue := by
  have hidle := idle_rest hwf hq
  have heq0 : c.onResetDone st = c.onFirstLaunchCommitDone st f := by unfold State.onResetDone; rw [hq]
  rw [heq0]
  cases st with
  | some p =>
    have heq : c.onFirstLaunchCommitDone (some p) f =
        (({ c.pop with stored := some p, resets := 0 } : State Unit).pushFront (.fetchDifference c.headEvents)).start :=
      rfl
    rw [heq, qcost_head X spts store _ hq hidle]
    have hsq : (({ c.pop with stored := some p, resets := 0 } : State Unit).pushFront
        (.fetchDifference c.headEvents)).queue = ⟨.fetchDifference c.headEvents, none⟩ :: rest := by
      simp [State.pushFront, pop_queue hq]
    have h := start_cost X spts store
      (s := ({ c.pop with stored := some p, resets := 0 } : State Unit).pushFront (.fetchDifference c.headEvents))
      (by rw [hsq]; exact idle_cons rfl hidle)
      (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq hbar))
      (fun _ x rest' h => by rw [hsq] at h; cases h; exact ⟨_, rfl⟩)
    rw [hsq, qcost_eq_isum (idle_cons rfl hidle), isum_cons] at h
    have hg : startGain (⟨.fetchDifference c.headEvents, none⟩ :: rest) = 6 := by
      cases rest <;> simp [startGain, Entry.isBarrier]
    rw [hg] at h
    have hb : appEntry X spts store (.inp (.resetDone t (some p)))
        ⟨.fetchDifference ev0, some (.firstLaunchCommit t b0 st0 f)⟩ = X + 61 := by
      simp [appEntry, pollCost]
    rw [hb]; simp only [idleCost, appEntry] at h
    have key : ∀ a b : Nat, a + 6 ≤ X + 66 + b → a < X + 61 + b := by intros; omega
    exact key _ _ h
  | none =>
    have heq : c.onFirstLaunchCommitDone none f = ({ c with stored := none } : State Unit).effectForHead
        (.retry c.token .firstLaunchBatch (f + 1)) (.startTimer c.token (retryDelay (f + 1))) := rfl
    rw [heq]
    refine rowc_effect (c' := { c with stored := none }) hq rfl hidle _ _ rfl X spts store _ ?_
    simp only [appEntry, pollCost, timerItem, withState, Request.firstLaunchBatch]
    split <;> omega

theorem startGain_poll {q : List (Entry Unit)} (hne : q ≠ []) (h1 : ∀ x, q = [x] → x.isBarrier = false) :
    startGain q = 6 := by
  rcases q with _ | ⟨x, _ | ⟨y, q⟩⟩
  · exact absurd rfl hne
  · simp [startGain, h1 x rfl]
  · rfl

/-- A replace's queue then started: what it costs is the queue's cost and the new poll's, less what starting saves. -/
theorem replace_start_cost {s : State Unit} (X spts : Nat) (store : Option AccountState) (ev : Array Unit)
    (hidle : Idle s.queue) (hsome : ∃ b, s.stored = some b) :
    qcost X spts store (itemOfE (s.replaceWith (.fetchDifference ev)).start.effects.toList)
      (s.replaceWith (.fetchDifference ev)).start.state.queue +
      quiet (s.replaceWith (.fetchDifference ev)).start.effects.toList + 6 ≤ isum X s.queue + X + 66 := by
  have hidle' := idle_replaceWith s (.fetchDifference ev) hidle
  have h := start_cost X spts store (s := s.replaceWith (.fetchDifference ev)) hidle'
    (barrierCount_replaceWith s ev hidle) (fun hn => by obtain ⟨b, hb⟩ := hsome; simp [State.replaceWith, hb] at hn)
  have hg : startGain (s.replaceWith (.fetchDifference ev)).queue = 6 := by
    apply startGain_poll
    · intro hnil; have := fetch_mem_replaceWith s ev; rw [hnil] at this; cases this
    · intro x hx
      have := fetch_mem_replaceWith s ev; rw [hx] at this; simp at this; rw [← this]; rfl
  rw [hg, qcost_eq_isum hidle'] at h
  have := isum_replaceWith X s ev hidle
  omega

theorem rowc_timer {c : State Unit} (hwf : WF c) {op : Op Unit} {ρ : Running Unit} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨op, some ρ⟩ :: rest) (hv : (⟨op, some ρ⟩ : Entry Unit).valid) (hcls : ρ.cls = .timer)
    (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1) (hsome : op ≠ .gapWait → (∀ ev, op ≠ .fetchDifference ev) →
      ∃ b, c.stored = some b) (hsome' : ∀ ev, op = .fetchDifference ev → True) {t : Token} (X spts : Nat)
    (store : Option AccountState) (hsomeGap : op = .gapWait → ∃ b, c.stored = some b) :
    qcost X spts store (itemOfE c.onTimer.effects.toList) c.onTimer.state.queue + quiet c.onTimer.effects.toList <
      qcost X spts store (.inp (.timerFired t)) c.queue := by
  have hidle := idle_rest hwf hq
  cases ρ with
  | timer t0 =>
    cases op with
    | batchUpdates gs src =>
      obtain ⟨b, hb⟩ := hsome (fun h => by cases h) (fun _ h => by cases h)
      have heq : c.onTimer = (c.pop.pushFront (.processBatch gs src)).start := by unfold State.onTimer; rw [hq]
      rw [heq, qcost_head X spts store _ hq hidle]
      have hsq := pushFront_pop_queue hq (.processBatch gs src)
      have h := start_cost X spts store (s := c.pop.pushFront (.processBatch gs src)) (by rw [hsq]; exact idle_cons rfl hidle)
        (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq hbar))
        (fun hn => by simp [State.pushFront, State.pop, hb] at hn)
      rw [hsq, qcost_eq_isum (idle_cons rfl hidle), isum_cons] at h
      have hg : startGain (⟨.processBatch gs src, none⟩ :: rest) = 6 := by
        cases rest <;> simp [startGain, Entry.isBarrier]
      rw [hg] at h
      have hb' : appEntry X spts store (.inp (.timerFired t)) ⟨.batchUpdates gs src, some (.timer t0)⟩ = X + 105 := by
        simp [appEntry, timerItem]
      rw [hb']; simp only [idleCost, appEntry] at h
      exact Nat.lt_of_le_of_lt (Nat.le_sub_of_add_le h) (by omega)
    | gapWait =>
      obtain ⟨b, hb⟩ := hsomeGap rfl
      have heq : c.onTimer = (c.pop.replaceWith (.fetchDifference #[])).start := by unfold State.onTimer; rw [hq]
      rw [heq, qcost_head X spts store _ hq hidle]
      have h := replace_start_cost (s := c.pop) X spts store #[] (by rw [pop_queue hq]; exact hidle)
        ⟨b, by simpa [State.pop] using hb⟩
      rw [pop_queue hq] at h
      have hb' : appEntry X spts store (.inp (.timerFired t)) ⟨.gapWait, some (.timer t0)⟩ = X + 68 := by
        simp [appEntry, timerItem]
      rw [hb']
      exact Nat.lt_of_le_of_lt (Nat.le_trans (Nat.le_add_right _ 6) h) (by omega)
    | _ => simp [Entry.valid] at hv
  | retry t0 r f =>
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.onTimer = c.effectForHead (.request c.token r f) (.send c.token r) := by
      unfold State.onTimer; rw [hq]; rfl
    rw [heq]
    refine rowc_effect hq rfl hidle (.request c.token r f) (.send c.token r) rfl X spts store _ ?_
    cases r <;> simp [appEntry, pollCost, reqItem, batchItem, timerItem, staleOf] <;> (try split) <;> omega
  | resetWait t0 P =>
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.onTimer = c.effectForHead (.reset c.token P) (.resetAccount c.token P) := by
      unfold State.onTimer; rw [hq]
    rw [heq]
    refine rowc_effect hq rfl hidle (.reset c.token P) (.resetAccount c.token P) rfl X spts store _ ?_
    simp [appEntry, pollCost, timerItem]
  | _ => simp [Running.cls] at hcls

theorem holds_state_iff {store : Option AccountState} {b : AccountState} :
    (StateGuard.state b).holds store = true ↔ some b = store := by
  simp only [StateGuard.holds, beq_iff_eq]; exact ⟨Eq.symm, Eq.symm⟩

theorem rowc_answered {c : State Unit} (hwf : WF c) {ev0 : Array Unit} {t : Token} {r : Request} {f : Nat}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨.fetchDifference ev0, some (.request t r f)⟩ :: rest) {a : Answer Unit}
    (hauth : a.isAuthKeyDuplicated = false) (X spts : Nat) (store : Option AccountState)
    (hokD : ∀ b l, r = .getDifference b l → ((∃ e, a = .failed e) ∨ ∃ st, a = .firstPage st) ∨
      (∃ P, a = .differenceTooLong P) ∨
      (differencePlan b a).isSome)
    (hokS : ∀ rl al, r = .firstPage rl al → (∃ st, a = .firstPage st) ∨ ∃ e, a = .failed e)
    (hX : ∀ P, a = .differenceTooLong P → ∀ b l, r = .getDifference b l →
      64 * (spts - P) + 46 < X + staleOf store b 48) :
    qcost X spts store (itemOfE (c.onAnswered a).effects.toList) (c.onAnswered a).state.queue +
      quiet (c.onAnswered a).effects.toList < qcost X spts store (.inp (.answered t a)) c.queue := by
  have hidle := idle_rest hwf hq
  cases r with
  | getDifference b l =>
    have heq0 : c.onAnswered a = c.onDifferenceAnswer b l f a := by unfold State.onAnswered; rw [hq]
    rw [heq0]
    by_cases htl : ∃ P, a = .differenceTooLong P
    · obtain ⟨P, rfl⟩ := htl
      have heq : c.onDifferenceAnswer b l f (.differenceTooLong P) =
          ({ c with resets := c.resets + 1 } : State Unit).effectForHead (.resetWait c.token P)
            (.waitBeforeReset c.token (c.resets + 1)) := rfl
      rw [heq]
      refine rowc_effect (c' := { c with resets := c.resets + 1 }) hq rfl hidle _ _ rfl X spts store _ ?_
      have := hX P rfl b l rfl
      simp [appEntry, pollCost, reqItem, ansExtra, resetPath, afterReset, timerItem]; omega
    · have hntl : ∀ P, a ≠ .differenceTooLong P := fun P h => htl ⟨P, h⟩
      cases hdp : differencePlan b a with
      | some plan =>
        have heq : c.onDifferenceAnswer b l f a =
            c.commitForHead plan (.difference a.isSlice c.headEvents (plan.state.getD b)) := by
          unfold State.onDifferenceAnswer; split
          · rename_i P; exact absurd rfl (hntl P)
          · rw [hdp]
        rw [heq]
        refine rowc_effect hq rfl hidle _ _ rfl X spts store _ ?_
        have hg := differencePlan_guard hdp
        have hext : ansExtra spts a = 0 := by
          cases a <;> simp [differencePlan] at hdp <;> simp [ansExtra] <;> exact absurd rfl (hntl _)
        simp only [appEntry, pollCost, reqItem, hext, hg]
        by_cases hs : some b = store
        · rw [staleOf, if_pos hs, if_pos (holds_state_iff.mpr hs)]; omega
        · rw [staleOf, if_neg hs, if_neg (fun h => hs (holds_state_iff.mp h))]; omega
      | none =>
        have hfa : (∃ e, a = .failed e) ∨ ∃ st, a = .firstPage st := by
          rcases hokD b l rfl with h | ⟨P, h⟩ | h
          · exact h
          · exact absurd h (hntl P)
          · rw [hdp] at h; cases h
        have heq : c.onDifferenceAnswer b l f a = c.retryForHead (.getDifference b l) (f + 1) := by
          rcases hfa with ⟨e, rfl⟩ | ⟨st, rfl⟩ <;>
            (unfold State.onDifferenceAnswer; simp only [hdp]; simp [hauth])
        have hext : ansExtra spts a = 6 := by rcases hfa with ⟨e, rfl⟩ | ⟨st, rfl⟩ <;> rfl
        rw [heq]
        refine rowc_effect hq rfl hidle _ _ rfl X spts store _ ?_
        simp only [appEntry, pollCost, reqItem, hext, timerItem]; omega
  | firstPage _ _ =>
    have heq0 : c.onAnswered a = c.onFirstPageAnswer t f a := by unfold State.onAnswered; rw [hq]
    rw [heq0]
    rcases hokS _ _ rfl with ⟨st, rfl⟩ | ⟨e, rfl⟩
    · -- the first launch's commit (M8a, M8b)
      have heq : c.onFirstPageAnswer t f (.firstPage st) =
          c.effectForHead (.firstLaunchCommit c.token t st f) (.firstLaunchCommit c.token t st) := rfl
      rw [heq]
      refine rowc_effect hq rfl hidle _ _ rfl X spts store _ ?_
      simp only [appEntry, pollCost, batchItem, ansExtra, withState]
      split <;> omega
    · have heq : c.onFirstPageAnswer t f (.failed e) = c.retryForHead .firstLaunchBatch (f + 1) := rfl
      rw [heq]
      refine rowc_effect hq rfl hidle _ _ rfl X spts store _ ?_
      simp only [appEntry, pollCost, batchItem, ansExtra, timerItem, withState, Request.firstLaunchBatch]
      split <;> omega

theorem restart_cost {s : State Unit} (X spts : Nat) (store : Option AccountState) (ev : Array Unit)
    (hidle : Idle s.queue) (hsome : ∃ b, s.stored = some b) :
    qcost X spts store (itemOfE (s.restart ev).effects.toList) (s.restart ev).state.queue +
      quiet (s.restart ev).effects.toList ≤ isum X s.queue + X + 72 := by
  rw [restart_eq]
  obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue s ev
  have h := replace_start_cost (s := s.insertEvents ev) X spts store #[] (idle_insertEvents s ev hidle)
    (by rw [hsst]; exact hsome)
  have hi := isum_insertEvents X s ev
  omega

theorem rowc_committed {c : State Unit} (hwf : WF c) {op : Op Unit} {t : Token} {after : AfterCommit Unit}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨op, some (.commit t after)⟩ :: rest)
    (hv : (⟨op, some (.commit t after)⟩ : Entry Unit).valid) (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1)
    (hsome : (∀ ev, op ≠ .fetchDifference ev) → ∃ b, c.stored = some b) {res : CommitResult Unit}
    (hres : res ≠ .discarded) (hrej : ∀ f, res = .rejected f → ∃ p, f = some p) (X spts : Nat)
    (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onCommitted res).effects.toList) (c.onCommitted res).state.queue +
      quiet (c.onCommitted res).effects.toList < qcost X spts store (.inp (.committed t res)) c.queue := by
  have hidle := idle_rest hwf hq
  have hpq := pop_queue hq
  have hbar0 := barrierCount_pop hq hbar
  rw [qcost_head X spts store _ hq hidle]
  cases res with
  | discarded => exact absurd rfl hres
  | applied ev fp =>
    have heq0 : c.onCommitted (.applied ev fp) = c.onApplied after ev fp := by unfold State.onCommitted; rw [hq]
    rw [heq0]
    cases after with
    | batch fu st0 =>
      obtain ⟨gs, src, rfl⟩ : ∃ gs src, op = .processBatch gs src := by cases op <;> simp [Entry.valid] at hv ⊢
      obtain ⟨b, hb⟩ := hsome (fun _ h => by cases h)
      have hhead : appEntry X spts store (.inp (.committed t (.applied ev fp)))
          ⟨.processBatch gs src, some (.commit t (.batch fu st0))⟩ = X + 99 := by simp [appEntry, backItem]
      rw [hhead]
      obtain ⟨s1, hs1⟩ : ∃ s1, s1 = ({ c.pop with stored := st0.or c.stored } : State Unit).insertEvents ev.toArray :=
        ⟨_, rfl⟩
      obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with stored := st0.or c.stored } : State Unit) ev.toArray
      rw [← hs1] at hmem hcnt hsst
      have hs1idle : Idle s1.queue := by rw [hs1]; exact idle_insertEvents _ _ (by simpa [hpq] using hidle)
      have hs1sum : isum X s1.queue ≤ isum X rest + 12 := by
        have := isum_insertEvents X ({ c.pop with stored := st0.or c.stored } : State Unit) ev.toArray
        rw [← hs1] at this; simpa [hpq] using this
      have hs1bar : (s1.queue.filter Entry.isBarrier).length ≤ 1 := by rw [hcnt]; simpa [hpq] using hbar0
      have hs1st : ∃ b', s1.stored = some b' := by
        rw [hsst]; cases st0 with
        | some x => exact ⟨x, rfl⟩
        | none => exact ⟨b, by simp [State.pop, hb]⟩
      have heq : c.onApplied (.batch fu st0) ev fp = s1.afterBatch (fu.orPoll fp) := by rw [hs1]; rfl
      rw [heq]
      cases fu.orPoll fp with
      | apply =>
        have h := start_cost' (s := s1) X spts store hs1idle hs1bar hs1st
        exact Nat.lt_of_le_of_lt h (by omega)
      | awaitGap =>
        have hsq : (s1.append .gapWait).queue = s1.queue ++ [⟨.gapWait, none⟩] := rfl
        have h := start_cost' (s := s1.append .gapWait) X spts store (by rw [hsq]; exact idle_append hs1idle rfl)
          (by rw [hsq, barrierCount_append _ _ rfl]; exact hs1bar) (by simpa [State.append] using hs1st)
        rw [hsq, isum_append] at h
        have hg1 : isum X [⟨.gapWait, none⟩] = X + 76 := by simp [isum, idleCost, appEntry]
        rw [hg1] at h
        exact Nat.lt_of_le_of_lt h (by omega)
      | poll =>
        have h := replace_start_cost (s := s1) X spts store #[] hs1idle hs1st
        exact Nat.lt_of_le_of_lt (Nat.le_sub_of_add_le h) (by omega)
    | difference isSlice gathered st0 =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      cases isSlice with
      | true =>
        have hhead : appEntry X spts store (.inp (.committed t (.applied ev fp)))
            ⟨.fetchDifference ev0, some (.commit t (.difference true gathered st0))⟩ = X + 62 := by
          simp [appEntry, pollCost]
        rw [hhead]
        have heq : c.onApplied (.difference true gathered st0) ev fp =
            (({ c with stored := some st0, resets := 0 } : State Unit).pop.pushFront
              (.fetchDifference (gathered ++ ev.toArray))).start := rfl
        rw [heq]
        have hsq : (({ c with stored := some st0, resets := 0 } : State Unit).pop.pushFront
            (.fetchDifference (gathered ++ ev.toArray))).queue = ⟨.fetchDifference (gathered ++ ev.toArray), none⟩ :: rest := by
          simp [State.pushFront, State.pop, State.rest, hq]
        have h := start_cost X spts store (s := ({ c with stored := some st0, resets := 0 } : State Unit).pop.pushFront
            (.fetchDifference (gathered ++ ev.toArray))) (by rw [hsq]; exact idle_cons rfl hidle)
          (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ hbar0)
          (fun hn => by simp [State.pushFront, State.pop] at hn)
        rw [hsq, qcost_eq_isum (idle_cons rfl hidle), isum_cons] at h
        have hg : startGain (⟨.fetchDifference (gathered ++ ev.toArray), none⟩ :: rest) = 6 := by
          cases rest <;> simp [startGain, Entry.isBarrier]
        rw [hg] at h; simp only [idleCost, appEntry] at h
        exact Nat.lt_of_le_of_lt (Nat.le_sub_of_add_le h) (by omega)
      | false =>
        have heq : c.onApplied (.difference false gathered st0) ev fp =
            ({ c with stored := some st0, resets := 0 } : State Unit).effectForHead
              (.endChain c.token (gathered ++ ev.toArray)) (.endChain c.token (gathered ++ ev.toArray)) := rfl
        rw [heq]
        have h := rowc_effect (c' := { c with stored := some st0, resets := 0 }) hq rfl hidle
          (.endChain c.token (gathered ++ ev.toArray)) (.endChain c.token (gathered ++ ev.toArray)) rfl X spts store
          (.inp (.committed t (.applied ev fp))) (by simp [appEntry, pollCost, backItem])
        rw [qcost_head X spts store _ hq hidle] at h
        exact h
    | prebuilt =>
      obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
      obtain ⟨b, hb⟩ := hsome (fun _ h => by cases h)
      have hhead : appEntry X spts store (.inp (.committed t (.applied ev fp)))
          ⟨.replayPrebuilt f0, some (.commit t .prebuilt)⟩ = 14 := by simp [appEntry, backItem]
      rw [hhead]
      have heq : c.onApplied .prebuilt ev fp = (c.pop.insertEvents ev.toArray).start := rfl
      rw [heq]
      obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue c.pop ev.toArray
      have h := start_cost' (s := c.pop.insertEvents ev.toArray) X spts store
        (idle_insertEvents _ _ (by rw [hpq]; exact hidle)) (by rw [hcnt, hpq]; exact hbar0)
        ⟨b, by rw [hsst]; simpa [State.pop] using hb⟩
      have hi := isum_insertEvents X c.pop ev.toArray
      rw [hpq] at hi
      exact Nat.lt_of_le_of_lt (Nat.le_trans h hi) (by omega)
  | rejected found =>
    obtain ⟨p, rfl⟩ := hrej found rfl
    have heq0 : c.onCommitted (.rejected (some p)) = c.onNotWritten after (some p) := by unfold State.onCommitted; rw [hq]
    rw [heq0]
    have hidle' : Idle ({ c.pop with stored := some p } : State Unit).queue := by simpa [hpq] using hidle
    cases after with
    | batch fu st0 =>
      obtain ⟨gs, src, rfl⟩ : ∃ gs src, op = .processBatch gs src := by cases op <;> simp [Entry.valid] at hv ⊢
      have hhead : appEntry X spts store (.inp (.committed t (.rejected (some p))))
          ⟨.processBatch gs src, some (.commit t (.batch fu st0))⟩ = X + 99 := by simp [appEntry, backItem]
      rw [hhead]
      have heq : c.onNotWritten (.batch fu st0) (some p) = ({ c.pop with stored := some p } : State Unit).restart #[] := rfl
      rw [heq]
      have h := restart_cost (s := ({ c.pop with stored := some p } : State Unit)) X spts store #[] hidle' ⟨p, rfl⟩
      have hq2 : ({ c.pop with stored := some p } : State Unit).queue = rest := hpq
      rw [hq2] at h
      exact Nat.lt_of_le_of_lt h (by omega)
    | difference isSlice gathered st0 =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      have hhead : appEntry X spts store (.inp (.committed t (.rejected (some p))))
          ⟨.fetchDifference ev0, some (.commit t (.difference isSlice gathered st0))⟩ = X + 75 := by
        simp [appEntry, pollCost]
      rw [hhead]
      have heq : c.onNotWritten (.difference isSlice gathered st0) (some p) =
          ({ c.pop with stored := some p, resets := 0 } : State Unit).restart gathered := rfl
      rw [heq]
      have h := restart_cost (s := ({ c.pop with stored := some p, resets := 0 } : State Unit)) X spts store gathered
        (by simpa [hpq] using hidle) ⟨p, rfl⟩
      have hq2 : ({ c.pop with stored := some p, resets := 0 } : State Unit).queue = rest := hpq
      rw [hq2] at h
      exact Nat.lt_of_le_of_lt h (by omega)
    | prebuilt =>
      obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
      have hhead : appEntry X spts store (.inp (.committed t (.rejected (some p))))
          ⟨.replayPrebuilt f0, some (.commit t .prebuilt)⟩ = 14 := by simp [appEntry, backItem]
      rw [hhead]
      have heq : c.onNotWritten .prebuilt (some p) = ({ c.pop with stored := some p } : State Unit).start := rfl
      rw [heq]
      have h := start_cost' (s := ({ c.pop with stored := some p } : State Unit)) X spts store hidle'
        (by simpa [hpq] using hbar0) ⟨p, rfl⟩
      have hq2 : ({ c.pop with stored := some p } : State Unit).queue = rest := hpq
      rw [hq2] at h
      exact Nat.lt_of_le_of_lt h (by omega)

/-! ### Facts about answers -/

/-- A server's answer to a getDifference: differenceTooLong, or one with a plan. -/
theorem difference_kinds {s₀ : Server} {limits : Limits} {b : AccountState} {l : Option Nat} {a : Answer Unit}
    (h : (s₀.difference limits b.pts l).toAnswer = some a) :
    (∃ P, a = .differenceTooLong P ∧ b.pts < P ∧ P = s₀.pts) ∨ (differencePlan b a).isSome := by
  unfold Server.difference at h
  by_cases hge : b.pts ≥ s₀.pts
  · rw [ite_true_of hge] at h; simp only [WireAnswer.toAnswer, Option.some.injEq] at h; subst h
    right; simp [differencePlan]
  · rw [ite_false_of hge] at h
    by_cases htl : isTooLong (s₀.pts - b.pts) l = true
    · rw [if_pos htl] at h; simp only [WireAnswer.toAnswer, Option.some.injEq] at h; subst h
      left; exact ⟨_, rfl, by omega, rfl⟩
    · rw [if_neg htl] at h; dsimp only at h
      split at h <;> simp only [WireAnswer.toAnswer, Option.some.injEq] at h <;> subst h <;> right <;>
        simp [differencePlan]

theorem runningReplyPts_eq (r : Running Unit) : runningReplyPts r = r.replyPts? := by
  cases r <;> rfl

/-! ### The app's core takes the input on its way: the measure drops -/

open SyncCore.Account.ReplyProofs SyncCore.Account.ReplyQProofs in
/-- What a core step starts holds reply pts at or above the floor: they are the old head's or the input's. -/
theorem step_replies_floor {w : World} (inv : Inv w) {c : State Unit} (hcore : w.core = some c) {inp : Input Unit}
    (hin : ∀ t a, inp = .answered t a → inp ∈ w.inbox)
    (hgen : ∀ gs src, inp = .pushed gs src → Genuine w.server gs) :
    ∀ P ∈ queueReplies (c.step inp).state.queue ++ (c.step inp).effects.toList.filterMap effectReplyPts,
      w.floor ≤ P := by
  have ci := inv.app.inv c hcore
  have em := emits_step ci.queue ci.wf inp hgen
  have hRQ : RQ (fun P => w.floor ≤ P) c := by
    intro e he r hr P hP
    apply floor_le_reply
    refine mem_replies.mpr (.inl ?_)
    simp only [hcore, Option.map_some, Option.getD_some]
    exact List.mem_filterMap.mpr ⟨e, he, by rw [hr]; simp only [Option.bind_some, runningReplyPts_eq]; exact hP⟩
  have hinp : ∀ t a P, inp = .answered t a → inputReplyPts (.answered t a) = some P → w.floor ≤ P := by
    intro t a P h hP
    have hin' := hin t a h
    subst h
    exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hin', hP⟩)))))
  have cq := cq_step (Q := fun P => w.floor ≤ P) c inp (fun t P h _ _ _ _ _ => hinp t _ P h rfl)
    (fun t st h => hinp t _ st.pts h rfl) hRQ
  intro P hP
  rcases List.mem_append.mp hP with hP | hP
  · obtain ⟨e, he, heP⟩ := List.mem_filterMap.mp hP
    cases hr : e.running with
    | none => rw [hr] at heP; cases heP
    | some r =>
      rw [hr] at heP; simp only [Option.bind_some, runningReplyPts_eq] at heP
      exact cq.1 e he r hr P heP
  · obtain ⟨e, he, heP⟩ := List.mem_filterMap.mp hP
    cases e with
    | resetAccount t P' =>
      simp only [effectReplyPts, Option.some.injEq] at heP; subst heP
      exact cq.2 _ (Array.mem_toList_iff.mp he) _ _ rfl
    | firstLaunchCommit t b st =>
      -- a first launch's commit the step sends is its new head's
      simp only [effectReplyPts, Option.some.injEq] at heP; subst heP
      obtain ⟨ρ, hρ, hmt⟩ := em.running _ (Array.mem_toList_iff.mp he) (by simp [Effect.token?])
      cases ρ with
      | firstLaunchCommit t' b' st' f' =>
        obtain ⟨_, _, rfl⟩ := hmt
        obtain ⟨op, rest, hq⟩ := head_of_running hρ
        exact cq.1 _ (by rw [hq]; exact List.mem_cons_self ..) _ rfl _ rfl
      | _ => simp [Matches] at hmt
    | _ => simp [effectReplyPts] at heP

theorem measure_deliverStep {w : World} (L : LInv w) (B : LInbox w) (G : LGS w) {c : State Unit}
    (hcore : w.core = some c) {k : Nat} {inp : Input Unit} (hk : w.inbox[k]? = some inp) :
    ({ w with inbox := w.inbox.eraseIdx k }.feed inp).measure < w.measure := by
  have hmem : inp ∈ w.inbox := List.mem_of_getElem? hk
  have ci := L.inv.app.inv c hcore
  have lc := L.core c hcore
  refine measure_deliver L B hcore hk (step_replies_floor L.inv hcore (fun _ _ _ => hmem)
    (fun gs src h => by subst h; have := L.inv.app.tokens _ hmem; simp [Input.token?] at this)) ?_
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens inp hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hin : (t, cls) ∈ w.items := mem_items.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨inp, hmem, hitem⟩))))
  obtain ⟨ρ, hrun, hρ⟩ := lc.items _ hin
  simp only [Prod.mk.injEq] at hρ; obtain ⟨rfl, rfl⟩ := hρ
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  have haw := awaits_of_running hrun
  have hok := B.ok inp hmem
  have hbar := lc.barriers
  have hwf := ci.wf
  -- the step, by what the head waits for
  cases inp with
  | pollInputs t' inputs =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .readInputs t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.step (.pollInputs t' inputs) = c.onPollInputs inputs := by
      simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    cases hp : inputs.stored with
    | some p => exact rowc_read hwf hq hp _ _ _
    | none => exact rowc_readNone hwf hq hp _ _ _
  | answered t' a =>
    obtain ⟨t0, r, f, rfl⟩ : ∃ t0 r f, ρ = .request t0 r f := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.step (.answered t' a) = c.onAnswered a := by
      simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    refine rowc_answered hwf hq (L.noAuthDup _ a hmem) _ _ _ ?_ ?_ ?_
    · intro b l hr; subst hr
      rcases ci.answers _ a hmem b l f hrun with (⟨e, he⟩ | ⟨st, he⟩) | ⟨shape, s₀, _, _, hd⟩
      · exact .inl (.inl ⟨e, he⟩)
      · exact .inl (.inr ⟨st, he⟩)
      · rcases difference_kinds hd with ⟨P, hP, _, _⟩ | h
        · exact .inr (.inl ⟨P, hP⟩)
        · exact .inr (.inr h)
    · intro rl al hr; subst hr; exact G c hcore _ a f rl al hmem hrun
    · intro P hP b l hr; subst hr; subst hP
      have hfl : w.floor ≤ P :=
        floor_le_reply (mem_replies.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hmem, rfl⟩)))))
      have hPle : P ≤ w.server.pts := ci.tooLong _ P hmem
      have hst := floor_le_store w
      unfold staleOf World.gapF
      split
      · rename_i hs
        rcases ci.answers _ _ hmem b l f hrun with (⟨e, he⟩ | ⟨_, he⟩) | ⟨shape, s₀, _, _, hd⟩
        · cases he
        · cases he
        · rcases difference_kinds hd with ⟨P', hP', hlt, _⟩ | h
          · simp only [Answer.differenceTooLong.injEq] at hP'; subst hP'
            have hbs : b.pts = w.store.pts := by
              have := congrArg (fun o => (o.map (·.pts)).getD 0) hs; simpa [Store.pts] using this
            omega
          · simp [differencePlan] at h
      · omega
  | committed t' res =>
    obtain ⟨t0, after, rfl⟩ : ∃ t0 after, ρ = .commit t0 after := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    have heq : c.step (.committed t' res) = c.onCommitted res := by
      simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    refine rowc_committed hwf hq hv hbar (fun hop => stored_of_head lc hq hop) ?_ ?_ _ _ _
    · intro h; subst h; exact hok
    · intro f h; subst h; obtain ⟨p, hp, _, _⟩ := hok; exact ⟨p, hp⟩
  | timerFired t' =>
    have hcls : ρ.cls = .timer := by
      simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hitem; exact hitem.2.symm
    simp only [Input.token?, Option.some.injEq] at ht; subst ht
    have heq : c.step (.timerFired ρ.token) = c.onTimer := by simp only [State.step]; simp [haw]
    rw [heq]
    exact rowc_timer hwf hq hv hcls hbar (fun _ hop => stored_of_head lc hq hop) (fun _ _ => trivial) _ _ _
      (fun hop => stored_of_head lc hq (fun ev h => by rw [hop] at h; cases h))
  | resetDone t' st =>
    have hcls : ρ.cls = .reset := by
      simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hitem; exact hitem.2.symm
    cases ρ with
    | reset t0 P =>
      simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      have heq : c.step (.resetDone t' st) = c.onResetDone st := by
        simp only [State.step, Running.token] at haw ⊢; simp [haw]
      rw [heq]; exact rowc_resetDone hwf hq hbar st _ _ _
    | firstLaunchCommit t0 st0 f0 =>
      simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      have heq : c.step (.resetDone t' st) = c.onResetDone st := by
        simp only [State.step, Running.token] at haw ⊢; simp [haw]
      rw [heq]; exact rowc_firstLaunchDone hwf hq hbar st _ _ _
    | _ => simp [Running.cls] at hcls
  | dispatched t' inc =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .dispatch t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨ev, rfl⟩ : ∃ ev, op = .dispatchEvents ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.step (.dispatched t' inc) = c.onDispatched inc := by
      simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]; exact rowc_dispatched hwf hq hbar (stored_of_head lc hq (fun _ h => by cases h)) inc _ _ _
  | chainEnded t' taken =>
    obtain ⟨t0, evs, rfl⟩ : ∃ t0 evs, ρ = .endChain t0 evs := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.step (.chainEnded t' taken) = c.onChainEnded taken := by
      simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]; exact rowc_chainEnded hwf hq hbar (stored_of_basis lc hq (by simp [NoBasis])) taken _ _ _
  | customDone t' =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .custom t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨id, rfl⟩ : ∃ id, op = .custom id := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.step (.customDone t') = c.onCustomDone := by simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]; exact rowc_customDone hwf hq hbar (stored_of_head lc hq (fun _ h => by cases h)) _ _ _
  | probed t' =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .probe t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨subs, inc, rfl⟩ : ∃ subs inc, op = .stateBarrier subs inc := by cases op <;> simp [Entry.valid] at hv ⊢
    have heq : c.step (.probed t') = c.onProbed := by simp only [State.step, Running.token] at haw ⊢; simp [haw]
    rw [heq]; exact rowc_probed hwf hq hbar (stored_of_head lc hq (fun _ h => by cases h)) _ _ _
  | _ => simp [Input.token?] at ht

/-! ### Steps that move the app's item -/

theorem appItem_timer {w : World} (inv : Inv w) (B : LInbox w) {t : Token} (ht : t ∈ w.timers) : w.appItem = .timer := by
  have h1 := B.one; rw [items_len] at h1
  have hm := one_le_length ht
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hR : w.requests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.inbox = [] := inbox_nil_of_items inv (by omega)
  obtain ⟨t', T, hT⟩ : ∃ t' T, w.timers = t' :: T := by
    cases hT : w.timers with
    | nil => rw [hT] at ht; cases ht
    | cons t' T => exact ⟨t', T, rfl⟩
  unfold World.appItem; rw [hR, hI, hT]; exact itemOf_timer hE t' T _ _ _ _

theorem appItem_rst {w : World} (inv : Inv w) (B : LInbox w) {x : Token × Nat} (hx : x ∈ w.accountResets) :
    w.appItem = .rst x.2 := by
  have h1 := B.one; rw [items_len] at h1
  have hm := one_le_length hx
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hR : w.requests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.inbox = [] := inbox_nil_of_items inv (by omega)
  have hT : w.timers = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hS := len_one hx (by omega)
  unfold World.appItem; rw [hR, hI, hT, hS]; exact itemOf_rst hE x [] _ _ _

theorem appItem_rans {w : World} (inv : Inv w) (B : LInbox w) {x : Token × Nat × List ResetTop}
    (hx : x ∈ w.accountResetAnswers) : w.appItem = .rans x.2.1 := by
  have h1 := B.one; rw [items_len] at h1
  have hm := one_le_length hx
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hR : w.requests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.inbox = [] := inbox_nil_of_items inv (by omega)
  have hT : w.timers = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hS : w.accountResets = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hA := len_one hx (by omega)
  unfold World.appItem; rw [hR, hI, hT, hS, hA]; exact itemOf_rans hE x [] _ _

theorem appItem_fst {w : World} (inv : Inv w) (B : LInbox w) {x : Token × AccountState} (hx : x ∈ w.firstLaunches) :
    w.appItem = .fst := by
  have h1 := B.one; rw [items_len] at h1
  have hm := one_le_length hx
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hR : w.requests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.inbox = [] := inbox_nil_of_items inv (by omega)
  have hT : w.timers = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hS : w.accountResets = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hA : w.accountResetAnswers = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hF := len_one hx (by omega)
  unfold World.appItem; rw [hR, hI, hT, hS, hA, hF]; exact itemOf_fst hE x [] _

theorem appItem_fans {w : World} (inv : Inv w) (B : LInbox w) {x : Token × AccountState × List ResetTop}
    (hx : x ∈ w.firstLaunchAnswers) : w.appItem = .fans := by
  have h1 := B.one; rw [items_len] at h1
  have hm := one_le_length hx
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hR : w.requests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.inbox = [] := inbox_nil_of_items inv (by omega)
  have hT : w.timers = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hS : w.accountResets = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hA : w.accountResetAnswers = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hF : w.firstLaunches = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hFA := len_one hx (by omega)
  unfold World.appItem; rw [hR, hI, hT, hS, hA, hF, hFA]; exact itemOf_fans hE x []

theorem extCost_congr {w W : World} (he : W.ext = w.ext) (hi : W.extItem = w.extItem)
    (hs : W.store.state = w.store.state) (hv : W.server.pts = w.server.pts) : W.extCost = w.extCost := by
  simp only [World.extCost, World.gapS, Store.pts, he, hi, hs, hv]

/-- A step that moves only the app's item (and maybe drops a quiet effect): its head's cost with the new item, and
the quiet effects, are below the old. -/
theorem measure_item_step {w W : World} {c : State Unit} (hcore : w.core = some c) (hcoreW : W.core = some c)
    (hstore : W.store.state = w.store.state) (hserver : W.server.pts = w.server.pts) (hext : W.extCost = w.extCost)
    (hpush : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets) (hfloor : w.floor ≤ W.floor)
    (hqe : quiet W.extEffects = quiet w.extEffects) {hd : Entry Unit} {tl : List (Entry Unit)}
    (hq : c.queue = hd :: tl) (hidle : Idle tl)
    (h : appEntry (64 * w.gapF) w.server.pts w.store.state W.appItem hd + quiet W.effects <
      appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem hd + quiet w.effects) :
    W.measure < w.measure := by
  have hg : W.gapF ≤ w.gapF := gapF_le hserver hfloor
  have happ : W.appCost ≤ appEntry (64 * w.gapF) w.server.pts w.store.state W.appItem hd + isum (64 * w.gapF) tl := by
    rw [appCost_some hcoreW, hserver, hstore, ← qcost_head _ _ _ _ hq hidle]
    exact qcost_mono (Nat.mul_le_mul_left _ hg) _ _ _ _
  have happ' : w.appCost = appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem hd + isum (64 * w.gapF) tl := by
    rw [appCost_some hcore, qcost_head _ _ _ _ hq hidle]
  have hpush' : (W.pushes.length + W.owedResets) * (64 * W.gapF + 144) ≤
      (w.pushes.length + w.owedResets) * (64 * w.gapF + 144) := by
    rw [hpush]; exact Nat.mul_le_mul_left _ (by omega)
  unfold World.measure
  omega

/-- Appending an input to the inbox adds at most its reply pts. -/
theorem replies_inbox_append {w W : World} {x : Input Unit} {P : Nat} (hP : P ∈ W.replies) (hc : W.core = w.core)
    (he : W.effects = w.effects) (hi : W.inbox = w.inbox ++ [x]) (hr : W.accountResets = w.accountResets)
    (ha : W.accountResetAnswers = w.accountResetAnswers) (hfl : W.firstLaunches = w.firstLaunches)
    (hfa : W.firstLaunchAnswers = w.firstLaunchAnswers) : P ∈ w.replies ∨ inputReplyPts x = some P := by
  rcases mem_replies.mp hP with h | h | h | h | h | h | h
  · rw [hc] at h; exact .inl (mem_replies.mpr (.inl h))
  · rw [he] at h; exact .inl (mem_replies.mpr (.inr (.inl h)))
  · rw [hi, List.filterMap_append, List.mem_append] at h
    rcases h with h | h
    · exact .inl (mem_replies.mpr (.inr (.inr (.inl h))))
    · obtain ⟨y, hy, hyP⟩ := List.mem_filterMap.mp h
      rw [List.mem_singleton] at hy; subst hy; exact .inr hyP
  · rw [hr] at h; exact .inl (mem_replies.mpr (.inr (.inr (.inr (.inl h)))))
  · rw [ha] at h; exact .inl (mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h))))))
  · rw [hfl] at h; exact .inl (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl h)))))))
  · rw [hfa] at h; exact .inl (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr h)))))))

theorem core_of_item {w : World} (inv : Inv w) {x : Token × Cls} (h : x ∈ w.items) : ∃ c, w.core = some c := by
  cases hc : w.core with
  | some c => exact ⟨c, rfl⟩
  | none => rw [items_nil_of_down inv hc] at h; cases h

/-- The running head that waits for the app's item `(t, k)`, with its op. -/
theorem head_of_item {w : World} (L : LInv w) {c : State Unit} (hcore : w.core = some c) {t : Token} {k : Cls}
    (h : (t, k) ∈ w.items) : ∃ ρ op rest, c.running? = some ρ ∧ c.queue = ⟨op, some ρ⟩ :: rest ∧ ρ.token = t ∧
      ρ.cls = k ∧ (⟨op, some ρ⟩ : Entry Unit).valid ∧ Idle rest := by
  have lc := L.core c hcore
  obtain ⟨ρ, hrun, hρ⟩ := lc.items _ h
  simp only [Prod.mk.injEq] at hρ
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  exact ⟨ρ, op, rest, hrun, hq, hρ.1.symm, hρ.2.symm, lc.valid _ (by rw [hq]; exact List.mem_cons_self ..),
    idle_rest (L.inv.app.inv c hcore).wf hq⟩

theorem measure_answer {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {t : Token} {r : Request}
    (hr : w.requests[i]? = some (t, r)) {s' : Server} {a : Answer Unit} (hans : w.answerOf r = some (s', a)) :
    ({ w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t a] } : World).measure <
      w.measure := by
  obtain ⟨hs, hdiff⟩ := answerOf_spec hans
  subst hs
  have hmem : (t, r) ∈ w.requests := List.mem_of_getElem? hr
  have hin : (t, Cls.req) ∈ w.items := mem_items.mpr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, htok, hcls, hv, hidle⟩ := head_of_item L hcore hin
  have hW := inv_answer L.inv hr hans
  have BW := linbox_reply B hr w.server a
  have hiW := (appItem_inp hW BW (show Input.answered t a ∈ w.inbox ++ [.answered t a] by simp)).1
  have hiw := (appItem_req L.inv B hmem).1
  refine measure_item_step hcore hcore rfl rfl (extCost_congr rfl rfl rfl rfl) rfl ?_ rfl hq hidle ?_
  · refine floor_mono (floor_le_store w) ?_
    intro P hP
    rcases replies_inbox_append (w := w) (x := .answered t a) hP rfl rfl rfl rfl rfl rfl rfl with h | h
    · exact floor_le_reply h
    · -- the new answer: a differenceTooLong or a state carries the server's pts, at least the store's
      cases a with
      | firstPage st =>
        simp only [inputReplyPts, Option.some.injEq] at h; subst h
        rw [answerOf_state_eq hans]; exact Nat.le_trans (floor_le_store w) L.inv.store.ptsLe
      | differenceTooLong P' =>
        simp only [inputReplyPts, Option.some.injEq] at h; subst h
        cases r with
        | firstPage _ _ => simp [World.answerOf, Request.wire, Server.answer, WireAnswer.toAnswer] at hans
        | getDifference b l =>
          have hd := hdiff b l rfl
          unfold Server.difference at hd
          split at hd
          · simp [WireAnswer.toAnswer] at hd
          · split at hd
            · simp only [WireAnswer.toAnswer, Option.some.injEq, Answer.differenceTooLong.injEq] at hd; subst hd
              exact Nat.le_trans (floor_le_store w) L.inv.store.ptsLe
            · dsimp only at hd; split at hd <;> simp [WireAnswer.toAnswer] at hd
      | _ => simp [inputReplyPts] at h
  · rw [hiW, hiw]
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by
      cases ρ <;> simp [Running.cls] at hcls <;> cases op <;> simp [Entry.valid] at hv ⊢
    cases ρ <;> simp [Running.cls] at hcls
    rename_i t0 r0 f0
    have ht0 : t0 = t := by simpa [Running.token] using htok
    subst ht0
    have hrr : r = r0 := (L.inv.app.inv c hcore).requests t0 r hmem r0 f0 hrun
    subst hrr
    cases r with
    | firstPage rl al =>
      -- the first launch's batch: its request, then its answer (M8b)
      obtain ⟨st, rfl⟩ := answerOf_getState hans
      simp [appEntry, pollCost, batchItem]
    | getDifference b l =>
      have hext : ansExtra w.server.pts a = 0 := by
        have hd := hdiff b l rfl
        unfold Server.difference at hd
        split at hd
        · simp [WireAnswer.toAnswer] at hd; subst hd; rfl
        · split at hd
          · simp only [WireAnswer.toAnswer, Option.some.injEq] at hd; subst hd; simp [ansExtra]
          · dsimp only at hd; split at hd <;> simp [WireAnswer.toAnswer] at hd <;> subst hd <;> rfl
      simp [appEntry, pollCost, reqItem, hext]

theorem measure_fire {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {t : Token} (ht : w.timers[i]? = some t) :
    ({ w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] } : World).measure < w.measure := by
  have hmem : t ∈ w.timers := List.mem_of_getElem? ht
  have hin : (t, Cls.timer) ∈ w.items := mem_items.mpr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, htok, hcls, hv, hidle⟩ := head_of_item L hcore hin
  have hW : Inv ({ w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] } : World) :=
    ⟨L.inv.shape, L.inv.store, L.inv.pushes, proc_fire L.inv.app ht, L.inv.ext, L.inv.resets⟩
  have hiW := (appItem_inp hW (linbox_fire B ht) (show Input.timerFired t ∈ w.inbox ++ [.timerFired t] by simp)).1
  have hiw := appItem_timer L.inv B hmem
  refine measure_item_step hcore hcore rfl rfl (extCost_congr rfl rfl rfl rfl) rfl ?_ rfl hq hidle ?_
  · refine floor_mono (floor_le_store w) fun P hP => ?_
    rcases replies_inbox_append (w := w) (x := .timerFired t) hP rfl rfl rfl rfl rfl rfl rfl with h | h
    · exact floor_le_reply h
    · simp [inputReplyPts] at h
  · rw [hiW, hiw]
    cases ρ with
    | timer t0 => cases op <;> simp [Entry.valid] at hv <;> simp [appEntry, timerItem]
    | retry t0 r0 f0 =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      cases r0 <;> simp [appEntry, pollCost, timerItem]
    | resetWait t0 P =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, pollCost, timerItem]
    | _ => simp [Running.cls] at hcls

theorem measure_answerReset {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {x : Token × Nat}
    (hx : w.accountResets[i]? = some x) :
    ({ w with accountResets := w.accountResets.eraseIdx i,
               accountResetAnswers := w.accountResetAnswers ++ [(x.1, x.2, w.resetTops)] } : World).measure <
      w.measure := by
  have hmem : x ∈ w.accountResets := List.mem_of_getElem? hx
  have hin : (x.1, Cls.reset) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩))))))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, htok, hcls, hv, hidle⟩ := head_of_item L hcore hin
  have hW := inv_answerReset L.inv hx
  have hiW := appItem_rans hW (linbox_answerReset B hx w.resetTops w.server w.chan)
    (show (x.1, x.2, w.resetTops) ∈ w.accountResetAnswers ++ [(x.1, x.2, w.resetTops)] by simp)
  have hiw := appItem_rst L.inv B hmem
  refine measure_item_step hcore hcore rfl rfl (extCost_congr rfl rfl rfl rfl) rfl ?_ rfl hq hidle ?_
  · refine floor_mono (floor_le_store w) fun P hP => floor_le_reply ?_
    rcases mem_replies.mp hP with h | h | h | h | h | h | h
    · exact mem_replies.mpr (.inl h)
    · exact mem_replies.mpr (.inr (.inl h))
    · exact mem_replies.mpr (.inr (.inr (.inl h)))
    · exact mem_replies.mpr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_,
        mem_eraseIdx (List.mem_map.mp h).choose_spec.1, (List.mem_map.mp h).choose_spec.2⟩)))))
    · simp only [List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_singleton] at h
      rcases h with h | h
      · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h)))))
      · exact mem_replies.mpr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨x, hmem, h.symm⟩)))))
    · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl h))))))
    · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr h))))))
  · rw [hiW, hiw]
    cases ρ <;> simp [Running.cls] at hcls
    all_goals
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, pollCost]

/-- The server's delivery marks the reset's answer sets leave its pts. -/
theorem pts_fold_delivered (l : List (Nat × Nat × ResetTop)) (s : Server) :
    (l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) s).pts = s.pts := by
  induction l generalizing s with
  | nil => rfl
  | cons d rest ih => simp only [List.foldl_cons]; rw [ih]; split <;> rfl

/-- The batch's state answered (M8b): its request's item moves to the state, which waits for its pages. -/
theorem measure_answerBatch {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {t : Token} {r : Request}
    (hr : w.requests[i]? = some (t, r)) {s' : Server} {st : AccountState}
    (hans : w.answerOf r = some (s', .firstPage st)) :
    ({ w with server := s', requests := w.requests.eraseIdx i,
              firstLaunches := w.firstLaunches ++ [(t, st)] } : World).measure < w.measure := by
  obtain ⟨hs, hdiff⟩ := answerOf_spec hans
  subst hs
  have hmem : (t, r) ∈ w.requests := List.mem_of_getElem? hr
  have hin : (t, Cls.req) ∈ w.items := mem_items.mpr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, htok, hcls, hv, hidle⟩ := head_of_item L hcore hin
  have hW := inv_answerBatch L.inv hr hans
  have BW := linbox_answerBatch B hr w.server st
  have hiW := appItem_fst hW BW (show (t, st) ∈ w.firstLaunches ++ [(t, st)] by simp)
  have hiw := (appItem_req L.inv B hmem).1
  refine measure_item_step hcore hcore rfl rfl (extCost_congr rfl rfl rfl rfl) rfl ?_ rfl hq hidle ?_
  · refine floor_mono (floor_le_store w) fun P hP => ?_
    rcases mem_replies.mp hP with h | h | h | h | h | h | h
    · exact floor_le_reply (mem_replies.mpr (.inl h))
    · exact floor_le_reply (mem_replies.mpr (.inr (.inl h)))
    · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inl h))))
    · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inl h)))))
    · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h))))))
    · have h' : P ∈ (w.firstLaunches ++ [(t, st)]).map (·.2.pts) := h
      rw [List.map_append, List.mem_append] at h'
      rcases h' with h' | h'
      · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl h')))))))
      · simp only [List.map_cons, List.map_nil, List.mem_singleton] at h'; subst h'
        rw [answerOf_state_eq hans]; exact Nat.le_trans (floor_le_store w) L.inv.store.ptsLe
    · exact floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr h)))))))
  · rw [hiW, hiw]
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by
      cases ρ <;> simp [Running.cls] at hcls <;> cases op <;> simp [Entry.valid] at hv ⊢
    cases ρ <;> simp [Running.cls] at hcls
    rename_i t0 r0 f0
    have ht0 : t0 = t := by simpa [Running.token] using htok
    subst ht0
    have hrr : r = r0 := (L.inv.app.inv c hcore).requests t0 r hmem r0 f0 hrun
    subst hrr
    cases r with
    | firstPage rl al => simp [appEntry, pollCost, batchItem]
    | getDifference b l =>
      have hd := hdiff b l rfl
      unfold Server.difference at hd
      split at hd
      · simp [WireAnswer.toAnswer] at hd
      · split at hd
        · simp [WireAnswer.toAnswer] at hd
        · dsimp only at hd; split at hd <;> simp [WireAnswer.toAnswer] at hd

/-- A first launch's batch's pages (M8b): the state's item (`fst`) moves to its answer in the inbox; the pages and the
channels' delivery marks are not the account's. -/
theorem measure_answerFirstPages {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {x : Token × AccountState}
    (hx : w.firstLaunches[i]? = some x) :
    (answerFirstW w i x (w.batchPages ++ [(x.1, x.2, w.resetTops, w.resetChannelDialogs)])
      (w.resetChannelDialogs.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server)
        w.server)).measure < w.measure := by
  have hmem : x ∈ w.firstLaunches := List.mem_of_getElem? hx
  have hin : (x.1, Cls.req) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩))))))))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, htok, hcls, hv, hidle⟩ := head_of_item L hcore hin
  have hW : Inv (answerFirstW w i x (w.batchPages ++ [(x.1, x.2, w.resetTops, w.resetChannelDialogs)])
      (w.resetChannelDialogs.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server)
        w.server)) :=
    inv_marks (inv_answerFirstPages L.inv hx) (marks_setDelivered_listed _ _)
  have BW := linbox_answerFirstPages B hx (w.batchPages ++ [(x.1, x.2, w.resetTops, w.resetChannelDialogs)])
    (w.resetChannelDialogs.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server)
      w.server)
  have hiW := (appItem_inp hW BW (show Input.answered x.1 (.firstPage x.2) ∈ w.inbox ++ [.answered x.1 (.firstPage x.2)]
    by simp)).1
  have hiw := appItem_fst L.inv B hmem
  refine measure_item_step hcore hcore rfl (pts_fold_delivered _ _) (extCost_congr rfl rfl rfl (pts_fold_delivered _ _))
    rfl ?_ rfl hq hidle ?_
  · refine floor_mono (floor_le_store w) fun P hP => floor_le_reply ?_
    rcases mem_replies.mp hP with h | h | h | h | h | h | h
    · exact mem_replies.mpr (.inl h)
    · exact mem_replies.mpr (.inr (.inl h))
    · have h' : P ∈ (w.inbox ++ [Input.answered x.1 (.firstPage x.2)]).filterMap inputReplyPts := h
      rw [List.filterMap_append, List.mem_append] at h'
      rcases h' with h' | h'
      · exact mem_replies.mpr (.inr (.inr (.inl h')))
      · obtain ⟨y, hy, hyP⟩ := List.mem_filterMap.mp h'
        rw [List.mem_singleton] at hy; subst hy
        simp only [inputReplyPts, Option.some.injEq] at hyP; subst hyP
        exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨x, hmem, rfl⟩)))))))
    · exact mem_replies.mpr (.inr (.inr (.inr (.inl h))))
    · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h)))))
    · have h' : P ∈ (w.firstLaunches.eraseIdx i).map (·.2.pts) := h
      obtain ⟨y, hy, hyP⟩ := List.mem_map.mp h'
      exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨y, mem_eraseIdx hy, hyP⟩)))))))
    · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr h))))))
  · rw [hiW, hiw]
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by
      cases ρ <;> simp [Running.cls] at hcls <;> cases op <;> simp [Entry.valid] at hv ⊢
    cases ρ <;> simp [Running.cls] at hcls
    rename_i t0 r0 f0
    cases r0 <;> simp [appEntry, pollCost, reqItem, batchItem, ansExtra, answerFirstW]

theorem find_erase_tokenless {E : List (Effect Unit)} {i : Nat} {e : Effect Unit} (he : E[i]? = some e)
    (ht : e.token? = none) : (E.eraseIdx i).find? (·.token?.isSome) = E.find? (·.token?.isSome) := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at he
  rw [h2, h1, List.find?_append, List.find?_append, List.find?_cons]
  simp [ht]

theorem quiet_erase {E : List (Effect Unit)} {i : Nat} {e : Effect Unit} (he : E[i]? = some e) :
    quiet (E.eraseIdx i) + (if e.token?.isNone then 1 else 0) = quiet E := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at he
  rw [h2, h1]; simp only [quiet, List.filter_append, List.filter_cons, List.length_append]
  split <;> simp <;> omega

/-- A quiet effect performed (a status, a barrier passed): the world is as it was, less that effect. -/
theorem measure_perform_quiet {w : World} {i : Nat} {e : Effect Unit} (he : w.effects[i]? = some e)
    (ht : e.token? = none) (hW : { w with effects := w.effects.eraseIdx i }.performEffect e =
      ({ w with effects := w.effects.eraseIdx i } : World)) :
    ({ w with effects := w.effects.eraseIdx i }.performEffect e).measure < w.measure := by
  rw [hW]
  have hitem : ({ w with effects := w.effects.eraseIdx i } : World).appItem = w.appItem := by
    simp only [World.appItem, itemOf, find_erase_tokenless he ht]
  have hfl : ({ w with effects := w.effects.eraseIdx i } : World).floor = w.floor := by
    have hr : ({ w with effects := w.effects.eraseIdx i } : World).replies = w.replies := by
      obtain ⟨l1, l2, h1, h2⟩ := split_at he
      have : effectReplyPts e = none := by cases e <;> simp_all [Effect.token?, effectReplyPts]
      simp only [World.replies, h2]; rw [h1]; simp [List.filterMap_append, this]
    simp only [floor_eq, hr]
  have hq := quiet_erase he
  simp only [ht, Option.isNone_none, ite_true] at hq
  unfold World.measure World.appCost World.gapF
  simp only [hitem, hfl]
  have hext : ({ w with effects := w.effects.eraseIdx i } : World).extCost = w.extCost := rfl
  rw [hext]
  omega

/-- The reply pts outside the cores' queues and the effects. -/
def _root_.Model.World.restReplies (W : World) : List Nat :=
  W.inbox.filterMap inputReplyPts ++ W.accountResets.map (·.2) ++ W.accountResetAnswers.map (·.2.1) ++
    W.firstLaunches.map (·.2.pts) ++ W.firstLaunchAnswers.map (·.2.1.pts)

/-- The replies after an effect is erased and its item moves to another list keeping its reply pts. -/
theorem replies_perform {w : World} {i : Nat} {e : Effect Unit} (he : w.effects[i]? = some e) {W : World}
    (hc : W.core = w.core) (hE : W.effects = w.effects.eraseIdx i)
    (hrest : ∀ P, P ∈ W.restReplies → P ∈ w.replies) : ∀ P ∈ W.replies, P ∈ w.replies := by
  intro P hP
  rcases mem_replies.mp hP with h | h | h | h | h | h | h
  · rw [hc] at h; exact mem_replies.mpr (.inl h)
  · rw [hE] at h
    obtain ⟨x, hx, hxP⟩ := List.mem_filterMap.mp h
    exact mem_replies.mpr (.inr (.inl (List.mem_filterMap.mpr ⟨x, mem_eraseIdx hx, hxP⟩)))
  all_goals exact hrest P (by simp only [World.restReplies, List.mem_append]; simp [h])

theorem rest_same (w : World) : ∀ P, P ∈ w.restReplies → P ∈ w.replies := by
  intro P hP
  simp only [World.restReplies, List.mem_append] at hP
  rcases hP with (((h | h) | h) | h) | h
  · exact mem_replies.mpr (.inr (.inr (.inl h)))
  · exact mem_replies.mpr (.inr (.inr (.inr (.inl h))))
  · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h)))))
  · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl h))))))
  · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr h))))))

theorem rest_inbox (w : World) {x : Input Unit} (hx : inputReplyPts x = none) :
    ∀ P, P ∈ ({ w with inbox := w.inbox ++ [x] } : World).restReplies → P ∈ w.replies := by
  intro P hP
  simp only [World.restReplies] at hP
  rw [List.filterMap_append, List.filterMap_cons, hx, List.filterMap_nil, List.append_nil] at hP
  exact rest_same w P hP

theorem measure_perform_token {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {e : Effect Unit}
    (he : w.effects[i]? = some e) (ht : e.token?.isSome = true) (hnc : ∀ t p, e ≠ .commit t p) :
    ({ w with effects := w.effects.eraseIdx i }.performEffect e).measure < w.measure := by
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  obtain ⟨k, hk⟩ := Option.isSome_iff_exists.mp ((item_isSome e).trans ht)
  have hin : k ∈ w.items := mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨e, hmem, hk⟩))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨t, cls⟩ := k
  obtain ⟨ρ, op, rest, hrun, hq, htok, hcls, hv, hidle⟩ := head_of_item L hcore hin
  have hW := inv_perform L.inv he
  have BW := linbox_perform L B he
  have hiw := appItem_eff B hmem ht
  have hgen : ∀ (W : World), W.core = some c → W.store.state = w.store.state → W.server = w.server → W.ext = w.ext →
      W.extItem = w.extItem → W.pushes = w.pushes → W.owedResets = w.owedResets → W.extEffects = w.extEffects →
      (∀ P ∈ W.replies, P ∈ w.replies) →
      appEntry (64 * w.gapF) w.server.pts w.store.state W.appItem ⟨op, some ρ⟩ + quiet W.effects <
        appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem ⟨op, some ρ⟩ + quiet w.effects →
      W.measure < w.measure := by
    intro W hc hs hsv hx hxi hp ho hxe hr hlt
    exact measure_item_step hcore hc hs (by rw [hsv]) (extCost_congr hx hxi hs (by rw [hsv]))
      (by rw [hp, ho]) (floor_mono (by unfold Store.pts; rw [hs]; exact floor_le_store w) fun P hP => floor_le_reply (hr P hP))
      (by rw [hxe]) hq hidle hlt
  have hqe : quiet (w.effects.eraseIdx i) = quiet w.effects := by
    have := quiet_erase he
    have hn : e.token?.isNone = false := by cases h : e.token? <;> simp_all
    simp only [hn, Bool.false_eq_true, ite_false, Nat.add_zero] at this; exact this
  have hfetch : ∀ ev, op = .fetchDifference ev → True := fun _ _ => trivial
  cases e with
  | commit t' p => exact absurd rfl (hnc t' p)
  | status _ => simp [Effect.token?] at ht
  | barrierPassed _ _ => simp [Effect.token?] at ht
  | readPollInputs t' =>
    have hc' : ρ.cls = .read := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .readInputs t0 := by cases ρ <;> simp [Running.cls] at hc' ⊢
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_inbox w rfl)) ?_
    have hiW := (appItem_inp hW BW
      (show Input.pollInputs t' ⟨w.store.state, w.ptsTotalLimit⟩ ∈ w.inbox ++ [.pollInputs t' ⟨w.store.state, w.ptsTotalLimit⟩]
        by simp)).1
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]; simp [appEntry, pollCost]
  | send t' r =>
    have hc' : ρ.cls = .req := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    obtain ⟨t0, r0, f0, rfl⟩ : ∃ t0 r0 f0, ρ = .request t0 r0 f0 := by cases ρ <;> simp [Running.cls] at hc' ⊢
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_same w)) ?_
    have hiW := (appItem_req hW BW (show (t', r) ∈ w.requests ++ [(t', r)] by simp)).1
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]; cases r0 <;> simp [appEntry, pollCost, reqItem, batchItem]
  | startTimer t' ms =>
    have hc' : ρ.cls = .timer := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_same w)) ?_
    have hiW := appItem_timer hW BW (show t' ∈ w.timers ++ [t'] by simp)
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]
    cases ρ with
    | timer t0 => cases op <;> simp [Entry.valid] at hv <;> simp [appEntry, timerItem]
    | retry t0 r0 f0 =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      cases r0 <;> simp [appEntry, pollCost, timerItem]
    | resetWait t0 P =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, pollCost, timerItem]
    | _ => simp [Running.cls] at hc'
  | waitBeforeReset t' n =>
    have hc' : ρ.cls = .timer := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_same w)) ?_
    have hiW := appItem_timer hW BW (show t' ∈ w.timers ++ [t'] by simp)
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]
    cases ρ with
    | timer t0 => cases op <;> simp [Entry.valid] at hv <;> simp [appEntry, timerItem]
    | retry t0 r0 f0 =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      cases r0 <;> simp [appEntry, pollCost, timerItem]
    | resetWait t0 P =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, pollCost, timerItem]
    | _ => simp [Running.cls] at hc'
  | resetAccount t' P =>
    have hc' : ρ.cls = .reset := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl fun P' hP' => ?_) ?_
    · simp only [World.restReplies, World.performEffect, List.map_append, List.map_cons, List.map_nil,
        List.mem_append, List.mem_singleton] at hP'
      rcases hP' with (((h | h | h) | h) | h) | h
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · subst h
        exact mem_replies.mpr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hmem, rfl⟩)))
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
    · have hiW := appItem_rst hW BW (show (t', P) ∈ w.accountResets ++ [(t', P)] by simp)
      simp only [World.performEffect] at hiW ⊢
      rw [hiW, hiw, hqe]
      cases ρ <;> simp [Running.cls] at hc'
      all_goals
        obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
        simp [appEntry, pollCost]
  | firstLaunchCommit t' b st =>
    have hc' : ρ.cls = .reset := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    -- the commit takes the batch's pages (or computes them): its item moves to the first launches' answers; the
    -- server's delivery marks leave its pts
    obtain ⟨tops, ps, s', rd, _, heq⟩ :=
      performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t' b st
    have hpts : s'.pts = w.server.pts := by
      have := (performEffect_marks { w with effects := w.effects.eraseIdx i } (.firstLaunchCommit t' b st)).1.pts
      rw [heq] at this; exact this
    have hrep : ∀ P ∈ ({ w with effects := w.effects.eraseIdx i }.performEffect (.firstLaunchCommit t' b st)).replies,
        P ∈ w.replies := by
      rw [heq]
      refine replies_perform he rfl rfl (fun P' hP' => ?_)
      simp only [World.restReplies, List.map_append, List.map_cons, List.map_nil, List.mem_append,
        List.mem_singleton] at hP'
      rcases hP' with (((h | h) | h) | h) | h | h
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · exact rest_same w P' (by simp only [World.restReplies, List.mem_append]; simp [h])
      · subst h
        exact mem_replies.mpr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hmem, rfl⟩)))
    rw [heq] at hW BW hrep ⊢
    refine measure_item_step hcore hcore rfl hpts (extCost_congr rfl rfl rfl hpts) rfl
      (floor_mono (floor_le_store w) fun P hP => floor_le_reply (hrep P hP)) rfl hq hidle ?_
    · have hiW := appItem_fans hW BW (show (t', st, tops) ∈ w.firstLaunchAnswers ++ [(t', st, tops)] by simp)
      rw [hiW, hiw]
      show _ + quiet (w.effects.eraseIdx i) < _
      rw [hqe]
      cases ρ <;> simp [Running.cls] at hc'
      all_goals
        obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
        simp [appEntry, pollCost]
  | dispatch t' ev =>
    have hc' : ρ.cls = .dispatch := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .dispatch t0 := by cases ρ <;> simp [Running.cls] at hc' ⊢
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .dispatchEvents ev := by cases op <;> simp [Entry.valid] at hv ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_inbox w rfl)) ?_
    have hiW := (appItem_inp hW BW (show Input.dispatched t' none ∈ w.inbox ++ [.dispatched t' none] by simp)).1
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]; simp [appEntry, backItem]
  | endChain t' ev =>
    have hc' : ρ.cls = .endChain := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    obtain ⟨t0, evs, rfl⟩ : ∃ t0 evs, ρ = .endChain t0 evs := by cases ρ <;> simp [Running.cls] at hc' ⊢
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t' ev
    rw [heq] at hW BW ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_inbox w rfl)) ?_
    have hiW := (appItem_inp hW BW (show Input.chainEnded t' b ∈ w.inbox ++ [.chainEnded t' b] by simp)).1
    rw [hiW, hiw]
    show _ + quiet (w.effects.eraseIdx i) < _
    rw [hqe]; simp [appEntry, pollCost, backItem]
  | runCustom t' id =>
    have hc' : ρ.cls = .custom := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .custom t0 := by cases ρ <;> simp [Running.cls] at hc' ⊢
    obtain ⟨id0, rfl⟩ : ∃ id, op = .custom id := by cases op <;> simp [Entry.valid] at hv ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_inbox w rfl)) ?_
    have hiW := (appItem_inp hW BW (show Input.customDone t' ∈ w.inbox ++ [.customDone t'] by simp)).1
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]; simp [appEntry, backItem]
  | probe t' =>
    have hc' : ρ.cls = .probe := by
      simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at hk; rw [hcls, ← hk.2]
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .probe t0 := by cases ρ <;> simp [Running.cls] at hc' ⊢
    obtain ⟨subs, inc, rfl⟩ : ∃ subs inc, op = .stateBarrier subs inc := by cases op <;> simp [Entry.valid] at hv ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_inbox w rfl)) ?_
    have hiW := (appItem_inp hW BW (show Input.probed t' ∈ w.inbox ++ [.probed t'] by simp)).1
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]; simp [appEntry, backItem]
  | replayPrebuilt t' f =>
    have hpre := (L.core c hcore).prebuiltHead t' f hmem
    rw [hrun] at hpre; cases hpre
    obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
    refine hgen _ hcore rfl rfl rfl rfl rfl rfl rfl (replies_perform he rfl rfl (rest_inbox w rfl)) ?_
    have hiW := (appItem_inp hW BW (show Input.committed t' (.applied none false) ∈
      w.inbox ++ [.committed t' (.applied none false)] by simp)).1
    simp only [World.performEffect] at hiW ⊢
    rw [hiW, hiw, hqe]; simp [appEntry, backItem]


/-! ### The launch and the pushes -/

theorem launched_step (policy : Policy) :
    ((Account.initial policy : State Unit).step .launched).state.queue =
      [⟨.fetchDifference #[], some (.readInputs ⟨0⟩)⟩] ∧
    ((Account.initial policy : State Unit).step .launched).effects.toList = [.readPollInputs ⟨0⟩] := by
  constructor <;> rfl

/-- The measure reads the app's and the extension's fields, the stored account state and the server's pts: a move on the
channels' side (their world, the store's channel part, delivery marks) leaves it as it is. -/
theorem measure_congr {w W : World} (hc : W.core = w.core) (he : W.effects = w.effects) (hr : W.requests = w.requests)
    (hi : W.inbox = w.inbox) (ht : W.timers = w.timers) (hp : W.pushes = w.pushes) (ho : W.owedResets = w.owedResets)
    (hrs : W.accountResets = w.accountResets) (has : W.accountResetAnswers = w.accountResetAnswers)
    (hfl : W.firstLaunches = w.firstLaunches) (hfa : W.firstLaunchAnswers = w.firstLaunchAnswers)
    (hx : W.ext = w.ext) (hxe : W.extEffects = w.extEffects) (hxr : W.extRequests = w.extRequests)
    (hxi : W.extInbox = w.extInbox) (hxt : W.extTimers = w.extTimers) (hs : W.store.state = w.store.state)
    (hv : W.server.pts = w.server.pts) : W.measure = w.measure := by
  simp only [World.measure, World.appCost, World.extCost, World.gapF, World.gapS, World.floor, World.replies,
    World.appItem, World.extItem, Store.pts, hc, he, hr, hi, ht, hp, ho, hrs, has, hfl, hfa, hx, hxe, hxr, hxi, hxt, hs,
    hv]

theorem measure_launch {w : World} (L : LInv w) (hcore : w.core = none) : w.launched.measure < w.measure := by
  have pr := L.inv.app; rw [hcore] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  have ri := L.inv.resets; rw [hcore] at ri
  obtain ⟨hs1, hs2⟩ := ri.idle rfl
  obtain ⟨hf1, hf2⟩ := ri.firstIdle rfl
  obtain ⟨hq, hE⟩ := launched_step w.policy
  obtain ⟨cw, hl⟩ := launched_shape w
  have hm : (withChan (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId
      ((Account.initial w.policy : State Unit).step .launched)) cw).measure = (fedWorld w w.inbox w.pushes w.owedResets
      w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched)).measure :=
    measure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl
  rw [hl, hm]
  have hrep : w.replies = [] := by simp [World.replies, hcore, he, hi, hs1, hs2, hf1, hf2]
  have hrepW : (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId
      ((Account.initial w.policy : State Unit).step .launched)).replies = [] := by
    simp [World.replies, fedWorld, hq, hE, he, hi, hs1, hs2, hf1, hf2, runningReplyPts, effectReplyPts]
  have hfl : (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId
      ((Account.initial w.policy : State Unit).step .launched)).floor = w.floor := by
    simp only [floor_eq, hrep, hrepW]; rfl
  have hitem : (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId
      ((Account.initial w.policy : State Unit).step .launched)).appItem = .eff (.readPollInputs ⟨0⟩) := by
    simp [World.appItem, fedWorld, hE, he, hr, hi, ht, hs1, hs2, hf1, hf2, itemOf, Effect.token?]
  generalize hW : fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId
    ((Account.initial w.policy : State Unit).step .launched) = W at hitem hfl ⊢
  have hg : W.gapF = w.gapF := by unfold World.gapF; rw [hfl, ← hW]; rfl
  have happ : W.appCost = 64 * w.gapF + 58 := by
    rw [appCost_some (c := ((Account.initial w.policy : State Unit).step .launched).state) (by rw [← hW]; rfl),
      hitem, hq]
    rw [show W.server.pts = w.server.pts by rw [← hW]; rfl, hg]
    simp [qcost, appEntry, pollCost]
  have happw : w.appCost = 64 * w.gapF + 72 := by simp [World.appCost, hcore]
  have hext : W.extCost = w.extCost := by rw [← hW]; rfl
  have hqe : quiet W.effects = 0 := by rw [← hW]; simp [fedWorld, hE, he, quiet, Effect.token?]
  have hqx : quiet W.extEffects = quiet w.extEffects := by rw [← hW]; rfl
  have hp : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets := by rw [← hW]; rfl
  have hqw : quiet w.effects = 0 := by rw [he]; rfl
  unfold World.measure
  rw [happ, happw, hext, hqe, hqx, hp, hg, hqw]
  omega

theorem qcost_absorb (X spts : Nat) (store : Option AccountState) (it : Item) (gs : Array (UpdateGroup Unit))
    (src : Unit) : ∀ q : List (Entry Unit), qcost X spts store it (absorb q gs src) ≤ qcost X spts store it q + X + 113
  | [] => by simp [absorb, qcost, appEntry]
  | [x] => by
    obtain ⟨op, r⟩ := x
    cases op <;> cases r <;> simp [absorb, qcost, appEntry] <;> omega
  | x :: x' :: rest => by
    rw [show absorb (x :: x' :: rest) gs src = x :: absorb (x' :: rest) gs src from rfl, qcost_cons, qcost_cons]
    have := qcost_absorb X spts store it gs src (x' :: rest); omega

theorem itemOf_append_nil (w : World) : itemOf (w.effects ++ []) w.requests w.inbox w.timers w.accountResets
    w.accountResetAnswers w.firstLaunches w.firstLaunchAnswers = w.appItem := by simp [World.appItem]

/-- A push delivered (or an owed reset): the push's cost covers what it adds to the queue, at most a new batch. -/
theorem measure_pushStep {w : World} (L : LInv w) {c : State Unit} (hcore : w.core = some c)
    (gs : Array (UpdateGroup Unit)) (hgs : Genuine w.server gs) (P' : List (Array (UpdateGroup Unit))) (o : Nat)
    (hfewer : P'.length + o + 1 = w.pushes.length + w.owedResets) :
    ({ w with pushes := P', owedResets := o }.feed (.pushed gs ())).measure < w.measure := by
  have hfeed : ({ w with pushes := P', owedResets := o }.feed (.pushed gs ())) =
      fedWorld w w.inbox P' o w.nextLegacyId (c.step (.pushed gs ())) := by
    simp only [World.feed, hcore, fedWorld]
  rw [hfeed]
  have lc := L.core c hcore
  have hstep : c.step (.pushed gs ()) = c.onPushed gs () := rfl
  have hfl := floor_fed (w := w) (I' := w.inbox) (fun x hx => hx) P' o w.nextLegacyId
    (step_replies_floor (inp := .pushed gs ()) L.inv hcore (fun _ _ h => by cases h) (fun _ _ h => by cases h; exact hgs))
  have hpush : (P'.length + o) * (64 * w.gapF + 144) + (64 * w.gapF + 144) =
      (w.pushes.length + w.owedResets) * (64 * w.gapF + 144) := by
    rw [← hfewer]; exact (Nat.succ_mul _ _).symm
  cases hq : c.queue with
  | nil =>
    have hrun := running_nil hq
    have hnil := items_nil_of_idle lc hrun
    obtain ⟨b, hb⟩ : ∃ b, c.stored = some b := by
      cases hs : c.stored with
      | some b => exact ⟨b, rfl⟩
      | none => exact absurd hq (lc.storedQueued hs)
    refine measure_core_step hcore _ _ _ _ _ _ (appItem_fed L.inv (fun x hx => hx) (by simpa using hnil) _ _ _ _)
      hfl ?_
    have happ : w.appCost = 0 := by rw [appCost_some hcore, hq]; rfl
    rw [hstep, happ]
    obtain ⟨c', hc'⟩ : ∃ c', c' = ({ c with queue := absorb c.queue gs () } : State Unit) := ⟨_, rfl⟩
    have heq : c.onPushed gs () = c'.start := by rw [hc']; rfl
    have hcq : c'.queue = [⟨.batchUpdates gs #[()], none⟩] := by rw [hc', hq]; rfl
    rw [heq]
    have h := start_cost' (s := c') (64 * w.gapF) w.server.pts w.store.state (by rw [hcq]; intro x hx; simp at hx; rw [hx])
      (by rw [hcq]; simp [Entry.isBarrier]) ⟨b, by rw [hc']; exact hb⟩
    rw [hcq] at h; simp only [isum, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, idleCost, appEntry] at h
    omega
  | cons x rest =>
    obtain ⟨ρ, hrun⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hq]; simp))
    obtain ⟨c', hc'⟩ : ∃ c', c' = ({ c with queue := absorb c.queue gs () } : State Unit) := ⟨_, rfl⟩
    have hcq : c'.queue = absorb c.queue gs () := by rw [hc']
    have hrun' : c'.running? = some ρ := by unfold State.running?; rw [hcq, running_absorb]; exact hrun
    have heq : c.onPushed gs () = Stepped.none c' := by
      have : c.onPushed gs () = c'.start := by rw [hc']; rfl
      rw [this, start_running hrun']
    have hitem : (fedWorld w w.inbox P' o w.nextLegacyId (c.step (.pushed gs ()))).appItem = w.appItem := by
      simp only [World.appItem, fedWorld, hstep, heq, Stepped.none, Array.toList_empty, List.append_nil]
    refine measure_core_step hcore _ _ _ _ _ _ hitem hfl ?_
    rw [hstep, heq, appCost_some hcore]
    simp only [Stepped.none, Array.toList_empty, quiet_nil, Nat.add_zero, hcq]
    have := qcost_absorb (64 * w.gapF) w.server.pts w.store.state w.appItem gs () c.queue
    omega

/-! ### A commit performed -/

theorem withState_congr {store store' : Option AccountState} (h : store'.isSome = store.isSome) (n : Nat) :
    withState store' n = withState store n := by simp only [withState, h]

theorem pollCost_store (X S fin spts : Nat) (hS : 25 ≤ S) (store store' : Option AccountState)
    (hsome : store'.isSome = store.isSome) (r : Running Unit) (it : Item) :
    pollCost X S fin spts store' r it ≤ pollCost X S fin spts store r it + S := by
  unfold pollCost staleOf
  simp only [withState_congr hsome]
  split <;> (repeat' split) <;> omega

def extEntry (X spts : Nat) (store : Option AccountState) (it : Item) (x : Entry Unit) : Nat :=
  match x.running with
  | none => X + 60
  | some r => pollCost X 26 2 spts store r it

theorem extCost_some {w : World} {c : State Unit} (h : w.ext = some c) :
    w.extCost = (c.queue.map (extEntry (64 * w.gapS) 0 w.store.state w.extItem)).sum := by
  unfold World.extCost; rw [h]; rfl

theorem extSum_idle {X X' spts : Nat} {store store' : Option AccountState} {it : Item} (hX : X' ≤ X) :
    ∀ q : List (Entry Unit), Idle q →
      (q.map (extEntry X' spts store' it)).sum ≤ (q.map (extEntry X spts store it)).sum
  | [], _ => Nat.le_refl _
  | x :: q, h => by
    have hx : x.running = none := h x (List.mem_cons_self ..)
    have := extSum_idle (store := store) (store' := store') (it := it) (spts := spts) hX q
      (fun y hy => h y (List.mem_cons_of_mem x hy))
    simp only [List.map_cons, List.sum_cons, extEntry, hx]; omega

/-- The store moved up (or stayed): the extension's work rises by at most its head's flip to stale. -/
theorem extCost_store {w W : World} (inv : Inv w) (he : W.ext = w.ext) (hi : W.extItem = w.extItem)
    (hv : W.server.pts = w.server.pts) (hpts : w.store.pts ≤ W.store.pts)
    (hsome : W.store.state.isSome = w.store.state.isSome) : W.extCost ≤ w.extCost + 26 := by
  cases hx : w.ext with
  | none => simp [World.extCost, he, hx]
  | some c =>
    rw [extCost_some (he.trans hx), extCost_some hx, hi]
    have hX : 64 * W.gapS ≤ 64 * w.gapS := by unfold World.gapS; rw [hv]; omega
    cases hq : c.queue with
    | nil => simp
    | cons x rest =>
      have hidle := idle_rest (inv.ext.inv c hx).wf hq
      have h2 := extSum_idle (store := w.store.state) (store' := W.store.state) (it := w.extItem)
        (spts := 0) hX rest hidle
      simp only [List.map_cons, List.sum_cons]
      have h1 : extEntry (64 * W.gapS) 0 W.store.state w.extItem x ≤
          extEntry (64 * w.gapS) 0 w.store.state w.extItem x + 26 := by
        unfold extEntry
        split
        · omega
        · rename_i r _
          have := pollCost_store (64 * W.gapS) 26 2 0 (by omega) w.store.state W.store.state hsome r w.extItem
          have := pollCost_mono hX 26 2 0 w.store.state r w.extItem
          omega
      omega

theorem extCost_state {w W : World} (he : W.ext = w.ext) (hi : W.extItem = w.extItem) (hs : W.store.state = w.store.state)
    (hv : W.server.pts = w.server.pts) : W.extCost = w.extCost := by
  simp only [World.extCost, World.gapS, Store.pts, he, hi, hs, hv]

/-- A step that moves the app's item and may write the store: the head's cost with the new item and gap, the quiet
effects and what the extension's work may rise by (`d`) are below the old. -/
theorem measure_store_step {w W : World} {c : State Unit} (hcore : w.core = some c) (hcoreW : W.core = some c)
    (hserver : W.server.pts = w.server.pts) {d : Nat} (hext : W.extCost ≤ w.extCost + d)
    (hpush : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets) (hfloor : w.floor ≤ W.floor)
    (hqe : quiet W.extEffects = quiet w.extEffects) {hd : Entry Unit} {tl : List (Entry Unit)}
    (hq : c.queue = hd :: tl) (hidle : Idle tl)
    (h : appEntry (64 * W.gapF) w.server.pts W.store.state W.appItem hd + quiet W.effects + d <
      appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem hd + quiet w.effects) :
    W.measure < w.measure := by
  have hg : W.gapF ≤ w.gapF := gapF_le hserver hfloor
  have happ : W.appCost = appEntry (64 * W.gapF) w.server.pts W.store.state W.appItem hd + isum (64 * W.gapF) tl := by
    rw [appCost_some hcoreW, hserver, qcost_head _ _ _ _ hq hidle]
  have hiso : isum (64 * W.gapF) tl ≤ isum (64 * w.gapF) tl := by
    rw [← qcost_eq_isum (spts := 0) (store := none) (it := .none) hidle,
      ← qcost_eq_isum (spts := 0) (store := none) (it := .none) hidle]
    exact qcost_mono (Nat.mul_le_mul_left _ hg) _ _ _ _
  have happ' : w.appCost = appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem hd + isum (64 * w.gapF) tl := by
    rw [appCost_some hcore, qcost_head _ _ _ _ hq hidle]
  have hpush' : (W.pushes.length + W.owedResets) * (64 * W.gapF + 144) ≤
      (w.pushes.length + w.owedResets) * (64 * w.gapF + 144) := by
    rw [hpush]; exact Nat.mul_le_mul_left _ (by omega)
  unfold World.measure
  omega

/-- While the app's head writes, no reply pts is in flight: the floor is the store's pts. -/
theorem replies_nil_commit {w : World} (L : LInv w) {c : State Unit} (hcore : w.core = some c) {t : Token}
    {after : AfterCommit Unit} (hrun : c.running? = some (.commit t after)) : w.replies = [] := by
  have lc := L.core c hcore
  have hwf := (L.inv.app.inv c hcore).wf
  have hcls : ∀ x ∈ w.items, x.2 = .commit := by
    intro x hx; obtain ⟨ρ, hρ, rfl⟩ := lc.items x hx; rw [hrun] at hρ; cases hρ; rfl
  have hq : queueReplies c.queue = [] :=
    queueReplies_nil hwf (fun t' P => ⟨by rw [hrun]; simp, by rw [hrun]; simp, fun b st f => by rw [hrun]; simp⟩)
  have he : w.effects.filterMap effectReplyPts = [] := effectReplies_nil
    (fun t' P h => by have := hcls _ (mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, h, rfl⟩))); cases this)
    (fun t' b st h => by have := hcls _ (mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, h, rfl⟩))); cases this)
  have hi : w.inbox.filterMap inputReplyPts = [] := by
    rw [List.filterMap_eq_nil_iff]; intro x hx
    cases x with
    | answered t' a =>
      have := hcls _ (mem_items.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hx, rfl⟩))))); cases this
    | _ => rfl
  have hr : w.accountResets.map (·.2) = [] := by
    cases hrs : w.accountResets with
    | nil => rfl
    | cons x _ =>
      have := hcls _ (mem_items.mpr (.inr (.inr (.inr (.inr (.inl
        (List.mem_map.mpr ⟨x, by rw [hrs]; exact List.mem_cons_self .., rfl⟩)))))))
      cases this
  have ha : w.accountResetAnswers.map (·.2.1) = [] := by
    cases hrs : w.accountResetAnswers with
    | nil => rfl
    | cons x _ =>
      have := hcls _ (mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inl
        (List.mem_map.mpr ⟨x, by rw [hrs]; exact List.mem_cons_self .., rfl⟩))))))))
      cases this
  have hf : w.firstLaunches.map (·.2.pts) = [] := by
    cases hrs : w.firstLaunches with
    | nil => rfl
    | cons x _ =>
      have := hcls _ (mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inr (.inl
        (List.mem_map.mpr ⟨x, by rw [hrs]; exact List.mem_cons_self .., rfl⟩)))))))))
      cases this
  have hfa : w.firstLaunchAnswers.map (·.2.1.pts) = [] := by
    cases hrs : w.firstLaunchAnswers with
    | nil => rfl
    | cons x _ =>
      have := hcls _ (mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inr (.inr
        (List.mem_map.mpr ⟨x, by rw [hrs]; exact List.mem_cons_self .., rfl⟩)))))))))
      cases this
  unfold queueReplies at hq
  simp only [World.replies, hcore, Option.map_some, Option.getD_some, hq, he, hi, hr, ha, hf, hfa, List.append_nil]

theorem ptsRun_le (st : AccountState) (gs : Array (UpdateGroup Unit)) : st.pts ≤ (ptsRun st gs).value := by
  unfold ptsRun
  suffices h : ∀ (l : List (Spanned Unit)) (r : Run Unit), r.value ≤ (l.foldl Run.ptsStep r).value from
    h _ (Run.start st.pts st.date)
  intro l
  induction l with
  | nil => intro r; exact Nat.le_refl _
  | cons x rest ih =>
    intro r
    refine Nat.le_trans ?_ (ih _)
    cases h : classify r.value r.afterHole x.span with
    | alreadyApplied => simp [Run.ptsStep, h]
    | gap => simp [Run.ptsStep, h]
    | apply => have := classify_apply_spec h; simp only [Run.ptsStep, h, Run.applySpan]; omega

/-- A batch's write, guarded by the state `b` it holds: the state stays, or the pts rises. -/
theorem batch_write {s : Server} {limits : Limits} {p : WritePlan Unit} (hok : PlanOk s limits p)
    (horig : p.origin = .batch) {b : AccountState} (hh : p.guard.holds (some b) = true) :
    p.state.or (some b) = some b ∨ ∃ st, p.state = some st ∧ b.pts < st.pts := by
  rcases hok with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hd, _⟩
  · unfold batchPlan at hh ⊢
    rw [sequence_genuine hg] at hh ⊢
    by_cases hadv : (ptsRun st gs).advanced = true
    · simp only [hadv, ite_true, StateGuard.holds, beq_iff_eq, Option.some.injEq] at hh ⊢
      subst hh
      rcases Nat.lt_or_eq_of_le (ptsRun_le b gs) with h | h
      · exact .inr ⟨_, rfl, h⟩
      · left; rw [← h]; cases b; rfl
    · left; simp [hadv]
  · exfalso
    rcases hd with hd | hd <;> cases a <;> simp [differencePlan, extensionDifferencePlan] at hd <;>
      (rw [← hd] at horig; cases horig)

theorem floor_of_nil {w : World} (h : w.replies = []) : w.floor = w.store.pts := by rw [floor_eq, h]; rfl

theorem pts_some {store : Store} {b : AccountState} (h : store.state = some b) : store.pts = b.pts := by
  simp [Store.pts, h]

/-- The app's commit performed: rejected, its result is one step on; written, the state stays, or the pts rises (the
gap's drop pays the extension's flip), or it was a final commit (its result's price pays it). -/
theorem measure_perform_commit {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {t : Token} {p : WritePlan Unit}
    (he : w.effects[i]? = some (.commit t p)) :
    ({ w with effects := w.effects.eraseIdx i }.performEffect (.commit t p)).measure < w.measure := by
  have hmem : Effect.commit t p ∈ w.effects := List.mem_of_getElem? he
  have hin : (t, Cls.commit) ∈ w.items := mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, hmem, rfl⟩))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  have lc := L.core c hcore
  obtain ⟨ρ, op, rest, hrun, hq, -, -, hv, hidle⟩ := head_of_item L hcore hin
  obtain ⟨after, hra, hpm⟩ := lc.planMatches t p hmem
  rw [hrun] at hra
  obtain rfl := Option.some.inj hra
  have hok := ((L.inv.app.inv c hcore).commitHead t p hmem).2
  have hW := inv_perform L.inv he
  have BW := linbox_perform L B he
  have hiw := appItem_eff B hmem rfl
  have hqe : quiet (w.effects.eraseIdx i) = quiet w.effects := by
    have := quiet_erase he; simpa [Effect.token?] using this
  have hnil := replies_nil_commit L hcore hrun
  have hrepl := replies_perform (W := { w with effects := w.effects.eraseIdx i }.performEffect (.commit t p)) he rfl rfl
    (rest_inbox w (x := .committed t (w.store.commit p).result) rfl)
  obtain ⟨b, hb⟩ : ∃ b, w.store.state = some b := by
    cases hs : w.store.state with
    | some b => exact ⟨b, rfl⟩
    | none => exact absurd hs (noStore_false lc hq (by simp [NoBasis]))
  have hbp : w.store.pts = b.pts := pts_some hb
  have hfw : w.floor = b.pts := by rw [floor_of_nil hnil, hbp]
  generalize hWd : { w with effects := w.effects.eraseIdx i }.performEffect (.commit t p) = W at hW BW hrepl ⊢
  have hWc : W.core = some c := by rw [← hWd, ← hcore]; rfl
  have hWs : W.store.state = (w.store.commit p).store.state := by rw [← hWd]; rfl
  have hWp : W.store.pts = (w.store.commit p).store.pts := by rw [← hWd]; rfl
  have hWsv : W.server = w.server := by rw [← hWd]; rfl
  have hWx : W.ext = w.ext := by rw [← hWd]; rfl
  have hWxi : W.extItem = w.extItem := by rw [← hWd]; rfl
  have hWpo : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets := by rw [← hWd]; rfl
  have hWxe : quiet W.extEffects = quiet w.extEffects := by rw [← hWd]; rfl
  have hWe : quiet W.effects = quiet w.effects := by rw [← hWd, ← hqe]; rfl
  have hiW : W.appItem = .inp (.committed t (w.store.commit p).result) :=
    (appItem_inp hW BW (by rw [← hWd]; simp [World.performEffect, World.withChannelsOf])).1
  have hWr : W.replies = [] := by
    cases h : W.replies with
    | nil => rfl
    | cons P _ => have := hrepl P (by rw [h]; exact List.mem_cons_self ..); rw [hnil] at this; cases this
  have hfW : W.floor = W.store.pts := floor_of_nil hWr
  have hWle : W.store.pts ≤ w.server.pts := by rw [← hWsv]; exact hW.store.ptsLe
  by_cases hh : p.guard.holds w.store.state = true
  · have hcm : w.store.commit p = ⟨w.store.apply p, .applied (if p.messages.isEmpty && p.updates.isEmpty then none else some ()) false⟩ := by
      simp [Store.commit, hh]
    have hstate : W.store.state = p.state.or (some b) := by rw [hWs, hcm]; simp only; rw [apply_state, hb]
    rw [hcm] at hiW
    rw [hb] at hh
    -- the state stays: nothing else moves
    have same : W.store.state = w.store.state →
        appEntry (64 * W.gapF) w.server.pts W.store.state W.appItem ⟨op, some (.commit t after)⟩ + quiet W.effects <
          appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem ⟨op, some (.commit t after)⟩ + quiet w.effects →
        W.measure < w.measure := fun hs hlt =>
      measure_store_step (d := 0) hcore hWc (by rw [hWsv]) (by rw [extCost_state hWx hWxi hs (by rw [hWsv])]; omega)
        hWpo (by rw [hfW, hfw, pts_some (hs.trans hb)]; omega) hWxe hq hidle (by omega)
    -- the pts rises: the gap drops
    have rises : ∀ st, W.store.state = some st → b.pts < st.pts →
        appEntry (64 * W.gapF) w.server.pts W.store.state W.appItem ⟨op, some (.commit t after)⟩ + quiet W.effects + 26 + 64 <
          appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem ⟨op, some (.commit t after)⟩ + quiet w.effects + 64 →
        W.measure < w.measure := by
      intro st hs hlt hc
      have hp' := pts_some hs
      have hg : W.gapF + 1 ≤ w.gapF := by unfold World.gapF; rw [hWsv, hfW, hfw, hp']; omega
      exact measure_store_step (d := 26) hcore hWc (by rw [hWsv])
        (extCost_store L.inv hWx hWxi (by rw [hWsv]) (by rw [hbp, hp']; omega) (by rw [hWs]; exact commit_isSome hok _))
        hWpo
        (by rw [hfW, hfw, hp']; omega) hWxe hq hidle (by omega)
    cases after with
    | prebuilt =>
      have hps : p.state = none := by
        have := hpm.1 none
        simp only [AfterCommit.stored] at this
        cases h : p.state with
        | none => rfl
        | some x => rw [h] at this; simp at this
      obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
      refine same (by rw [hstate, hps, hb]; rfl) ?_
      rw [hiW, hiw, hWe]; simp [appEntry, backItem]
    | batch fu st0 =>
      obtain ⟨ev0, gs0, rfl⟩ : ∃ g s, op = .processBatch g s := by cases op <;> simp [Entry.valid] at hv ⊢
      rcases batch_write hok (hpm.2.2 fu st0 rfl) hh with hs | ⟨st, hps, hlt⟩
      · refine same (by rw [hstate, hs, hb]) ?_
        rw [hiW, hiw, hWe]
        have hp' : W.store.pts = b.pts := pts_some (by rw [hstate, hs])
        have : W.gapF ≤ w.gapF := by unfold World.gapF; rw [hWsv, hfW, hfw, hp']; omega
        simp [appEntry, backItem]; omega
      · refine rises st (by rw [hstate, hps]; rfl) hlt ?_
        rw [hiW, hiw, hWe]
        have hp' : W.store.pts = st.pts := pts_some (by rw [hstate, hps]; rfl)
        have hg : W.gapF + 1 ≤ w.gapF := by unfold World.gapF; rw [hWsv, hfW, hfw, hp']; omega
        simp [appEntry, backItem]; omega
    | difference isl ev st0 =>
      obtain ⟨ev1, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      obtain ⟨b', hg', hps, hle, hsl⟩ := hpm.2.1 isl ev st0 rfl
      obtain rfl : b' = b := by rw [hg'] at hh; exact (by simpa [StateGuard.holds] using hh : b = b').symm
      have hp' : W.store.pts = st0.pts := pts_some (by rw [hstate, hps]; rfl)
      cases isl with
      | true =>
        have hlt := hsl rfl
        refine rises st0 (by rw [hstate, hps]; rfl) hlt ?_
        have hg : W.gapF + 1 ≤ w.gapF := by unfold World.gapF; rw [hWsv, hfW, hfw, hp']; omega
        rw [hiW, hiw, hWe]
        simp [appEntry, pollCost, hg', StateGuard.holds, hb]; omega
      | false =>
        have hg : W.gapF ≤ w.gapF := by unfold World.gapF; rw [hWsv, hfW, hfw, hp']; omega
        exact measure_store_step (d := 26) hcore hWc (by rw [hWsv])
          (extCost_store L.inv hWx hWxi (by rw [hWsv]) (by rw [hbp, hp']; omega) (by rw [hWs]; exact commit_isSome hok _))
          hWpo
          (by rw [hfW, hfw, hp']; omega) hWxe hq hidle (by
            rw [hiW, hiw, hWe]
            simp [appEntry, pollCost, hg', StateGuard.holds, hb]; omega)
  · have hcm : w.store.commit p = ⟨w.store, .rejected w.store.state⟩ := by
      simp [Store.commit, hh]
    rw [hcm] at hiW hWs hWp
    have hh' : p.guard.holds w.store.state = false := by simpa using hh
    refine measure_item_step hcore hWc (by rw [hWs]) (by rw [hWsv]) (extCost_congr hWx hWxi (by rw [hWs]) (by rw [hWsv])) hWpo
      (by rw [hfW, hfw, hWp, hbp]; omega) hWxe hq hidle ?_
    rw [hiW, hiw, hWe]
    cases after with
    | prebuilt =>
      obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, backItem]
    | batch fu st0 =>
      obtain ⟨ev0, gs0, rfl⟩ : ∃ g s, op = .processBatch g s := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, backItem]
    | difference isl ev st0 =>
      obtain ⟨ev1, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      simp [appEntry, pollCost, hh']

/-! ### A reset's pts in flight is its head's -/

/-- A reset in flight (its effect, its request, its answer) carries the running reset's own reply pts. -/
def ResetSrc (w : World) (t : Token) (P : Nat) : Prop :=
  Effect.resetAccount t P ∈ w.effects ∨ (t, P) ∈ w.accountResets ∨ ∃ tops, (t, P, tops) ∈ w.accountResetAnswers

def LRP (w : World) : Prop :=
  ∀ c, w.core = some c → ∀ t P, ResetSrc w t P → c.running? = some (.reset t P)

theorem lrp_same {w W : World} (G : LRP w) (hc : W.core = w.core) (hs : ∀ t P, ResetSrc W t P → ResetSrc w t P) :
    LRP W := fun c h t P hr => G c (hc ▸ h) t P (hs t P hr)

theorem resetSrc_item {w : World} {t : Token} {P : Nat} (h : ResetSrc w t P) : (t, Cls.reset) ∈ w.items := by
  rcases h with h | h | ⟨tops, h⟩
  · exact mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, h, rfl⟩))
  · exact mem_items.mpr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, h, rfl⟩))))))
  · exact mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, h, rfl⟩)))))))

/-- A core step: the reset sources it keeps go to its new head, the effects it emits match that head. -/
theorem lrp_fed {w : World} (inv : Inv w) {c : State Unit} (hcore : w.core = some c) (i : Input Unit)
    (hi : ∀ gs src, i = .pushed gs src → Genuine w.server gs) (I' : List (Input Unit))
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (hold : ∀ t P, ResetSrc w t P → (c.step i).state.running? = some (.reset t P)) :
    LRP (fedWorld w I' P' o n (c.step i)) := by
  have ci := inv.app.inv c hcore
  have em := emits_step ci.queue ci.wf i hi
  intro c' h t P hs
  have h' : some (c.step i).state = some c' := h
  cases h'
  rcases hs with hs | hs | hs
  · rcases List.mem_append.mp hs with hs | hs
    · exact hold t P (.inl hs)
    · obtain ⟨ρ, hρ, hm⟩ := em.running _ (Array.mem_toList_iff.mp hs) (by simp [Effect.token?])
      rw [hρ]
      cases ρ <;> simp only [Matches] at hm
      obtain ⟨rfl, rfl⟩ := hm; rfl
  · exact hold t P (.inr (.inl hs))
  · exact hold t P (.inr (.inr hs))

/-- A feed the running head does not wait for keeps the head; with nothing running, no reset is in flight. -/
theorem lrp_feedOther {w : World} (L : LInv w) (G : LRP w) {c : State Unit} (hcore : w.core = some c)
    (i : Input Unit) (hna : ∀ ρ, ¬ Addressed ρ i) (hi : ∀ gs src, i = .pushed gs src → Genuine w.server gs)
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat) :
    LRP ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
  have hfeed : ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) =
      fedWorld w w.inbox P' o n (c.step i) := by simp only [World.feed, hcore, fedWorld]
  rw [hfeed]
  refine lrp_fed L.inv hcore i hi _ _ _ _ fun t P hs => ?_
  cases hr : c.running? with
  | none =>
    have hnil := items_nil_of_idle (L.core c hcore) hr
    have := resetSrc_item hs; rw [hnil] at this; cases this
  | some ρ =>
    have hk := (step_keeps_running (L.inv.app.inv c hcore).wf hr i (hna ρ)).1
    rw [hk, ← hr]; exact G c hcore t P hs

theorem lrp_step {w w' : World} (L : LInv w) (B : LInbox w) (G : LRP w) (s : Step w w') : LRP w' := by
  obtain ⟨ch, h⟩ := s
  have same : ∀ W : World, W.core = w.core → (∀ t P, ResetSrc W t P → ResetSrc w t P) → LRP W :=
    fun W hc hs => lrp_same G hc hs
  have notAddr : ∀ (i : Input Unit), (∀ t a, i ≠ .pollInputs t a) → (∀ t a, i ≠ .answered t a) →
      (∀ t a, i ≠ .committed t a) → (∀ t, i ≠ .timerFired t) → (∀ t a, i ≠ .resetDone t a) →
      (∀ t a, i ≠ .dispatched t a) → (∀ t a, i ≠ .chainEnded t a) → (∀ t, i ≠ .customDone t) → (∀ t, i ≠ .probed t) →
      ∀ ρ, ¬ Addressed ρ i := by
    intro i h1 h2 h3 h4 h5 h6 h7 h8 h9 ρ ha
    cases ρ <;> cases i <;> simp [Addressed] at ha <;> simp_all
  have na := notAddr
  have noPush : ∀ (i : Input Unit), (∀ gs src, i ≠ .pushed gs src) →
      ∀ gs src, i = .pushed gs src → Genuine w.server gs := fun i h gs src e => absurd e (h gs src)
  cases ch with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact same _ rfl (fun _ _ h => h)
  | duplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h; subst h; exact same _ rfl (fun _ _ h => h)
  | deliverPush i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨p, hp, rfl⟩ := h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (fun gs src e => by
          simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; exact L.inv.pushes _ (List.mem_of_getElem? hp)) _ _ _
    · cases h
  | deliverReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (fun gs src e => by
          simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; intro g hg; simp at hg; exact .inl hg) _ _ _
    · cases h
  | deliverCoveredReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨_, c, _, _, _, _, hcore, _, _⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (fun gs src e => by
          simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; intro g hg; simp at hg; exact .inr (.inl hg)) _ _ _
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, he, rfl⟩ := h
    have hsub : ∀ x, x ∈ w.effects.eraseIdx i → x ∈ w.effects := fun x hx => mem_eraseIdx hx
    by_cases hec : ∃ t ev, e = .endChain t ev
    · obtain ⟨t, ev, rfl⟩ := hec
      obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
      rw [heq]
      refine same _ rfl fun t P hs => ?_
      rcases hs with hs | hs | hs
      · exact .inl (hsub _ hs)
      · exact .inr (.inl hs)
      · exact .inr (.inr hs)
    by_cases hfc : ∃ t b st, e = .firstLaunchCommit t b st
    · -- the batch's commit (M8b): the account's resets are as they were
      obtain ⟨t, b, st, rfl⟩ := hfc
      obtain ⟨tops, ps, s', rd, _, heq⟩ :=
        performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      rw [heq]
      refine same _ rfl fun t P hs => ?_
      rcases hs with hs | hs | hs
      · exact .inl (hsub _ hs)
      · exact .inr (.inl hs)
      · exact .inr (.inr hs)
    refine same _ (by cases e <;> first | rfl | exact absurd ⟨_, _, rfl⟩ hec | exact absurd ⟨_, _, _, rfl⟩ hfc)
      fun t P hs => ?_
    cases e <;> first | exact absurd ⟨_, _, rfl⟩ hec | exact absurd ⟨_, _, _, rfl⟩ hfc |
      simp only [World.performEffect, ResetSrc] at hs <;>
      first
      | (rcases hs with hs | hs | hs
         · exact .inl (hsub _ hs)
         · first
           | exact .inr (.inl hs)
           | (rcases mem_append_one hs with hs | hs
              · exact .inr (.inl hs)
              · simp only [Prod.mk.injEq] at hs; obtain ⟨rfl, rfl⟩ := hs; exact .inl (List.mem_of_getElem? he))
         · exact .inr (.inr hs))
  | answer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; exact same _ rfl (fun _ _ h => h))
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | deliver i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨input, hinput, rfl⟩ := h
      have hmem : input ∈ w.inbox := List.mem_of_getElem? hinput
      obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens input hmem)
      obtain ⟨cls, hitem⟩ := item_of_token ht
      have hnil : ({ w with inbox := w.inbox.eraseIdx i } : World).items = [] := by
        have := itemsLen_deliver hinput hitem; have := B.one
        exact List.eq_nil_of_length_eq_zero (by omega)
      have hfeed : ({ w with inbox := w.inbox.eraseIdx i }.feed input) =
          fedWorld w (w.inbox.eraseIdx i) w.pushes w.owedResets w.nextLegacyId (c.step input) := by
        simp only [World.feed, hcore, fedWorld]
      rw [hfeed]
      refine lrp_fed L.inv hcore input (fun gs src e => ?_) _ _ _ _ fun t P hs => ?_
      · subst e; have := (L.inv.app.inv c hcore); exact absurd hmem (fun hm => by
          have := L.inv.app.tokens _ hm; simp [Input.token?] at this)
      · have := resetSrc_item (w := { w with inbox := w.inbox.eraseIdx i }) hs; rw [hnil] at this; cases this
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact fun c h => by simp [World.killed] at h
    · cases h
  | launch =>
    simp only [World.next] at h; split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      have hc : w.core = none := by simpa using hcn
      obtain ⟨cw, hl⟩ := launched_shape w
      have pr := L.inv.app; rw [hc] at pr
      obtain ⟨he, -, -, -⟩ := pr.idle rfl
      have ri := L.inv.resets; rw [hc] at ri
      obtain ⟨hrs, has⟩ := ri.idle rfl
      have ⟨_, hE⟩ := launched_step w.policy
      intro c' h' t P hs
      have hsE : ResetSrc w.launched t P → False := by
        intro hs
        rw [hl] at hs
        rcases hs with hs | hs | ⟨_, hs⟩
        · have : Effect.resetAccount t P ∈ w.effects ++ ((Account.initial w.policy : State Unit).step .launched).effects.toList := hs
          rw [he, hE] at this; simp at this
        · have : (t, P) ∈ w.accountResets := hs
          rw [hrs] at this; cases this
        · have : (t, P, _) ∈ w.accountResetAnswers := hs
          rw [has] at this; cases this
      exact absurd hs hsE
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, hx, rfl⟩ := h
    refine same _ rfl fun t P hs => ?_
    rcases hs with hs | hs | ⟨tops, hs⟩
    · exact .inl hs
    · exact .inr (.inl (mem_eraseIdx hs))
    · rcases mem_append_one hs with hs | hs
      · exact .inr (.inr ⟨tops, hs⟩)
      · simp only [Prod.mk.injEq] at hs; obtain ⟨rfl, rfl, -⟩ := hs
        exact .inr (.inl (List.mem_of_getElem? hx))
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    have key : ∀ v : World, (v.core = w.core ∧ ∀ t P, ResetSrc v t P → ResetSrc w t P) → LRP v :=
      fun v hv => same v hv.1 hv.2
    have hsrc : ∀ t P, ResetSrc { w with accountResetAnswers := w.accountResetAnswers.eraseIdx i } t P →
        ResetSrc w t P := fun t P hs => by
      rcases hs with hs | hs | ⟨tops, hs⟩
      · exact .inl hs
      · exact .inr (.inl hs)
      · exact .inr (.inr ⟨tops, mem_eraseIdx hs⟩)
    apply key
    split
    · exact fold_ite_keeps (fun v : World => v.core = w.core ∧ ∀ t P, ResetSrc v t P → ResetSrc w t P)
        (fun _ _ h => h) _ _ _ ⟨rfl, hsrc⟩
    · exact ⟨rfl, hsrc⟩
  | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    exact same _ rfl (fun _ _ h => h)
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    have key : ∀ v : World, (v.core = w.core ∧ ∀ t P, ResetSrc v t P → ResetSrc w t P) → LRP v :=
      fun v hv => same v hv.1 hv.2
    apply key
    split
    · refine fold_ite_keeps (fun v : World => v.core = w.core ∧ ∀ t P, ResetSrc v t P → ResetSrc w t P)
        (fun _ _ h => h) _ _ _ ?_
      split
      · exact ⟨rfl, fun _ _ h => h⟩
      · exact channelsStarted_keeps (fun v : World => v.core = w.core ∧ ∀ t P, ResetSrc v t P → ResetSrc w t P)
          (fun _ _ h => h) ⟨rfl, fun _ _ h => h⟩
    · exact ⟨rfl, fun _ _ h => h⟩
  | extLaunch =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      have h := extFeed_app { w with ext := some (Account.initial { kind := .notificationExtension }) } .launched
      exact same _ h.1 (fun t P hs => by unfold ResetSrc at hs ⊢; rw [h.2.1, h.2.2.2.2.2.1, h.2.2.2.2.2.2.1] at hs; exact hs)
    · cases h
  | extKill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact same _ rfl (fun _ _ h => h)
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    refine same _ ?_ ?_ <;> cases e <;> first | rfl | exact fun _ _ h => h
  | extAnswer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | extDeliver i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨input, _, rfl⟩ := h
      have h := extFeed_app { w with extInbox := w.extInbox.eraseIdx i } input
      exact same _ h.1 (fun t P hs => by unfold ResetSrc at hs ⊢; rw [h.2.1, h.2.2.2.2.2.1, h.2.2.2.2.2.2.1] at hs; exact hs)
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl (fun _ _ h => h)
  | foreground =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (noPush _ (by simp)) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addCustom =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (noPush _ (by simp)) _ _ _
    · cases h
  | addBarrier =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (noPush _ (by simp)) _ _ _
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (noPush _ (by simp)) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      exact lrp_feedOther L G hcore _ (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)
        (by simp) (by simp)) (noPush _ (by simp)) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled =>
      show LRP (World.feed _ (.channelResetsEnded none))
      rw [feed_withChan]
      cases hcore : w.core with
      | none =>
        exact same _ (by simp only [World.feed, hcore]) (fun t P hs => by simp only [World.feed, hcore] at hs; exact hs)
      | some c =>
        exact lrp_same (lrp_feedOther L G hcore (.channelResetsEnded none)
          (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
          (noPush _ (by simp)) w.pushes w.owedResets w.nextLegacyId) rfl (fun _ _ h => h)
    | _ => exact same _ rfl (fun _ _ h => h)
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; rw [chFeed_chan]; exact same _ rfl (fun _ _ h => h))
      | (subst h; exact same _ rfl (fun _ _ h => h))
      | cases h

theorem lrp_of_reachable {w : World} (h : Reachable w) : LRP w := by
  induction h with
  | initial => exact fun c h => by simp [World.initial] at h
  | fresh => exact fun c h => by simp [World.fresh, World.initial] at h
  | step hr s ih =>
    have L := linv_of_reachable hr
    exact lrp_step L.1 L.2 ih s

/-! ### The account reset's write -/

theorem pollCost_shift {X X' : Nat} (S fin spts : Nat) (store : Option AccountState) (r : Running Unit) (it : Item) :
    pollCost X' S fin spts store r it ≤ pollCost X S fin spts store r it + (X' - X) := by
  unfold pollCost
  split <;> (repeat' split) <;> omega

/-- The store written anyhow: the extension's one running poll rises by at most its gap's rise and its flip. -/
theorem extCost_any {w W : World} (X : LExt w) (he : W.ext = w.ext) (hi : W.extItem = w.extItem)
    (hv : W.server.pts = w.server.pts) (hsome : W.store.state.isSome = w.store.state.isSome) :
    W.extCost ≤ w.extCost + 64 * (W.gapS - w.gapS) + 26 := by
  cases hx : w.ext with
  | none => simp [World.extCost, he, hx]
  | some c =>
    rw [extCost_some (he.trans hx), extCost_some hx, hi]
    rcases X.shape c hx with ⟨hq, _⟩ | ⟨ev, ρ, hq, _, _⟩
    · simp [hq]
    · rw [hq]
      simp only [List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, extEntry, Nat.add_zero]
      have h1 := pollCost_store (64 * W.gapS) 26 2 0 (by omega) w.store.state W.store.state hsome ρ w.extItem
      have h2 := pollCost_shift (X := 64 * w.gapS) (X' := 64 * W.gapS) 26 2 0 w.store.state ρ w.extItem
      have : 64 * W.gapS - 64 * w.gapS = 64 * (W.gapS - w.gapS) := by rw [Nat.mul_sub]
      omega

theorem le_floor {W : World} {a : Nat} (hs : a ≤ W.store.pts) (hr : ∀ P ∈ W.replies, a ≤ P) : a ≤ W.floor := by
  rw [floor_eq W]
  rcases foldl_min_cases W.replies W.store.pts with h | h
  · rw [h]; exact hs
  · exact hr _ h

/-- Every reply pts in flight is at least 1: a reset's is the server's pts when it answered, a first launch's
getState's (M8a). -/
theorem replies_pos {w : World} (L : LInv w) : ∀ P ∈ w.replies, 1 ≤ P := by
  intro P hP
  rcases mem_replies.mp hP with h | h | h | h | h | h | h
  · cases hc : w.core with
    | none => simp [hc] at h
    | some c =>
      simp only [hc, Option.map_some, Option.getD_some] at h
      obtain ⟨e, he, heP⟩ := List.mem_filterMap.mp h
      cases hr : e.running with
      | none => rw [hr] at heP; cases heP
      | some r =>
        rw [hr] at heP
        cases r with
        | resetWait t P' =>
          simp [runningReplyPts] at heP; subst heP
          exact L.replyPos _ (.inl ⟨c, hc, e, he, t, .inl hr⟩)
        | reset t P' =>
          simp [runningReplyPts] at heP; subst heP
          exact L.replyPos _ (.inl ⟨c, hc, e, he, t, .inr hr⟩)
        | firstLaunchCommit t b st f =>
          simp [runningReplyPts] at heP; subst heP
          exact L.firstPos _ ⟨t, st, rfl, .inr (.inr (.inr (.inr ⟨c, hc, e, he, b, f, hr⟩)))⟩
        | _ => simp [runningReplyPts] at heP
  · obtain ⟨e, he, heP⟩ := List.mem_filterMap.mp h
    cases e with
    | resetAccount t P' => simp [effectReplyPts] at heP; subst heP; exact L.replyPos _ (.inr (.inl ⟨t, he⟩))
    | firstLaunchCommit t b st =>
      simp [effectReplyPts] at heP; subst heP; exact L.firstPos _ ⟨t, st, rfl, .inr (.inl ⟨b, he⟩)⟩
    | _ => simp [effectReplyPts] at heP
  · obtain ⟨y, hy, hyP⟩ := List.mem_filterMap.mp h
    cases y with
    | answered t a =>
      cases a with
      | differenceTooLong P' =>
        simp [inputReplyPts] at hyP; subst hyP; exact L.replyPos _ (.inr (.inr (.inl ⟨t, hy⟩)))
      | firstPage st => simp [inputReplyPts] at hyP; subst hyP; exact L.firstPos _ ⟨t, st, rfl, .inl hy⟩
      | _ => simp [inputReplyPts] at hyP
    | _ => simp [inputReplyPts] at hyP
  · obtain ⟨y, hy, rfl⟩ := List.mem_map.mp h
    exact L.replyPos _ (.inr (.inr (.inr (.inl ⟨y.1, hy⟩))))
  · obtain ⟨y, hy, rfl⟩ := List.mem_map.mp h
    exact L.replyPos _ (.inr (.inr (.inr (.inr ⟨y.1, y.2.2, hy⟩))))
  · obtain ⟨y, hy, rfl⟩ := List.mem_map.mp h
    exact L.firstPos _ ⟨y.1, y.2, rfl, .inr (.inr (.inl hy))⟩
  · obtain ⟨y, hy, rfl⟩ := List.mem_map.mp h
    exact L.firstPos _ ⟨y.1, y.2.1, rfl, .inr (.inr (.inr (.inl ⟨y.2.2, hy⟩)))⟩

/-- The extension's running head reads the store only for staleness (it never asks getState, M8a). -/
theorem pollCost_store_ext {ρ : Running Unit} (hρ : ExtRun ρ) (X S fin spts : Nat) (hS : 25 ≤ S)
    (store store' : Option AccountState) (it : Item) :
    pollCost X S fin spts store' ρ it ≤ pollCost X S fin spts store ρ it + S := by
  cases ρ with
  | readInputs t => simp only [pollCost]; (repeat' split) <;> omega
  | request t r f =>
    cases r <;> (try simp only [ExtRun] at hρ) <;> (simp only [pollCost, staleOf]; (repeat' split) <;> omega)
  | retry t r f =>
    cases r <;> (try simp only [ExtRun] at hρ) <;> (simp only [pollCost, staleOf]; (repeat' split) <;> omega)
  | commit t a =>
    cases a <;> (try simp only [ExtRun] at hρ) <;> (simp only [pollCost]; (repeat' split) <;> omega)
  | _ => simp only [ExtRun] at hρ

/-- The store raised (a first launch's write): the extension's work rises by at most its head's flip to stale. -/
theorem extCost_first {w W : World} (X : LExt w) (he : W.ext = w.ext) (hi : W.extItem = w.extItem)
    (hv : W.server.pts = w.server.pts) (hpts : w.store.pts ≤ W.store.pts) : W.extCost ≤ w.extCost + 26 := by
  cases hx : w.ext with
  | none => simp [World.extCost, he, hx]
  | some c =>
    rw [extCost_some (he.trans hx), extCost_some hx, hi]
    have hX : 64 * W.gapS ≤ 64 * w.gapS := by unfold World.gapS; rw [hv]; omega
    rcases X.shape c hx with ⟨hq, _⟩ | ⟨ev, ρ, hq, hρ, _⟩
    · simp [hq]
    · rw [hq]
      simp only [List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, extEntry, Nat.add_zero]
      have h1 := pollCost_store_ext hρ (64 * W.gapS) 26 2 0 (by omega) w.store.state W.store.state w.extItem
      have h2 := pollCost_mono hX 26 2 0 w.store.state ρ w.extItem
      omega

/-- A first launch's write or skip keeps no reply pts but those before (its answer's state goes). -/
theorem replies_commitFirst {w : World} {i : Nat} {x : Token × AccountState × List ResetTop} (S : Store)
    (cw : ChannelWorld) : ∀ P ∈ (commitFirstW w i x S cw).replies, P ∈ w.replies := by
  intro P hP
  rcases mem_replies.mp hP with h | h | h | h | h | h | h
  · exact mem_replies.mpr (.inl h)
  · exact mem_replies.mpr (.inr (.inl h))
  · have h' : P ∈ (w.inbox ++ [Input.resetDone x.1 S.state]).filterMap inputReplyPts := h
    rw [List.filterMap_append, List.mem_append] at h'
    rcases h' with h' | h'
    · exact mem_replies.mpr (.inr (.inr (.inl h')))
    · simp [inputReplyPts] at h'
  · exact mem_replies.mpr (.inr (.inr (.inr (.inl h))))
  · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inl h)))))
  · exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl h))))))
  · have h' : P ∈ (w.firstLaunchAnswers.eraseIdx i).map (·.2.1.pts) := h
    obtain ⟨y, hy, hyP⟩ := List.mem_map.mp h'
    exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr (List.mem_map.mpr ⟨y, mem_eraseIdx hy, hyP⟩)))))))

/-- A first launch's write (M8a): the store had no state, so the floor was 0; the write raises it to at least 1,
which pays the poll the head resumes (and the extension's flip). -/
theorem measure_commitFirstLaunch {w : World} (L : LInv w) (B : LInbox w) (X : LExt w) {i : Nat}
    {x : Token × AccountState × List ResetTop} (hx : w.firstLaunchAnswers[i]? = some x) (hn : w.store.state = none) :
    (commitFirstW w i x (w.store.firstLaunchTo x.2.2 x.2.1) w.chan).measure < w.measure := by
  obtain ⟨t, st, tops⟩ := x
  have hmem : (t, st, tops) ∈ w.firstLaunchAnswers := List.mem_of_getElem? hx
  have hin : (t, Cls.reset) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inr (.inr (List.mem_map.mpr ⟨_, hmem, rfl⟩))))))))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, -, hcls, hv, hidle⟩ := head_of_item L hcore hin
  -- without a state the head is the first launch's reset: an account reset's needs one
  obtain ⟨t0, b0, st0, f0, rfl⟩ : ∃ t0 b0 st0 f0, ρ = .firstLaunchCommit t0 b0 st0 f0 := by
    cases ρ <;> simp [Running.cls] at hcls
    · exact absurd hn (noStore_false (L.core c hcore) hq (by simp [NoBasis]))
    · exact ⟨_, _, _, _, rfl⟩
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have hst1 : 1 ≤ st.pts := L.firstPos _ ⟨t, st, rfl, .inr (.inr (.inr (.inl ⟨tops, hmem⟩)))⟩
  have hSst : (w.store.firstLaunchTo tops st).state = some st := rfl
  have hW : Inv (commitFirstW w i (t, st, tops) (w.store.firstLaunchTo tops st) w.chan) := inv_commitFirstLaunch L.inv hx
  have BW := linbox_commitFirstW L B hx (S := w.store.firstLaunchTo tops st)
    (fun _ => by rw [pts_some hSst]; exact hst1) w.chan
  have hiw := appItem_fans L.inv B hmem
  have hrepl := replies_commitFirst (w := w) (i := i) (x := (t, st, tops)) (w.store.firstLaunchTo tops st) w.chan
  have hw0 : w.store.pts = 0 := by simp [Store.pts, hn]
  have hfw : w.floor = 0 := by have := floor_le_store w; omega
  generalize hWd : commitFirstW w i (t, st, tops) (w.store.firstLaunchTo tops st) w.chan = W at hW BW hrepl ⊢
  have hWc : W.core = some c := by subst hWd; exact hcore
  have hWst : W.store.state = some st := by subst hWd; rfl
  have hWpts : W.store.pts = st.pts := pts_some hWst
  have hWsv : W.server = w.server := by subst hWd; rfl
  have hWx : W.ext = w.ext := by subst hWd; rfl
  have hWxi : W.extItem = w.extItem := by subst hWd; rfl
  have hWpo : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets := by subst hWd; rfl
  have hWxe : quiet W.extEffects = quiet w.extEffects := by subst hWd; rfl
  have hWe : quiet W.effects = quiet w.effects := by subst hWd; rfl
  have hiW : W.appItem = .inp (.resetDone t (some st)) :=
    (appItem_inp hW BW (by subst hWd; simp [commitFirstW, Store.firstLaunchTo])).1
  have hWfl : 1 ≤ W.floor :=
    le_floor (by rw [hWpts]; exact hst1) (fun P hP => replies_pos L P (hrepl P hP))
  have hWle : W.store.pts ≤ w.server.pts := by rw [← hWsv]; exact hW.store.ptsLe
  have hfW : W.floor ≤ W.store.pts := floor_le_store W
  have hg : W.gapF + 1 ≤ w.gapF := by unfold World.gapF; rw [hWsv, hfw]; omega
  refine measure_store_step (d := 26) hcore hWc (by rw [hWsv])
    (extCost_first X hWx hWxi (by rw [hWsv]) (by rw [hWpts, hw0]; omega)) hWpo (by rw [hfw]; omega) hWxe hq hidle ?_
  rw [hiW, hiw, hWe, hWst, hn]
  simp only [appEntry, pollCost, withState, Option.isSome_some, Option.isSome_none, ite_true, Bool.false_eq_true,
    ite_false]
  omega

/-- A first launch's reset that finds a state stored writes nothing (M8a): only the head moves, to its result. -/
theorem measure_commitFirstLaunchSkip {w : World} (L : LInv w) (B : LInbox w) {i : Nat}
    {x : Token × AccountState × List ResetTop} (hx : w.firstLaunchAnswers[i]? = some x)
    (hs : w.store.state.isSome = true) : (commitFirstW w i x w.store w.chan).measure < w.measure := by
  obtain ⟨t, st, tops⟩ := x
  have hmem : (t, st, tops) ∈ w.firstLaunchAnswers := List.mem_of_getElem? hx
  have hin : (t, Cls.reset) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inr (.inr (List.mem_map.mpr ⟨_, hmem, rfl⟩))))))))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, -, hcls, hv, hidle⟩ := head_of_item L hcore hin
  obtain ⟨b, hb⟩ : ∃ b, w.store.state = some b := Option.isSome_iff_exists.mp hs
  have hW : Inv (commitFirstW w i (t, st, tops) w.store w.chan) := inv_commitFirstLaunchSkip L.inv hx
  have BW := linbox_commitFirstW L B hx (S := w.store) L.ptsPos w.chan
  have hiw := appItem_fans L.inv B hmem
  have hiW : (commitFirstW w i (t, st, tops) w.store w.chan).appItem = .inp (.resetDone t (some b)) := by
    rw [(appItem_inp hW BW (i := .resetDone t w.store.state) (by simp [commitFirstW])).1, hb]
  refine measure_item_step hcore hcore rfl rfl (extCost_congr rfl rfl rfl rfl) rfl
    (floor_mono (floor_le_store w) fun P hP => floor_le_reply (replies_commitFirst _ _ P hP)) rfl hq hidle ?_
  rw [hiW, hiw]
  cases ρ <;> simp [Running.cls] at hcls
  all_goals
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    simp [appEntry, pollCost, withState, hb, commitFirstW]

theorem resetTo_state (store : Store) (tops : List ResetTop) (P : Nat) :
    (store.resetTo tops P).state = store.state.map fun s => { s with pts := P } := rfl

/-- The reset's write: the head's drop to the poll from `P` pays the extension's rise to `P` and its flip. Past its
answer (the extension moved the store above `P` meanwhile, phase C2) the write keeps the stored pts, so the store, the
floor and the extension rise no further than to `P`'s. -/
theorem measure_commitReset {w : World} (L : LInv w) (B : LInbox w) (X : LExt w) (G : LRP w) {i : Nat}
    {x : Token × Nat × List ResetTop} (hx : w.accountResetAnswers[i]? = some x) :
    ({ w with store := w.store.accountResetWrite x.2.2 x.2.1, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
               inbox := w.inbox ++ [.resetDone x.1 (w.store.accountResetWrite x.2.2 x.2.1).state] } : World).measure <
      w.measure := by
  obtain ⟨t, P, tops⟩ := x
  have hmem : (t, P, tops) ∈ w.accountResetAnswers := List.mem_of_getElem? hx
  have hin : (t, Cls.reset) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))))))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  obtain ⟨ρ, op, rest, hrun, hq, -, -, hv, hidle⟩ := head_of_item L hcore hin
  have hr := G c hcore t P (.inr (.inr ⟨tops, hmem⟩))
  rw [hrun] at hr; obtain rfl := Option.some.inj hr
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have hW0 := inv_commitResetWrite L.inv hx
  have BW : LInbox ({ w with store := w.store.accountResetWrite tops P, accountResetAnswers := w.accountResetAnswers.eraseIdx i, inbox := w.inbox ++ [.resetDone t (w.store.accountResetWrite tops P).state] } : World) :=
    linbox_commitReset L B hx (S := w.store.accountResetWrite tops P) rfl w.chan
  have hiw := appItem_rans L.inv B hmem
  -- nothing else is on its way: the answer is the one item
  have h1 := B.one; rw [items_len] at h1
  have hA1 := one_le_length hmem
  have hE := tokenless_of_len (l := w.effects) (by omega)
  have hI : w.inbox = [] := inbox_nil_of_items L.inv (by omega)
  have hS : w.accountResets = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hA : w.accountResetAnswers = [(t, P, tops)] := len_one hmem (by omega)
  have hF : w.firstLaunches = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hFA : w.firstLaunchAnswers = [] := List.eq_nil_of_length_eq_zero (by omega)
  obtain ⟨b, hb⟩ : ∃ b, w.store.state = some b := by
    cases hs : w.store.state with
    | some b => exact ⟨b, rfl⟩
    | none => exact absurd hs (noStore_false (L.core c hcore) hq (by simp [NoBasis]))
  have hW := hW0 (by rw [hb]; rfl)
  generalize hWd : ({ w with store := w.store.accountResetWrite tops P, accountResetAnswers := w.accountResetAnswers.eraseIdx i, inbox := w.inbox ++ [.resetDone t (w.store.accountResetWrite tops P).state] } : World) = W at hW BW ⊢
  have hWc : W.core = some c := by rw [← hWd, ← hcore]
  have hWsv : W.server = w.server := by rw [← hWd]
  have hWx : W.ext = w.ext := by rw [← hWd]
  have hWxi : W.extItem = w.extItem := by rw [← hWd]; rfl
  have hWpo : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets := by rw [← hWd]
  have hWxe : quiet W.extEffects = quiet w.extEffects := by rw [← hWd]
  have hWe : quiet W.effects = quiet w.effects := by rw [← hWd]
  have hwr := accountResetWrite_state (store := w.store) (by rw [hb]; rfl) tops P
  have hWpts : P ≤ W.store.pts := by
    rw [← hWd]; show P ≤ (w.store.accountResetWrite tops P).pts
    rw [hwr.2]; split <;> omega
  have hiW : W.appItem = .inp (.resetDone t (w.store.accountResetWrite tops P).state) :=
    (appItem_inp hW BW (by rw [← hWd]; simp)).1
  -- the replies: the head's `P` alone
  have hrep : ∀ Q ∈ W.replies, Q = P := by
    intro Q hQ
    have hq' := queueReplies_nil (s := { c with queue := rest }) (by unfold WF QueueWF; cases rest with
      | nil => trivial
      | cons y ys => exact fun z hz => hidle z (List.mem_cons_of_mem y hz)) (fun _ _ => ⟨by
        unfold State.running?; cases rest with
        | nil => simp
        | cons y ys => simp [hidle y (List.mem_cons_self ..)], by
        unfold State.running?; cases rest with
        | nil => simp
        | cons y ys => simp [hidle y (List.mem_cons_self ..)], fun b st f => by
        unfold State.running?; cases rest with
        | nil => simp
        | cons y ys => simp [hidle y (List.mem_cons_self ..)]⟩)
    unfold World.replies at hQ
    rw [hWc] at hQ
    have hWE : W.effects = w.effects := by rw [← hWd]
    have hWI : W.inbox = [.resetDone t (w.store.accountResetWrite tops P).state] := by rw [← hWd]; simp [hI]
    have hWS : W.accountResets = [] := by rw [← hWd]; exact hS
    have hWA : W.accountResetAnswers = [] := by
      rw [← hWd]; show w.accountResetAnswers.eraseIdx i = []
      rw [hA]; have : i = 0 := by have := lt_of_getElem? hx; rw [hA] at this; simpa using this
      subst this; rfl
    have hWF : W.firstLaunches = [] := by rw [← hWd]; exact hF
    have hWFA : W.firstLaunchAnswers = [] := by rw [← hWd]; exact hFA
    rw [hWE, hWI, hWS, hWA, hWF, hWFA, effectReplies_nil (fun t' P' h => by have := hE _ h; simp [Effect.token?] at this)
      (fun t' b st h => by have := hE _ h; simp [Effect.token?] at this)] at hQ
    simp only [Option.map_some, Option.getD_some, List.filterMap_cons, List.filterMap_nil, inputReplyPts,
      List.map_nil, List.append_nil, hq] at hQ
    simp only [queueReplies] at hq'
    rw [hq'] at hQ
    simpa [runningReplyPts] using hQ
  have hfW : P ≤ W.floor := by
    rw [floor_eq]
    rcases foldl_min_cases W.replies W.store.pts with h | h
    · rw [h]; exact hWpts
    · rw [hrep _ h]; exact Nat.le_refl _
  have hfw : w.floor ≤ P :=
    floor_le_reply (mem_replies.mpr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))))))
  have hgS : W.gapS ≤ w.server.pts - P := by unfold World.gapS; rw [hWsv]; omega
  have hgF : W.gapF ≤ w.server.pts - P := by unfold World.gapF; rw [hWsv]; omega
  refine measure_store_step (d := 64 * (w.server.pts - P) + 26) hcore hWc (by rw [hWsv])
    (by have := extCost_any X hWx hWxi (by rw [hWsv]) (by
          rw [← hWd]; exact accountResetWrite_isSome w.store tops P)
        have : W.gapS - w.gapS ≤ w.server.pts - P := by omega
        omega)
    hWpo (Nat.le_trans hfw hfW) hWxe hq hidle ?_
  rw [hiW, hiw, hWe]
  simp [appEntry, pollCost, resetPath, afterReset]
  omega

/-! ### The extension's moves -/

theorem extItems_len (w : World) : w.extItems.length = (w.extEffects.filterMap Effect.item?).length +
    w.extRequests.length + (w.extInbox.filterMap Input.item?).length + w.extTimers.length := by
  simp only [World.extItems, List.length_append, List.length_map]

theorem extLen {w : World} (inv : Inv w) (X : LExt w) : w.extItems.length ≤ 1 := by
  cases hx : w.ext with
  | none => rw [extItems_nil_of_down inv hx]; simp
  | some c => exact extShape_len (X.shape c hx)

theorem extInbox_items_len {w : World} (inv : Inv w) :
    (w.extInbox.filterMap Input.item?).length = w.extInbox.length :=
  length_filterMap_all fun j hj => by
    obtain ⟨t', ht'⟩ := Option.isSome_iff_exists.mp (inv.ext.tokens j hj)
    obtain ⟨k', hk'⟩ := item_of_token ht'; rw [hk']; rfl

theorem extItem_eff {w : World} (h1 : w.extItems.length ≤ 1) {e : Effect Unit} (he : e ∈ w.extEffects)
    (ht : e.token?.isSome = true) : w.extItem = .eff e := by
  rw [extItems_len] at h1; exact itemOf_eff (find_single he ht (by omega)) _ _ _ _ _ _ _

theorem extItem_req {w : World} (h1 : w.extItems.length ≤ 1) {x : Token × Request} (hx : x ∈ w.extRequests) :
    w.extItem = .req x.2 := by
  rw [extItems_len] at h1
  have hr := one_le_length hx
  have hreq := len_one hx (by omega)
  have hE := tokenless_of_len (l := w.extEffects) (by omega)
  unfold World.extItem; rw [hreq]; exact itemOf_req hE x [] _ _ _ _ _ _

theorem extItem_inp {w : World} (inv : Inv w) (h1 : w.extItems.length ≤ 1) {i : Input Unit} (hi : i ∈ w.extInbox) :
    w.extItem = .inp i := by
  rw [extItems_len] at h1
  have hlen := extInbox_items_len inv
  have hm := one_le_length hi
  have hE := tokenless_of_len (l := w.extEffects) (by omega)
  have hR : w.extRequests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.extInbox = [i] := len_one hi (by omega)
  unfold World.extItem; rw [hR, hI]; exact itemOf_inp hE i [] _ _ _ _ _

theorem extItem_timer {w : World} (inv : Inv w) (h1 : w.extItems.length ≤ 1) {t : Token} (ht : t ∈ w.extTimers) :
    w.extItem = .timer := by
  rw [extItems_len] at h1
  have hlen := extInbox_items_len inv
  have hm := one_le_length ht
  have hE := tokenless_of_len (l := w.extEffects) (by omega)
  have hR : w.extRequests = [] := List.eq_nil_of_length_eq_zero (by omega)
  have hI : w.extInbox = [] := List.eq_nil_of_length_eq_zero (by omega)
  obtain ⟨t', T, hT⟩ : ∃ t' T, w.extTimers = t' :: T := by
    cases hT : w.extTimers with
    | nil => rw [hT] at ht; cases ht
    | cons t' T => exact ⟨t', T, rfl⟩
  unfold World.extItem; rw [hR, hI, hT]; exact itemOf_timer hE t' T _ _ _ _

/-- The extension's item is its running poll head's. -/
theorem extHead {w : World} (X : LExt w) {c : State Unit} (hx : w.ext = some c) {x : Token × Cls}
    (hin : x ∈ w.extItems) : ∃ ev ρ, c.queue = [⟨.fetchDifference ev, some ρ⟩] ∧ ExtRun ρ ∧ x = (ρ.token, ρ.cls) := by
  rcases X.shape c hx with ⟨_, hnil⟩ | ⟨ev, ρ, hq, hρ, hits⟩
  · rw [hnil] at hin; cases hin
  · rw [hits] at hin; exact ⟨ev, ρ, hq, hρ, List.mem_singleton.mp hin⟩

theorem extCost_head {w : World} {c : State Unit} (hx : w.ext = some c) {ev : Array Unit} {ρ : Running Unit}
    (hq : c.queue = [⟨.fetchDifference ev, some ρ⟩]) :
    w.extCost = pollCost (64 * w.gapS) 26 2 0 w.store.state ρ w.extItem := by
  rw [extCost_some hx, hq]; simp [extEntry]

theorem extCost_empty {w : World} {c : State Unit} (hx : w.ext = some c) (hq : c.queue = []) : w.extCost = 0 := by
  rw [extCost_some hx, hq]; rfl

/-- A move of the extension's alone: its work and quiet effects drop. -/
theorem measure_ext {w W : World} (happ : W.appCost = w.appCost)
    (hp : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets) (hg : W.gapF = w.gapF)
    (he : quiet W.effects = quiet w.effects) (h : W.extCost + quiet W.extEffects < w.extCost + quiet w.extEffects) :
    W.measure < w.measure := by
  unfold World.measure; rw [happ, hp, hg, he]; omega

theorem ext_core_of_item {w : World} (inv : Inv w) {x : Token × Cls} (h : x ∈ w.extItems) : ∃ c, w.ext = some c := by
  cases hc : w.ext with
  | some c => exact ⟨c, rfl⟩
  | none => rw [extItems_nil_of_down inv hc] at h; cases h

theorem quietExt_erase {E : List (Effect Unit)} {i : Nat} {e : Effect Unit} (he : E[i]? = some e)
    (ht : e.token?.isSome = true) : quiet (E.eraseIdx i) = quiet E := by
  have := quiet_erase he
  have hn : e.token?.isNone = false := by cases h : e.token? <;> simp_all
  simp only [hn, Bool.false_eq_true, ite_false, Nat.add_zero] at this; exact this

/-- The extension performs an effect other than its commit. -/
theorem measure_extPerform_token {w : World} (L : LInv w) (X : LExt w) {i : Nat} {e : Effect Unit}
    (he : w.extEffects[i]? = some e) (hnc : ∀ t p, e ≠ .commit t p) :
    ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect e).measure < w.measure := by
  have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
  have hE := X.effs e hmem
  have h1 := extLen L.inv X
  have hW := inv_extPerform L.inv he
  have XW := lext_perform L.inv X he
  have h1W := extLen hW XW
  -- a status: dropped
  by_cases hst : ∃ st, e = .status st
  · obtain ⟨st, rfl⟩ := hst
    have hitem : ({ w with extEffects := w.extEffects.eraseIdx i } : World).extItem = w.extItem := by
      simp only [World.extItem, itemOf, find_erase_tokenless he rfl]
    have hq := quiet_erase he
    simp only [Effect.token?, Option.isNone_none, ite_true] at hq
    have hWeq : ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect (.status st)) =
        ({ w with extEffects := w.extEffects.eraseIdx i } : World) := rfl
    rw [hWeq]
    refine measure_ext rfl rfl rfl rfl ?_
    rw [extCost_congr (W := ({ w with extEffects := w.extEffects.eraseIdx i } : World)) (w := w) rfl hitem rfl rfl]
    show w.extCost + quiet (w.extEffects.eraseIdx i) < _
    omega
  have ht : e.token?.isSome = true := by
    cases e <;> simp [ExtEff] at hE <;> simp_all [Effect.token?]
  obtain ⟨k, hk⟩ := Option.isSome_iff_exists.mp ((item_isSome e).trans ht)
  have hin : k ∈ w.extItems := mem_extItems.mpr (.inl (List.mem_filterMap.mpr ⟨e, hmem, hk⟩))
  obtain ⟨c, hx⟩ := ext_core_of_item L.inv hin
  obtain ⟨ev, ρ, hq, hρ, rfl⟩ := extHead X hx hin
  have hiw := extItem_eff h1 hmem ht
  have hqe := quietExt_erase he ht
  have hWx : ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect e).ext = some c := by
    rw [extPerformEffect_ext]; exact hx
  have hnc' : ∀ t p, e = .commit t p → False := fun t p h => hnc t p h
  refine measure_ext (by cases e <;> first | rfl | exact absurd rfl (hnc' _ _))
    (by cases e <;> first | rfl | exact absurd rfl (hnc' _ _)) (by cases e <;> first | rfl | exact absurd rfl (hnc' _ _))
    (by cases e <;> first | rfl | exact absurd rfl (hnc' _ _)) ?_
  rw [extCost_head hWx hq, extCost_head hx hq, hiw]
  cases e with
  | readPollInputs t' =>
    have hiW := extItem_inp hW h1W (show Input.pollInputs t' ⟨w.store.state, w.ptsTotalLimit⟩ ∈
      w.extInbox ++ [.pollInputs t' ⟨w.store.state, w.ptsTotalLimit⟩] by simp)
    simp only [World.extPerformEffect] at hiW ⊢
    rw [hiW, hqe]
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .readInputs t0 := by
      cases ρ <;> simp [Effect.item?, Running.cls] at hk ⊢ <;> simp [ExtRun] at hρ
    simp [pollCost, World.gapS]
  | send t' r =>
    have hiW := extItem_req h1W (show (t', r) ∈ w.extRequests ++ [(t', r)] by simp)
    simp only [World.extPerformEffect] at hiW ⊢
    rw [hiW, hqe]
    obtain ⟨t0, r0, f0, rfl⟩ : ∃ t0 r0 f0, ρ = .request t0 r0 f0 := by
      cases ρ <;> simp [Effect.item?, Running.cls] at hk ⊢ <;> simp [ExtRun] at hρ
    cases r0 <;> simp [ExtRun] at hρ
    simp [pollCost, reqItem, World.gapS]
  | startTimer t' ms =>
    have hiW := extItem_timer hW h1W (show t' ∈ w.extTimers ++ [t'] by simp)
    simp only [World.extPerformEffect] at hiW ⊢
    rw [hiW, hqe]
    obtain ⟨t0, r0, f0, rfl⟩ : ∃ t0 r0 f0, ρ = .retry t0 r0 f0 := by
      cases ρ <;> simp [Effect.item?, Running.cls] at hk ⊢ <;> simp [ExtRun] at hρ
    cases r0 <;> simp [ExtRun] at hρ
    simp [pollCost, timerItem, World.gapS]
  | commit t' p => exact absurd rfl (hnc t' p)
  | status st => exact absurd ⟨st, rfl⟩ hst
  | _ => simp [ExtEff] at hE

/-- The server answers the extension's request. -/
theorem measure_extAnswer {w : World} (L : LInv w) (X : LExt w) {i : Nat} {t : Token} {r : Request}
    (hr : w.extRequests[i]? = some (t, r)) {s' : Server} {a : Answer Unit} (hans : w.answerOf r = some (s', a)) :
    (extReplied w s' i t a).measure < w.measure := by
  obtain ⟨hs, hdiff⟩ := answerOf_spec hans
  subst hs
  have hmem : (t, r) ∈ w.extRequests := List.mem_of_getElem? hr
  have hin : (t, Cls.req) ∈ w.extItems := mem_extItems.mpr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))
  obtain ⟨c, hx⟩ := ext_core_of_item L.inv hin
  obtain ⟨ev, ρ, hq, hρ, hρt⟩ := extHead X hx hin
  have hW : Inv (extReplied w w.server i t a) := inv_extAnswer L.inv hr hans
  have XW := lext_reply L.inv X hr w.server a
  have hiW := extItem_inp hW (extLen hW XW) (show Input.answered t a ∈ w.extInbox ++ [.answered t a] by simp)
  have hiw := extItem_req (extLen L.inv X) hmem
  refine measure_ext rfl rfl rfl rfl ?_
  rw [extCost_head (w := extReplied w w.server i t a) hx hq, extCost_head hx hq, hiW, hiw]
  simp only [Prod.mk.injEq] at hρt
  obtain ⟨t0, r0, f0, rfl⟩ : ∃ t0 r0 f0, ρ = .request t0 r0 f0 := by
    cases ρ <;> simp [Running.cls] at hρt ⊢
  obtain ⟨b, l, rfl⟩ : ∃ b l, r0 = .getDifference b l := by cases r0 <;> simp [ExtRun] at hρ ⊢
  have hext : ansExtra 0 a = 0 := by
    cases r with
    | firstPage _ _ =>
      -- the extension never asks for the first launch's batch: its request is its head's
      exfalso
      have ci := L.inv.ext.inv c hx
      have hrun := running_head ci.wf (x := ⟨.fetchDifference ev, some (.request t0 (.getDifference b l) f0)⟩)
        (by rw [hq]; simp) rfl
      have ht0 : t = t0 := by simpa [Running.token] using hρt.1
      subst ht0
      exact absurd (ci.requests t _ hmem _ f0 hrun) (by simp)
    | getDifference b' l' =>
      have hd := hdiff b' l' rfl
      unfold Server.difference at hd
      split at hd
      · simp [WireAnswer.toAnswer] at hd; subst hd; rfl
      · split at hd
        · simp only [WireAnswer.toAnswer, Option.some.injEq] at hd; subst hd; simp [ansExtra]
        · dsimp only at hd; split at hd <;> simp [WireAnswer.toAnswer] at hd <;> subst hd <;> rfl
  have hq' : quiet (extReplied w w.server i t a).extEffects = quiet w.extEffects := rfl
  rw [hq']
  simp [pollCost, reqItem, hext, extReplied, World.gapS]

/-- The extension's retry timer fires. -/
theorem measure_extFire {w : World} (L : LInv w) (X : LExt w) {i : Nat} {t : Token} (ht : w.extTimers[i]? = some t) :
    (extFired w i t).measure < w.measure := by
  have hmem : t ∈ w.extTimers := List.mem_of_getElem? ht
  have hin : (t, Cls.timer) ∈ w.extItems :=
    mem_extItems.mpr (.inr (.inr (.inr (List.mem_map.mpr ⟨_, hmem, rfl⟩))))
  obtain ⟨c, hx⟩ := ext_core_of_item L.inv hin
  obtain ⟨ev, ρ, hq, hρ, hρt⟩ := extHead X hx hin
  have hW : Inv (extFired w i t) :=
    ⟨L.inv.shape, L.inv.store, L.inv.pushes, L.inv.app, proc_fire L.inv.ext ht, L.inv.resets⟩
  have XW := lext_fire L.inv X ht
  have hiW := extItem_inp hW (extLen hW XW) (show Input.timerFired t ∈ w.extInbox ++ [.timerFired t] by simp)
  have hiw := extItem_timer L.inv (extLen L.inv X) hmem
  refine measure_ext rfl rfl rfl rfl ?_
  rw [extCost_head (w := extFired w i t) hx hq, extCost_head hx hq, hiW, hiw]
  simp only [Prod.mk.injEq] at hρt
  obtain ⟨t0, r0, f0, rfl⟩ : ∃ t0 r0 f0, ρ = .retry t0 r0 f0 := by
    cases ρ <;> simp [Running.cls] at hρt ⊢ <;> simp [ExtRun] at hρ
  obtain ⟨b, l, rfl⟩ : ∃ b l, r0 = .getDifference b l := by cases r0 <;> simp [ExtRun] at hρ ⊢
  have hq' : quiet (extFired w i t).extEffects = quiet w.extEffects := rfl
  rw [hq']
  simp [pollCost, timerItem, extFired, World.gapS]

/-! ### The extension's commit -/

/-- A plan the store takes from state `b` leaves a state at or above `b`. -/
theorem plan_mono {s : Server} {limits : Limits} {p : WritePlan Unit} (hok : PlanOk s limits p)
    (hn : 0 < limits.differenceSlice) {b : AccountState} (hh : p.guard.holds (some b) = true) {st : AccountState}
    (hst : p.state = some st) : b.pts ≤ st.pts := by
  rcases hok with ⟨st0, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hd, hao⟩
  · unfold batchPlan at hh hst
    rw [sequence_genuine hg] at hh hst
    by_cases hadv : (ptsRun st0 gs).advanced = true
    · simp only [hadv, ite_true, StateGuard.holds, beq_iff_eq, Option.some.injEq] at hh hst
      subst hh; subst hst; exact ptsRun_le _ gs
    · simp [hadv] at hst
  · rcases hao with (⟨e, rfl⟩ | ⟨st0, rfl⟩) | ⟨shape, s₀, _, _, hda⟩
    · rcases hd with hd | hd <;> simp [differencePlan, extensionDifferencePlan] at hd
    · rcases hd with hd | hd <;> simp [differencePlan, extensionDifferencePlan] at hd
    · have hg : p.guard = .state basis := by
        rcases hd with hd | hd <;> cases a <;> simp [differencePlan, extensionDifferencePlan] at hd <;> rw [← hd]
      rw [hg, holds_state_iff] at hh
      obtain rfl : basis = b := Option.some.inj hh
      rcases hd with hd | hd <;> cases a <;> simp [differencePlan, extensionDifferencePlan] at hd <;> rw [← hd] at hst <;>
        simp only [Option.some.injEq] at hst <;> rw [← hst]
      all_goals first
        | exact Nat.le_refl _
        | (have := difference_above hda; (try simp only at this ⊢); omega)
        | (have := slice_advances hn hda; (try simp only at this ⊢); omega)

theorem appEntry_store (X spts : Nat) (store store' : Option AccountState) (hsome : store'.isSome = store.isSome)
    (it : Item) (x : Entry Unit) : appEntry X spts store' it x ≤ appEntry X spts store it x + 48 := by
  obtain ⟨op, r⟩ := x
  cases op <;> cases r <;> simp only [appEntry] <;> try omega
  rename_i ev ρ
  have := pollCost_store X 48 20 spts (by omega) store store' hsome ρ it; omega

/-- The store written by the other writer: the app's work rises by at most its head's flip to stale. -/
theorem appCost_store {w W : World} (inv : Inv w) (hc : W.core = w.core) (hi : W.appItem = w.appItem)
    (hv : W.server.pts = w.server.pts) (hg : W.gapF ≤ w.gapF) (hsome : W.store.state.isSome = w.store.state.isSome) :
    W.appCost ≤ w.appCost + 48 := by
  cases hx : w.core with
  | none => simp only [World.appCost, hc, hx]; omega
  | some c =>
    rw [appCost_some (hc.trans hx), appCost_some hx, hi, hv]
    have hX : 64 * W.gapF ≤ 64 * w.gapF := Nat.mul_le_mul_left _ hg
    cases hq : c.queue with
    | nil => simp [qcost]
    | cons x rest =>
      have hidle := idle_rest (inv.app.inv c hx).wf hq
      rw [qcost_cons, qcost_cons, qcost_eq_isum hidle, qcost_eq_isum hidle]
      have h1 := appEntry_store (64 * W.gapF) w.server.pts w.store.state W.store.state hsome w.appItem x
      have h2 := appEntry_mono hX w.server.pts w.store.state w.appItem x
      have h3 : isum (64 * W.gapF) rest ≤ isum (64 * w.gapF) rest := by
        rw [← qcost_eq_isum (spts := 0) (store := none) (it := .none) hidle,
          ← qcost_eq_isum (spts := 0) (store := none) (it := .none) hidle]
        exact qcost_mono hX _ _ _ _
      omega

theorem measure_extStore {w W : World} (happ : W.appCost ≤ w.appCost + 48)
    (hp : W.pushes.length + W.owedResets = w.pushes.length + w.owedResets) (hg : W.gapF ≤ w.gapF)
    (he : quiet W.effects = quiet w.effects)
    (h : W.extCost + quiet W.extEffects + 48 < w.extCost + quiet w.extEffects) : W.measure < w.measure := by
  have hpush : (W.pushes.length + W.owedResets) * (64 * W.gapF + 144) ≤
      (w.pushes.length + w.owedResets) * (64 * w.gapF + 144) := by
    rw [hp]; exact Nat.mul_le_mul_left _ (by omega)
  unfold World.measure; omega

/-- The extension's commit on a store without a state (M8a): it writes none (`commit_state_none`), so only the
extension's head moves, to its result; a slice's guard cannot hold there. -/
theorem measure_extPerform_commit_none {w : World} (L : LInv w) (X : LExt w)
    {i : Nat} {t : Token} {p : WritePlan Unit} (he : w.extEffects[i]? = some (.commit t p)) (hs : w.store.state = none) :
    ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect (.commit t p)).measure < w.measure := by
  have hmem : Effect.commit t p ∈ w.extEffects := List.mem_of_getElem? he
  have hin : (t, Cls.commit) ∈ w.extItems := mem_extItems.mpr (.inl (List.mem_filterMap.mpr ⟨_, hmem, rfl⟩))
  obtain ⟨c, hx⟩ := ext_core_of_item L.inv hin
  obtain ⟨ev, ρ, hq, hρ, hρt⟩ := extHead X hx hin
  simp only [Prod.mk.injEq] at hρt
  obtain ⟨t0, after, rfl⟩ : ∃ t0 after, ρ = .commit t0 after := by cases ρ <;> simp [Running.cls] at hρt ⊢
  obtain ⟨isl, evs, st0, rfl⟩ : ∃ i g st, after = .difference i g st := by cases after <;> simp [ExtRun] at hρ ⊢
  simp only [Running.token] at hρt; obtain ⟨rfl, -⟩ := hρt
  have hrun : c.running? = some (.commit t (.difference isl evs st0)) := by unfold State.running?; rw [hq]; rfl
  have hok := ((L.inv.ext.inv c hx).commitHead t p hmem).2
  have hW := inv_extPerform L.inv he
  have XW := lext_perform L.inv X he
  have h1W := extLen hW XW
  have hiw := extItem_eff (extLen L.inv X) hmem rfl
  have hqe := quietExt_erase he rfl
  have hst : (w.store.commit p).store.state = w.store.state := (commit_state_none hok hs).trans hs.symm
  generalize hWd : { w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect (.commit t p) = W at hW h1W ⊢
  have hWst : W.store.state = w.store.state := by subst hWd; exact hst
  have hWpts : W.store.pts = w.store.pts := by unfold Store.pts; rw [hWst]
  have hrep : W.replies = w.replies := by subst hWd; rfl
  have hsv : W.server.pts = w.server.pts := by subst hWd; rfl
  have hfl : W.floor = w.floor := by rw [floor_eq, floor_eq, hrep, hWpts]
  have hgF : W.gapF = w.gapF := by unfold World.gapF; rw [hfl, hsv]
  have hgS : W.gapS = w.gapS := by unfold World.gapS; rw [hWpts, hsv]
  have hWc : W.core = w.core := by subst hWd; rfl
  have hWi : W.appItem = w.appItem := by subst hWd; rfl
  have happ : W.appCost = w.appCost := by unfold World.appCost; rw [hWc, hgF, hWst, hsv, hWi]
  have hWx : W.ext = some c := by subst hWd; exact hx
  have hiW := extItem_inp hW h1W (i := .committed t (w.store.commit p).result)
    (by subst hWd; simp [World.extPerformEffect])
  have hqW : quiet W.extEffects = quiet w.extEffects := by subst hWd; exact hqe
  refine measure_ext happ (by subst hWd; rfl) hgF (by subst hWd; rfl) ?_
  rw [extCost_head hWx hq, extCost_head hx hq, hgS, hWst, hiw, hiW, hqW]
  by_cases hh : p.guard.holds w.store.state = true
  · have hr : (w.store.commit p).result =
        .applied (if p.messages.isEmpty && p.updates.isEmpty then none else some ()) false := by
      simp [Store.commit, hh]
    rw [hr]
    cases isl with
    | false => simp [pollCost, hh]
    | true =>
      obtain ⟨b', x, hg', _, _⟩ := X.advance c hx t p hmem evs st0 hrun
      rw [hg', holds_state_iff, hs] at hh; cases hh
  · have hr : (w.store.commit p).result = .rejected w.store.state := by simp [Store.commit, hh]
    have hh' : p.guard.holds w.store.state = false := by simpa using hh
    rw [hr]; simp [pollCost, hh']

/-- The extension's commit performed: rejected, its result is one step on; written, its result's price (a slice's
with the gap's drop) pays the app's flip. -/
theorem measure_extPerform_commit {w : World} (L : LInv w) (X : LExt w) (hsl : 0 < w.limits.differenceSlice)
    {i : Nat} {t : Token} {p : WritePlan Unit} (he : w.extEffects[i]? = some (.commit t p)) :
    ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect (.commit t p)).measure < w.measure := by
  have hmem : Effect.commit t p ∈ w.extEffects := List.mem_of_getElem? he
  have hin : (t, Cls.commit) ∈ w.extItems := mem_extItems.mpr (.inl (List.mem_filterMap.mpr ⟨_, hmem, rfl⟩))
  obtain ⟨c, hx⟩ := ext_core_of_item L.inv hin
  obtain ⟨ev, ρ, hq, hρ, hρt⟩ := extHead X hx hin
  simp only [Prod.mk.injEq] at hρt
  obtain ⟨t0, after, rfl⟩ : ∃ t0 after, ρ = .commit t0 after := by cases ρ <;> simp [Running.cls] at hρt ⊢
  obtain ⟨isl, evs, st0, rfl⟩ : ∃ i g st, after = .difference i g st := by cases after <;> simp [ExtRun] at hρ ⊢
  simp only [Running.token] at hρt; obtain ⟨rfl, -⟩ := hρt
  have hrun : c.running? = some (.commit t (.difference isl evs st0)) := by unfold State.running?; rw [hq]; rfl
  have hok := ((L.inv.ext.inv c hx).commitHead t p hmem).2
  have hW := inv_extPerform L.inv he
  have XW := lext_perform L.inv X he
  have h1W := extLen hW XW
  have hiw := extItem_eff (extLen L.inv X) hmem rfl
  have hqe := quietExt_erase he rfl
  by_cases hs0 : w.store.state = none
  · exact measure_extPerform_commit_none L X he hs0
  obtain ⟨b, hb⟩ : ∃ b, w.store.state = some b := by
    cases hs : w.store.state with
    | some b => exact ⟨b, rfl⟩
    | none => exact absurd hs hs0
  have hbp : w.store.pts = b.pts := pts_some hb
  by_cases hh : p.guard.holds w.store.state = true
  · have hcm : w.store.commit p = ⟨w.store.apply p, .applied (if p.messages.isEmpty && p.updates.isEmpty then none else some ()) false⟩ := by
      simp [Store.commit, hh]
    simp only [World.extPerformEffect, hcm] at hW h1W ⊢
    generalize hWd : ({ w with extEffects := w.extEffects.eraseIdx i, store := w.store.apply p, extInbox := w.extInbox ++ [.committed t (.applied (if p.messages.isEmpty && p.updates.isEmpty then none else some ()) false)] } : World) = W at hW h1W ⊢
    have hWx : W.ext = some c := by rw [← hWd]; exact hx
    have hiW := extItem_inp hW h1W (i := .committed t (.applied (if p.messages.isEmpty && p.updates.isEmpty then none else some ()) false)) (by rw [← hWd]; simp)
    have hstate : W.store.state = p.state.or (some b) := by rw [← hWd]; simp only; rw [apply_state, hb]
    have hpts : b.pts ≤ W.store.pts := by
      cases hps : p.state with
      | none => rw [pts_some (by rw [hstate, hps]; rfl)]; exact Nat.le_refl _
      | some st => rw [pts_some (by rw [hstate, hps]; rfl)]; exact plan_mono hok hsl (by rw [← hb]; exact hh) hps
    have hle : W.store.pts ≤ w.server.pts := by have := hW.store.ptsLe; rw [← hWd] at this ⊢; exact this
    have hrep : W.replies = w.replies := by rw [← hWd]; rfl
    have hfl : w.floor ≤ W.floor := floor_mono (Nat.le_trans (floor_le_store w) (by rw [hbp]; exact hpts))
      (fun P hP => floor_le_reply (hrep ▸ hP))
    have hgF : W.gapF ≤ w.gapF := gapF_le (by rw [← hWd]) hfl
    have happ := appCost_store L.inv (W := W) (by rw [← hWd]) (by rw [← hWd]; rfl) (by rw [← hWd]) hgF
      (by rw [hstate, hb]; cases p.state <;> rfl)
    refine measure_extStore happ (by rw [← hWd]) hgF (by rw [← hWd]) ?_
    have hWqe : quiet W.extEffects = quiet w.extEffects := by rw [← hWd, ← hqe]
    rw [extCost_head hWx hq, extCost_head hx hq, hiW, hiw, hWqe]
    have hsv : W.server.pts = w.server.pts := by rw [← hWd]
    cases isl with
    | false =>
      have : W.gapS ≤ w.gapS := by unfold World.gapS; rw [hsv, hbp]; omega
      simp [pollCost, hh]; omega
    | true =>
      obtain ⟨b', x, hg', hps, hlt⟩ := X.advance c hx t p hmem evs st0 hrun
      rw [hg', holds_state_iff, hb] at hh
      obtain rfl : b' = b := Option.some.inj hh
      have hWp : W.store.pts = x.pts := pts_some (by rw [hstate, hps]; rfl)
      have : W.gapS + 1 ≤ w.gapS := by unfold World.gapS; rw [hsv, hbp]; omega
      simp [pollCost, hg', holds_state_iff, hb]; omega
  · have hcm : w.store.commit p = ⟨w.store, .rejected w.store.state⟩ := by simp [Store.commit, hh]
    have hh' : p.guard.holds w.store.state = false := by simpa using hh
    simp only [World.extPerformEffect, hcm] at hW h1W ⊢
    have hiW := extItem_inp hW h1W (i := .committed t (.rejected w.store.state)) (by simp)
    refine measure_ext rfl rfl rfl rfl ?_
    rw [extCost_head (w := ({ w with extEffects := w.extEffects.eraseIdx i, store := w.store, extInbox := w.extInbox ++ [.committed t (.rejected w.store.state)] } : World)) hx hq, extCost_head hx hq, hiW, hiw]
    show _ + quiet (w.extEffects.eraseIdx i) < _
    rw [hqe]
    simp [pollCost, hh', World.gapS]

/-! ### The extension takes an input -/

theorem itemOf_tokenless_append {A : List (Effect Unit)} (hA : ∀ e ∈ A, e.token? = none) (L : List (Effect Unit))
    (R : List (Token × Request)) (I : List (Input Unit)) (T : List Token) (S : List (Token × Nat))
    (Aa : List (Token × Nat × List ResetTop)) (F : List (Token × AccountState))
    (FA : List (Token × AccountState × List ResetTop)) :
    itemOf (A ++ L) R I T S Aa F FA = itemOf L R I T S Aa F FA := by
  simp [itemOf, List.find?_append, find_tokenless hA]

/-- What the extension's delivery leaves: the rest of its lists empty, its effects quiet. -/
structure ExtDel (w : World) (k : Nat) (inp : Input Unit) : Prop where
  quietE : ∀ e ∈ w.extEffects, e.token? = none
  req : w.extRequests = []
  timers : w.extTimers = []
  inbox : w.extInbox.eraseIdx k = []

theorem extDel_of {w : World} (inv : Inv w) (h1 : w.extItems.length ≤ 1) {k : Nat} {inp : Input Unit}
    (hk : w.extInbox[k]? = some inp) : ExtDel w k inp := by
  have hi := List.mem_of_getElem? hk
  rw [extItems_len] at h1
  have hlen := extInbox_items_len inv
  have hm := one_le_length hi
  have hI : w.extInbox = [inp] := len_one hi (by omega)
  have : k = 0 := by have := lt_of_getElem? hk; rw [hI] at this; simpa using this
  subst this
  exact ⟨tokenless_of_len (by omega), List.eq_nil_of_length_eq_zero (by omega),
    List.eq_nil_of_length_eq_zero (by omega), by rw [hI]; rfl⟩

/-- The extension's poll ends: nothing left but the quiet effects. -/
theorem measure_extEnd {w : World} {k : Nat} (st : Stepped Unit) (hq : st.state.queue = [])
    (h : quiet st.effects.toList < w.extCost) :
    (extFedWorld { w with extInbox := w.extInbox.eraseIdx k } (w.extInbox.eraseIdx k) st).measure < w.measure := by
  refine measure_ext rfl rfl rfl rfl ?_
  rw [extCost_empty (c := st.state) rfl hq]
  show 0 + quiet (w.extEffects ++ st.effects.toList) < _
  rw [quiet_append]; omega

/-- The extension's head goes on, its one new item the step's effect `e`. -/
theorem measure_extHead {w : World} {k : Nat} {inp : Input Unit} (D : ExtDel w k inp) (st : Stepped Unit)
    {ev : Array Unit} {ρ : Running Unit} (hq : st.state.queue = [⟨.fetchDifference ev, some ρ⟩]) {e : Effect Unit}
    (hf : st.effects.toList.find? (·.token?.isSome) = some e)
    (h : pollCost (64 * w.gapS) 26 2 0 w.store.state ρ (.eff e) + quiet st.effects.toList < w.extCost) :
    (extFedWorld { w with extInbox := w.extInbox.eraseIdx k } (w.extInbox.eraseIdx k) st).measure < w.measure := by
  refine measure_ext rfl rfl rfl rfl ?_
  rw [extCost_head (c := st.state) rfl hq]
  have hit : (extFedWorld { w with extInbox := w.extInbox.eraseIdx k } (w.extInbox.eraseIdx k) st).extItem = .eff e := by
    simp only [World.extItem, extFedWorld, D.req, D.timers, D.inbox]
    rw [itemOf_tokenless_append D.quietE]; exact itemOf_eff hf _ _ _ _ _ _ _
  rw [hit]
  show _ + quiet (w.extEffects ++ st.effects.toList) < _
  rw [quiet_append]
  show pollCost (64 * w.gapS) 26 2 0 w.store.state ρ (.eff e) + (quiet w.extEffects + quiet st.effects.toList) < _
  omega

theorem find_single_eff (e : Effect Unit) (ht : e.token?.isSome = true) : [e].find? (·.token?.isSome) = some e := by
  simp [ht]

/-- A new poll from `s` with its one idle poll: the read goes out; at most one status. -/
theorem start_poll_cost {s : State Unit} {ev : Array Unit} (hq : s.queue = [⟨.fetchDifference ev, none⟩]) :
    s.start.effects.toList.find? (·.token?.isSome) = some (.readPollInputs ⟨s.nextToken⟩) ∧
      quiet s.start.effects.toList ≤ 1 := by
  rw [start_plain hq (.inl rfl), startPlain_fetch hq]
  have hs : ∀ st : SyncStatus, (Effect.status st : Effect Unit).token? = none := fun _ => rfl
  refine ⟨?_, ?_⟩
  · simp only [Array.toList_append]
    rw [List.find?_append]
    have : (announce s).toList.find? (·.token?.isSome) = none := by
      unfold announce; split <;> simp [Effect.token?]
    rw [this]; simp [Effect.token?]
  · simp only [Array.toList_append, quiet_append]
    have := quiet_announce s
    have : quiet [Effect.readPollInputs ⟨s.nextToken⟩] = 0 := by simp [quiet, Effect.token?]
    try simp only [List.toList_toArray] at *
    omega

/-- The extension's core takes the input on its way. -/
theorem measure_extDeliver {w : World} (L : LInv w) (X : LExt w) {c : State Unit} (hext : w.ext = some c) {k : Nat}
    {inp : Input Unit} (hk : w.extInbox[k]? = some inp) :
    ({ w with extInbox := w.extInbox.eraseIdx k }.extFeed inp).measure < w.measure := by
  have hmem : inp ∈ w.extInbox := List.mem_of_getElem? hk
  have ci := L.inv.ext.inv c hext
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.ext.tokens inp hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hin : (t, cls) ∈ w.extItems := mem_extItems.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨inp, hmem, hitem⟩))))
  have h1 := extLen L.inv X
  obtain ⟨ev, ρ, hq, hρ, hρt⟩ := extHead X hext hin
  simp only [Prod.mk.injEq] at hρt; obtain ⟨rfl, rfl⟩ := hρt
  have D := extDel_of L.inv h1 hk
  have hiw := extItem_inp L.inv h1 hmem
  have hw : w.extCost = pollCost (64 * w.gapS) 26 2 0 w.store.state ρ (.inp inp) := by
    rw [extCost_head hext hq, hiw]
  have hrun : c.running? = some ρ := by unfold State.running?; rw [hq]; rfl
  have haw := awaits_of_running hrun
  have hfeed : ({ w with extInbox := w.extInbox.eraseIdx k }.extFeed inp) =
      extFedWorld { w with extInbox := w.extInbox.eraseIdx k } (w.extInbox.eraseIdx k) (c.stepExtension inp) := by
    simp only [World.extFeed, hext, extFedWorld]
  rw [hfeed]
  cases inp with
  | pollInputs t' inputs =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .readInputs t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    have heq : c.stepExtension (.pollInputs t' inputs) = c.extensionOnPollInputs inputs := by
      simp only [State.stepExtension, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    cases hs : inputs.stored with
    | some st =>
      have h2 : c.extensionOnPollInputs inputs = ({ c with stored := some st } : State Unit).effectForHead
          (.request ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit) 0)
          (.send ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit)) := by
        unfold State.extensionOnPollInputs; rw [hq]; simp only [hs]; rfl
      rw [h2]
      obtain ⟨q1, q2⟩ := effectForHead_single (c := { c with stored := some st }) hq
        (.request ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit) 0)
        (.send ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit))
      refine measure_extHead D _ q1 (by rw [q2]; exact find_single_eff _ rfl) ?_
      rw [q2, hw]
      simp [pollCost, reqItem, staleOf, hs, quiet, Effect.token?]
      split <;> omega
    | none =>
      have h2 : c.extensionOnPollInputs inputs = ({ c with stored := none } : State Unit).extensionEnd := by
        unfold State.extensionOnPollInputs; rw [hq]; simp only [hs]
      rw [h2]
      obtain ⟨e1, e2⟩ := extensionEnd_single (c := { c with stored := none }) hq
      refine measure_extEnd _ e1 ?_
      rw [e2, hw]; simp [pollCost, quiet, Effect.token?]; split <;> omega
  | answered t' a =>
    obtain ⟨t0, r, f, rfl⟩ : ∃ t0 r f, ρ = .request t0 r f := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨b, l, rfl⟩ : ∃ b l, r = .getDifference b l := by cases r <;> simp [ExtRun] at hρ ⊢
    have heq : c.stepExtension (.answered t' a) = c.extensionOnDifferenceAnswer b l f a := by
      simp only [State.stepExtension, Running.token] at haw ⊢; simp only [haw, ite_true]
      unfold State.extensionOnAnswered; rw [hq]
    rw [heq]
    by_cases htl : ∃ P, a = .differenceTooLong P
    · obtain ⟨P, rfl⟩ := htl
      have h2 : c.extensionOnDifferenceAnswer b l f (.differenceTooLong P) = c.extensionEnd := rfl
      rw [h2]
      obtain ⟨e1, e2⟩ := extensionEnd_single hq
      refine measure_extEnd _ e1 ?_
      rw [e2, hw]; simp [pollCost, quiet, Effect.token?, reqItem]; omega
    · have hntl : ∀ P, a ≠ .differenceTooLong P := fun P h => htl ⟨P, h⟩
      cases hdp : extensionDifferencePlan b a with
      | some plan =>
        have h2 : c.extensionOnDifferenceAnswer b l f a =
            c.commitForHead plan (.difference a.isSlice #[] ((plan.state).getD b)) := by
          unfold State.extensionOnDifferenceAnswer; split
          · rename_i P; exact absurd rfl (hntl P)
          · rw [hdp]
        have h3 : c.commitForHead plan (.difference a.isSlice #[] ((plan.state).getD b)) =
            c.effectForHead (.commit ⟨c.nextToken⟩ (.difference a.isSlice #[] ((plan.state).getD b)))
              (.commit ⟨c.nextToken⟩ plan) := rfl
        rw [h2, h3]
        have hg : plan.guard = .state b := by
          cases a <;> simp [extensionDifferencePlan, differencePlan] at hdp <;> rw [← hdp]
        obtain ⟨q1, q2⟩ := effectForHead_single hq (.commit ⟨c.nextToken⟩ (.difference a.isSlice #[] ((plan.state).getD b)))
          (.commit ⟨c.nextToken⟩ plan)
        refine measure_extHead D _ q1 (by rw [q2]; exact find_single_eff _ rfl) ?_
        rw [q2, hw]
        simp only [pollCost, reqItem, staleOf, hg, quiet, List.filter_cons, Effect.token?, Option.isNone_some,
          List.filter_nil, List.length_nil]
        by_cases hb : some b = w.store.state
        · simp [hb, StateGuard.holds]; omega
        · have : (StateGuard.state b).holds w.store.state = false := by
            cases h : (StateGuard.state b).holds w.store.state
            · rfl
            · exact absurd (holds_state_iff.mp h) hb
          simp [hb, this]; omega
      | none =>
        by_cases hdup : a.isAuthKeyDuplicated = true
        · have h2 : c.extensionOnDifferenceAnswer b l f a = c.extensionEnd := by
            unfold State.extensionOnDifferenceAnswer; split
            · rename_i P; exact absurd rfl (hntl P)
            · rw [hdp]; simp [hdup]
          rw [h2]
          obtain ⟨e1, e2⟩ := extensionEnd_single hq
          refine measure_extEnd _ e1 ?_
          rw [e2, hw]; simp [pollCost, quiet, Effect.token?, reqItem]; omega
        · have h2 : c.extensionOnDifferenceAnswer b l f a = c.retryForHead (.getDifference b l) (f + 1) := by
            unfold State.extensionOnDifferenceAnswer; split
            · rename_i P; exact absurd rfl (hntl P)
            · rw [hdp]; simp [hdup]
          have h3 : c.retryForHead (.getDifference b l) (f + 1) = c.effectForHead
              (.retry ⟨c.nextToken⟩ (.getDifference b l) (f + 1)) (.startTimer ⟨c.nextToken⟩ (retryDelay (f + 1))) := rfl
          rw [h2, h3]
          -- no plan and not too long: a failure (or a batch's state, which no world reaches: retried alike)
          have hfa : (∃ e, a = .failed e) ∨ ∃ st, a = .firstPage st := by
            rcases ci.answers t' a hmem b l f hrun with h | ⟨shape, s₀, _, _, hd⟩
            · exact h
            · rcases difference_kinds hd with ⟨P, rfl, -⟩ | hsome
              · exact absurd rfl (hntl P)
              · simp [extensionDifferencePlan, Option.map_eq_none_iff] at hdp
                rw [hdp] at hsome; cases hsome
          have hext : ∀ n, ansExtra n a = 6 := by intro n; rcases hfa with ⟨e, rfl⟩ | ⟨st, rfl⟩ <;> rfl
          obtain ⟨q1, q2⟩ := effectForHead_single hq (.retry ⟨c.nextToken⟩ (.getDifference b l) (f + 1))
            (.startTimer ⟨c.nextToken⟩ (retryDelay (f + 1)))
          refine measure_extHead D _ q1 (by rw [q2]; exact find_single_eff _ rfl) ?_
          rw [q2, hw]
          simp [pollCost, reqItem, timerItem, hext, quiet, Effect.token?]; omega
  | committed t' r =>
    obtain ⟨t0, after, rfl⟩ : ∃ t0 after, ρ = .commit t0 after := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨isSlice, gathered, st, rfl⟩ : ∃ i g st, after = .difference i g st := by
      cases after <;> simp [ExtRun] at hρ ⊢
    have heq : c.stepExtension (.committed t' r) = c.extensionOnCommitted r := by
      simp only [State.stepExtension, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    have restartCost : ∀ (s : State Unit) (ev' : Array Unit), s.queue = [⟨.fetchDifference ev', none⟩] →
        pollCost (64 * w.gapS) 26 2 0 w.store.state (.commit t' (.difference isSlice gathered st))
          (.inp (.committed t' r)) ≥ 62 + 64 * w.gapS →
        (extFedWorld { w with extInbox := w.extInbox.eraseIdx k } (w.extInbox.eraseIdx k) s.start).measure < w.measure := by
      intro s ev' hs hge
      obtain ⟨p1, p2⟩ := start_poll_cost hs
      obtain ⟨q1, -, -, -⟩ := start_poll_single hs
      refine measure_extHead D _ q1 p1 ?_
      have : pollCost (64 * w.gapS) 26 2 0 w.store.state (.readInputs ⟨s.nextToken⟩)
          (.eff (.readPollInputs ⟨s.nextToken⟩)) = 64 * w.gapS + 58 := rfl
      rw [hw, this]; omega
    cases r with
    | applied ev2 fp =>
      cases isSlice with
      | true =>
        have h2 : c.extensionOnCommitted (.applied ev2 fp) =
            (({ c with stored := some st, resets := 0 } : State Unit).pop.pushFront (.fetchDifference #[])).start := by
          unfold State.extensionOnCommitted; rw [hq]; rfl
        rw [h2]
        exact restartCost _ #[] (by simp [State.pushFront, State.pop, State.rest, hq]) (by simp [pollCost] <;> omega)
      | false =>
        have h2 : c.extensionOnCommitted (.applied ev2 fp) =
            ({ c with stored := some st, resets := 0 } : State Unit).extensionEnd := by
          unfold State.extensionOnCommitted; rw [hq]; rfl
        rw [h2]
        obtain ⟨e1, e2⟩ := extensionEnd_single (c := { c with stored := some st, resets := 0 }) hq
        refine measure_extEnd _ e1 ?_
        rw [e2, hw]; simp [pollCost, quiet, Effect.token?]
    | rejected found =>
      have h2 : c.extensionOnCommitted (.rejected found) =
          ((({ c.pop with stored := found, resets := 0 } : State Unit).insertEvents #[]).replaceWith
            (.fetchDifference #[])).start := by
        unfold State.extensionOnCommitted; rw [hq]; rfl
      rw [h2]
      exact restartCost _ #[] (by simp [State.insertEvents, State.replaceWith, State.pop, State.rest, hq, mergedBarrier])
        (by simp [pollCost] <;> omega)
    | discarded =>
      have h2 : c.extensionOnCommitted .discarded =
          ((({ c.pop with resets := 0 } : State Unit).insertEvents #[]).replaceWith (.fetchDifference #[])).start := by
        unfold State.extensionOnCommitted; rw [hq]; rfl
      rw [h2]
      exact restartCost _ #[] (by simp [State.insertEvents, State.replaceWith, State.pop, State.rest, hq, mergedBarrier])
        (by simp [pollCost] <;> omega)
  | timerFired t' =>
    obtain ⟨t0, r, f, rfl⟩ : ∃ t0 r f, ρ = .retry t0 r f := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢ <;> simp [ExtRun] at hρ
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨b, l, rfl⟩ : ∃ b l, r = .getDifference b l := by cases r <;> simp [ExtRun] at hρ ⊢
    have heq : c.stepExtension (.timerFired t') = c.sendForHead (.getDifference b l) f := by
      simp only [State.stepExtension, State.step, Running.token] at haw ⊢; simp only [haw, ite_true]
      unfold State.onTimer; rw [hq]
    have h3 : c.sendForHead (.getDifference b l) f = c.effectForHead (.request ⟨c.nextToken⟩ (.getDifference b l) f)
        (.send ⟨c.nextToken⟩ (.getDifference b l)) := rfl
    rw [heq, h3]
    obtain ⟨q1, q2⟩ := effectForHead_single hq (.request ⟨c.nextToken⟩ (.getDifference b l) f)
      (.send ⟨c.nextToken⟩ (.getDifference b l))
    refine measure_extHead D _ q1 (by rw [q2]; exact find_single_eff _ rfl) ?_
    rw [q2, hw]
    simp [pollCost, reqItem, timerItem, quiet, Effect.token?]; omega
  | _ => simp [Input.token?] at ht <;> simp [Input.item?] at hitem <;> simp [ExtRun, Running.cls] at hρ hitem <;>
      cases ρ <;> simp_all [ExtRun, Running.cls]

/-! ### Every quiescent step lowers the measure -/

/-- The channel machine's quiescent steps (the views' unwatching among them), which the account's measure does not
count. -/
def _root_.Model.Choice.chq : Choice → Bool
  | .chDeliverPush _ | .chPerform _ | .chAnswer _ | .chDeliver _ | .chFire _ | .unwatch _ | .openChannel _ => true
  | _ => false

theorem chFeed_acct (w : World) (i : Channels.Input Unit) : w.chFeed i = { w with chan := (w.chFeed i).chan } := by
  unfold World.chFeed; split <;> rfl

theorem chFeed_fold_acct {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    l.foldl (fun w d => w.chFeed (f d)) w = { w with chan := (l.foldl (fun w d => w.chFeed (f d)) w).chan } := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih => simp only [List.foldl_cons]; rw [ih, chFeed_acct]

/-- The account reset's answer as the account's measure sees it. -/
def acctAnswerW (w : World) (i : Nat) (x : Token × Nat) : World :=
  { w with accountResets := w.accountResets.eraseIdx i,
           accountResetAnswers := w.accountResetAnswers ++ [(x.1, x.2, w.resetTops)] }

/-- The account reset's write as the account's measure sees it. -/
def resetW (w : World) (i : Nat) (x : Token × Nat × List ResetTop) : World :=
  { w with store := w.store.accountResetWrite x.2.2 x.2.1, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
           inbox := w.inbox ++ [.resetDone x.1 (w.store.accountResetWrite x.2.2 x.2.1).state] }

/-- Every quiescent step of the account (the app's core, its reset, the extension) lowers its measure. -/
theorem measure_step {w w' : World} (h : Reachable w) {ch : Choice} (hqs : ch.quiescent = true) (hc : ch.chq = false)
    (hn : w.next ch = some w') : w'.measure < w.measure := by
  obtain ⟨L, B⟩ := linv_of_reachable h
  have G := lgs_of_reachable h
  have X := lext_of_reachable h
  have R := lrp_of_reachable h
  have hsl := slicePos_of_reachable h
  cases ch <;> simp only [Choice.quiescent, Choice.chq, Bool.false_eq_true] at hqs hc
  · -- deliverPush
    simp only [World.next] at hn; split at hn
    · rename_i i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at hn; obtain ⟨p, hp, rfl⟩ := hn
      have hlt := lt_of_getElem? hp
      exact measure_pushStep L hcore p (L.inv.pushes p (List.mem_of_getElem? hp)) (w.pushes.eraseIdx i) w.owedResets
        (by simp only [List.length_eraseIdx, hlt, ite_true]; omega)
    · cases hn
  · -- deliverReset
    simp only [World.next] at hn; split at hn
    · rename_i hcs
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs.1
      simp only [Option.some.injEq] at hn; subst hn
      exact measure_pushStep L hcore #[.reset] (fun g hg => by simp at hg; exact .inl hg) w.pushes (w.owedResets - 1)
        (by omega)
    · cases hn
  · -- perform
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, he, rfl⟩ := hn
    cases e with
    | commit t p => exact measure_perform_commit L B he
    | status st => exact measure_perform_quiet he rfl rfl
    | barrierPassed a b => exact measure_perform_quiet he rfl rfl
    | _ => exact measure_perform_token L B he rfl (fun _ _ h => by cases h)
  · -- answer
    simp only [World.next] at hn; split at hn
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at hn; obtain ⟨⟨s', a⟩, hans, hn⟩ := hn
      split at hn
      · -- the batch's state (M8b): it waits for its pages
        rename_i st _ ha
        subst hn
        dsimp only at ha
        subst ha
        exact measure_answerBatch L B hr hans
      · subst hn; exact measure_answer L B hr hans
    · cases hn
  · -- deliver
    simp only [World.next] at hn; split at hn
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at hn; obtain ⟨input, hinput, rfl⟩ := hn
      exact measure_deliverStep L B G hcore hinput
    · cases hn
  · -- fire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨t, ht, rfl⟩ := hn
    exact measure_fire L B ht
  · -- launch
    simp only [World.next] at hn; split at hn
    · rename_i hcn
      simp only [Option.some.injEq] at hn; subst hn
      exact measure_launch L (by simpa using hcn)
    · cases hn
  · -- answerAccountReset: the channels' delivery marks and dialogs are not the account's
    rename_i i
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨x, hx, rfl⟩ := hn
    have := measure_answerReset L B hx
    exact Nat.lt_of_le_of_lt (Nat.le_of_eq (measure_congr (w := acctAnswerW w i x) rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl
      rfl rfl rfl rfl rfl rfl (pts_fold_delivered _ _))) this
  · -- commitAccountReset: the channel machine's part of the write is not the account's; a reset's head has a state
    rename_i i
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨x, hx, rfl⟩ := hn
    have hmem := List.mem_of_getElem? hx
    have hin : (x.1, Cls.reset) ∈ w.items :=
      mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))))))
    obtain ⟨c, hcore⟩ := core_of_item L.inv hin
    have hr := R c hcore x.1 x.2.1 (.inr (.inr ⟨x.2.2, hmem⟩))
    obtain ⟨op, rest, hq⟩ := head_of_running hr
    split
    · have := measure_commitReset L B X R hx
      refine Nat.lt_of_le_of_lt (Nat.le_of_eq ?_) this
      exact fold_ite_keeps (fun v : World => v.measure = (resetW w i x).measure)
        (fun v cw h => (measure_congr (W := { v with chan := cw }) (w := v) rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl).trans h) _ _ _
        (measure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl)
    · rename_i hns
      cases hs : w.store.state with
      | none => exact absurd hs (noStore_false (L.core c hcore) hq (by simp [NoBasis]))
      | some _ => rw [hs] at hns; simp at hns
  · -- answerFirstPages: the batch's state's item moves to its answer
    rename_i i
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨x, hx, rfl⟩ := hn
    exact measure_answerFirstPages L B hx
  · -- commitFirstLaunch: the write into a store without a state, or the skip; the channels' part is not the account's
    rename_i i
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨x, hx, rfl⟩ := hn
    split
    · rename_i hn0
      have := measure_commitFirstLaunch L B X hx (Option.isNone_iff_eq_none.mp hn0)
      refine Nat.lt_of_le_of_lt (Nat.le_of_eq ?_) this
      refine fold_ite_keeps
        (fun v : World => v.measure = (commitFirstW w i x (w.store.firstLaunchTo x.2.2 x.2.1) w.chan).measure)
        (fun v cw h => (measure_congr (W := { v with chan := cw }) (w := v) rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl).trans h) _ _ _ ?_
      split
      · exact measure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl
      · exact channelsStarted_keeps
          (fun v : World => v.measure = (commitFirstW w i x (w.store.firstLaunchTo x.2.2 x.2.1) w.chan).measure)
          (fun v cw h => (measure_congr (W := { v with chan := cw }) (w := v) rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl).trans h)
          (measure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl)
    · rename_i hn0
      have hs : w.store.state.isSome = true := by
        cases h : w.store.state with
        | none => simp [h] at hn0
        | some _ => rfl
      have := measure_commitFirstLaunchSkip L B hx hs
      exact Nat.lt_of_le_of_lt (Nat.le_of_eq (measure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl)) this
  · -- extPerform
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, he, rfl⟩ := hn
    cases e with
    | commit t p => exact measure_extPerform_commit L X hsl he
    | _ => exact measure_extPerform_token L X he (fun _ _ h => by cases h)
  · -- extAnswer
    simp only [World.next] at hn; split at hn
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at hn; obtain ⟨⟨s', a⟩, hans, rfl⟩ := hn
      exact measure_extAnswer L X hr hans
    · cases hn
  · -- extDeliver
    simp only [World.next] at hn; split at hn
    · rename_i hcs
      obtain ⟨c, hext⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at hn; obtain ⟨input, hk, rfl⟩ := hn
      exact measure_extDeliver L X hext hk
    · cases hn
  · -- extFire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨t, ht, rfl⟩ := hn
    exact measure_extFire L X ht
  case deliverCoveredReset =>
    -- priced as any push: the owed reset's cost covers the batch it adds
    simp only [World.next] at hn; split at hn
    · rename_i hcs
      obtain ⟨hpos, c, _, _, _, _, hcore, _, _⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at hn; subst hn
      exact measure_pushStep L hcore #[.coveredReset] (fun g hg => by simp at hg; exact .inr (.inl hg)) w.pushes
        (w.owedResets - 1) (by omega)
    · cases hn
  all_goals exact absurd hc (by simp)


/-! ### The measure is at most the bound -/

/-- The reply pts an item carries. -/
def itemPts : Item → Option Nat
  | .eff (.resetAccount _ P) => some P
  | .inp (.answered _ (.differenceTooLong P)) => some P
  | .rst P | .rans P => some P
  | _ => none

theorem appItem_pts {w : World} {P : Nat} (h : itemPts w.appItem = some P) : P ∈ w.replies := by
  unfold World.appItem itemOf at h
  split at h
  · rename_i e he
    have hm := List.mem_of_find?_eq_some he
    cases e <;> simp [itemPts] at h
    subst h
    exact mem_replies.mpr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hm, rfl⟩)))
  · split at h
    · simp [itemPts] at h
    · split at h
      · rename_i i rest hI
        have hm : i ∈ w.inbox := by rw [hI]; exact List.mem_cons_self ..
        cases i with
        | answered t a =>
          cases a <;> simp [itemPts] at h
          subst h
          exact mem_replies.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hm, rfl⟩))))
        | _ => simp [itemPts] at h
      · split at h
        · simp [itemPts] at h
        · split at h
          · rename_i x rest hS
            simp [itemPts] at h; subst h
            exact mem_replies.mpr (.inr (.inr (.inr (.inl
              (List.mem_map.mpr ⟨x, by rw [hS]; exact List.mem_cons_self .., rfl⟩)))))
          · split at h
            · rename_i x rest hA
              simp [itemPts] at h; subst h
              exact mem_replies.mpr (.inr (.inr (.inr (.inr (.inl
                (List.mem_map.mpr ⟨x, by rw [hA]; exact List.mem_cons_self .., rfl⟩))))))
            · split at h
              · simp [itemPts] at h
              · split at h <;> simp [itemPts] at h

theorem reqItem_le {spts G : Nat} {it : Item} (hit : ∀ P, itemPts it = some P → spts - P ≤ G) :
    reqItem spts it ≤ 64 * G + 8 := by
  cases it with
  | inp i =>
    cases i with
    | answered t a =>
      cases a with
      | differenceTooLong P => have := hit P rfl; simp only [reqItem, ansExtra]; omega
      | _ => simp [reqItem, ansExtra]
    | _ => simp [reqItem]
  | _ => simp [reqItem]

theorem pollCost_le {X G S fin spts : Nat} {store : Option AccountState} {r : Running Unit} {it : Item}
    (hX : X = 64 * G) (hS : S ≤ 48) (hf : fin ≤ 20) (hit : ∀ P, itemPts it = some P → spts - P ≤ G)
    (hr : ∀ t P, r = .resetWait t P ∨ r = .reset t P → spts - P ≤ G) :
    pollCost X S fin spts store r it ≤ 128 * G + 120 := by
  have hrp : ∀ P, spts - P ≤ G → resetPath spts P ≤ 128 * G + 92 := by
    intro P h; unfold resetPath afterReset; omega
  have hst : ∀ b, staleOf store b S ≤ 48 := by intro b; unfold staleOf; split <;> omega
  have hrq := reqItem_le hit
  have hti : timerItem it ≤ 3 := by unfold timerItem; split <;> omega
  have hbi : backItem it ≤ 2 := by unfold backItem; split <;> omega
  have hws : ∀ n, withState store n ≤ n := by intro n; unfold withState; split <;> omega
  have h20 := hws 20
  have h40 := hws 40
  subst hX
  cases r with
  | readInputs t =>
    simp only [pollCost]; split
    · omega
    · split <;> omega
    · omega
  | request t q f =>
    cases q with
    | getDifference b l => have := hst b; simp only [pollCost]; omega
    | firstPage _ _ =>
      have : batchItem it ≤ 8 := by unfold batchItem; split <;> omega
      simp only [pollCost]; omega
  | retry t q f =>
    cases q with
    | getDifference b l => have := hst b; simp only [pollCost]; omega
    | firstPage _ _ => simp only [pollCost]; omega
  | commit t a =>
    cases a with
    | difference isl ev st =>
      simp only [pollCost]; split
      · split <;> omega
      · split <;> omega
      · omega
      · omega
    | _ => simp [pollCost]
  | resetWait t P => have := hrp P (hr t P (.inl rfl)); simp only [pollCost]; omega
  | reset t P0 =>
    simp only [pollCost]; split
    · rename_i P; have := hrp P (hit P rfl); omega
    · rename_i P; have := hrp P (hit P rfl); omega
    · rename_i P; have := hrp P (hit P rfl); omega
    all_goals omega
  | firstLaunchCommit t st f =>
    simp only [pollCost]; split
    · omega
    · omega
    · omega
    · omega
    · rename_i P; have := hrp P (hit P rfl); omega
    · rename_i P; have := hrp P (hit P rfl); omega
    · rename_i P; have := hrp P (hit P rfl); omega
    · omega
  | endChain t ev => simp only [pollCost]; omega
  | _ => simp [pollCost]

theorem appEntry_le {X G spts : Nat} {store : Option AccountState} {it : Item} {x : Entry Unit} (hX : X = 64 * G)
    (hit : ∀ P, itemPts it = some P → spts - P ≤ G)
    (hr : ∀ t P, x.running = some (.resetWait t P) ∨ x.running = some (.reset t P) → spts - P ≤ G) :
    appEntry X spts store it x ≤ 128 * G + 120 := by
  have hti : timerItem it ≤ 3 := by unfold timerItem; split <;> omega
  have hbi : backItem it ≤ 2 := by unfold backItem; split <;> omega
  obtain ⟨op, r⟩ := x
  cases op <;> cases r <;> simp only [appEntry] <;> try omega
  rename_i ev ρ
  exact pollCost_le hX (by omega) (by omega) hit (fun t P h => hr t P (by rcases h with h | h <;> subst h <;> simp))

theorem sum_le_len {α : Type} (f : α → Nat) (B : Nat) : ∀ l : List α, (∀ x ∈ l, f x ≤ B) → (l.map f).sum ≤ l.length * B
  | [], _ => by simp
  | x :: l, h => by
    have := sum_le_len f B l (fun y hy => h y (List.mem_cons_of_mem x hy))
    have hx := h x (List.mem_cons_self ..)
    simp only [List.map_cons, List.sum_cons, List.length_cons, Nat.succ_mul]; omega

theorem quiet_le (E : List (Effect Unit)) : quiet E ≤ E.length := List.length_filter_le _ _

theorem measure_le_bound {w : World} : w.measure ≤ w.acctBound := by
  have hrep : ∀ P ∈ w.replies, w.server.pts - P ≤ w.gapF := by
    intro P hP; have := floor_le_reply hP; unfold World.gapF; omega
  have hgS : w.gapS ≤ w.gapF := by have := floor_le_store w; unfold World.gapS World.gapF; omega
  generalize hM : 128 * w.gapF + 144 = M
  -- the app's work
  have happ : w.appCost ≤ (((w.core.map (·.queue.length)).getD 0) + 1) * M := by
    cases hc : w.core with
    | none => simp only [World.appCost, hc, Option.map_none, Option.getD_none]; omega
    | some c =>
      rw [appCost_some hc]
      have := sum_le_len (appEntry (64 * w.gapF) w.server.pts w.store.state w.appItem) (128 * w.gapF + 120) c.queue
        (fun x hx => appEntry_le rfl (fun P h => hrep P (appItem_pts h)) (fun t P h => hrep P (mem_replies.mpr (.inl (by
          simp only [hc, Option.map_some, Option.getD_some]
          refine List.mem_filterMap.mpr ⟨x, hx, ?_⟩
          rcases h with h | h <;> rw [h] <;> rfl)))))
      have h2 : c.queue.length * (128 * w.gapF + 120) ≤ c.queue.length * M := Nat.mul_le_mul_left _ (by omega)
      show qcost _ _ _ _ c.queue ≤ (c.queue.length + 1) * M
      rw [Nat.add_mul, Nat.one_mul]
      unfold qcost; omega
  -- the extension's
  have hext : w.extCost ≤ ((w.ext.map (·.queue.length)).getD 0) * M := by
    cases hx : w.ext with
    | none => simp [World.extCost, hx]
    | some c =>
      rw [extCost_some hx]
      have := sum_le_len (extEntry (64 * w.gapS) 0 w.store.state w.extItem) (128 * w.gapF + 120) c.queue
        (fun x _ => by
          unfold extEntry; split
          · omega
          · have := pollCost_le (X := 64 * w.gapS) (G := w.gapS) (S := 26) (fin := 2) (spts := 0)
              (store := w.store.state) (r := by assumption) (it := w.extItem) rfl (by omega) (by omega)
              (fun _ _ => by omega) (fun _ _ _ => by omega)
            omega)
      have h2 : c.queue.length * (128 * w.gapF + 120) ≤ c.queue.length * M := Nat.mul_le_mul_left _ (by omega)
      simp only [Option.map_some, Option.getD_some]; omega
  have hpush : (w.pushes.length + w.owedResets) * (64 * w.gapF + 144) ≤ (w.pushes.length + w.owedResets) * M :=
    Nat.mul_le_mul_left _ (by omega)
  have hq1 := quiet_le w.effects
  have hq2 := quiet_le w.extEffects
  generalize hqa : (w.core.map (·.queue.length)).getD 0 = qa at happ
  generalize hqe : (w.ext.map (·.queue.length)).getD 0 = qe at hext
  have hK : (qa + 1) * M + qe * M + (w.pushes.length + w.owedResets) * M =
      (qa + 1 + qe + (w.pushes.length + w.owedResets)) * M := by
    rw [Nat.add_mul (qa + 1 + qe), Nat.add_mul (qa + 1) qe]
  have hwork : qa + 1 + qe + (w.pushes.length + w.owedResets) ≤ w.work + 1 := by
    unfold World.work; rw [hqa, hqe]; omega
  have hle : (qa + 1 + qe + (w.pushes.length + w.owedResets)) * M ≤ (w.work + 1) * M := Nat.mul_le_mul_right _ hwork
  have hlen : w.effects.length + w.extEffects.length ≤ w.work + 1 := by unfold World.work; omega
  have hfin : (w.work + 1) * M + (w.work + 1) ≤ 128 * (w.work + 1) * (w.server.pts - w.floor + 2) := by
    rw [← Nat.mul_succ, Nat.mul_comm 128, Nat.mul_assoc]
    exact Nat.mul_le_mul_left _ (by unfold World.gapF at hM; omega)
  unfold World.measure World.acctBound
  omega


end Proofs
