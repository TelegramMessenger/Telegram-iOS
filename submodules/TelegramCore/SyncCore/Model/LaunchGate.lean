/-!
The launch gate (launch sync time, Part 3): a session's send admission as the Rust session core has it
(`mtproto-core`'s `Session`: `is_gated`, `flush_packet`, the bind gate it generalises), with every event that may send a
query again. A session created to await a lead holds every query but the bind and the marked leads until the lead's
round ends: its answer as the host sees it, or its cancel; the RPC layer's immediate resends (an expired temporary key,
`CONNECTION_NOT_INITED`, `MSG_WAIT_*`) and the session's own (a bad salt, a time notice, a key change, a lost
connection) keep it closed. It also opens `LEAD_TIMEOUT` after a lead went out, or `LEAD_WAIT` after the await with no
lead marked; time is abstract here: `leadTimeout` and `leadWait` are events the environment may deliver once their
condition holds.

Queries get their id from the model (the number of entries before them), so ids are fresh. Each packet records what the
theorems read at its send: the gate, the salt, the key, whether a lead was queued, whether it carries a lead and whether
each lead it sends again had a deviation since its previous send (the ghost `Entry.deviated`). The Rust session is
checked against the same Booleans on every packet (`rpc/launch_gate_tests.rs`). Never linked into the app.
-/

namespace Model.LaunchGate

/-- What opened the gate. -/
inductive Opened where
  | answered
  | cancelled
  | timeout
  | noLead
  deriving DecidableEq, Repr

inductive Gate where
  /-- `marked`: a lead has been marked. -/
  | closed (marked : Bool)
  | opened (why : Opened)
  deriving DecidableEq, Repr

def Gate.isClosed : Gate → Bool
  | .closed _ => true
  | .opened _ => false

structure Query where
  id : Nat
  lead : Bool
  /-- `auth.bindTempAuthKey` for the session's temporary key. -/
  bind : Bool
  deriving DecidableEq, Repr

inductive Phase where
  | queued
  | sent
  | ended
  deriving DecidableEq, Repr

structure Entry where
  q : Query
  phase : Phase
  /-- Transmissions so far. -/
  sends : Nat
  /-- Ghost: a deviation (an event that sends it again) since its last send. -/
  deviated : Bool
  deriving DecidableEq, Repr

structure Packet where
  queries : List Query
  futureSalts : Bool
  gateClosed : Bool
  saltValid : Bool
  bound : Bool
  /-- A lead was queued when it went out. -/
  leadQueued : Bool
  carriesLead : Bool
  /-- It carries a lead that went out before. -/
  resentLead : Bool
  /-- Every lead it sends again had a deviation since its previous send. -/
  deviated : Bool
  deriving DecidableEq, Repr

structure State where
  entries : List Entry
  gate : Gate
  /-- The key is bound (not waiting for `auth.bindTempAuthKey`). -/
  bound : Bool
  connected : Bool
  saltValid : Bool
  /-- A lead has gone out: the timeout may fire. -/
  leadSent : Bool
  packets : List Packet
  deriving Repr

inductive Event where
  /-- The host queues a query; `lead`: marked as the launch lead. -/
  | hostSend (lead : Bool)
  | cancel (id : Nat)
  | connect
  | disconnect
  /-- The session makes its next packet; `futureSalts`: whether it would ask for salts. -/
  | flush (futureSalts : Bool)
  /-- An answer to a sent query: `ends` as the host sees it, or (false) the engine sends it again at once. -/
  | answer (id : Nat) (ends : Bool)
  /-- `401 AUTH_KEY_PERM_EMPTY`: the key needs a new bind; the query goes again after it. -/
  | expiredKey (id : Nat)
  | badSalt (id : Nat)
  | badTime (id : Nat)
  | saltsExpire
  | saltsArrive
  /-- A new key: unbound until its bind is answered; every sent query goes again. -/
  | keyChange
  | bindAnswered
  | leadTimeout
  | leadWait
  deriving DecidableEq, Repr

/-- A session that awaits a lead, its key bound, a salt valid, not connected. -/
def State.initial : State :=
  { entries := [], gate := .closed false, bound := true, connected := false, saltValid := true, leadSent := false,
    packets := [] }

def State.marked (s : State) : Bool :=
  match s.gate with
  | .closed m => m
  | .opened _ => false

/-- The negation of the Rust `is_gated`: an unbound key admits only the bind, a closed gate only the bind and leads. -/
def State.admits (s : State) (q : Query) : Bool :=
  (q.bind || s.bound) && (q.bind || q.lead || !s.gate.isClosed)

def State.isLead (s : State) (i : Nat) : Bool :=
  s.entries.any fun e => e.q.id == i && e.q.lead

def State.isSent (s : State) (i : Nat) : Bool :=
  s.entries.any fun e => e.q.id == i && e.phase == .sent

def State.isOpen (s : State) (i : Nat) : Bool :=
  s.entries.any fun e => e.q.id == i && e.phase != .ended

def State.leadsEnded (s : State) : Bool :=
  s.entries.all fun e => !e.q.lead || e.phase == .ended

def Entry.fresh (id : Nat) (lead bind : Bool) : Entry :=
  { q := Query.mk id lead bind, phase := .queued, sends := 0, deviated := false }

def State.append (s : State) (lead bind : Bool) : State :=
  { s with entries := s.entries ++ [Entry.fresh s.entries.length lead bind] }

def Entry.requeue (e : Entry) : Entry :=
  if e.phase == .sent then { e with phase := .queued, deviated := true } else e

def Entry.finish (e : Entry) : Entry := { e with phase := .ended }

def State.mapAt (s : State) (i : Nat) (f : Entry → Entry) : State :=
  { s with entries := s.entries.map fun e => if e.q.id == i then f e else e }

def State.requeueAll (s : State) : State := { s with entries := s.entries.map Entry.requeue }

/-- Ends query `i`'s round; the gate opens with `why` when it was a lead and the last open one. -/
def State.endRound (s : State) (i : Nat) (why : Opened) : State :=
  if s.gate.isClosed && s.isLead i && (s.mapAt i Entry.finish).leadsEnded then
    { s.mapAt i Entry.finish with gate := .opened why }
  else
    s.mapAt i Entry.finish

/-- The binds first, then the leads, then the rest, each in queue order (the Rust session moves the bind and the
leads to the front of `pending`). -/
def order (l : List Entry) : List Entry :=
  l.filter (fun e => e.q.bind) ++ l.filter (fun e => !e.q.bind && e.q.lead) ++
    l.filter (fun e => !e.q.bind && !e.q.lead)

def State.queued (s : State) : List Entry := s.entries.filter fun e => e.phase == .queued

/-- What a packet carries: nothing without a valid salt, else every admitted queued query in `order`. -/
def State.picked (s : State) : List Entry :=
  if s.saltValid then order (s.queued.filter fun e => s.admits e.q) else []

def State.packetOf (s : State) (fs : Bool) : Packet :=
  { queries := s.picked.map (·.q)
    futureSalts := fs && (!s.saltValid || !s.gate.isClosed)
    gateClosed := s.gate.isClosed
    saltValid := s.saltValid
    bound := s.bound
    leadQueued := s.queued.any (·.q.lead)
    carriesLead := s.picked.any (·.q.lead)
    resentLead := s.picked.any fun e => e.q.lead && e.sends > 0
    deviated := s.picked.all fun e => !(e.q.lead && e.sends > 0) || e.deviated }

def Entry.send (e : Entry) : Entry := { e with phase := .sent, sends := e.sends + 1, deviated := false }

def State.markSent (s : State) (ids : List Nat) : State :=
  { s with entries := s.entries.map fun e => if ids.contains e.q.id then e.send else e }

def State.flush (s : State) (fs : Bool) : State :=
  if !s.connected || (s.picked.isEmpty && !(s.packetOf fs).futureSalts) then
    s
  else
    { s.markSent (s.picked.map (·.q.id)) with
      leadSent := s.leadSent || (s.packetOf fs).carriesLead
      packets := s.packets ++ [s.packetOf fs] }

def State.step (s : State) : Event → State
  | .hostSend lead =>
    if lead && s.gate.isClosed then { s.append true false with gate := .closed true } else s.append lead false
  | .cancel i => if s.isOpen i then s.endRound i .cancelled else s
  | .connect => { s with connected := true }
  | .disconnect => { s.requeueAll with connected := false }
  | .flush fs => s.flush fs
  | .answer i ends =>
    if !s.isSent i then s
    else if ends then s.endRound i .answered
    else s.mapAt i Entry.requeue
  | .expiredKey i =>
    if s.isSent i then { (s.mapAt i Entry.requeue).append false true with bound := false } else s
  | .badSalt i => s.mapAt i Entry.requeue
  | .badTime i => s.mapAt i Entry.requeue
  | .saltsExpire => { s with saltValid := false }
  | .saltsArrive => { s with saltValid := true }
  | .keyChange => { s.requeueAll.append false true with bound := false }
  | .bindAnswered =>
    if s.entries.any (fun e => e.q.bind && e.phase == .sent) then
      { s with bound := true, entries := s.entries.map fun e => if e.q.bind then e.finish else e }
    else
      s
  | .leadTimeout => if s.gate.isClosed && s.leadSent then { s with gate := .opened .timeout } else s
  | .leadWait => if s.gate.isClosed && !s.marked then { s with gate := .opened .noLead } else s

inductive Reachable : State → Prop where
  | initial : Reachable State.initial
  | step : Reachable s → Reachable (s.step e)

/-! The theorems' statements as Booleans: the seeded runs check them after every step. -/

/-- `lg_no_interference`, `lg_lead_first`, `lg_one_round_trip` of one packet. -/
def Packet.ok (p : Packet) : Bool :=
  (!p.gateClosed || ((p.queries.all fun q => q.lead || q.bind) && (!p.futureSalts || !p.saltValid))) &&
    (!(p.gateClosed && p.bound && p.saltValid && p.leadQueued) || p.carriesLead) &&
    (!p.resentLead || p.deviated)

/-- A lead queued again after a send had a deviation since that send. -/
def State.entriesOk (s : State) : Bool :=
  s.entries.all fun e => !(e.phase == .queued && e.q.lead && e.sends > 0) || e.deviated

def State.invB (s : State) : Bool := s.packets.all Packet.ok && s.entriesOk

/-- What may open a closed gate: the last open lead's answer or cancel, the timeout once a lead went out, the wait with
no lead marked. -/
def State.opensBy (s : State) : Event → Bool
  | .answer i true => s.isLead i && (s.mapAt i Entry.finish).leadsEnded
  | .cancel i => s.isLead i && (s.mapAt i Entry.finish).leadsEnded
  | .leadTimeout => s.leadSent
  | .leadWait => !s.marked
  | _ => false

end Model.LaunchGate
