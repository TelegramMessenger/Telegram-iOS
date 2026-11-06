import SyncCore.ReadState.Boundary
import SyncCore.Account.Step

/-!
The read state's machine (M6 plan decision 2): a want per slot, at most `limit` requests at once across slots, the most
recently changed slot first, one per slot. A want is a push of the slot's local mark or a validation; a newer change
merges into it (the higher mark, a push if either is). Starting a want moves it into a running operation; a change
arriving while its slot runs waits as a want of its own unless the running operation already covers it. A push the
server took and a validation that found the server at or past the slot's mark commit through the host's guard; a
validation that finds the server behind the mark becomes a push (it never spins on validations); a definite answer
ends the operation, committed as `rejected` (the host logs it and settles the stored operation); any other failure
puts the want back, backs it off with the account's curve and frees the slot for the others (M4's D-b). The state
holds no host content (an answer's content goes straight into its plan), so it is not generic, as the chat list's.
-/

namespace SyncCore

/-- A definite answer (a 4xx the server means): not asked again. -/
def RequestError.isDefinite : RequestError → Bool
  | .definite .. => true
  | _ => false

end SyncCore

namespace SyncCore.ReadState

variable {H : Type}

/-- At most this many requests at once across slots (the old path ran every peer's operation at once: no limit). -/
def limit : Nat := 3

/-- What a slot wants: a push of `mark` or a validation (`mark` the local mark it is checked against). -/
structure Want where
  key : Key
  mark : Nat
  push : Bool
  deriving DecidableEq, Repr, Inhabited

def Want.request (w : Want) : Request := if w.push then .push w.mark else .validate

/-- `w` with `v`'s wishes too: the higher mark, a push if either is. -/
def Want.merge (w v : Want) : Want := { key := w.key, mark := max w.mark v.mark, push := w.push || v.push }

/-- `w` asks nothing `v` does not: the same slot, no higher mark, a push only if `v` is one. -/
def Want.within (w v : Want) : Bool := w.key == v.key && decide (w.mark ≤ v.mark) && (!w.push || v.push)

inductive Stage where
  | request
  | committing
  deriving DecidableEq, Repr, Inhabited

/-- A running operation: its token (its request's, then its commit's), what it sends, its failures so far. -/
structure Op where
  token : Token
  want : Want
  failures : Nat
  stage : Stage
  deriving DecidableEq, Repr, Inhabited

/-- A slot whose request failed: its failures so far, and the backoff's timer while it runs (none: ready again). -/
structure Waiting where
  key : Key
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State where
  /-- What the slots want and no running operation has taken, the most recently changed first; each slot once. -/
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

/-- A slot is waiting on its backoff's timer. -/
def State.backingOff (s : State) (k : Key) : Bool :=
  s.waiting.any fun w => w.key == k && w.timer.isSome

def State.failuresOf (s : State) (k : Key) : Nat :=
  ((s.waiting.find? (·.key == k)).map (·.failures)).getD 0

/-- A slot has an operation running. -/
def State.busy (s : State) (k : Key) : Bool := s.running.any (·.want.key == k)

/-- A want can start: its slot is not backing off and has nothing running. -/
def State.ready (s : State) (w : Want) : Bool := !s.backingOff w.key && !s.busy w.key

/-- The want to start next: the most recently changed ready one. -/
def State.nextWant (s : State) : Option Want := s.wanted.find? s.ready

/-- The state after `startOne` started `w`: the want leaves `wanted` for a running operation. -/
def State.started (s : State) (w : Want) : State :=
  { s with nextToken := s.nextToken + 1, wanted := s.wanted.filter (·.key != w.key),
           running := s.running ++ [{ token := s.token, want := w, failures := s.failuresOf w.key, stage := .request }] }

/-- With a slot free, the next want's request goes out. -/
def State.startOne (s : State) : Option (Stepped H) :=
  if s.running.length < limit then
    match s.nextWant with
    | some w => some { state := s.started w, effects := #[.send s.token w.key w.request] }
    | none => none
  else none

/-- Fill the free slots (each start takes a want out of `wanted`, so `fuel` is their count). -/
def State.startAll (s : State) : Nat → Stepped H
  | 0 => Stepped.none s
  | fuel + 1 =>
    match s.startOne with
    | some started => started.andThen (·.startAll fuel)
    | none => Stepped.none s

def State.start (s : State) : Stepped H := s.startAll s.wanted.length

def State.drop (s : State) (t : Token) : State := { s with running := s.running.filter (·.token != t) }

/-- `o` moves on to its commit under a fresh token. -/
def State.advance (s : State) (o : Op) : State :=
  { s with nextToken := s.nextToken + 1,
           running := s.running.map fun g => if g.token == o.token then { g with token := s.token, stage := .committing }
             else g }

/-- `w` back among the wants: merged into its slot's want where there is one (which keeps its place), else last. -/
def putBack (wanted : List Want) (w : Want) : List Want :=
  if wanted.any (·.key == w.key) then wanted.map fun v => if v.key == w.key then v.merge w else v
  else wanted ++ [w]

/-- A running operation or a want already asks for everything `w` does. -/
def State.covers (s : State) (w : Want) : Bool :=
  s.running.any (fun o => w.within o.want) || s.wanted.any (w.within ·)

/-- `w` merged into its slot's want, which moves first (the most recently changed). -/
def State.wantedWith (s : State) (w : Want) : List Want :=
  let merged := match s.wanted.find? (·.key == w.key) with
    | some v => v.merge w
    | none => w
  merged :: s.wanted.filter (·.key != w.key)

/-- A change or a validation the slot does not have yet: merged and started if a slot is free. -/
def State.onWant (s : State) (w : Want) : Stepped H :=
  if s.covers w then Stepped.none s
  else ({ s with wanted := s.wantedWith w } : State).start

/-- A slot that is gone: its want and backoff forgotten; its running request is cancelled (a running commit ends on its
own) and the next want starts. -/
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

/-- The request failed (not definitely): its want goes back, waits `retryDelay`, and its slot goes to the next want. -/
def State.backOff (s : State) (o : Op) (failures : Nat) : Stepped H :=
  let s := s.drop o.token
  let waiting := { key := o.want.key, timer := some s.token, failures : Waiting } :: s.waiting.filter (·.key != o.want.key)
  let backed : Stepped H :=
    { state := { s with nextToken := s.nextToken + 1, wanted := putBack s.wanted o.want, waiting },
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

/-- A validation found the server behind the slot's mark: the slot wants a push of it (it does not validate again). -/
def State.toPush (s : State) (o : Op) : Stepped H :=
  ({ s.drop o.token with wanted := putBack s.wanted { o.want with push := true } } : State).start

def State.commit (s : State) (o : Op) (plan : Plan H) : Stepped H :=
  { state := s.advance o, effects := #[.commit s.token plan] }

def State.onAnswer (s : State) (o : Op) : Answer H → Stepped H
  | .pushed content => s.commit o (.pushed o.want.key o.want.mark content)
  | .state mark content =>
    if mark < o.want.mark then s.toPush o else s.commit o (.validated o.want.key mark content)
  | .failed error =>
    if error.isDefinite then s.commit o (.rejected o.want.key o.want.mark error) else s.backOff o (o.failures + 1)

/-- A commit ended: the operation is done either way (applied: the store has it; superseded: the store's newer mark
is a want of its own, or will be), its failures forgotten. -/
def State.onCommitted (s : State) (o : Op) : Stepped H :=
  ({ s.drop o.token with waiting := s.waiting.filter (·.key != o.want.key) } : State).start

/-- A backoff ended: the slot is ready again (it keeps its failures) and starts when a slot is free. -/
def State.onTimerFired (s : State) (t : Token) : Stepped H :=
  if s.waiting.any (·.timer == some t) then
    ({ s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } :
      State).start
  else Stepped.none s

def State.step (s : State) : Input H → Stepped H
  | .changed k mark => s.onWant { key := k, mark, push := true }
  | .validate k mark => s.onWant { key := k, mark, push := false }
  | .dropped k => s.onDropped k
  | .answered t answer =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .request => s.onAnswer o answer
      | .committing => Stepped.none s
    | none => Stepped.none s
  | .committed t _ =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .committing => s.onCommitted o
      | .request => Stepped.none s
    | none => Stepped.none s
  | .timerFired t => s.onTimerFired t

end SyncCore.ReadState
