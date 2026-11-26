import SyncCore.Refresh.Boundary
import SyncCore.Account.Step

/-!
The refresh machine's step (launch sync time, Part 4). Each entry is due or not, in flight under a token or not, has a
failure count and at most one timer. The hold is the machine's own state (`held`, fed at every priority hold and
release), so a held machine starts nothing, whatever the input: only `start` sends, and it sends nothing while held or
before the launch. A due mark on an entry in flight stays, so a trigger during a fetch fetches again after the answer.
-/

namespace SyncCore.Refresh

/-- Background requests in flight at once within their lease. -/
def cap : Nat := 4

/-- How long a request counts toward `cap` (launch sync time, Part 4e): past it, still in flight (the network layer
retries a 500 or waits out a flood wait by itself, so a request can stay open for as long as the server misbehaves), it
frees its slot. It is not cancelled or sent again; its entry still has at most one request. -/
def leaseMillis : Nat := 30000

structure EntryState where
  entry : Entry
  due : Bool := false
  inFlight : Option Token := none
  failures : Nat := 0
  timer : Option Token := none
  /-- In flight past its lease: it no longer counts toward `cap`. -/
  expired : Bool := false
  deriving DecidableEq, Repr, Inhabited

structure State where
  entries : List EntryState
  held : Bool := true
  launched : Bool := false
  nextToken : Nat := 0
  deriving DecidableEq, Repr, Inhabited

structure Stepped where
  state : State
  effects : Array Effect
  deriving DecidableEq, Repr, Inhabited

/-- Before the launch: every entry idle, held until the launch says otherwise. -/
def initial : State := { entries := Entry.all.map fun entry => { entry } }

def Stepped.none (s : State) : Stepped := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped) (next : State → Stepped) : Stepped :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

/-- Requests in flight. -/
def State.inFlight (s : State) : Nat := (s.entries.filter (·.inFlight.isSome)).length

/-- Requests in flight within their lease: what `cap` counts. -/
def State.active (s : State) : Nat := (s.entries.filter fun e => e.inFlight.isSome && !e.expired).length

def State.update (s : State) (entry : Entry) (f : EntryState → EntryState) : State :=
  { s with entries := s.entries.map fun e => if e.entry == entry then f e else e }

/-- The entry whose request runs under `t`. -/
def State.running? (s : State) (t : Token) : Option Entry := (s.entries.find? (·.inFlight == some t)).map (·.entry)

/-- The entry whose timer is `t`. -/
def State.timed? (s : State) (t : Token) : Option Entry := (s.entries.find? (·.timer == some t)).map (·.entry)

/-- The entry whose request runs under `t` within its lease: the lease's timer (under the request's own token) fired. -/
def State.expiring? (s : State) (t : Token) : Option Entry :=
  (s.entries.find? fun e => e.inFlight == some t && !e.expired).map (·.entry)

def State.failuresOf (s : State) (entry : Entry) : Nat := ((s.entries.find? (·.entry == entry)).map (·.failures)).getD 0

def State.startTimer (s : State) (entry : Entry) (millis : Nat) : Stepped :=
  let token : Token := ⟨s.nextToken⟩
  { state := { s.update entry (fun e => { e with timer := some token }) with nextToken := s.nextToken + 1 },
    effects := #[.startTimer token millis] }

/-- Sends `entry` if it is due, not in flight, and a slot is free, and starts its lease under the request's token. -/
def State.startOne (s : State) (entry : Entry) : Stepped :=
  match s.entries.find? (·.entry == entry) with
  | some e =>
    if e.due && e.inFlight.isNone && s.active < cap then
      let token : Token := ⟨s.nextToken⟩
      { state := { s.update entry (fun e => { e with due := false, inFlight := some token })
                   with nextToken := s.nextToken + 1 },
        effects := #[.send token entry entry.rule.sendsHash, .startTimer token leaseMillis] }
    else
      Stepped.none s
  | none => Stepped.none s

/-- Sends the due entries in `Entry.all` order while fewer than `cap` are in flight within their lease; nothing while
held or before the launch. -/
def State.start (s : State) : Stepped :=
  if s.held || !s.launched then
    Stepped.none s
  else
    Entry.all.foldl (fun acc entry => acc.andThen (·.startOne entry)) (Stepped.none s)

def State.step (s : State) : Input → Stepped
  | .launched held =>
    State.start { s with launched := true, held, entries := s.entries.map fun e => { e with due := true } }
  | .due entry => (s.update entry fun e => { e with due := true }).start
  | .sessionReset =>
    State.start { s with entries := s.entries.map fun e => if e.entry.rule.pushSignalled then { e with due := true } else e }
  | .held on => State.start { s with held := on }
  | .answered t next =>
    match s.running? t with
    | none => Stepped.none s
    | some entry =>
      let s' := s.update entry fun e => { e with inFlight := none, failures := 0, expired := false }
      let timed := match next <|> entry.rule.period with
        | some millis => s'.startTimer entry millis
        | none => Stepped.none s'
      timed.andThen State.start
  | .failed t =>
    match s.running? t with
    | none => Stepped.none s
    | some entry =>
      let failures := s.failuresOf entry + 1
      let s' := s.update entry fun e => { e with inFlight := none, failures, expired := false }
      (s'.startTimer entry (Account.retryDelay failures)).andThen State.start
  | .timerFired t =>
    match s.timed? t with
    | some entry => (s.update entry fun e => { e with timer := none, due := true }).start
    | none =>
      -- A lease: its request, still running, frees its slot; one already answered (the host cancels no timer), or
      -- expired, changes nothing.
      match s.expiring? t with
      | some entry => (s.update entry fun e => { e with expired := true }).start
      | none => Stepped.none s

end SyncCore.Refresh
