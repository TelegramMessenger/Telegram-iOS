import SyncCore.One.Step

open SyncCore SyncCore.One

private def num (s : String) : Nat := s.toNat?.getD 0

private def opt (n : Option Nat) : String := (n.map toString).getD "-"

private def csv (xs : List Nat) : String :=
  if xs.isEmpty then "-" else String.intercalate "," (xs.map toString)

private def draft : Outbox.Slot := ⟨.drafts, .thread 33 none⟩

private def start (s : State Nat) (name : String) (token ms : Nat) : State Nat :=
  let t : Token := ⟨token⟩
  match name with
  | "cap" => s.absorbOne none [] .priority t ms
  | "lease" => s.absorbOne none [t] .refresh t ms
  | "period" => s.absorbOne none [] .refresh t ms
  | "history" => s.absorbOne none [] .history t ms
  | "delay" => s.absorbOne (some (.outbox (.added ⟨draft, 6, 6⟩ false))) [] .outbox t ms
  | "retry" => s.absorbOne none [] .outbox t ms
  | "read" => s.absorbOne none [] .readState t ms
  | "channel" => s.absorbOne none [] .channels t ms
  | _ => panic! "invalid timer"

private def showTimer (t : Timer) : String :=
  let kind := if t.kind == .up then "u" else "c"
  s!"{t.token.n}:{kind}{t.due}:{opt t.wallAt}"

private def observe (scale : Nat) (commands : List String) : String := Id.run do
  let cfg : Config := { kind := .mainApp, gapWaitMillis := 2000, channelLimit := 100, refreshScalePerMille := scale }
  let base : State Nat := initial cfg
  let mut s := (base.step base.clock (.host (.storedStateRead true none))).state
  let mut output : Array String := #[]
  for command in commands do
    match command.splitOn ":" with
    | ["at", wall, up, connected] => s := s.takeClock ⟨num wall, num up, num connected⟩
    | ["resume", limit] => s := { s with glue := { s.glue with resumeUntil := limit.toNat? } }
    | ["cancel", seq] =>
      if let some t := s.glue.timers.find? (fun t => t.seq == num seq) then
        s := s.dropTimer t
    | [name, token, ms] => s := start s name (num token) (num ms)
    | ["fire"] => s := s.fire.state
    | ["flush"] => s := (s.flush [draft]).state
    | ["foreground"] => s := s.rearmByWall.state
    | ["clock"] => output := output.push s!"{s.clock.wall}:{s.now .up}:{s.now .connected}"
    | ["timers"] =>
      let items := s.glue.timers.map showTimer
      output := output.push (if items.isEmpty then "-" else String.intercalate "," items)
    | ["due"] => output := output.push (csv (s.dueTimers.map fun t => t.token.n))
    | ["fired"] =>
      let tokens := s.glue.pending.filterMap fun p => (timerToken p.input).map (·.n)
      output := output.push (csv tokens)
    | ["delays"] => output := output.push (csv (s.glue.delayOf.map fun pair => pair.2.n))
    | ["meta"] => output := output.push s!"{s.glue.holdStart}:{s.glue.timerSeq}:{s.settleTimers}"
    | ["wake"] =>
      let step := s.unchanged.withWake
      s := step.state
      let w := s.glue.lastWake
      output := output.push s!"{step.effects.size}:{opt w.1}:{opt w.2}"
    | _ => return "invalid"
  return String.intercalate "|" output.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    match arg.splitOn " " with
    | scale :: commands => IO.println (observe (num scale) commands)
    | [] => IO.println "invalid"
