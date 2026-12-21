import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.Refs.Step

/-!
The scheduler against the reference follow-ups' machine (`SyncCore/Refs/Step.lean`), step by step. The adapter keeps
no queue of its own and allocates no token: every send, cancel and timer is the image of one scheduler effect; it keeps
only the domain's data, here none beyond what the scheduler's wants carry. Its policy row is spec §2.2's Refs line.

`State.step` is compared, not `stepHeld`: today a held, invisible want is dropped and the host feeds it again at the
release; the scheduler keeps it (`sched_hold_keeps_wants`), which is the design's change, not a difference to test.
-/

namespace SyncCore.Tests.SchedEquiv.RefsEquiv

open SyncCore SyncCore.Refs SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.Refs.State
abbrev I := SyncCore.Refs.Input Nat
abbrev E := SyncCore.Refs.Effect Nat

/-- Refs' row (spec §2.2): three at once across keys, one per key, visible wants first and the oldest within each, a
failed want merged back in place or last, a definite answer committed as `rejected` (the adapter's), cancelled when
dropped. A want that is not visible is `background`: held until `chatListCurrent`. -/
def policy (_ : Key) (w : Want) : Sched.Policy :=
  { cls := if w.visible then .refs else .background, group := 0, limit := 3, perKey := true, order := .table,
    requeue := .back, onDefinite := .reject, cancel := .onUnwant 0, delay := 0, settle := none, lease := none,
    reask := none, period := none }

def spec : Sched.Spec Key Want :=
  { policy, merge := fun new old => old.merge new, rank := fun _ w => if w.visible then 0 else 1,
    covers := fun _ new _ old => new.within old }

abbrev A := Sched.State Key Want

/-- A scheduler effect as today's. -/
def image : Sched.Effect Key Want → Array E
  | .send t k w _ => #[.send t k w.request]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

/-- Today's input on the scheduler; `commitOf` gives the commit's plan for the job's `advanced`. -/
def adStep (a : A) (i : I) : A × Array E :=
  let run (input : Sched.Input Key Want) (plan : Option (Plan Nat)) : A × Array E :=
    let st := a.step spec input
    let effects := st.effects.flatMap fun e => match e, plan with
      | .advanced _ new _, some p => #[.commit new p]
      | e, _ => image e
    (st.state, effects)
  match i with
  | .wanted k gen visible => run (.want k { key := k, gen, visible }) none
  | .dropped k => run (.unwant k) none
  | .answered t answer =>
    match a.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      match answer with
      | .resolved content => run (.answered t (.at 0) .commit) (some (.resolved r.want.key r.want.gen content))
      | .failed error =>
        if error.isDefinite then run (.answered t (.at 0) .commit) (some (.rejected r.want.key r.want.gen error))
        else run (.answered t (.at 0) .transient) none
  | .committed t .applied => run (.answered t .committing .done) none
  | .committed t .tooOld => run (.answered t .committing (.again none false)) none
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
  | .wanted .. => 0
  | .dropped .. => 1
  | .answered .. => 2
  | .committed .. => 3
  | .timerFired .. => 4

def effectTag : E → Nat
  | .send .. => 0
  | .commit .. => 1
  | .startTimer .. => 2
  | .cancel .. => 3

/-- `limit + 3` keys, so wants outnumber slots. -/
def keys : List Key := (List.range 6).map fun p => { peer := p, kind := if p % 2 == 0 then .reply else .story }

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def answerOf (r : Rng) : Answer Nat × Rng :=
  let p := r.below 5
  let a : Answer Nat := match p.1 with
    | 0 | 1 => .resolved 90
    | 2 => .failed .transient
    | 3 => .failed (.floodWait 2)
    | _ => .failed (.definite 400 "MSG_ID_INVALID")
  (a, p.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let w (r : Rng) : I × Rng :=
    let k := r.pick keys
    let g := k.2.below 4
    let v := g.2.below 2
    (.wanted k.1 (g.1 + 1) (v.1 == 0), v.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 25 then w r
  else if c.1 < 33 then let k := r.pick keys; (.dropped k.1, k.2)
  else if c.1 < 58 then
    match pickKind r inFlight .send with
    | some (t, r) => let a := answerOf r; (.answered t a.1, a.2)
    | none => w r
  else if c.1 < 73 then
    match pickKind r inFlight .commit with
    | some (t, r) => let x := r.below 3; (.committed t (if x.1 == 0 then .tooOld else .applied), x.2)
    | none => w r
  else if c.1 < 85 then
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
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ (.resolved 91), x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := Sched.initial, adStep, tokens, mapTokens, items, retires, renameInput,
    gen, inputToken, inputTag, inputTags := 5, effectTag, effectTags := [0, 1, 2, 3] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.RefsEquiv
