import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.Outbox.Step

/-!
The scheduler against the outbox's machine (`SyncCore/Outbox/Step.lean`), step by step: a want per queue (its slot
where the tag merges, each entry where it appends), one request per slot, at most three at once, the oldest first;
background tags only while nothing else is queued or running (`idleOnly`, the exception the owner allowed at phase A's
gate); a tag's pre-send delay; a superseded request cancelled and its range folded in; a slot's removal as one batch of
unwants (`stepAll`). The adapter keeps no queue and allocates no token.
-/

namespace SyncCore.Tests.SchedEquiv.OutboxEquiv

open SyncCore SyncCore.Outbox SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.Outbox.State
abbrev I := SyncCore.Outbox.Input Nat
abbrev E := SyncCore.Outbox.Effect Nat
abbrev K := Slot × Option Nat

/-- The outbox's row (spec §2.2), each tag's rule as data: three at once, one per slot, the oldest first, a failed
want put back first, a definite answer committed as `rejected` (the adapter's), cancelled when removed and, where the
tag says, when superseded; the tag's delay; background tags edits' class apart and only while idle. -/
def policy (_ : K) (e : Entry) : Sched.Policy :=
  { cls := if e.rule.background then .background else .edit, group := 0, limit := 3, perKey := true,
    order := .oldestFirst, requeue := .front, onDefinite := .reject,
    cancel := if e.rule.cancels then .onSupersede else .onUnwant 0, delay := e.rule.delay, settle := none,
    lease := none, reask := none, period := none, idleOnly := e.rule.background }

def spec : Sched.Spec K Entry :=
  { policy, merge := fun new old => old.merge new, rank := fun _ _ => 0, covers := fun _ new _ old => new.within old,
    sameSlot := fun a b => a.1 == b.1, sameWait := fun a b => a.1 == b.1 }

abbrev A := Sched.State K Entry

def image : Sched.Effect K Entry → Array E
  | .send t _ e _ => #[.send t e]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

def adStep (a : A) (i : I) : A × Array E :=
  let out (st : Sched.Stepped K Entry) (plan : Option (Plan Nat)) : A × Array E :=
    let effects := st.effects.flatMap fun e => match e, plan with
      | .advanced old new _, some p => #[.commit new old p]
      | e, _ => image e
    (st.state, effects)
  let run (input : Sched.Input K Entry) (plan : Option (Plan Nat)) : A × Array E := out (a.step spec input) plan
  match i with
  | .added e _ => run (.want e.queue e) none
  | .removed slot =>
    let keys := ((slot, none) :: (a.queue.map (·.key) ++ a.running.map (·.key))).filter (·.1 == slot)
    out (a.stepAll spec (keys.map .unwant)) none
  | .answered t answer =>
    match a.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      match answer with
      | .ok content => run (.answered t (.at 0) .commit) (some (.applied r.want content))
      | .failed error =>
        if error.isDefinite then run (.answered t (.at 0) .commit) (some (.rejected r.want error))
        else run (.answered t (.at 0) .transient) none
  | .committed t => run (.answered t .committing .done) none
  | .timerFired t => run (.timerFired t) none

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ | .startTimer t _ | .cancel t => [t]
  | .commit t r _ => [t, r]

def mapTokens (f : Token → Token) : E → E
  | .send t e => .send (f t) e
  | .commit t r p => .commit (f t) (f r) p
  | .startTimer t ms => .startTimer (f t) ms
  | .cancel t => .cancel (f t)

def items : E → List Item
  | .send t _ => [⟨t, .send⟩]
  | .commit t _ _ => [⟨t, .commit⟩]
  | .startTimer t _ => [⟨t, .timer⟩]
  | .cancel _ => []

def retires : E → List Token
  | .cancel t => [t]
  | _ => []

def renameInput (f : Token → Token) : I → I
  | .answered t a => .answered (f t) a
  | .committed t => .committed (f t)
  | .timerFired t => .timerFired (f t)
  | i => i

def inputToken : I → Option Token
  | .answered t _ | .committed t | .timerFired t => some t
  | _ => none

def inputTag : I → Nat
  | .added .. => 0
  | .removed .. => 1
  | .answered .. => 2
  | .committed .. => 3
  | .timerFired .. => 4

def effectTag : E → Nat
  | .send .. => 0
  | .commit .. => 1
  | .startTimer .. => 2
  | .cancel .. => 3

/-- One slot per kind of rule: merging with a delay and cancel (pins, a draft), merging without cancel (installed
stickers, read contents), appending (grouped peers, deletions), background (the app log, with its 30 s delay; a peer's
stories). -/
def slots : List Slot :=
  [{ tag := .pinnedChats, key := .folder 0 }, { tag := .drafts, key := .thread 1 none },
   { tag := .installedStickers, key := .global }, { tag := .consumeContents, key := .peer 2 },
   { tag := .groupedPeers, key := .global }, { tag := .cloudRemove, key := .peer 3 },
   { tag := .appLog, key := .global }, { tag := .peerStories, key := .peer 4 }]

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def answerOf (r : Rng) : Answer Nat × Rng :=
  let p := r.below 5
  let a : Answer Nat := match p.1 with
    | 0 | 1 => .ok 90
    | 2 => .failed .transient
    | 3 => .failed (.floodWait 3)
    | _ => .failed (.definite 400 "X")
  (a, p.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let w (r : Rng) : I × Rng :=
    let s := r.pick slots
    let f := s.2.below 6
    let n := f.2.below 3
    let p := n.2.below 2
    (.added { slot := s.1, first := f.1 + 1, last := f.1 + 1 + n.1 } (p.1 == 0), p.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 28 then w r
  else if c.1 < 36 then let s := r.pick slots; (.removed s.1, s.2)
  else if c.1 < 58 then
    match pickKind r inFlight .send with
    | some (t, r) => let a := answerOf r; (.answered t a.1, a.2)
    | none => w r
  else if c.1 < 72 then
    match pickKind r inFlight .commit with
    | some (t, r) => (.committed t, r)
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
      | 1 => (.committed t.1, x.2)
      | _ => (.timerFired t.1, x.2)
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ (.ok 92), x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := Sched.initial, adStep, tokens, mapTokens, items, retires, renameInput,
    gen, inputToken, inputTag, inputTags := 5, effectTag, effectTags := [0, 1, 2, 3] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.OutboxEquiv
