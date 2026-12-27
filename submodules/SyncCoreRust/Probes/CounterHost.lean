import SyncCore.Counters.Host

open SyncCore SyncCore.Counters SyncCore.Counters.Host

private def number (s : String) : Nat := s.toNat?.getD 0

private def key (s : String) : Key :=
  match s.splitOn "." with
  | [peer, thread] => { peer := number peer, thread := some (number thread), kind := .mention }
  | _ => { peer := number s, thread := none, kind := .mention }

private def keyText (k : Key) : String :=
  match k.thread with
  | none => toString k.peer
  | some thread => s!"{k.peer}.{thread}"

private def keysText (keys : List Key) : String :=
  if keys.isEmpty then "-" else String.intercalate "," (keys.map keyText)

private def requestText : Request → String
  | .confirm keys => s!"confirm:{keysText keys}"
  | .fill k lo hi => s!"fill:{keyText k}:{lo}:{hi}"
  | .readAll k version => s!"read:{keyText k}:{version}"

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood:{seconds}"
  | .definite code description => s!"{code}:{description}"

private def planText : Plan Handle → String
  | .rejected request error => s!"rejected:{requestText request}:{errorText error}"
  | .confirmed keys _ => s!"confirmed:{keysText keys}"
  | .filled k lo hi _ => s!"filled:{keyText k}:{lo}:{hi}"
  | .read k version _ => s!"read:{keyText k}:{version}"

private def effectText : Effect Handle → String
  | .send token request => s!"send{token.n}:{requestText request}"
  | .commit token plan => s!"commit{token.n}:{planText plan}"
  | .startTimer token millis => s!"timer{token.n}:{millis}"
  | .cancel token => s!"cancel{token.n}"

private def inputOf (command : String) : Option (Input Handle) :=
  match command.splitOn ":" with
  | ["v", keys] => some (.visible (if keys == "-" then [] else (keys.splitOn ",").map key))
  | ["jump", k, lo, hi] => some (.jump (key k) (number lo) (number hi))
  | ["read", k, version] => some (.readAll (key k) (number version))
  | ["stats", k, confirmed] => some (.stats (key k) (confirmed == "1"))
  | ["fire", token] => some (.timerFired ⟨number token⟩)
  | ["fail", token] => some (.answered ⟨number token⟩ (.failed .transient))
  | ["reject", token, code, reason] => some (.answered ⟨number token⟩ (.failed (.definite (number code) reason)))
  | ["done", token] => some (.committed ⟨number token⟩ (.done [] []))
  | ["more", token] => some (.committed ⟨number token⟩ .more)
  | _ => none

private def observe (argument : String) : String := Id.run do
  let mut state := countersInitial
  let mut trace : List String := []
  for command in argument.splitOn " " do
    if command != "-" then
      match inputOf command with
      | none => return "invalid:" ++ command
      | some input =>
        let (updated, effects) := countersStep state input
        state := updated
        let current := effects.toList.map effectText
        trace := (if current.isEmpty then "-" else String.intercalate "+" current) :: trace
  let effects := String.intercalate "|" trace.reverse
  return s!"{effects}#next:{state.nextToken},running:{state.running.length},queued:{state.wanted.length},ended:{keysText state.ended}"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
