import SyncCore.Refs.Step

open SyncCore SyncCore.Refs

private def parseKind : String → Option Kind
  | "r" => some .reply
  | "m" => some .message
  | "s" => some .story
  | "t" => some .topic
  | "e" => some .emoji
  | _ => none

private def parseKey (kindText peerText : String) : Option Key := do
  let kind ← parseKind kindText
  let peer ← peerText.toNat?
  return { peer, kind }

private def parseVisibility : String → Option Bool
  | "v" => some true
  | "b" => some false
  | _ => none

private def parseInput : List String → Option (Input Nat)
  | ["w", kind, peer, gen, visibility] => do
    let key ← parseKey kind peer
    let gen ← gen.toNat?
    let visible ← parseVisibility visibility
    return .wanted key gen visible
  | ["d", kind, peer] => do
    let key ← parseKey kind peer
    return .dropped key
  | ["a", token, content] => do
    let n ← token.toNat?
    let content ← content.toNat?
    return .answered ⟨n⟩ (.resolved content)
  | ["f", token] => do
    let n ← token.toNat?
    return .answered ⟨n⟩ (.failed .transient)
  | ["flood", token, seconds] => do
    let n ← token.toNat?
    let seconds ← seconds.toNat?
    return .answered ⟨n⟩ (.failed (.floodWait seconds))
  | ["x", token, code, description] => do
    let n ← token.toNat?
    let code ← code.toNat?
    return .answered ⟨n⟩ (.failed (.definite code description))
  | ["fire", token] => do
    let n ← token.toNat?
    return .timerFired ⟨n⟩
  | ["k", token] => do
    let n ← token.toNat?
    return .committed ⟨n⟩ .applied
  | ["old", token] => do
    let n ← token.toNat?
    return .committed ⟨n⟩ .tooOld
  | _ => none

private def parseStep : List String → Option (Bool × Input Nat)
  | "h" :: parts => do
    let input ← parseInput parts
    return (true, input)
  | parts => do
    let input ← parseInput parts
    return (false, input)

private def kindTag : Kind → String
  | .reply => "r"
  | .message => "m"
  | .story => "s"
  | .topic => "t"
  | .emoji => "e"

private def showKey (key : Key) : String := s!"{kindTag key.kind}{key.peer}"

private def showError : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood:{seconds}"
  | .definite code description => s!"{code}:{description}"

private def showEffect : Effect Nat → String
  | .send token key request => s!"send{token.n}:{showKey key}/{request.gen}"
  | .commit token (.resolved key gen content) => s!"commit{token.n}:{showKey key}/{gen}={content}"
  | .commit token (.rejected key gen error) => s!"reject{token.n}:{showKey key}/{gen}={showError error}"
  | .startTimer token ms => s!"timer{token.n}:{ms}"
  | .cancel token => s!"cancel{token.n}"

private def showWant (want : Want) : String :=
  let visibility := if want.visible then "v" else "b"
  s!"{showKey want.key}/{want.gen}{visibility}"

private def showOperation (operation : Op) : String :=
  let stage := match operation.stage with
    | .request => "r"
    | .committing => "c"
  s!"{operation.token.n}:{showWant operation.want}:{stage}{operation.failures}"

private def showWaiting (waiting : Waiting) : String :=
  let timer := (waiting.timer.map (fun token => toString token.n)).getD "-"
  s!"{showKey waiting.key}:{timer}:{waiting.failures}"

private def observe (arg : String) : String := Id.run do
  let (finalStepOnly, commands) := match arg.splitOn "|" with
    | "last" :: rest => (true, rest)
    | commands => (false, commands)
  let mut state : State := initial
  let mut trace : List String := []
  for command in commands do
    match parseStep (command.splitOn ":") with
    | none => return "invalid"
    | some (held, input) =>
      let result := state.stepHeld held input
      state := result.state
      let effects := result.effects.toList.map showEffect
      trace := (if effects.isEmpty then "-" else String.intercalate "+" effects) :: trace
  let steps := String.intercalate "|" (if finalStepOnly then trace.take 1 else trace.reverse)
  let wanted := String.intercalate "," (state.wanted.map showWant)
  let running := String.intercalate "," (state.running.map showOperation)
  let waiting := String.intercalate "," (state.waiting.map showWaiting)
  return s!"{steps} W[{wanted}] R[{running}] T[{waiting}] N{state.nextToken}"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
