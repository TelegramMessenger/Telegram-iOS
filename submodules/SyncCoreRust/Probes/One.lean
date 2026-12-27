import SyncCore.One.Step

open SyncCore SyncCore.One

private def config (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 2000, channelLimit := 100 }

private def hole (peer : Nat) : ChatList.Hole :=
  { folder := 0, index := { timestamp := 2000, messageId := 0, peer } }

private def position (channel pts : Nat) : Position Nat :=
  { channel := ⟨channel⟩, stored := some { pts := 10, invalidated := none }, reachable := true,
    pts := some pts, source := 60 }

private def preloadEntry (peer : Nat) : History.Entry :=
  { key := { peer, thread := none, space := 0 }, direction := .range 10 20, count := 60 }

private def draftSlot (peer : Nat) : Outbox.Slot := { tag := .drafts, key := .thread peer none }

private def channelsOf (ids : List String) : Option (List ChannelId) :=
  ids.mapM (fun id => id.toNat?.map ChannelId.mk)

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
  | ["pageCommit", tag, first, firstPts, second, secondPts] => do
    let tag ← tag.toNat?
    let first ← first.toNat?
    let firstPts ← firstPts.toNat?
    let second ← second.toNat?
    let secondPts ← secondPts.toNat?
    return .host (.pageCommitted (.chatList (.committed ⟨99⟩ .applied)) tag
      [position first firstPts, position second secondPts])
  | "owed" :: ids => (channelsOf ids).map (fun channels => .host (.owedResets channels))
  | "named" :: source :: ids =>
    (channelsOf ids).map (fun channels => .host (.namedResets channels [] (source == "account")))
  | ["page", id] => do
    let id ← id.toNat?
    return .host (.firstPage [{ channel := some ⟨id⟩, rank := [20] }] false)
  | ["pageEnd", generation] => generation.toNat?.map (fun n => .host (.firstPageChainEnd n))
  | ["preload", peer, tag] => do
    let peer ← peer.toNat?
    let tag ← tag.toNat?
    return .post (.history (.wanted .preload (preloadEntry peer))) tag
  | ["withdraw", peer, tag] => do
    let peer ← peer.toNat?
    let tag ← tag.toNat?
    return .post (.history (.unwanted .preload (preloadEntry peer))) tag
  | ["validate", peer, tag] => do
    let peer ← peer.toNat?
    let tag ← tag.toNat?
    return .post (.readState (.validate { peer, thread := none } 10)) tag
  | ["ref", peer, tag] => do
    let peer ← peer.toNat?
    let tag ← tag.toNat?
    return .post (.refs (.wanted { peer, kind := .reply } 1 false)) tag
  | ["pull", peer, index, tag] => do
    let peer ← peer.toNat?
    let index ← index.toNat?
    let tag ← tag.toNat?
    let slot : Outbox.Slot := { tag := .consumeContents, key := .peer peer }
    return .post (.outbox (.added { slot, first := index, last := index } true)) tag
  | ["draft", peer, index, tag] => do
    let peer ← peer.toNat?
    let index ← index.toNat?
    let tag ← tag.toNat?
    return .post (.outbox (.added { slot := draftSlot peer, first := index, last := index } false)) tag
  | "flush" :: peers => do
    let peers ← peers.mapM String.toNat?
    return .host (.outboxFlush (peers.map draftSlot))
  | _ => none

private def renderHead : Option (Head Nat) → String
  | none => "-"
  | some (.posted tag) => s!"posted:{tag}"
  | some .launched => "launched"
  | some (.made .priority) => "made:priority"
  | some (.made .channels) => "made:channels"
  | some (.fired .outbox token) => s!"fired:outbox:{token.n}"
  | some (.fired .priority token) => s!"fired:priority:{token.n}"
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
  | .machine (.channels (.readState token channel)) => s!"channelRead:{token.n}:{channel.id}"
  | .machine (.priority (.hold _)) => "hold"
  | .machine (.priority (.release _ capped)) => if capped then "release:capped" else "release:ready"
  | .machine (.priority (.status .chatListCurrent)) => "chatListCurrent"
  | .machine (.account (.readPollInputs token)) => s!"poll:{token.n}"
  | .machine (.outbox (.send token entry)) => s!"outbox:{token.n}:{entry.first}:{entry.last}"
  | .chainStarted => "chainStarted"
  | .readFirstPage _ => "firstPage"
  | .reoffer (.history _ entry) => s!"historyAgain:{entry.key.peer}"
  | .reoffer (.readState key) => s!"readAgain:{key.peer}"
  | .reoffer (.refs key) => s!"refAgain:{key.peer}"
  | .reoffer (.outbox entry pull) => s!"outboxAgain:{entry.first}:{pull}"
  | .released capped => if capped then "released:capped" else "released:ready"
  | .wake up conn =>
    s!"wake:{(up.map toString).getD "-"}:{(conn.map toString).getD "-"}"
  | _ => "other"

private def effectsAt (state : State Nat) (clockNow : Clock) (input : Input Nat) : State Nat × String :=
  let stepped := state.step clockNow input
  let effects := stepped.effects
  (stepped.state, if effects.isEmpty then "-" else String.intercalate "+" (effects.toList.map renderEffect))

private def renderKept (state : State Nat) : String :=
  let kept := state.glue.kept
  s!"kept:{kept.history.length}:{kept.readStates.length}:{kept.refs.length}:{kept.outbox.length}:{kept.channelEffects.length}"

private def renderPage (state : State Nat) : String :=
  let page := state.glue.page
  let ids := String.intercalate "." (page.channels.map (fun id => toString id.id))
  s!"page:{page.generation}:{ids}"

private def probeStep (state : State Nat) (command : String) : State Nat × String :=
  match command.splitOn ":" with
  | ["queue"] => (state, renderQueue state)
  | ["kept"] => (state, renderKept state)
  | ["pageState"] => (state, renderPage state)
  | ["extension"] => (initial (config .notificationExtension), "extension")
  | ["advance", up, connected] =>
    match up.toNat?, connected.toNat? with
    | some up, some connected => effectsAt state { wall := up, up, connected } (.host .wake)
    | _, _ => (state, s!"invalid:{command}")
  | fields =>
    match parseInput fields with
    | none => (state, s!"invalid:{command}")
    | some input => effectsAt state state.clock input

private def observe (arg : String) : String :=
  let start : State Nat := initial (config .mainApp)
  let (_, observations) := (arg.splitOn ",").foldl (fun acc command =>
    let (next, observation) := probeStep acc.1 command
    (next, acc.2.push observation)) (start, (#[] : Array String))
  String.intercalate "|" observations.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
