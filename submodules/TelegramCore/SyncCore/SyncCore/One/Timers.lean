import SyncCore.One.Launch

/-!
The one machine's timers (phase B, Task 8, spec R1): every machine's `startTimer` is the step's own, kept with the
clock it counts (`ClockKind`). The priority machine's cap and a refresh lease count connected time; every other timer
uptime, a refresh period or retry also with its wall-clock deadline (`wallAt`), by which the foreground re-arms it. A
step takes the clocks (`takeClock`), fires what is due by (`due`, `seq`) as its machine's `timerFired`, into the inbox
behind what its input posts (`Step.lean`), and tells the host the earliest deadline on each clock when it changed
(`Effect.wake`).
-/

namespace SyncCore.One

/-- The time on `kind`'s clock. -/
def State.now (s : State H) : ClockKind → Nat
  | .up => s.clock.up
  | .connected => s.clock.connected

/-- The step's clocks: uptime and connected time only forward, the wall clock as given (it may be set back). -/
def State.takeClock (s : State H) (c : Clock) : State H :=
  { s with clock := { wall := c.wall, up := max s.clock.up c.up, connected := max s.clock.connected c.connected } }

def State.withTimers (s : State H) (timers : List Timer) : State H := { s with glue := { s.glue with timers } }

/-- `domain`'s timer `token` kept, due at `due` on `kind`'s clock. -/
def State.addTimer (s : State H) (domain : Domain) (token : Token) (kind : ClockKind) (due : Nat)
    (wallAt : Option Nat) : State H :=
  { s with glue := { s.glue with timers := s.glue.timers ++ [{ domain, token, kind, due, wallAt, seq := s.glue.timerSeq }],
                                 timerSeq := s.glue.timerSeq + 1 } }

/-- `domain`'s machine's input for its timer `t`. -/
def timerInput (domain : Domain) (t : Token) : Sync.Input H :=
  match domain with
  | .account => .account (.timerFired t)
  | .channels => .channels (.timerFired t)
  | .chatList => .chatList (.timerFired t)
  | .history => .history (.timerFired t)
  | .topicList => .topicList (.timerFired t)
  | .readState => .readState (.timerFired t)
  | .outbox => .outbox (.timerFired t)
  | .priority => .priority (.timerFired t)
  | .refs => .refs (.timerFired t)
  | .counters => .counters (.timerFired t)
  | .refresh => .refresh (.timerFired t)

/-- The timer an input fires, if it is a `timerFired`. -/
def timerToken : Sync.Input H → Option Token
  | .account (.timerFired t) | .channels (.timerFired t) | .chatList (.timerFired t) | .history (.timerFired t)
  | .topicList (.timerFired t) | .readState (.timerFired t) | .outbox (.timerFired t) | .priority (.timerFired t)
  | .refs (.timerFired t) | .counters (.timerFired t) | .refresh (.timerFired t) => some t
  | _ => none

/-- A machine effect that starts a timer: its domain, token and length. -/
def MachineEffect.timer? : MachineEffect H → Option (Domain × Token × Nat)
  | .account (.startTimer t ms) => some (.account, t, ms)
  | .channels (.startTimer t ms) => some (.channels, t, ms)
  | .chatList (.startTimer t ms) => some (.chatList, t, ms)
  | .history (.startTimer t ms) => some (.history, t, ms)
  | .topicList (.startTimer t ms) => some (.topicList, t, ms)
  | .readState (.startTimer t ms) => some (.readState, t, ms)
  | .outbox (.startTimer t ms) => some (.outbox, t, ms)
  | .priority (.startTimer t ms) => some (.priority, t, ms)
  | .refs (.startTimer t ms) => some (.refs, t, ms)
  | .counters (.startTimer t ms) => some (.counters, t, ms)
  | .refresh (.startTimer t ms) => some (.refresh, t, ms)
  | _ => none

/-- One timer start kept: the cap counts connected time and marks the hold's start; a refresh timer is scaled
(`refreshScalePerMille`), a lease (the token of a send among `sends`, the step's) counts connected time, a period or a
retry uptime with its wall-clock deadline; any other uptime. One an outbox `added` (`ran`) started is its slot's
pre-send delay. -/
def State.absorbOne (s : State H) (ran : Option (Sync.Input H)) (sends : List Token) (domain : Domain) (t : Token)
    (ms : Nat) : State H :=
  match domain with
  | .priority =>
    let s := s.addTimer domain t .connected (s.clock.connected + ms) none
    { s with glue := { s.glue with holdStart := s.clock.connected } }
  | .refresh =>
    let ms := ms * s.config.refreshScalePerMille / 1000
    if sends.contains t then s.addTimer domain t .connected (s.clock.connected + ms) none
    else s.addTimer domain t .up (s.clock.up + ms) (some (s.clock.wall + ms))
  | .outbox =>
    let s := s.addTimer domain t .up (s.clock.up + ms) none
    match ran with
    | some (.outbox (.added e _)) =>
      { s with glue := { s.glue with delayOf := s.glue.delayOf.filter (·.1 != e.slot) ++ [(e.slot, t)] } }
    | _ => s
  | _ => s.addTimer domain t .up (s.clock.up + ms) none

/-- The refresh requests a step's effects send. -/
def refreshSends (effects : Array (Effect H)) : List Token :=
  effects.toList.filterMap fun
    | .machine (.refresh (.send t _ _)) => some t
    | _ => none

/-- A step's effects with every timer start kept instead (`absorbOne`); `ran`, the input the step ran. The account
machine's starts are still reported, in their place among its effects: the host performs nothing for them, and its
recorder, which replays the account machine's inputs into a fresh core, records them (the final review's I1). -/
def State.absorb (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) : Stepped H :=
  let sends := refreshSends effects
  effects.foldl (fun acc e =>
    match e with
    | .machine m =>
      match m.timer? with
      | some (d, t, ms) =>
        { state := acc.state.absorbOne ran sends d t ms,
          effects := if d == .account then acc.effects.push e else acc.effects }
      | none => { state := acc.state, effects := acc.effects.push e }
    | e => { state := acc.state, effects := acc.effects.push e }) { state := s, effects := #[] }

/-- `a` fires before `b`: earlier, or as early and started first. -/
def Timer.before (a b : Timer) : Bool := a.due < b.due || (a.due == b.due && a.seq ≤ b.seq)

/-- The timers due now, in the order they fire. -/
def State.dueTimers (s : State H) : List Timer :=
  (s.glue.timers.filter fun t => t.due ≤ s.now t.kind).mergeSort Timer.before

/-- Timer `t` taken out, and out of its slot's pre-send delay. -/
def State.dropTimer (s : State H) (t : Timer) : State H :=
  { s with glue := { s.glue with
      timers := s.glue.timers.filter (· != t),
      delayOf := if t.domain == .outbox then s.glue.delayOf.filter (·.2 != t.token) else s.glue.delayOf } }

/-- The earliest deadline among `timers` on `kind`'s clock. -/
def earliest (timers : List Timer) (kind : ClockKind) : Option Nat :=
  timers.foldl (fun acc t => if t.kind == kind then some (match acc with | some a => min a t.due | none => t.due)
    else acc) none

/-- The earliest deadlines, uptime and connected time (the resume's end among the latter). -/
def State.wakeAt (s : State H) : Option Nat × Option Nat :=
  let connected := match earliest s.glue.timers .connected, s.glue.resumeUntil with
    | some a, some b => some (min a b)
    | some a, none => some a
    | none, b => b
  (earliest s.glue.timers .up, connected)

/-- The step's effects, the wake last when the earliest deadlines changed. -/
def Stepped.withWake (st : Stepped H) : Stepped H :=
  let w := st.state.wakeAt
  if w == st.state.glue.lastWake then st
  else { state := { st.state with glue := { st.state.glue with lastWake := w } }, effects := st.effects.push (.wake w.1 w.2) }

/-- The domains whose timers the settle check waits for. -/
def settleDomains : List Domain := [.channels, .chatList, .topicList, .readState, .refs, .counters]

def State.settleTimers (s : State H) : Nat := (s.glue.timers.filter (settleDomains.contains ·.domain)).length

end SyncCore.One
