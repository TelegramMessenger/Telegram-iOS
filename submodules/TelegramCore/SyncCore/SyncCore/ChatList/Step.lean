import SyncCore.ChatList.Boundary
import SyncCore.Account.Step

/-!
The chat list's machine (M4 plan decisions 2 and 3): one page at a time, the highest wanted hole first, as
`ManagedChatListHoles`; a page commits guarded by its hole; `dialogsNotModified` closes the hole; a stale answer and a
failure are asked again after the account's backoff, and while a hole waits the next wanted one is filled (D-b: a
failing hole holds only itself); a hole no view wants any more drops its request.
-/

namespace SyncCore.ChatList

variable {H : Type}

inductive Running where
  | request (token : Token) (hole : Hole) (failures : Nat)
  | commit (token : Token) (hole : Hole)
  deriving DecidableEq, Repr, Inhabited

def Running.token : Running → Token
  | .request token .. | .commit token .. => token

def Running.hole : Running → Hole
  | .request _ hole _ | .commit _ hole => hole

/-- A hole whose page failed: its failures so far, and the backoff's timer while it runs (none: ready again). -/
structure Waiting where
  hole : Hole
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State where
  /-- The holes the views want, newest want first; each once. -/
  wanted : List Hole
  running : Option Running
  waiting : List Waiting
  nextToken : Nat
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

def initial : State := { wanted := [], running := none, waiting := [], nextToken := 0 }

def State.token (s : State) : Token := ⟨s.nextToken⟩

def Stepped.none (s : State) : Stepped H := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped H) (next : State → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

/-- A hole is waiting on its backoff's timer. -/
def State.backingOff (s : State) (h : Hole) : Bool :=
  s.waiting.any fun w => w.hole == h && w.timer.isSome

def State.failuresOf (s : State) (h : Hole) : Nat :=
  ((s.waiting.find? (·.hole == h)).map (·.failures)).getD 0

/-- The highest of `holes`, if any (ties keep the first). -/
def highest : List Hole → Option Hole
  | [] => none
  | h :: rest =>
    match highest rest with
    | some r => if r.index.above h.index then some r else some h
    | none => some h

/-- The hole to fill next: the highest wanted one not backing off. -/
def State.nextHole (s : State) : Option Hole :=
  highest (s.wanted.filter fun h => !s.backingOff h)

/-- With nothing running, the next hole's page goes out. -/
def State.start (s : State) : Stepped H :=
  match s.running, s.nextHole with
  | none, some h =>
    { state := { s with nextToken := s.nextToken + 1, running := some (.request s.token h (s.failuresOf h)) },
      effects := #[.send s.token h] }
  | _, _ => Stepped.none s

def State.onWanted (s : State) (h : Hole) : Stepped H :=
  if s.wanted.contains h then Stepped.none s
  else { s with wanted := h :: s.wanted }.start

/-- A hole no view wants: forgotten, but a backoff it is waiting out stays, so that a view that wants it again waits
the backoff out instead of asking at once (M4's left-open M4; the owner, 2026-11-03: "Then do the deferred core
items"); its running request is cancelled (a running commit ends on its own) and the next hole starts. -/
def State.onUnwanted (s : State) (h : Hole) : Stepped H :=
  let s := { s with wanted := s.wanted.filter (· != h), waiting := s.waiting.filter fun w => w.hole != h || w.timer.isSome }
  match s.running with
  | some (.request token hole _) =>
    if hole == h then
      let cancelled : Stepped H := { state := { s with running := none }, effects := #[.cancel token] }
      cancelled.andThen State.start
    else Stepped.none s
  | _ => Stepped.none s

/-- The page failed or was stale: the hole waits `retryDelay` and the slot goes to the next hole. -/
def State.backOff (s : State) (h : Hole) (failures : Nat) : Stepped H :=
  let waiting := { hole := h, timer := some s.token, failures : Waiting } :: s.waiting.filter (·.hole != h)
  let backed : Stepped H :=
    { state := { s with running := none, nextToken := s.nextToken + 1, waiting },
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

def State.onAnswer (s : State) (h : Hole) (failures : Nat) (answer : Answer H) : Stepped H :=
  match answer with
  | .page content =>
    { state := { s with nextToken := s.nextToken + 1, running := some (.commit s.token h) },
      effects := #[.commit s.token { hole := h, content := some content }] }
  | .notModified =>
    { state := { s with nextToken := s.nextToken + 1, running := some (.commit s.token h) },
      effects := #[.commit s.token { hole := h, content := none }] }
  | .stale | .failed _ => s.backOff h (failures + 1)

/-- A commit ended: the hole is done either way (applied: the views now show the next hole; gone: nothing to fill), its
failures forgotten. -/
def State.onCommitted (s : State) (h : Hole) : Stepped H :=
  ({ s with running := none, wanted := s.wanted.filter (· != h), waiting := s.waiting.filter (·.hole != h) } : State).start

/-- A backoff ended: the hole is ready again (it keeps its failures) and starts when the slot is free; one no view
wants any more is forgotten. -/
def State.waitingAfterTimer (s : State) (t : Token) : List Waiting :=
  (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
    fun w => w.timer.isSome || s.wanted.contains w.hole

def State.onTimerFired (s : State) (t : Token) : Stepped H :=
  if s.waiting.any (·.timer == some t) then
    ({ s with waiting := s.waitingAfterTimer t } : State).start
  else Stepped.none s

def State.step (s : State) : Input H → Stepped H
  | .wanted h => s.onWanted h
  | .unwanted h => s.onUnwanted h
  | .answered t answer =>
    match s.running with
    | some (.request token h failures) => if token == t then s.onAnswer h failures answer else Stepped.none s
    | _ => Stepped.none s
  | .committed t _ =>
    match s.running with
    | some (.commit token h) => if token == t then s.onCommitted h else Stepped.none s
    | _ => Stepped.none s
  | .timerFired t => s.onTimerFired t

end SyncCore.ChatList
