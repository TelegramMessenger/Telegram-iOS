import SyncCore.Outbox.Boundary
import SyncCore.ReadState.Step

/-!
The outbox's machine (M6 plan decision 3, the M6b addendum A1-A6): a want per queue, at most `limit` requests at once
across slots, one per slot, the oldest want first; background tags (the pulls, the app log) only when nothing else is
queued or running (A2). A want carries a range of its slot's stored entries; a newer entry coalesces by its tag's rule:
it merges into its slot's want (the range widened: replace, keep highest, union, keep existing) or queues as its own,
in order (append, and the changes of the one-pending-sync tags). A tag that cancels a running entry when superseded
cancels its request and folds its range into the new want. A new want of a tag with a pre-send delay waits on a timer
(its slot's `waiting`, as a backoff). A request the server took commits `applied`; a definite answer commits
`rejected` (the host logs it, O-6); any other failure puts the want back first among its slot's, backs it off with the
account's curve and frees the slot for the others (M4's D-b, O-6). A commit's end ends the operation. The state holds
no host content, so it is not generic, as the read state's.
-/

namespace SyncCore.Outbox

variable {H : Type}

/-- At most this many requests at once across slots (A2). -/
def limit : Nat := 3

/-- The tag merges a newer entry into its slot's want (it does not queue it as its own). -/
def Coalescing.merges : Coalescing → Bool
  | .append | .onePendingSync => false
  | _ => true

/-- A newer entry supersedes an older one of its slot (its value is the newer's, or the higher). -/
def Coalescing.supersedes : Coalescing → Bool
  | .replace | .replaceKeepBase | .keepHighest | .keepExisting => true
  | .union | .append | .onePendingSync => false

/-- A newer entry cancels the slot's running request (the tag merges, so its range folds into the new want). -/
def TagRule.cancels (r : TagRule) : Bool := r.cancelRunning && r.coalescing.merges

def Entry.rule (e : Entry) : TagRule := e.slot.tag.rule

def Entry.background (e : Entry) : Bool := e.rule.background

/-- What a want is queued under: its slot where the tag merges, else the entry itself. -/
def Entry.queue (e : Entry) : Slot × Option Nat := if e.rule.coalescing.merges then (e.slot, none) else (e.slot, some e.first)

/-- `e` with `f`'s range too. -/
def Entry.merge (e f : Entry) : Entry := { slot := e.slot, first := min e.first f.first, last := max e.last f.last }

/-- `e` carries nothing `f` does not: the same slot, a range inside `f`'s. -/
def Entry.within (e f : Entry) : Bool := e.slot == f.slot && decide (f.first ≤ e.first) && decide (e.last ≤ f.last)

inductive Stage where
  | request
  | committing
  deriving DecidableEq, Repr, Inhabited

/-- A running operation: its token (its request's, then its commit's), what it sends, its failures so far, and its
request's token (which the commit names). -/
structure Op where
  token : Token
  entry : Entry
  failures : Nat
  stage : Stage
  request : Token
  deriving DecidableEq, Repr, Inhabited

/-- A slot waiting on a timer (a backoff after a failure, or a new want's pre-send delay; none: ready again), and its
failures so far. -/
structure Waiting where
  slot : Slot
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State where
  /-- What the queues want and no running operation has taken, the oldest first. -/
  wanted : List Entry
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

/-- A slot is waiting on a timer. -/
def State.backingOff (s : State) (k : Slot) : Bool :=
  s.waiting.any fun w => w.slot == k && w.timer.isSome

def State.failuresOf (s : State) (k : Slot) : Nat :=
  ((s.waiting.find? (·.slot == k)).map (·.failures)).getD 0

/-- A slot has an operation running. -/
def State.busy (s : State) (k : Slot) : Bool := s.running.any (·.entry.slot == k)

/-- Something not in the background is queued or running. -/
def State.foreground (s : State) : Bool := s.wanted.any (!·.background) || s.running.any (!·.entry.background)

/-- A want can start: its slot is not waiting and has nothing running, and a background want only when nothing else
is queued or running. -/
def State.ready (s : State) (e : Entry) : Bool :=
  !s.backingOff e.slot && !s.busy e.slot && (!e.background || !s.foreground)

/-- The want to start next: the oldest ready one (a slot's wants are ready together, so its oldest goes first). -/
def State.nextWant (s : State) : Option Entry := s.wanted.find? s.ready

/-- The state after `startOne` started `e`: the want leaves `wanted` for a running operation. -/
def State.started (s : State) (e : Entry) : State :=
  { s with nextToken := s.nextToken + 1, wanted := s.wanted.filter (· != e),
           running := s.running ++ [{ token := s.token, entry := e, failures := s.failuresOf e.slot, stage := .request,
                                      request := s.token }] }

/-- With a slot free, the next want's request goes out. -/
def State.startOne (s : State) : Option (Stepped H) :=
  if s.running.length < limit then
    match s.nextWant with
    | some e => some { state := s.started e, effects := #[.send s.token e] }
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

/-- `e` among the wants: merged into the want of its queue where there is one (which keeps its place), else first
(`front`: a want back from a failure, older than its slot's queued ones) or last (a new one). -/
def insertWant (front : Bool) (wanted : List Entry) (e : Entry) : List Entry :=
  if wanted.any (·.queue == e.queue) then wanted.map fun v => if v.queue == e.queue then v.merge e else v
  else if front then e :: wanted else wanted ++ [e]

/-- A running operation or a want already carries everything `e` does. -/
def State.covers (s : State) (e : Entry) : Bool :=
  s.running.any (fun o => e.within o.entry) || s.wanted.any (e.within ·)

/-- A new want queued by its tag's rule; a tag with a pre-send delay makes a slot with nothing queued and no timer wait
for it (the free slots fill after). -/
def State.enqueue (s : State) (e : Entry) : Stepped H :=
  let s1 : State := { s with wanted := insertWant false s.wanted e }
  if 0 < e.rule.delay && !s.wanted.any (·.slot == e.slot) && !s.backingOff e.slot then
    { state := { s1 with nextToken := s1.nextToken + 1,
                         waiting := { slot := e.slot, timer := some s1.token, failures := s.failuresOf e.slot } ::
                           s1.waiting.filter (·.slot != e.slot) },
      effects := #[.startTimer s1.token e.rule.delay] }
  else Stepped.none s1

/-- The slot's running request a newer entry supersedes, by its tag's rule. -/
def State.superseded (s : State) (e : Entry) : Option Op :=
  s.running.find? fun o => o.entry.slot == e.slot && o.stage == .request && e.rule.cancels

/-- A stored entry the outbox does not hold yet: queued; a superseded request is cancelled first and its range folded
into the new want. -/
def State.onAdded (s : State) (e : Entry) : Stepped H :=
  if s.covers e then Stepped.none s
  else
    let queued : Stepped H := match s.superseded e with
      | some o =>
        let cancelled : Stepped H := { state := s.drop o.token, effects := #[.cancel o.token] }
        cancelled.andThen (·.enqueue (e.merge o.entry))
      | none => s.enqueue e
    queued.andThen State.start

/-- A slot that is gone: its wants and timer forgotten; its running request is cancelled (a running commit ends on
its own) and the free slots fill (a background want may be ready now). -/
def State.onRemoved (s : State) (k : Slot) : Stepped H :=
  let s := { s with wanted := s.wanted.filter (·.slot != k), waiting := s.waiting.filter (·.slot != k) }
  let dropped : Stepped H := match s.running.find? (·.entry.slot == k) with
    | some o =>
      match o.stage with
      | .committing => Stepped.none s
      | .request => { state := s.drop o.token, effects := #[.cancel o.token] }
    | none => Stepped.none s
  dropped.andThen State.start

/-- The request failed (not definitely): its want goes back, waits `retryDelay`, and its slot goes to the next want. -/
def State.backOff (s : State) (o : Op) (failures : Nat) : Stepped H :=
  let s := s.drop o.token
  let waiting := { slot := o.entry.slot, timer := some s.token, failures : Waiting } ::
    s.waiting.filter (·.slot != o.entry.slot)
  let backed : Stepped H :=
    { state := { s with nextToken := s.nextToken + 1, wanted := insertWant true s.wanted o.entry, waiting },
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

def State.commit (s : State) (o : Op) (plan : Plan H) : Stepped H :=
  { state := s.advance o, effects := #[.commit s.token o.request plan] }

def State.onAnswer (s : State) (o : Op) : Answer H → Stepped H
  | .ok content => s.commit o (.applied o.entry content)
  | .failed error =>
    if error.isDefinite then s.commit o (.rejected o.entry error) else s.backOff o (o.failures + 1)

/-- A commit ended: the operation is done, its slot's failures forgotten (a timer the slot waits on stays). -/
def State.onCommitted (s : State) (o : Op) : Stepped H :=
  ({ s.drop o.token with waiting := s.waiting.filter fun w => w.slot != o.entry.slot || w.timer.isSome } : State).start

/-- A timer ended: the slot is ready again (it keeps its failures) and starts when a slot is free. -/
def State.onTimerFired (s : State) (t : Token) : Stepped H :=
  if s.waiting.any (·.timer == some t) then
    ({ s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } :
      State).start
  else Stepped.none s

def State.step (s : State) : Input H → Stepped H
  | .added e _ => s.onAdded e
  | .removed k => s.onRemoved k
  | .answered t answer =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .request => s.onAnswer o answer
      | .committing => Stepped.none s
    | none => Stepped.none s
  | .committed t =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .committing => s.onCommitted o
      | .request => Stepped.none s
    | none => Stepped.none s
  | .timerFired t => s.onTimerFired t

end SyncCore.Outbox
