import SyncCore.One.Step

open SyncCore SyncCore.One

private def clock : Clock := { wall := 0, up := 0, connected := 0 }

private def config (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 2000, channelLimit := 100 }

private def hole (peer : Nat) : ChatList.Hole :=
  { folder := 0, index := { timestamp := 2000, messageId := 0, peer } }

private def parseInput : List String → Option (Input Nat)
  | ["run"] => some .run
  | ["launch"] => some (.host .launched)
  | ["enableRefresh"] => some (.host .refreshEnabled)
  | ["stored", "no"] => some (.host (.storedStateRead false none))
  | ["stored", "yes"] => some (.host (.storedStateRead true none))
  | ["stored", "empty"] => some (.host (.storedStateRead true (some #[])))
  | ["stored", "hole", peer] => do
    let peer ← peer.toNat?
    return .host (.storedStateRead true (some #[hole peer]))
  | ["read", peer, mark, tag] => do
    let peer ← peer.toNat?
    let mark ← mark.toNat?
    let tag ← tag.toNat?
    return .post (.readState (.changed { peer, thread := none } mark)) tag
  | ["answer", token, content, tag] => do
    let token ← token.toNat?
    let content ← content.toNat?
    let tag ← tag.toNat?
    return .post (.readState (.answered ⟨token⟩ (.pushed content))) tag
  | ["committed", token, tag] => do
    let token ← token.toNat?
    let tag ← tag.toNat?
    return .post (.readState (.committed ⟨token⟩ .applied)) tag
  | ["drop", peer, tag] => do
    let peer ← peer.toNat?
    let tag ← tag.toNat?
    return .post (.readState (.dropped { peer, thread := none })) tag
  | ["chat", peer, tag] => do
    let peer ← peer.toNat?
    let tag ← tag.toNat?
    return .post (.chatList (.wanted (hole peer))) tag
  | ["channel", id, tag] => do
    let id ← id.toNat?
    let tag ← tag.toNat?
    return .post (.channels (.pushed (.updates ⟨id⟩ none true #[]) 60)) tag
  | _ => none

private def renderHead : Option (Head Nat) → String
  | none => "-"
  | some (.posted tag) => s!"posted:{tag}"
  | some .launched => "launched"
  | some (.made .priority) => "made:priority"
  | some _ => "internal"

private def renderQueue (state : State Nat) : String :=
  let glue := state.glue
  let started := if glue.started then "1" else "0"
  s!"queue:{started}:{glue.pending.length}:{glue.beforeStart.length}:{glue.paced.length}:{renderHead state.head}"

private def renderEffect : Effect Nat → String
  | .more => "more"
  | .readStoredStateForStart => "readStored"
  | .refreshLaunched held => if held then "refresh:held" else "refresh:open"
  | .machine (.readState (.send token key (.push mark))) => s!"push:{token.n}:{key.peer}:{mark}"
  | .machine (.readState (.commit token (.pushed key mark content))) => s!"commit:{token.n}:{key.peer}:{mark}:{content}"
  | .machine (.readState (.cancel token)) => s!"cancel:{token.n}"
  | _ => "other"

private def probeStep (state : State Nat) (command : String) : State Nat × String :=
  match command with
  | "queue" => (state, renderQueue state)
  | "extension" => (initial (config .notificationExtension), "extension")
  | _ =>
    match parseInput (command.splitOn ":") with
    | none => (state, s!"invalid:{command}")
    | some input =>
      let stepped := state.step clock input
      let effects := stepped.effects
      (stepped.state, if effects.isEmpty then "-" else String.intercalate "+" (effects.toList.map renderEffect))

private def observe (arg : String) : String :=
  let start : State Nat := initial (config .mainApp)
  let (_, observations) := (arg.splitOn ",").foldl (fun acc command =>
    let (next, observation) := probeStep acc.1 command
    (next, acc.2.push observation)) (start, (#[] : Array String))
  String.intercalate "|" observations.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
