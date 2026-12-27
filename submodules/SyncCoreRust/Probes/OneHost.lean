import SyncCore.One.Host

open SyncCore SyncCore.One SyncCore.One.Host

private def clock : Clock := { wall := 0, up := 0, connected := 0 }

private def config (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 2000, channelLimit := 100 }

private def bit (value : Bool) : String := if value then "1" else "0"

private def phaseName : Priority.Status → String
  | .catchingUp => "catchingUp"
  | .chatListCurrent => "chatListCurrent"
  | .idle => "idle"

private def describeProbe (state : State Handle) : String :=
  let p := oneProbe state
  let channels := String.intercalate "." (p.pageChannels.toList.map (fun id => toString id.id))
  s!"probe:{bit p.held}:{phaseName p.phase}:{bit p.pendingEmpty}:{p.keptChannelEffects}:{p.settleTimers}:{bit p.started}:{channels}"

private def describeHead : Option (Head Handle) → String
  | none => "head:-"
  | some .launched => "head:launch"
  | some (.made .priority) => "head:priority"
  | some (.made .channels) => "head:channels"
  | some (.fired .channels token) => s!"head:channelTimer:{token.n}"
  | some _ => "head:other"

private def parseInput : List String → Option (Input Handle)
  | ["run"] => some .run
  | ["wake"] => some (.host .wake)
  | ["launch"] => some (.host .launched)
  | ["stored", "yes"] => some (.host (.storedStateRead true none))
  | ["stored", "no"] => some (.host (.storedStateRead false none))
  | ["named", channel] => do
    let id ← channel.toNat?
    return .host (.namedResets [⟨id⟩] [] true)
  | ["owed", channel] => do
    let id ← channel.toNat?
    return .host (.owedResets [⟨id⟩])
  | ["page", first, firstRank, last, lastRank] => do
    let first ← first.toNat?
    let firstRank ← firstRank.toNat?
    let last ← last.toNat?
    let lastRank ← lastRank.toNat?
    return .host (.firstPage [{ channel := some ⟨first⟩, rank := [firstRank] },
      { channel := some ⟨last⟩, rank := [lastRank] }] false)
  | _ => none

private def renderEffect : Effect Handle → String
  | .more => "more"
  | .machine (.channels (.readState token channel)) => s!"read:{token.n}:{channel.id}"
  | .machine (.priority (.hold _)) => "hold"
  | .machine (.account (.readPollInputs token)) => s!"poll:{token.n}"
  | .chainStarted => "chain"
  | .readFirstPage _ => "firstPage"
  | .wake _ _ => "wake"
  | _ => "other"

private def stepProbe (state : State Handle) (command : String) : State Handle × String :=
  match command.splitOn ":" with
  | ["probe"] => (state, describeProbe state)
  | ["head"] => (state, describeHead (oneHead state))
  | ["context"] => (state, s!"context:{bit (oneChannelContextPending state)}")
  | ["resetRead", token, channel] =>
    match token.toNat?, channel.toNat? with
    | some t, some c => (state, s!"resetRead:{bit (oneResetRead state ⟨t⟩ ⟨c⟩)}")
    | _, _ => (state, "invalid")
  | ["extension"] => (oneInitial (config .notificationExtension), "extension")
  | ["timers"] =>
    (state.addTimer .channels ⟨7⟩ .up 30 none |>.addTimer .refresh ⟨9⟩ .up 50 none, "timers")
  | ["advance", millis] =>
    match millis.toNat? with
    | none => (state, "invalid")
    | some up =>
      let (next, effects) := oneStep state { clock with up, wall := up } (.host .wake)
      (next, String.intercalate "+" (effects.toList.map renderEffect))
  | fields =>
    match parseInput fields with
    | none => (state, "invalid")
    | some input =>
      let (next, effects) := oneStep state clock input
      (next, if effects.isEmpty then "-" else String.intercalate "+" (effects.toList.map renderEffect))

private def observe (arg : String) : String :=
  let (_, observations) := (arg.splitOn ",").foldl (fun acc command =>
    let (next, observation) := stepProbe acc.1 command
    (next, acc.2.push observation)) (oneInitial (config .mainApp), (#[] : Array String))
  String.intercalate "|" observations.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
