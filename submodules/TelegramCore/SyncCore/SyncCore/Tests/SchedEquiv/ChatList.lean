import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.ChatList.Step

/-!
The scheduler against the chat list's machine (`SyncCore/ChatList/Step.lean`), step by step: one page at a time, the
highest wanted hole first (the most recent want on a tie), wants kept while their page runs, any failure or stale
answer a backoff, an unwanted hole's running backoff kept. The adapter keeps no queue and allocates no token.
-/

namespace SyncCore.Tests.SchedEquiv.ChatListEquiv

open SyncCore SyncCore.ChatList SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.ChatList.State
abbrev I := SyncCore.ChatList.Input Nat
abbrev E := SyncCore.ChatList.Effect Nat

def word : Nat := 18446744073709551616

/-- Lower ranks start first, so the highest index is rank 0's side: each field inverted within 64 bits. -/
def rank (h : Hole) : Nat :=
  ((word - 1 - h.index.timestamp) * word + (word - 1 - h.index.messageId)) * word + (word - 1 - h.index.peer)

/-- The chat list's row (spec §2.2): one at a time, the highest hole first, wants kept, any failure backs off (the
adapter's: no definite branch), cancelled when unwanted. -/
def policy (_ : Hole) (_ : Unit) : Sched.Policy :=
  { cls := .visible, group := 0, limit := 1, perKey := false, order := .ranked, requeue := .keep,
    onDefinite := .retry, cancel := .onUnwant 0, delay := 0, settle := none, lease := none, reask := none,
    period := none }

def spec : Sched.Spec Hole Unit :=
  { policy, merge := fun _ _ => (), rank := fun h _ => rank h, covers := fun a _ b _ => a == b, keepWants := true }

abbrev A := Sched.State Hole Unit

def image : Sched.Effect Hole Unit → Array E
  | .send t k _ _ => #[.send t k]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

def adStep (a : A) (i : I) : A × Array E :=
  let run (input : Sched.Input Hole Unit) (plan : Option (Plan Nat)) : A × Array E :=
    let st := a.step spec input
    let effects := st.effects.flatMap fun e => match e, plan with
      | .advanced _ new _, some p => #[.commit new p]
      | e, _ => image e
    (st.state, effects)
  match i with
  | .wanted h => run (.want h ()) none
  | .unwanted h => run (.unwant h) none
  | .answered t answer =>
    match a.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      match answer with
      | .page content => run (.answered t (.at 0) .commit) (some { hole := r.key, content := some content })
      | .notModified => run (.answered t (.at 0) .commit) (some { hole := r.key, content := none })
      | .stale | .failed _ => run (.answered t (.at 0) .transient) none
  | .committed t _ => run (.answered t .committing .done) none
  | .timerFired t => run (.timerFired t) none

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ | .commit t _ | .startTimer t _ | .cancel t => [t]

def mapTokens (f : Token → Token) : E → E
  | .send t h => .send (f t) h
  | .commit t p => .commit (f t) p
  | .startTimer t ms => .startTimer (f t) ms
  | .cancel t => .cancel (f t)

def items : E → List Item
  | .send t _ => [⟨t, .send⟩]
  | .commit t _ => [⟨t, .commit⟩]
  | .startTimer t _ => [⟨t, .timer⟩]
  | .cancel _ => []

def retires : E → List Token
  | .cancel t => [t]
  | _ => []

def renameInput (f : Token → Token) : I → I
  | .answered t a => .answered (f t) a
  | .committed t r => .committed (f t) r
  | .timerFired t => .timerFired (f t)
  | i => i

def inputToken : I → Option Token
  | .answered t _ | .committed t _ | .timerFired t => some t
  | _ => none

def inputTag : I → Nat
  | .wanted .. => 0
  | .unwanted .. => 1
  | .answered .. => 2
  | .committed .. => 3
  | .timerFired .. => 4

def effectTag : E → Nat
  | .send .. => 0
  | .commit .. => 1
  | .startTimer .. => 2
  | .cancel .. => 3

/-- Five holes, two of them at one index in two lists, so ties happen. -/
def holes : List Hole :=
  [{ folder := 0, index := { timestamp := 9, messageId := 4, peer := 1 } },
   { folder := 0, index := { timestamp := 7, messageId := 8, peer := 2 } },
   { folder := 1, index := { timestamp := 7, messageId := 8, peer := 2 } },
   { folder := 0, index := { timestamp := 7, messageId := 3, peer := 5 } },
   { folder := 1, index := { timestamp := 2, messageId := 1, peer := 1 } }]

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def answerOf (r : Rng) : Answer Nat × Rng :=
  let p := r.below 6
  let a : Answer Nat := match p.1 with
    | 0 | 1 => .page 90
    | 2 => .notModified
    | 3 => .stale
    | 4 => .failed .transient
    | _ => .failed (.definite 400 "X")
  (a, p.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let w (r : Rng) : I × Rng := let h := r.pick holes; (.wanted h.1, h.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 25 then w r
  else if c.1 < 37 then let h := r.pick holes; (.unwanted h.1, h.2)
  else if c.1 < 60 then
    match pickKind r inFlight .send with
    | some (t, r) => let a := answerOf r; (.answered t a.1, a.2)
    | none => w r
  else if c.1 < 74 then
    match pickKind r inFlight .commit with
    | some (t, r) => let x := r.below 2; (.committed t (if x.1 == 0 then .holeGone else .applied), x.2)
    | none => w r
  else if c.1 < 86 then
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
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ (.page 92), x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := Sched.initial, adStep, tokens, mapTokens, items, retires, renameInput,
    gen, inputToken, inputTag, inputTags := 5, effectTag, effectTags := [0, 1, 2, 3] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.ChatListEquiv
