import Model.LaunchGate
import Model.Run

/-! The launch gate (launch sync time, Part 3): a session told to await a lead sends nothing but the lead and the bind
until the lead's first answer; the bind goes before it, an expired salt is asked for alone; resends after a deviation;
the four ways the gate opens. Seeded random runs check the packet rules (`Packet.ok`) and the entries' (`entriesOk`)
after every step, and that every opening is one `opensBy` allows. A failing `#guard` fails the build of
`ModelLeanTests`. -/

open Model.LaunchGate

namespace Model.Tests.LaunchGateTests

def run (events : List Event) : State := events.foldl State.step State.initial

def from_ (s : State) (events : List Event) : State := events.foldl State.step s

def lastIds (s : State) : Option (List Nat) := s.packets.getLast?.map fun p => p.queries.map (·.id)

def lastPacket (s : State) : Option Packet := s.packets.getLast?

-- The three requests queued before the lead wait for its answer; the lead goes alone.
#guard lastIds (run [.hostSend false, .hostSend false, .hostSend false, .hostSend true, .connect, .flush false]) == some [3]

-- An unbound key: the bind alone, then the lead alone.
def unbound : State := run [.keyChange, .hostSend true, .connect, .flush false]
#guard lastIds unbound == some [0]
#guard lastIds (from_ unbound [.bindAnswered, .flush false]) == some [1]

-- Every salt expired: salts are asked for alone, then the lead goes alone.
def noSalt : State := run [.hostSend false, .hostSend true, .saltsExpire, .connect, .flush true]
#guard (lastPacket noSalt).map (fun p => p.queries.isEmpty && p.futureSalts) == some true
#guard lastIds (from_ noSalt [.saltsArrive, .flush false]) == some [1]

-- No salts are asked for beside the lead while one is valid.
#guard (lastPacket (run [.hostSend true, .connect, .flush true])).map (·.futureSalts) == some false

-- The lead's answer opens the gate; the others go in their order.
def answered : State := run [.hostSend false, .hostSend true, .hostSend false, .connect, .flush false, .answer 1 true]
#guard answered.gate == .opened .answered
#guard lastIds (from_ answered [.flush false]) == some [0, 2]

-- An error the engine resolves by sending the lead again keeps the gate closed; the resend is a deviation.
def resent : State := run [.hostSend true, .hostSend false, .connect, .flush false, .answer 0 false, .flush false]
#guard resent.gate.isClosed
#guard (lastPacket resent).map (fun p => p.queries.map (·.id) == [0] && p.resentLead && p.deviated) == some true

-- An expired temporary key: closed, the bind goes alone first.
def expired : State := run [.hostSend true, .hostSend false, .connect, .flush false, .expiredKey 0, .flush false]
#guard expired.gate.isClosed
#guard lastIds expired == some [2]

-- A bad salt and a time notice resend the lead alone, as deviations.
#guard (lastPacket (run [.hostSend true, .hostSend false, .connect, .flush false, .badSalt 0, .flush false])).map
  (fun p => p.queries.map (·.id) == [0] && p.resentLead && p.deviated) == some true
#guard (lastPacket (run [.hostSend true, .hostSend false, .connect, .flush false, .badTime 0, .flush false])).map
  (fun p => p.queries.map (·.id) == [0] && p.resentLead && p.deviated) == some true

-- A first launch's four leads: the gate opens after the last answer.
def batch : State := run [.hostSend true, .hostSend true, .hostSend true, .hostSend true, .hostSend false, .connect,
  .flush false, .answer 0 true, .answer 1 true, .answer 2 true]
#guard batch.gate.isClosed
#guard (batch.step (.answer 3 true)).gate == .opened .answered

-- Cancelling the lead opens the gate.
#guard (run [.hostSend false, .hostSend true, .cancel 1]).gate == .opened .cancelled

-- The timeout counts only once the lead went out.
#guard (run [.hostSend true, .leadTimeout]).gate.isClosed
#guard (run [.hostSend true, .connect, .flush false, .leadTimeout]).gate == .opened .timeout

-- The wait for a lead ends only when none is marked.
#guard (run [.hostSend true, .leadWait]).gate.isClosed
#guard (run [.hostSend false, .leadWait]).gate == .opened .noLead

-- A lead marked offline (the second account): nothing goes, the wait does not open the gate, and at the connection the
-- lead goes alone.
def offline : State := run [.hostSend false, .hostSend true, .leadWait, .flush false]
#guard offline.packets.isEmpty && offline.gate.isClosed
#guard lastIds (from_ offline [.connect, .flush false]) == some [1]

/-! Seeded runs: random events (ids among the entries and one past them), every step checked. -/

def eventOf (s : State) (kind id : Nat) (flag : Bool) : Event :=
  match kind with
  | 0 | 1 => .hostSend flag
  | 2 => .cancel id
  | 3 => .connect
  | 4 => .disconnect
  | 5 | 6 | 7 => .flush flag
  | 8 | 9 => .answer id flag
  | 10 => .expiredKey id
  | 11 => .badSalt id
  | 12 => .badTime id
  | 13 => if flag then .saltsExpire else .saltsArrive
  | 14 => .keyChange
  | 15 => .bindAnswered
  | 16 => .leadTimeout
  | _ => if s.entries.length > 3 then .leadWait else .flush flag

/-- One run of `steps` events from `seed`: false at the first step that breaks a rule. -/
def seededOk (seed steps : Nat) : Bool := Id.run do
  let mut rng : Model.Rng := { state := seed.toUInt64 * 0x2545F4914F6CDD1D + 1 }
  let mut s := State.initial
  for _ in [0:steps] do
    let kind := rng.below 18
    let id := kind.rng.below (s.entries.length + 1)
    let flag := id.rng.below 2
    rng := flag.rng
    let e := eventOf s kind.value id.value (flag.value == 1)
    let s' := s.step e
    if !s'.invB then
      return false
    if s.gate.isClosed && !s'.gate.isClosed && !s.opensBy e then
      return false
    s := s'
  return true

#guard (List.range 300).all fun seed => seededOk (seed + 1) 80

end Model.Tests.LaunchGateTests
