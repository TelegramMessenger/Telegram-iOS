import SyncCore.Counters.Step

open SyncCore SyncCore.Counters

private def number (s : String) : Nat := s.toNat?.getD 0

private def kindOf : String → Kind
  | "r" => .reaction
  | "p" => .pollVote
  | _ => .mention

private def keyOf (s : String) : Key :=
  match s.splitOn "/" with
  | [peer, thread, kind] => { peer := number peer, thread := some (number thread), kind := kindOf kind }
  | [peer, kind] => { peer := number peer, thread := none, kind := kindOf kind }
  | _ => { peer := number s, thread := none, kind := .mention }

private def keysOf (s : String) : List Key :=
  if s == "-" then [] else (s.splitOn ",").map keyOf

private def keyText (k : Key) : String :=
  let suffix := match k.kind with
    | .mention => "m"
    | .reaction => "r"
    | .pollVote => "p"
  match k.thread with
  | none => s!"{k.peer}{suffix}"
  | some thread => s!"{k.peer}/{thread}{suffix}"

private def keyListText (keys : List Key) : String :=
  String.intercalate "," (keys.map keyText)

private def requestText : Request → String
  | .confirm keys => "confirm:" ++ keyListText keys
  | .fill k lo hi => s!"fill:{keyText k}:{lo}:{hi}"
  | .readAll k v => s!"readAll:{keyText k}:{v}"

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood:{seconds}"
  | .definite code description => s!"{code}:{description}"

private def planText : Plan Nat → String
  | .confirmed keys content => s!"confirmed:{keyListText keys}:{content}"
  | .filled k lo hi content => s!"filled:{keyText k}:{lo}:{hi}:{content}"
  | .read k v content => s!"read:{keyText k}:{v}:{content}"
  | .rejected request error => s!"rejected:{requestText request}:{errorText error}"

private def effectText : Effect Nat → String
  | .send t request => s!"send{t.n}:{requestText request}"
  | .commit t plan => s!"commit{t.n}:{planText plan}"
  | .startTimer t millis => s!"timer{t.n}:{millis}"
  | .cancel t => s!"cancel{t.n}"

private def eventOf (command : String) : Option (Input Nat) :=
  match command.splitOn ":" with
  | ["v", keys] => some (.visible (keysOf keys))
  | ["stats", k, confirmed] => some (.stats (keyOf k) (confirmed == "1"))
  | ["jump", k, lo, hi] => some (.jump (keyOf k) (number lo) (number hi))
  | ["read", k, version] => some (.readAll (keyOf k) (number version))
  | ["ans", t, content] => some (.answered ⟨number t⟩ (.answered (number content)))
  | ["fail", t] => some (.answered ⟨number t⟩ (.failed .transient))
  | ["reject", t, code, reason] => some (.answered ⟨number t⟩ (.failed (.definite (number code) reason)))
  | ["done", t] => some (.committed ⟨number t⟩ (.done [] []))
  | ["again", t, keys] => some (.committed ⟨number t⟩ (.done (keysOf keys) []))
  | ["more", t] => some (.committed ⟨number t⟩ .more)
  | ["fire", t] => some (.timerFired ⟨number t⟩)
  | _ => none

private def runFlow (commands : List String) : String := Id.run do
  let mut state := initial
  let mut trace : List String := []
  for command in commands do
    match eventOf command with
    | none => return "invalid:" ++ command
    | some event =>
      let result := state.step event
      state := result.state
      let effects := result.effects.toList.map effectText
      trace := (if effects.isEmpty then "-" else String.intercalate "+" effects) :: trace
  return String.intercalate "|" trace.reverse

private def batchEffectText : Effect Nat → String
  | .send t (.confirm keys) =>
    let first := (keys.head?.map (·.peer)).getD 0
    let last := (keys.reverse.head?.map (·.peer)).getD 0
    s!"send{t.n}:{keys.length}:{first}-{last}"
  | effect => effectText effect

private def runBatch (count : Nat) : String :=
  let keys : List Key := (List.range count).flatMap fun n =>
    [{ peer := n + 1, thread := none, kind := .mention },
     { peer := n + 1, thread := none, kind := .reaction }]
  let state : State := { initial with visible := keys, wanted := keys.map .confirm }
  let result : Stepped Nat := state.start
  let effects := result.effects.toList.map batchEffectText
  String.intercalate "|" (effects ++ [s!"queued:{result.state.wanted.length}"])

private def observeCounters (argument : String) : String :=
  match argument.splitOn " " with
  | ["batch", count] => runBatch (number count)
  | "flow" :: commands => runFlow commands
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observeCounters arg)
