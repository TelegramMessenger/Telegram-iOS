import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.ReadState.Step

/-!
The scheduler against the read state's machine (`SyncCore/ReadState/Step.lean`), step by step: a want per slot (a push
of a mark or a validation), merged by newer changes, the most recently changed first; a validation that finds the
server behind the mark goes back as a push, keeping its failures. The adapter keeps no queue and allocates no token.
-/

namespace SyncCore.Tests.SchedEquiv.ReadStateEquiv

open SyncCore SyncCore.ReadState SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.ReadState.State
abbrev I := SyncCore.ReadState.Input Nat
abbrev E := SyncCore.ReadState.Effect Nat

/-- The read state's row (spec §2.2): three at once, one per slot, the most recently changed first, a failed want
merged back in place or put oldest, a definite answer committed as `rejected` (the adapter's), cancelled when dropped.
Pushes are edits; validations are background (spec §5.1's table). -/
def policy (_ : Key) (w : Want) : Sched.Policy :=
  { cls := if w.push then .edit else .background, group := 0, limit := 3, perKey := true, order := .newestFirst,
    requeue := .front, onDefinite := .reject, cancel := .onUnwant 0, delay := 0, settle := none, lease := none,
    reask := none, period := none }

def spec : Sched.Spec Key Want :=
  { policy, merge := fun new old => old.merge new, rank := fun _ _ => 0, covers := fun _ new _ old => new.within old }

abbrev A := Sched.State Key Want

def image : Sched.Effect Key Want → Array E
  | .send t k w _ => #[.send t k w.request]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

def adStep (a : A) (i : I) : A × Array E :=
  let run (input : Sched.Input Key Want) (plan : Option (Plan Nat)) : A × Array E :=
    let st := a.step spec input
    let effects := st.effects.flatMap fun e => match e, plan with
      | .advanced _ new _, some p => #[.commit new p]
      | e, _ => image e
    (st.state, effects)
  match i with
  | .changed k mark => run (.want k { key := k, mark, push := true }) none
  | .validate k mark => run (.want k { key := k, mark, push := false }) none
  | .dropped k => run (.unwant k) none
  | .answered t answer =>
    match a.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      match answer with
      | .pushed content => run (.answered t (.at 0) .commit) (some (.pushed r.want.key r.want.mark content))
      | .state mark content =>
        if mark < r.want.mark then run (.answered t (.at 0) (.again (some { r.want with push := true }) true)) none
        else run (.answered t (.at 0) .commit) (some (.validated r.want.key mark content))
      | .failed error =>
        if error.isDefinite then run (.answered t (.at 0) .commit) (some (.rejected r.want.key r.want.mark error))
        else run (.answered t (.at 0) .transient) none
  | .committed t _ => run (.answered t .committing .done) none
  | .timerFired t => run (.timerFired t) none

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ _ | .commit t _ | .startTimer t _ | .cancel t => [t]

def mapTokens (f : Token → Token) : E → E
  | .send t k r => .send (f t) k r
  | .commit t p => .commit (f t) p
  | .startTimer t ms => .startTimer (f t) ms
  | .cancel t => .cancel (f t)

def items : E → List Item
  | .send t _ _ => [⟨t, .send⟩]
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
  | .changed .. => 0
  | .validate .. => 1
  | .dropped .. => 2
  | .answered .. => 3
  | .committed .. => 4
  | .timerFired .. => 5

def effectTag : E → Nat
  | .send .. => 0
  | .commit .. => 1
  | .startTimer .. => 2
  | .cancel .. => 3

def keys : List Key := (List.range 6).map fun p => { peer := p, thread := if p % 3 == 2 then some 7 else none }

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def answerOf (r : Rng) : Answer Nat × Rng :=
  let p := r.below 7
  let m := p.2.below 6
  let a : Answer Nat := match p.1 with
    | 0 | 1 => .pushed 90
    | 2 | 3 => .state m.1 91
    | 4 => .failed .transient
    | 5 => .failed (.floodWait 2)
    | _ => .failed (.definite 400 "PEER_ID_INVALID")
  (a, m.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let w (r : Rng) (push : Bool) : I × Rng :=
    let k := r.pick keys
    let m := k.2.below 5
    (if push then .changed k.1 (m.1 + 1) else .validate k.1 (m.1 + 1), m.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 15 then w r true
  else if c.1 < 27 then w r false
  else if c.1 < 34 then let k := r.pick keys; (.dropped k.1, k.2)
  else if c.1 < 60 then
    match pickKind r inFlight .send with
    | some (t, r) => let a := answerOf r; (.answered t a.1, a.2)
    | none => w r true
  else if c.1 < 74 then
    match pickKind r inFlight .commit with
    | some (t, r) => let x := r.below 2; (.committed t (if x.1 == 0 then .superseded else .applied), x.2)
    | none => w r false
  else if c.1 < 86 then
    match pickKind r inFlight .timer with
    | some (t, r) => (.timerFired t, r)
    | none => w r true
  else if c.1 < 96 then
    if delivered.isEmpty then w r true
    else
      let t := r.pick delivered
      let x := t.2.below 3
      match x.1 with
      | 0 => let a := answerOf x.2; (.answered t.1 a.1, a.2)
      | 1 => (.committed t.1 .applied, x.2)
      | _ => (.timerFired t.1, x.2)
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ (.pushed 92), x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := Sched.initial, adStep, tokens, mapTokens, items, retires, renameInput,
    gen, inputToken, inputTag, inputTags := 6, effectTag, effectTags := [0, 1, 2, 3] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.ReadStateEquiv
