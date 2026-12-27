import SyncCore.Counters.Step

open SyncCore SyncCore.Counters

private def parseKey (s : String) : Option Key := do
  let tag :: fields := s.splitOn "." | none
  let kind : Kind ← match tag with
    | "m" => some .mention
    | "r" => some .reaction
    | "p" => some .pollVote
    | _ => none
  match fields with
  | [p] => return ⟨← p.toNat?, none, kind⟩
  | [p, t] => return ⟨← p.toNat?, some (← t.toNat?), kind⟩
  | _ => none

private def parseKeys (s : String) : Option (List Key) :=
  if s == "-" then some [] else (s.splitOn ",").mapM parseKey

private def parseInput (parts : List String) : Option (Input String) := do
  match parts with
  | ["show", ks] => return .visible (← parseKeys ks)
  | ["yes", k] => return .stats (← parseKey k) true
  | ["no", k] => return .stats (← parseKey k) false
  | ["fill", k, a, b] => return .jump (← parseKey k) (← a.toNat?) (← b.toNat?)
  | ["read", k, v] => return .readAll (← parseKey k) (← v.toNat?)
  | ["ok", t, h] => return .answered ⟨← t.toNat?⟩ (.answered h)
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["wait", t, n] => return .answered ⟨← t.toNat?⟩ (.failed (.floodWait (← n.toNat?)))
  | ["deny", t, n, why] => return .answered ⟨← t.toNat?⟩ (.failed (.definite (← n.toNat?) why))
  | ["done", t, a, e] => return .committed ⟨← t.toNat?⟩ (.done (← parseKeys a) (← parseKeys e))
  | ["more", t] => return .committed ⟨← t.toNat?⟩ .more
  | ["fire", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def keyText (k : Key) : String :=
  let tag := match k.kind with
    | .mention => "m"
    | .reaction => "r"
    | .pollVote => "p"
  s!"{tag}.{k.peer}" ++ ((k.thread.map fun t => s!".{t}").getD "")

private def keysText (ks : List Key) := String.intercalate "," (ks.map keyText)

private def requestText : Request → String
  | .confirm ks => s!"C[{keysText ks}]"
  | .fill k a b => s!"F[{keyText k},{a},{b}]"
  | .readAll k v => s!"R[{keyText k},{v}]"

private def planText : Plan String → String
  | .confirmed ks h => s!"confirmed[{keysText ks}]={h}"
  | .filled k a b h => s!"filled[{keyText k},{a},{b}]={h}"
  | .read k v h => s!"read[{keyText k},{v}]={h}"
  | .rejected r e => s!"reject/{requestText r}/{reprStr e}"

private def effectText : Effect String → String
  | .send t r => s!"{t.n}/{requestText r}"
  | .commit t p => s!"{t.n}/{planText p}"
  | .startTimer t n => s!"{t.n}/timer/{n}"
  | .cancel t => s!"{t.n}/cancel"

private def wantText : Want → String
  | .confirm k => keyText k
  | .fill k a b => requestText (.fill k a b)
  | .readAll k v => requestText (.readAll k v)

private def slotText : Slot → String
  | .confirm k => keyText k
  | .fill k => "F:" ++ keyText k
  | .readAll k => "R:" ++ keyText k

private def waitText (w : Waiting) : String :=
  let timer := (w.timer.map (fun t => toString t.n)).getD "-"
  s!"{slotText w.slot}={timer}/{w.failures}"

private def timers (xs : List (Key × Token)) :=
  String.intercalate "," (xs.map fun (k,t) => s!"{keyText k}={t.n}")

private def observe (script : String) : Option String := do
  let mut s := initial
  let mut rows := #[]
  for command in script.splitOn ";" do
    match command.splitOn "/" with
    | ["batch", k] => rows := rows.push (keysText (s.batch (← parseKey k)))
    | ["want", k] =>
      s := s.wantConfirm (← parseKey k)
      rows := rows.push (String.intercalate "," (s.wanted.map wantText))
    | ["shown", ks] =>
      s := s.shown (← parseKeys ks)
      rows := rows.push (keysText s.visible)
    | ["queue"] => rows := rows.push (String.intercalate "," (s.wanted.map wantText))
    | ["waiting"] => rows := rows.push (String.intercalate "," (s.waiting.map waitText))
    | ["keys"] => rows := rows.push s!"{keysText s.arriving}|{keysText s.asked}|{keysText s.ended}|{keysText s.unsettled}"
    | ["timers"] =>
      let levels := String.intercalate "," (s.reAsk.map fun (k,n) => s!"{keyText k}={n}")
      rows := rows.push s!"{levels}|{timers s.reAskTimers}|{timers s.settleTimers}"
    | parts =>
      let next := s.step (← parseInput parts)
      rows := rows.push (String.intercalate "+" (next.effects.toList.map effectText))
      s := next.state
  return String.intercalate ";" rows.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some row := observe arg | throw (IO.userError arg)
    IO.println row
