import SyncCore.TopicList.Boundary
import SyncCore.Account.Step

/-!
The topic lists' machine (M5c plan decision 1): one page per peer, at most `limit` pages at once across peers, the most
recently wanted hole first; a page that leaves out stored topics has them confirmed before it commits, guarded by its
boundary; a stale answer, a failure and a failed confirmation are asked again after the account's backoff, and while a
hole waits the others are filled (M4's D-b: a failing peer holds only itself); a hole no view wants any more drops its
request or confirmation (a running commit ends on its own).
-/

namespace SyncCore.TopicList

variable {H : Type}

/-- At most this many pages at once across peers (`managedForumTopicListHoles` asked every shown hole at once, L-4). -/
def limit : Nat := 3

inductive Stage (H : Type) where
  | request
  /-- The page came back; its left-out topics are being confirmed. -/
  | confirming (content : H)
  | committing
  deriving DecidableEq, Repr, Inhabited

/-- A running fill: its token (its current request, confirmation or commit), its hole, its failures so far. -/
structure Fill (H : Type) where
  token : Token
  hole : Hole
  failures : Nat
  stage : Stage H
  deriving DecidableEq, Repr, Inhabited

/-- A hole whose page failed: its failures so far, and the backoff's timer while it runs (none: ready again). -/
structure Waiting where
  hole : Hole
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State (H : Type) where
  /-- The holes the views want, newest want first; each once. -/
  wanted : List Hole
  running : List (Fill H)
  waiting : List Waiting
  nextToken : Nat
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State H
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

def initial : State H := { wanted := [], running := [], waiting := [], nextToken := 0 }

def State.token (s : State H) : Token := ⟨s.nextToken⟩

def Stepped.none (s : State H) : Stepped H := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped H) (next : State H → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

/-- A hole is waiting on its backoff's timer. -/
def State.backingOff (s : State H) (h : Hole) : Bool :=
  s.waiting.any fun w => w.hole == h && w.timer.isSome

def State.failuresOf (s : State H) (h : Hole) : Nat :=
  ((s.waiting.find? (·.hole == h)).map (·.failures)).getD 0

/-- A wanted hole can start: not backing off, and nothing running for its peer. -/
def State.ready (s : State H) (h : Hole) : Bool :=
  !s.backingOff h && !s.running.any (·.hole.peer == h.peer)

/-- The hole to fill next: the most recently wanted ready one. -/
def State.nextHole (s : State H) : Option Hole :=
  s.wanted.find? s.ready

/-- With a slot free, the next hole's page goes out. -/
def State.startOne (s : State H) : Option (Stepped H) :=
  if s.running.length < limit then
    match s.nextHole with
    | some h =>
      some { state := { s with nextToken := s.nextToken + 1,
                               running := s.running ++ [{ token := s.token, hole := h, failures := s.failuresOf h,
                                                          stage := .request }] },
             effects := #[.send s.token h] }
    | none => none
  else none

/-- Fill the free slots (each start takes one wanted hole, so `fuel` is the wanted holes' count). -/
def State.startAll (s : State H) : Nat → Stepped H
  | 0 => Stepped.none s
  | fuel + 1 =>
    match s.startOne with
    | some started => started.andThen (·.startAll fuel)
    | none => Stepped.none s

def State.start (s : State H) : Stepped H := s.startAll s.wanted.length

def State.drop (s : State H) (t : Token) : State H := { s with running := s.running.filter (·.token != t) }

/-- `f` moves on to `stage` under a fresh token. -/
def State.advance (s : State H) (f : Fill H) (stage : Stage H) : State H :=
  { s with nextToken := s.nextToken + 1,
           running := s.running.map fun g => if g.token == f.token then { g with token := s.token, stage } else g }

def State.onWanted (s : State H) (h : Hole) : Stepped H :=
  if s.wanted.contains h then Stepped.none s
  else ({ s with wanted := h :: s.wanted } : State H).start

/-- A hole no view wants: forgotten, but a backoff it is waiting out stays, so that a view that wants it again waits
the backoff out instead of asking at once (as the chat list's; the owner, 2026-11-03: "Topic lists too
(Recommended)"); its running request or confirmation is cancelled (a running commit ends on its own) and the next hole
starts. -/
def State.onUnwanted (s : State H) (h : Hole) : Stepped H :=
  let s := { s with wanted := s.wanted.filter (· != h), waiting := s.waiting.filter fun w => w.hole != h || w.timer.isSome }
  match s.running.find? (·.hole == h) with
  | some f =>
    match f.stage with
    | .committing => Stepped.none s
    | _ =>
      let cancelled : Stepped H := { state := s.drop f.token, effects := #[.cancel f.token] }
      cancelled.andThen State.start
  | none => Stepped.none s

/-- The page failed, was stale, or its confirmation failed: the hole waits `retryDelay` and its slot goes to the next
hole. -/
def State.backOff (s : State H) (f : Fill H) (failures : Nat) : Stepped H :=
  let s := s.drop f.token
  let waiting := { hole := f.hole, timer := some s.token, failures : Waiting } :: s.waiting.filter (·.hole != f.hole)
  let backed : Stepped H :=
    { state := { s with nextToken := s.nextToken + 1, waiting },
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

def State.commit (s : State H) (f : Fill H) (content : H) (removed : List Nat) : Stepped H :=
  { state := s.advance f .committing, effects := #[.commit s.token { hole := f.hole, content, removed }] }

def State.onAnswer (s : State H) (f : Fill H) (answer : Answer H) : Stepped H :=
  match answer with
  | .page content [] => s.commit f content []
  | .page content leftOut =>
    { state := s.advance f (.confirming content), effects := #[.confirm s.token f.hole leftOut] }
  | .stale | .failed _ => s.backOff f (f.failures + 1)

/-- A commit ended: the hole is done either way (applied: the views now show the peer's next hole; moved: the hole is
not the store's any more), its failures forgotten. -/
def State.onCommitted (s : State H) (f : Fill H) : Stepped H :=
  ({ s.drop f.token with wanted := s.wanted.filter (· != f.hole), waiting := s.waiting.filter (·.hole != f.hole) } :
    State H).start

/-- The backoffs after timer `t` ended: its hole is ready again (keeping its failures) unless no view wants it any
more, when it is forgotten. -/
def State.waitingAfterTimer (s : State H) (t : Token) : List Waiting :=
  (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
    fun w => w.timer.isSome || s.wanted.contains w.hole

/-- A backoff ended: the hole is ready again (it keeps its failures) and starts when a slot is free; one no view wants
any more is forgotten. -/
def State.onTimerFired (s : State H) (t : Token) : Stepped H :=
  if s.waiting.any (·.timer == some t) then
    ({ s with waiting := s.waitingAfterTimer t } : State H).start
  else Stepped.none s

def State.step (s : State H) : Input H → Stepped H
  | .wanted h => s.onWanted h
  | .unwanted h => s.onUnwanted h
  | .answered t answer =>
    match s.running.find? (·.token == t) with
    | some f => match f.stage with
      | .request => s.onAnswer f answer
      | _ => Stepped.none s
    | none => Stepped.none s
  | .confirmed t h gone =>
    match s.running.find? (·.token == t) with
    | some f => match f.stage with
      | .confirming content => if f.hole == h then s.commit f content gone else Stepped.none s
      | _ => Stepped.none s
    | none => Stepped.none s
  | .confirmFailed t _ =>
    match s.running.find? (·.token == t) with
    | some f => match f.stage with
      | .confirming _ => s.backOff f (f.failures + 1)
      | _ => Stepped.none s
    | none => Stepped.none s
  | .committed t _ =>
    match s.running.find? (·.token == t) with
    | some f => match f.stage with
      | .committing => s.onCommitted f
      | _ => Stepped.none s
    | none => Stepped.none s
  | .timerFired t => s.onTimerFired t

end SyncCore.TopicList
