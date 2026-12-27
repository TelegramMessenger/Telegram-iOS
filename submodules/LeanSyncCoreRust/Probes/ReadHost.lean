import SyncCore.Refs.Host
import SyncCore.ReadState.Host

open SyncCore

private def number (text : String) : Nat := text.toNat?.getD 0

private def token (text : String) : Token := ⟨number text⟩

private def refKey (peer : String) : Refs.Key := { peer := number peer, kind := .reply }

private def readKey (peer thread : String) : ReadState.Key := { peer := number peer, thread := thread.toNat? }

private def parseRef : List String → Option (Bool × Refs.Input Handle)
  | ["w", held, peer, gen, visible] => some (held == "held", .wanted (refKey peer) (number gen) (visible == "visible"))
  | ["d", peer] => some (false, .dropped (refKey peer))
  | ["x", t, code] => some (false, .answered (token t) (.failed (.definite (number code) "FIXTURE")))
  | ["f", t] => some (false, .answered (token t) (.failed .transient))
  | ["t", t] => some (false, .timerFired (token t))
  | ["k", t] => some (false, .committed (token t) .applied)
  | ["o", t] => some (false, .committed (token t) .tooOld)
  | _ => none

private def parseRead : List String → Option (ReadState.Input Handle)
  | ["p", peer, thread, mark] => some (.changed (readKey peer thread) (number mark))
  | ["v", peer, thread, mark] => some (.validate (readKey peer thread) (number mark))
  | ["d", peer, thread] => some (.dropped (readKey peer thread))
  | ["x", t, code] => some (.answered (token t) (.failed (.definite (number code) "FIXTURE")))
  | ["f", t] => some (.answered (token t) (.failed .transient))
  | ["t", t] => some (.timerFired (token t))
  | ["k", t] => some (.committed (token t) .applied)
  | ["s", t] => some (.committed (token t) .superseded)
  | _ => none

private def showError : RequestError → String
  | .definite code description => s!"{code}:{description}"
  | .transient => "transient"
  | .floodWait seconds => s!"flood:{seconds}"

private def showRef : Refs.Effect Handle → String
  | .send t key request => s!"send{t.n}:{key.peer}/{request.gen}"
  | .commit t (.rejected key gen error) => s!"reject{t.n}:{key.peer}/{gen}:{showError error}"
  | .commit t (.resolved key gen _) => s!"resolve{t.n}:{key.peer}/{gen}"
  | .startTimer t ms => s!"timer{t.n}:{ms}"
  | .cancel t => s!"cancel{t.n}"

private def showReadKey (key : ReadState.Key) : String :=
  let thread := (key.thread.map toString).getD "_"
  s!"{key.peer}/{thread}"

private def showRead : ReadState.Effect Handle → String
  | .send t key (.push mark) => s!"push{t.n}:{showReadKey key}:{mark}"
  | .send t key .validate => s!"check{t.n}:{showReadKey key}"
  | .commit t (.rejected key mark error) => s!"reject{t.n}:{showReadKey key}:{mark}:{showError error}"
  | .commit t (.pushed key mark _) => s!"pushed{t.n}:{showReadKey key}:{mark}"
  | .commit t (.validated key mark _) => s!"validated{t.n}:{showReadKey key}:{mark}"
  | .startTimer t ms => s!"timer{t.n}:{ms}"
  | .cancel t => s!"cancel{t.n}"

private def printStep (effects : List String) : String :=
  if effects.isEmpty then "-" else String.intercalate "+" effects

private def printResult (steps : List String) (next wanted running waiting : Nat) : String :=
  let trace := String.intercalate "|" steps.reverse
  s!"[{trace}] next={next} wanted={wanted} running={running} waiting={waiting}"

private def observeRefs (commands : List String) : String := Id.run do
  let mut state := Refs.Host.refsInitial
  let mut trace := []
  for command in commands do
    match parseRef (command.splitOn ":") with
    | none => return "invalid"
    | some (held, input) =>
      let (next, effects) := Refs.Host.refsStep state held input
      state := next
      trace := printStep (effects.toList.map showRef) :: trace
  return printResult trace state.nextToken state.wanted.length state.running.length state.waiting.length

private def observeRead (commands : List String) : String := Id.run do
  let mut state := ReadState.Host.readStateInitial
  let mut trace := []
  for command in commands do
    match parseRead (command.splitOn ":") with
    | none => return "invalid"
    | some input =>
      let (next, effects) := ReadState.Host.readStateStep state input
      state := next
      trace := printStep (effects.toList.map showRead) :: trace
  return printResult trace state.nextToken state.wanted.length state.running.length state.waiting.length

private def observe (arg : String) : String :=
  match arg.splitOn "|" with
  | "refs" :: commands => observeRefs commands
  | "read" :: commands => observeRead commands
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
