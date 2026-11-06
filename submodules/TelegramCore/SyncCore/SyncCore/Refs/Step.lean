import SyncCore.Refs.Boundary
import SyncCore.Account.Step
import SyncCore.ReadState.Step

/-!
The reference follow-ups' machine (M7b): a want per key, at most `limit` requests at once across keys, visible wants
before the others and the oldest first within each (the owner, 2026-11-03: "Visible first (Recommended)"), one per key. A newer registration merges into its key's want (the higher
generation, visible if either is). A transient failure puts the want back, backs it off with the account's curve and
frees the slot; a definite answer commits `rejected` (the host settles the generation, logged); an answer commits
`resolved` through the host's guard. A commit that found the answer too old (`tooOld`) puts the want back to be asked
again. Shaped as the read-state machine (`SyncCore.ReadState`), without its validations.
-/

namespace SyncCore.Refs

variable {H : Type}

/-- At most this many requests at once across keys (decision 12, A11). -/
def limit : Nat := 3

/-- What a key wants: everything registered up to `gen`; `visible` when a source is on screen. -/
structure Want where
  key : Key
  gen : Nat
  visible : Bool
  deriving DecidableEq, Repr, Inhabited

def Want.request (w : Want) : Request := { gen := w.gen }

/-- `w` with `v`'s wishes too: the higher generation, visible if either is. -/
def Want.merge (w v : Want) : Want := { key := w.key, gen := max w.gen v.gen, visible := w.visible || v.visible }

/-- `w` asks nothing `v` does not: the same key, no higher generation, visible only if `v` is. -/
def Want.within (w v : Want) : Bool := w.key == v.key && decide (w.gen ≤ v.gen) && (!w.visible || v.visible)

inductive Stage where
  | request
  | committing
  deriving DecidableEq, Repr, Inhabited

structure Op where
  token : Token
  want : Want
  failures : Nat
  stage : Stage
  deriving DecidableEq, Repr, Inhabited

structure Waiting where
  key : Key
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State where
  /-- What the keys want and no running request has taken, the oldest first; each key once. -/
  wanted : List Want
  running : List Op
  waiting : List Waiting
  nextToken : Nat
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

def initial : State := { wanted := [], running := [], waiting := [], nextToken := 0 }

def State.token (s : State) : Token := ⟨s.nextToken⟩

def Stepped.none (s : State) : Stepped H := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped H) (next : State → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

def State.backingOff (s : State) (k : Key) : Bool :=
  s.waiting.any fun w => w.key == k && w.timer.isSome

def State.failuresOf (s : State) (k : Key) : Nat :=
  ((s.waiting.find? (·.key == k)).map (·.failures)).getD 0

def State.busy (s : State) (k : Key) : Bool := s.running.any (·.want.key == k)

def State.ready (s : State) (w : Want) : Bool := !s.backingOff w.key && !s.busy w.key

/-- The want to start next: the oldest ready visible one, else the oldest ready one. -/
def State.nextWant (s : State) : Option Want :=
  match s.wanted.find? (fun w => s.ready w && w.visible) with
  | some w => some w
  | none => s.wanted.find? s.ready

def State.started (s : State) (w : Want) : State :=
  { s with nextToken := s.nextToken + 1, wanted := s.wanted.filter (·.key != w.key),
           running := s.running ++ [{ token := s.token, want := w, failures := s.failuresOf w.key, stage := .request }] }

def State.startOne (s : State) : Option (Stepped H) :=
  if s.running.length < limit then
    match s.nextWant with
    | some w => some { state := s.started w, effects := #[.send s.token w.key w.request] }
    | none => none
  else none

def State.startAll (s : State) : Nat → Stepped H
  | 0 => Stepped.none s
  | fuel + 1 =>
    match s.startOne with
    | some started => started.andThen (·.startAll fuel)
    | none => Stepped.none s

def State.start (s : State) : Stepped H := s.startAll s.wanted.length

def State.drop (s : State) (t : Token) : State := { s with running := s.running.filter (·.token != t) }

def State.advance (s : State) (o : Op) : State :=
  { s with nextToken := s.nextToken + 1,
           running := s.running.map fun g => if g.token == o.token then { g with token := s.token, stage := .committing }
             else g }

/-- `w` back among the wants: merged into its key's want where there is one (which keeps its place), else last. -/
def putBack (wanted : List Want) (w : Want) : List Want :=
  if wanted.any (·.key == w.key) then wanted.map fun v => if v.key == w.key then v.merge w else v
  else wanted ++ [w]

def State.covers (s : State) (w : Want) : Bool :=
  s.running.any (fun o => w.within o.want) || s.wanted.any (w.within ·)

/-- A registration: merged into its key's want, which keeps its place, or last (the newest). -/
def State.onWant (s : State) (w : Want) : Stepped H :=
  if s.covers w then Stepped.none s
  else ({ s with wanted := putBack s.wanted w } : State).start

def State.onDropped (s : State) (k : Key) : Stepped H :=
  let s := { s with wanted := s.wanted.filter (·.key != k), waiting := s.waiting.filter (·.key != k) }
  match s.running.find? (·.want.key == k) with
  | some o =>
    match o.stage with
    | .committing => Stepped.none s
    | .request =>
      let cancelled : Stepped H := { state := s.drop o.token, effects := #[.cancel o.token] }
      cancelled.andThen State.start
  | none => Stepped.none s

def State.backOff (s : State) (o : Op) (failures : Nat) : Stepped H :=
  let s := s.drop o.token
  let waiting := { key := o.want.key, timer := some s.token, failures : Waiting } :: s.waiting.filter (·.key != o.want.key)
  let backed : Stepped H :=
    { state := { s with nextToken := s.nextToken + 1, wanted := putBack s.wanted o.want, waiting },
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

def State.commit (s : State) (o : Op) (plan : Plan H) : Stepped H :=
  { state := s.advance o, effects := #[.commit s.token plan] }

def State.onAnswer (s : State) (o : Op) : Answer H → Stepped H
  | .resolved content => s.commit o (.resolved o.want.key o.want.gen content)
  | .failed error =>
    if error.isDefinite then s.commit o (.rejected o.want.key o.want.gen error) else s.backOff o (o.failures + 1)

/-- A commit ended: applied, the key is settled up to the operation's generation (a newer registration is a want of its
own); too old, the want goes back and is asked again. Its failures are forgotten either way. -/
def State.onCommitted (s : State) (o : Op) : CommitResult → Stepped H
  | .applied => ({ s.drop o.token with waiting := s.waiting.filter (·.key != o.want.key) } : State).start
  | .tooOld =>
    ({ s.drop o.token with waiting := s.waiting.filter (·.key != o.want.key),
                           wanted := putBack s.wanted o.want } : State).start

def State.onTimerFired (s : State) (t : Token) : Stepped H :=
  if s.waiting.any (·.timer == some t) then
    ({ s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } :
      State).start
  else Stepped.none s

def State.step (s : State) : Input H → Stepped H
  | .wanted k gen visible => s.onWant { key := k, gen, visible }
  | .dropped k => s.onDropped k
  | .answered t answer =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .request => s.onAnswer o answer
      | .committing => Stepped.none s
    | none => Stepped.none s
  | .committed t result =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .committing => s.onCommitted o result
      | .request => Stepped.none s
    | none => Stepped.none s
  | .timerFired t => s.onTimerFired t

/-- The priority machine's hold (M7 decision 6, the `refs` class): a want that is not visible is not taken while
`background` is held; the host keeps it (it is persisted) and gives it again at the release. -/
def refsInputHeld : Input H → Bool
  | .wanted _ _ visible => !visible
  | _ => false

def State.stepHeld (s : State) (held : Bool) (input : Input H) : Stepped H :=
  if held && refsInputHeld input then Stepped.none s else s.step input

end SyncCore.Refs
