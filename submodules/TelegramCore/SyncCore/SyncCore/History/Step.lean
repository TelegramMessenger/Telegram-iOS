import SyncCore.History.Boundary
import SyncCore.Account.Step

/-!
History's machine (M5 plan decisions 2 and 3): at most one fill per key (`ManagedMessageHistoryHoles`' rule), the
preloader's at most three; the best wanted hole of a free key starts (a view's before a thread context's before the
preloader's), unless its entry is paused (20 s after its last fill ended, keyed by the whole entry as today) or backing
off. A fill asks once (`bounds`), reads the stored candidates its answer leaves out when its kind confirms, confirms at
most 200 of them, and commits; a transient failure backs off with the account's curve, a definite one or a request that
cannot be built (H-a) ends the fill and pauses its entry, as today, and a failed confirmation closes nothing (H-c). A key
no source wants any more drops its running request or confirmation (H-b), and a want stops a lower-ranked fill on its
key that is not committing (`preempt`).
-/

namespace SyncCore.History

variable {H : Type}

inductive Stage (H : Type) where
  | request (failures : Nat)
  | reading (content : Option H) (closed : Nat × Nat) (failures : Nat)
  | confirming (content : Option H) (closed : Nat × Nat) (failures : Nat)
  | committing
  deriving DecidableEq, Repr, Inhabited

structure Fill (H : Type) where
  token : Token
  source : Source
  entry : Entry
  stage : Stage H
  deriving DecidableEq, Repr, Inhabited

/-- An entry backing off after a transient failure: its failures so far, and its timer while it runs. -/
structure Waiting where
  entry : Entry
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State (H : Type) where
  /-- What each source wants filled, newest first; each pair once. -/
  wanted : List (Source × Entry)
  running : List (Fill H)
  waiting : List Waiting
  /-- Entries whose fill ended, with the 20 s timer that ends their pause. -/
  paused : List (Entry × Token)
  nextToken : Nat
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State H
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

/-- `ManagedMessageHistoryHolesPause.duration`. -/
def pauseMillis : Nat := 20000

/-- The preloader's slots (`ChatHistoryPreloadManager`). -/
def preloadSlots : Nat := 3

def initial : State H := { wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }

def State.token (s : State H) : Token := ⟨s.nextToken⟩

def Stepped.none (s : State H) : Stepped H := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped H) (next : State H → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

def State.busy (s : State H) (k : Key) : Bool := s.running.any (·.entry.key == k)

def State.isPaused (s : State H) (e : Entry) : Bool := s.paused.any (·.1 == e)

def State.backingOff (s : State H) (e : Entry) : Bool := s.waiting.any fun w => w.entry == e && w.timer.isSome

def State.failuresOf (s : State H) (e : Entry) : Nat :=
  ((s.waiting.find? (·.entry == e)).map (·.failures)).getD 0

def State.preloading (s : State H) : Nat := (s.running.filter (·.source == .preload)).length

/-- Whether `(src, e)` may start now. -/
def State.ready (s : State H) (src : Source) (e : Entry) : Bool :=
  !s.busy e.key && !s.isPaused e && !s.backingOff e && (src != .preload || s.preloading < preloadSlots)

/-- The best ready want: the lowest source rank, the newest want on a tie. -/
def best : List (Source × Entry) → Option (Source × Entry)
  | [] => none
  | w :: rest =>
    match best rest with
    | some b => if b.1.rank < w.1.rank then some b else some w
    | none => some w

def State.next (s : State H) : Option (Source × Entry) := best (s.wanted.filter fun w => s.ready w.1 w.2)

/-- One fill starts: the best ready want sends its request. -/
def State.startOne (s : State H) : Option (Stepped H) :=
  s.next.map fun (src, e) =>
    { state := { s with nextToken := s.nextToken + 1,
                        running := { token := s.token, source := src, entry := e, stage := .request (s.failuresOf e) }
                          :: s.running },
      effects := #[.send s.token e (bounds e.direction e.count)] }

/-- Every ready want of a free key starts (each start makes its key busy or fills a preload slot, so at most one per
want). -/
def State.startAll (s : State H) : Nat → Stepped H
  | 0 => Stepped.none s
  | n + 1 =>
    match s.startOne with
    | some started => started.andThen fun s' => s'.startAll n
    | none => Stepped.none s

def State.start (s : State H) : Stepped H := s.startAll s.wanted.length

def State.drop (s : State H) (t : Token) : State H := { s with running := s.running.filter (·.token != t) }

/-- Whether `f` gives way to a want of `src` for `e`: a lower-ranked source's fill on its key, not yet committing, of
another entry (a fill of the very entry is the request the want would send: stopping it only sends it again). -/
def Fill.yieldsTo (f : Fill H) (src : Source) (e : Entry) : Bool :=
  f.entry.key == e.key && f.entry != e && decide (src.rank < f.source.rank) &&
    !(match f.stage with | .committing => true | _ => false)

/-- A want stops a lower-ranked fill running on its key unless it is committing (Review Focus 3: the preloader or a
thread context never holds a view's fill); the stopped fill's want stays and starts again once its key is free. -/
def State.preempt (s : State H) (src : Source) (e : Entry) : Stepped H :=
  match s.running.find? (·.yieldsTo src e) with
  | some f => { state := s.drop f.token, effects := #[.cancel f.token] }
  | none => Stepped.none s

/-- A new want. The thread opener's (a user's open, one want per open, withdrawn when its fill ends) also ends its own
entry's pause, as the old path's opener was never paused: a reopen at the same anchor within 20 s of a fill that closed
nothing does not wait the pause out (M5b's M-2). A raced commit backs off rather than pausing, so nothing asks again
through this. -/
def State.onWanted (s : State H) (src : Source) (e : Entry) : Stepped H :=
  if s.wanted.contains (src, e) then Stepped.none s
  else if src = .opener then
    (({ s with wanted := (src, e) :: s.wanted, paused := s.paused.filter (·.1 != e) } : State H).preempt src e).andThen
      State.start
  else (({ s with wanted := (src, e) :: s.wanted } : State H).preempt src e).andThen State.start

/-- A want withdrawn. A key nothing wants any more drops its backoffs, and its running request, read or confirmation
is cancelled (H-b; a running commit ends on its own); the slot goes to the next want. -/
def State.onUnwanted (s : State H) (src : Source) (e : Entry) : Stepped H :=
  let s := { s with wanted := s.wanted.filter (· != (src, e)) }
  if s.wanted.any (·.2.key == e.key) then Stepped.none s
  else
    let s := { s with waiting := s.waiting.filter (·.entry.key != e.key) }
    match s.running.find? (·.entry.key == e.key) with
    | some f =>
      match f.stage with
      | .committing => Stepped.none s
      | _ =>
        let cancelled : Stepped H := { state := s.drop f.token, effects := #[.cancel f.token] }
        cancelled.andThen State.start
    | none => Stepped.none s

/-- A fill ended (committed, or a definite error, or a request that cannot be built): its entry pauses 20 s, as
`ManagedMessageHistoryHoles` pauses a completed entry, and its key starts its next want. -/
def State.endFill (s : State H) (f : Fill H) : Stepped H :=
  let s := s.drop f.token
  let ended : Stepped H :=
    { state := { s with nextToken := s.nextToken + 1, paused := (f.entry, s.token) :: s.paused.filter (·.1 != f.entry),
                        waiting := s.waiting.filter (·.entry != f.entry) },
      effects := #[.startTimer s.token pauseMillis] }
  ended.andThen State.start

/-- A transient failure: the entry waits `retryDelay` and its key starts its next want meanwhile. -/
def State.backOff (s : State H) (f : Fill H) (failures : Nat) : Stepped H :=
  let s := s.drop f.token
  let backed : Stepped H :=
    { state := { s with nextToken := s.nextToken + 1,
                        waiting := { entry := f.entry, timer := some s.token, failures } ::
                          s.waiting.filter (·.entry != f.entry) },
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

def _root_.SyncCore.RequestError.isTransient : RequestError → Bool
  | .transient | .floodWait _ => true
  | .definite _ _ => false

def State.replace (s : State H) (f : Fill H) (stage : Stage H) : State H :=
  { s with running := s.running.map fun g => if g.token == f.token then { g with token := s.token, stage } else g,
           nextToken := s.nextToken + 1 }

/-- The page goes to its commit, through the stored candidates first when its kind confirms. -/
def State.afterPage (s : State H) (f : Fill H) (content : Option H) (closed : Nat × Nat) (ids : List Nat)
    (failures : Nat) : Stepped H :=
  if f.entry.shape.reconciles then
    { state := s.replace f (.reading content closed failures),
      effects := #[.readCandidates s.token f.entry closed ids content] }
  else
    { state := s.replace f .committing,
      effects := #[.commit s.token { entry := f.entry, content, closed, gone := [] }] }

def State.onAnswer (s : State H) (f : Fill H) (failures : Nat) : Answer H → Stepped H
  | .page content ids total offsetIdOffset inexact =>
    let b := bounds f.entry.direction f.entry.count
    s.afterPage f (some content) (closedBy f.entry b ids total offsetIdOffset inexact) ids failures
  | .notModified =>
    let b := bounds f.entry.direction f.entry.count
    s.afterPage f none (b.lo, b.hi) [] failures
  | .failed error => if error.isTransient then s.backOff f (failures + 1) else s.endFill f
  | .unavailable => s.endFill f

/-- The candidates plan the confirmation: none left out commits at once; else at most 200 nearest the edge are asked,
and the range closes just before the nearest left over. -/
def State.onCandidates (s : State H) (f : Fill H) (content : Option H) (closed : Nat × Nat) (failures : Nat)
    (ids : List Nat) : Stepped H :=
  if ids.isEmpty then
    { state := s.replace f .committing,
      effects := #[.commit s.token { entry := f.entry, content, closed, gone := [] }] }
  else
    let (batch, cut) := confirmPlan f.entry.direction closed ids confirmationLimit
    { state := s.replace f (.confirming content cut failures), effects := #[.confirm s.token f.entry batch content] }

def State.onConfirmed (s : State H) (f : Fill H) (content : Option H) (closed : Nat × Nat) (gone : List Nat) :
    Stepped H :=
  { state := s.replace f .committing, effects := #[.commit s.token { entry := f.entry, content, closed, gone }] }

def State.onTimerFired (s : State H) (t : Token) : Stepped H :=
  if s.paused.any (·.2 == t) then ({ s with paused := s.paused.filter (·.2 != t) } : State H).start
  else if s.waiting.any (·.timer == some t) then
    ({ s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } :
      State H).start
  else Stepped.none s

/-- A peer's history was cleared (`resetPeerHoles`, the old path's `ManagedMessageHistoryHolesContext.resetPeer`): the
pauses of its entries end at once, so the hole a clear leaves starts without waiting out the pause of an entry whose
fill ended (the final review's M-4). The dropped pauses' timers fire into nothing. -/
def State.onResetPeer (s : State H) (peer : Nat) : Stepped H :=
  ({ s with paused := s.paused.filter (·.1.key.peer != peer) } : State H).start

def State.fill? (s : State H) (t : Token) : Option (Fill H) := s.running.find? (·.token == t)

def State.step (s : State H) : Input H → Stepped H
  | .wanted src e => s.onWanted src e
  | .unwanted src e => s.onUnwanted src e
  | .answered t answer =>
    match s.fill? t with
    | some f =>
      match f.stage with
      | .request failures => s.onAnswer f failures answer
      | _ => Stepped.none s
    | none => Stepped.none s
  | .candidates t ids =>
    match s.fill? t with
    | some f =>
      match f.stage with
      | .reading content closed failures => s.onCandidates f content closed failures ids
      | _ => Stepped.none s
    | none => Stepped.none s
  | .confirmed t gone =>
    match s.fill? t with
    | some f =>
      match f.stage with
      | .confirming content closed _ => s.onConfirmed f content closed gone
      | _ => Stepped.none s
    | none => Stepped.none s
  | .confirmFailed t error =>
    match s.fill? t with
    | some f =>
      match f.stage with
      | .confirming _ _ failures => if error.isTransient then s.backOff f (failures + 1) else s.endFill f
      | _ => Stepped.none s
    | none => Stepped.none s
  | .committed t result =>
    match s.fill? t with
    | some f =>
      match f.stage with
      | .committing =>
        match result with
        | .raced => s.backOff f (s.failuresOf f.entry + 1)
        | _ => s.endFill f
      | _ => Stepped.none s
    | none => Stepped.none s
  | .timerFired t => s.onTimerFired t
  | .resetPeer peer => s.onResetPeer peer

end SyncCore.History
