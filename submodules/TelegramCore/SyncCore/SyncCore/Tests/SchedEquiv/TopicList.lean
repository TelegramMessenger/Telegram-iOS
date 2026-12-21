import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.TopicList.Step

/-!
The scheduler against the topic lists' machine (`SyncCore/TopicList/Step.lean`), step by step: one page per peer, at
most three at once, the most recently wanted first, a confirmation of left-out topics before the commit, wants kept
while their page runs, any failure or stale answer a backoff. The adapter keeps no queue and allocates no token; its
one piece of domain data is the page a confirmation holds for its commit, keyed by hole.
-/

namespace SyncCore.Tests.SchedEquiv.TopicListEquiv

open SyncCore SyncCore.TopicList SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.TopicList.State Nat
abbrev I := SyncCore.TopicList.Input Nat
abbrev E := SyncCore.TopicList.Effect Nat

/-- The topic lists' row (spec §2.2): three at once, one per peer, the most recently wanted first, wants kept, any
failure backs off (the adapter's: no definite branch), cancelled when unwanted (its request or its confirmation). -/
def policy (_ : Hole) (_ : Unit) : Sched.Policy :=
  { cls := .visible, group := 0, limit := 3, perKey := true, order := .newestFirst, requeue := .keep,
    onDefinite := .retry, cancel := .onUnwant 0, delay := 0, settle := none, lease := none, reask := none,
    period := none }

def spec : Sched.Spec Hole Unit :=
  { policy, merge := fun _ _ => (), rank := fun _ _ => 0, covers := fun a _ b _ => a == b, keepWants := true,
    sameSlot := fun a b => a.peer == b.peer }

structure A where
  sched : Sched.State Hole Unit
  /-- The page a running confirmation holds for its commit. -/
  pages : List (Hole × Nat)

def image : Sched.Effect Hole Unit → Array E
  | .send t k _ _ => #[.send t k]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

def adStep (a : A) (i : I) : A × Array E :=
  let run (input : Sched.Input Hole Unit) (stage : Option (Token → E)) (pages : List (Hole × Nat)) : A × Array E :=
    let st := a.sched.step spec input
    let effects := st.effects.flatMap fun e => match e, stage with
      | .advanced _ new _, some f => #[f new]
      | e, _ => image e
    ({ sched := st.state, pages }, effects)
  match i with
  | .wanted h => run (.want h ()) none a.pages
  | .unwanted h => run (.unwant h) none (a.pages.filter (·.1 != h))
  | .answered t answer =>
    match a.sched.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      match answer with
      | .page content [] =>
        run (.answered t (.at 0) .commit) (some fun n => .commit n { hole := r.key, content, removed := [] }) a.pages
      | .page content leftOut =>
        run (.answered t (.at 0) (.next 1)) (some fun n => .confirm n r.key leftOut)
          ((r.key, content) :: a.pages.filter (·.1 != r.key))
      | .stale | .failed _ => run (.answered t (.at 0) .transient) none a.pages
  | .confirmed t h gone =>
    match a.sched.running.find? (·.token == t), a.pages.find? (·.1 == h) with
    | some r, some page =>
      if r.key == h then
        run (.answered t (.at 1) .commit) (some fun n => .commit n { hole := h, content := page.2, removed := gone })
          (a.pages.filter (·.1 != h))
      else (a, #[])
    | _, _ => (a, #[])
  | .confirmFailed t _ => run (.answered t (.at 1) .transient) none a.pages
  | .committed t _ => run (.answered t .committing .done) none a.pages
  | .timerFired t => run (.timerFired t) none a.pages

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ | .confirm t _ _ | .commit t _ | .startTimer t _ | .cancel t => [t]

def mapTokens (f : Token → Token) : E → E
  | .send t h => .send (f t) h
  | .confirm t h ids => .confirm (f t) h ids
  | .commit t p => .commit (f t) p
  | .startTimer t ms => .startTimer (f t) ms
  | .cancel t => .cancel (f t)

def items : E → List Item
  | .send t _ => [⟨t, .send⟩]
  | .confirm t _ _ => [⟨t, .stage⟩]
  | .commit t _ => [⟨t, .commit⟩]
  | .startTimer t _ => [⟨t, .timer⟩]
  | .cancel _ => []

def retires : E → List Token
  | .cancel t => [t]
  | _ => []

def renameInput (f : Token → Token) : I → I
  | .answered t a => .answered (f t) a
  | .confirmed t h g => .confirmed (f t) h g
  | .confirmFailed t e => .confirmFailed (f t) e
  | .committed t r => .committed (f t) r
  | .timerFired t => .timerFired (f t)
  | i => i

def inputToken : I → Option Token
  | .answered t _ | .confirmed t _ _ | .confirmFailed t _ | .committed t _ | .timerFired t => some t
  | _ => none

def inputTag : I → Nat
  | .wanted .. => 0
  | .unwanted .. => 1
  | .answered .. => 2
  | .confirmed .. => 3
  | .confirmFailed .. => 4
  | .committed .. => 5
  | .timerFired .. => 6

def effectTag : E → Nat
  | .send .. => 0
  | .confirm .. => 1
  | .commit .. => 2
  | .startTimer .. => 3
  | .cancel .. => 4

/-- Six holes over four peers, two peers with two boundaries, so a peer's second hole waits for its first. -/
def holes : List Hole :=
  [{ peer := 1, index := none }, { peer := 1, index := some { timestamp := 5, messageId := 9, thread := 3 } },
   { peer := 2, index := none }, { peer := 3, index := none },
   { peer := 3, index := some { timestamp := 2, messageId := 4, thread := 1 } }, { peer := 4, index := none }]

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def answerOf (r : Rng) : Answer Nat × Rng :=
  let p := r.below 6
  let a : Answer Nat := match p.1 with
    | 0 | 1 => .page 90 []
    | 2 => .page 91 [4, 6]
    | 3 => .stale
    | 4 => .failed .transient
    | _ => .failed (.definite 400 "X")
  (a, p.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let w (r : Rng) : I × Rng := let h := r.pick holes; (.wanted h.1, h.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 24 then w r
  else if c.1 < 34 then let h := r.pick holes; (.unwanted h.1, h.2)
  else if c.1 < 54 then
    match pickKind r inFlight .send with
    | some (t, r) => let a := answerOf r; (.answered t a.1, a.2)
    | none => w r
  else if c.1 < 64 then
    match pickKind r inFlight .stage with
    | some (t, r) =>
      let x := r.below 4
      let h := x.2.pick holes
      match x.1 with
      | 0 => (.confirmFailed t .transient, h.2)
      | 1 => (.confirmed t h.1 [4], h.2)
      | _ => (.confirmed t (holes.getD 0 default) [6], h.2)
    | none => w r
  else if c.1 < 76 then
    match pickKind r inFlight .commit with
    | some (t, r) => let x := r.below 2; (.committed t (if x.1 == 0 then .boundaryMoved else .applied), x.2)
    | none => w r
  else if c.1 < 87 then
    match pickKind r inFlight .timer with
    | some (t, r) => (.timerFired t, r)
    | none => w r
  else if c.1 < 96 then
    if delivered.isEmpty then w r
    else
      let t := r.pick delivered
      let x := t.2.below 3
      match x.1 with
      | 0 => let a := answerOf x.2; (.answered t.1 a.1, a.2)
      | 1 => (.committed t.1 .applied, x.2)
      | _ => (.timerFired t.1, x.2)
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ (.page 92 []), x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := { sched := Sched.initial, pages := [] }, adStep, tokens, mapTokens, items,
    retires, renameInput, gen, inputToken, inputTag, inputTags := 7, effectTag, effectTags := [0, 1, 2, 3, 4] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.TopicListEquiv
