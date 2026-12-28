import Model.LaunchGate

open Model.LaunchGate

def event (s : State) (word : String) : Event := Id.run do
  let parts := word.splitOn ":"
  let id := ((parts[1]?.getD "0").toNat!.mod (s.entries.length + 1))
  let flag := parts[2]? == some "1"
  return match parts.head!.toNat! with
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
  | _ => if s.entries.length > 3 || parts.length == 1 then .leadWait else .flush flag

def bit (b : Bool) : String := if b then "1" else "0"

def view (s : State) : String :=
  let gate := match s.gate with
    | .closed m => if m then "marked" else "closed"
    | .opened .answered => "answered"
    | .opened .cancelled => "cancelled"
    | .opened .timeout => "timeout"
    | .opened .noLead => "noLead"
  let entries := String.intercalate "," (s.entries.map fun e =>
    bit e.q.lead ++ bit e.q.bind ++ (match e.phase with | .queued => "q" | .ended => "e" | .sent => "s") ++
    bit e.deviated ++ toString e.sends)
  let packet := match s.packets.getLast? with
    | none => "-"
    | some p => String.join [bit p.futureSalts, bit p.gateClosed, bit p.saltValid, bit p.bound,
        bit p.leadQueued, bit p.carriesLead, bit p.resentLead, bit p.deviated] ++ ":" ++
        String.intercalate "," (p.queries.map fun q => toString q.id)
  String.intercalate "/" [gate, bit s.leadSent, entries, toString s.packets.length, packet]

def main (args : List String) : IO Unit := do
  for arg in args do
    let mut s := State.initial
    let mut rows := #[]
    for word in arg.splitOn " " do
      s := s.step (event s word)
      rows := rows.push (view s)
    IO.println (String.intercalate ";" rows.toList)
