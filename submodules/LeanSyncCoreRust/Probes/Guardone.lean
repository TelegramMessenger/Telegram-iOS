import SyncCore.One.Step
import SyncCore.Priority.Hold

open SyncCore SyncCore.One

private def list (s sep : String) : List String :=
  if s == "-" then [] else s.splitOn sep

private def optNat (s : String) : Option (Option Nat) :=
  if s == "-" then some none else some <$> s.toNat?

private def bit : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def ids (s : String) : Option (List ChannelId) :=
  (list s ",").mapM fun id => ChannelId.mk <$> id.toNat?

private def key (peer : Nat) : ReadState.Key := ⟨peer, none⟩
private def refsKey (peer : Nat) : Refs.Key := ⟨peer, .reply⟩
private def historyEntry (peer lo hi count : Nat) : History.Entry :=
  {key := ⟨peer, none, 0⟩, direction := .range lo hi, count}
private def hole (peer folder date messageId : Nat) : ChatList.Hole :=
  {folder, index := {timestamp := date, messageId, peer}}
private def place (id pts stored source : Nat) : Position Nat :=
  {channel := ⟨id⟩, stored := some ⟨stored, none⟩, reachable := true, pts := some pts, source}

private def source : String → Option History.Source
  | "view" => some .view
  | "opener" => some .opener
  | "thread" => some .thread
  | "sparse" => some .sparse
  | "preload" => some .preload
  | "validation" => some .validation
  | _ => none

private def tag : String → Option Outbox.Tag
  | "contents" => some .consumeContents
  | "drafts" => some .drafts
  | "stickers" => some .installedStickers
  | "stories" => some .peerStories
  | "gifs" => some .savedGifs
  | "pinned" => some .pinnedChats
  | "filters" => some .chatListFilters
  | _ => none

private def slot (kind address : String) : Option Outbox.Slot := do
  let kind ← tag kind
  match address.splitOn "." with
  | ["g"] => return ⟨kind, .global⟩
  | ["p", peer] => return ⟨kind, .peer (← peer.toNat?)⟩
  | ["t", peer] => return ⟨kind, .thread (← peer.toNat?) none⟩
  | ["f", folder] => return ⟨kind, .folder (← folder.toNat?)⟩
  | _ => none

private def position (s : String) : Option (Position Nat) := do
  match s.splitOn "." with
  | [id, pts, stored, payload] => return place (← id.toNat?) (← pts.toNat?) (← stored.toNat?) (← payload.toNat?)
  | _ => none

private def pageEntry (s : String) : Option PageEntry := do
  match s.splitOn "." with
  | peer :: rank =>
    let peer ← optNat peer
    return ⟨peer.map ChannelId.mk, ← rank.mapM String.toNat?⟩
  | _ => none

private def channelTop (s : String) : Option ChannelTop := do
  match s.splitOn "." with
  | peer :: stored :: rank =>
    return ⟨⟨← peer.toNat?⟩, ← rank.mapM String.toNat?, ← bit stored⟩
  | _ => none

private def syncInput (s : List String) : Option (Sync.Input Nat) := do
  match s with
  | ["launch"] => return .account .launched
  | ["poll", t, pts, qts, date, seq] =>
    return .account (.pollInputs ⟨← t.toNat?⟩ ⟨some ⟨← pts.toNat?, ← qts.toNat?, ← date.toNat?, ← seq.toNat?⟩, none⟩)
  | ["fail", t] => return .account (.answered ⟨← t.toNat?⟩ (.failed .transient))
  | ["channel", c, e, payload] =>
    let e ← e.toNat?
    return .channels (.pushed (.updates ⟨← c.toNat?⟩ none true #[⟨some ⟨e, 1⟩, .other, e⟩]) (← payload.toNat?))
  | ["pos", pos] => return observe (← position pos)
  | ["reset", cs, context] => return .channels (.resetAsked (← ids cs) (← bit context))
  | ["chat", peer, folder, date, mid] =>
    return .chatList (.wanted (hole (← peer.toNat?) (← folder.toNat?) (← date.toNat?) (← mid.toNat?)))
  | ["pageCommit", token] => return .chatList (.committed ⟨← token.toNat?⟩ .applied)
  | ["history", op, kind, peer, lo, hi, count] =>
    let entry := historyEntry (← peer.toNat?) (← lo.toNat?) (← hi.toNat?) (← count.toNat?)
    let kind ← source kind
    if op == "want" then return .history (.wanted kind entry)
    if op == "drop" then return .history (.unwanted kind entry)
    none
  | ["topic", peer] => return .topicList (.wanted ⟨← peer.toNat?, none⟩)
  | ["read", peer, marker] => return .readState (.changed (key (← peer.toNat?)) (← marker.toNat?))
  | ["validate", peer, marker] => return .readState (.validate (key (← peer.toNat?)) (← marker.toNat?))
  | ["out", kind, address, first, last, pull] =>
    return .outbox (.added ⟨← slot kind address, ← first.toNat?, ← last.toNat?⟩ (← bit pull))
  | ["outDrop", kind, address] => return .outbox (.removed (← slot kind address))
  | ["begin"] => return .priority .chainStarted
  | ["end"] => return .priority .chainEnded
  | ["pending", cs] => return .priority (.pending (← ids cs))
  | ["ref", peer, id, visible] => return .refs (.wanted (refsKey (← peer.toNat?)) (← id.toNat?) (← bit visible))
  | ["refDrop", peer] => return .refs (.dropped (refsKey (← peer.toNat?)))
  | ["counter", peer] => return .counters (.visible [⟨← peer.toNat?, none, .mention⟩])
  | ["refresh", held] => return .refresh (.launched (← bit held))
  | ["refreshFail", t] => return .refresh (.failed ⟨← t.toNat?⟩)
  | _ => none

private def input (s : List String) : Option (Input Nat) := do
  match s with
  | ["run"] => return .run
  | ["launched"] => return .host .launched
  | ["refreshEnabled"] => return .host .refreshEnabled
  | ["wake"] => return .host .wake
  | ["foreground"] => return .host .foreground
  | ["stored", found, holes] =>
    let holes ←
      if holes == "-" then some none
      else if holes == "empty" then some (some #[])
      else match holes.splitOn "." with
        | [peer, folder, date, mid] => some (some #[hole (← peer.toNat?) (← folder.toNat?) (← date.toNat?) (← mid.toNat?)])
        | _ => none
    return .host (.storedStateRead (← bit found) holes)
  | ["owed", peers] => return .host (.owedResets (← ids peers))
  | ["named", peers, tops, context] =>
    return .host (.namedResets (← ids peers) (← (list tops ",").mapM channelTop) (← bit context))
  | ["paced", t, route, pos] =>
    return .host (.pageCommitted (.chatList (.committed ⟨← t.toNat?⟩ .applied)) (← route.toNat?) (← (list pos ",").mapM position))
  | ["firstPage", entries, above] =>
    return .host (.firstPage (← (list entries ",").mapM pageEntry) (← bit above))
  | ["pageEnd", generation] => return .host (.firstPageChainEnd (← generation.toNat?))
  | ["flush", kind, address] => return .host (.outboxFlush [← slot kind address])
  | "post" :: route :: event => return .post (← syncInput event) (← route.toNat?)
  | _ => none

@[noinline, nospecialize]
private def call (f : α → β) (value : α) : β := f value

@[noinline, nospecialize]
private def wire [Repr α] (value : α) : String :=
  let value := ((repr value).pretty 1000000).replace "\n" " " |>.replace "SyncCore." ""
  String.intercalate " " ((value.splitOn " ").filter (· != ""))

private def historyEffect : History.HostEffect Nat → String
  | .send t e b => s!"History.HostEffect.send {wire t} {wire e} ({b.offsetId}, {b.addOffset}, {b.limit}, {b.maxId}, {b.minId}, {b.lo}, {b.hi})"
  | .readCandidates t e r ids h => s!"History.HostEffect.readCandidates {wire t} {wire e} ({r.lo}, {r.hi}) {wire ids} {wire h}"
  | .confirm t e ids h => s!"History.HostEffect.confirm {wire t} {wire e} {wire ids} {wire h}"
  | .commit t p => s!"History.HostEffect.commit {wire t} {wire p.entry} {wire p.content} ({p.closed.lo}, {p.closed.hi}) {wire p.gone}"
  | .startTimer t ms => s!"History.HostEffect.startTimer {wire t} {ms}"
  | .cancel t => s!"History.HostEffect.cancel {wire t}"

private def machine (m : MachineEffect Nat) : String :=
  match m with
  | .account e => wire e
  | .channels e => wire e
  | .chatList e => wire e
  | .history e => historyEffect e
  | .topicList e => wire e
  | .readState e => wire e
  | .outbox e => wire e
  | .priority e => wire e
  | .refs e => wire e
  | .counters e => wire e
  | .refresh e => wire e

private def effect (e : Effect Nat) : String :=
  match e with
  | .machine m => machine m
  | .more => "more"
  | .readStoredStateForStart => "readStored"
  | .chainEnded t taken => s!"chainEnded {t.n} {taken}"
  | .channelResetsEnded => "channelResetsEnded"
  | .chainStarted => "chainStarted"
  | .readFirstPage chain => s!"readFirstPage {wire chain}"
  | .reoffer what => wire what
  | .refreshLaunched held => s!"refreshLaunched {held}"
  | .refreshHeld held => s!"refreshHeld {held}"
  | .released capped => s!"released {capped}"
  | .wake up connected => s!"wake {wire (up, connected)}"

private def values (ns : List Nat) : String := wire ns
private def channelIds (cs : List ChannelId) : String := values (cs.map (·.id))
private def domainName (d : Domain) : String := (wire d).replace "One.Domain." ""

private def domain : String → Option Domain
  | "history" => some .history
  | "refresh" => some .refresh
  | "priority" => some .priority
  | "account" => some .account
  | "outbox" => some .outbox
  | _ => none

private def timers (s : State Nat) (ds : String) : List Timer :=
  s.glue.timers.filter fun t => ds == "*" || domainName t.domain == ds

private def showField (s : State Nat) (eff : Array (Effect Nat)) (field : String) : Option String := do
  let kept := s.glue.kept
  let pag := s.glue.page
  let pri := s.sync.priority
  match field.splitOn "." with
  | ["effects"] => return String.intercalate "^" (eff.toList.map effect)
  | ["machine"] => return String.intercalate "^" (eff.toList.filterMap fun
      | .machine m => if m.timer?.isNone then some (machine m) else none
      | _ => none)
  | ["timerRequests"] => return wire (eff.toList.filterMap fun
      | .machine m => m.timer?.map fun (d, t, _) => (d, t.n)
      | _ => none)
  | ["refreshSends"] => return values ((refreshSends eff).map (·.n))
  | ["state"] => return wire s
  | ["sync"] => return wire s.sync
  | ["sansPriority"] => return wire {s.sync with priority := Priority.initial {}}
  | ["head"] => return wire s.head
  | ["input"] => return wire (s.next.map (·.input))
  | ["hasNext"] => return toString s.next.isSome
  | ["nextTag"] => return wire (s.next.map (·.tag))
  | ["pending"] => return wire (s.glue.pending.map (·.input))
  | ["refreshInputs"] => return wire (s.glue.pending.filterMap fun p => match p.input with
      | .refresh _ => some p.input
      | _ => none)
  | ["lastRefresh"] => return wire ((s.glue.pending.filterMap fun p => match p.input with
      | .refresh _ => some p.input
      | _ => none).getLast?)
  | ["context"] => return toString s.sync.channels.contextPending
  | ["held"] => return toString s.held
  | ["priHeld"] => return toString pri.held
  | ["history"] => return wire kept.history
  | ["read"] => return wire kept.readStates
  | ["refs"] => return wire kept.refs
  | ["outboxCount"] => return toString kept.outbox.length
  | ["historyCount"] => return toString kept.history.length
  | ["idleCount"] => return toString kept.waitingForIdle.length
  | ["readsCount"] => return toString kept.channelEffects.length
  | ["chain"] => return s!"{pag.inChain}/{pag.generation}"
  | ["known"] => return toString pri.known
  | ["page"] => return channelIds pag.channels
  | ["priPage"] => return channelIds pri.firstPage
  | ["priPending"] => return channelIds pri.pending
  | ["work"] => return channelIds (Priority.pendingAmong s.sync.channels pag.channels)
  | ["phase"] => return wire pri.phase
  | ["committed"] => return toString pri.committed
  | ["hole"] => return toString pri.holeAbove
  | ["holdStart"] => return toString s.glue.holdStart
  | ["wakeAt"] => return wire s.wakeAt
  | ["wakes"] => return wire (eff.toList.filterMap fun | .wake up conn => some (up, conn) | _ => none)
  | ["fired"] => return values (s.glue.pending.filterMap fun p => (timerToken p.input).map (·.n))
  | ["refreshLaunched"] => return toString s.glue.refreshLaunched
  | ["resume"] => return s!"{s.glue.resumeHold}/{wire s.glue.resumeUntil}"
  | ["slots"] => return wire (s.glue.delayOf.map (·.1))
  | ["slotTokens"] => return values (s.glue.delayOf.map (·.2.n))
  | ["delays"] => return wire s.glue.delayOf
  | ["timerIds", ds] => return wire ((timers s ds).map fun t => (t.domain, t.token.n))
  | ["timerDetails", ds] => return wire ((timers s ds).map fun t => (t.token.n, t.kind, t.due, t.wallAt))
  | ["firstUpTimer", ds] => return wire (((timers s ds).find? (·.kind == .up)).map fun t => (t.token.n, t.due, t.wallAt))
  | ["timerDues", ds] => return values ((timers s ds).map (·.due))
  | ["timerCount", ds] => return toString (timers s ds).length
  | ["timerDue", ds, t] =>
    let t ← t.toNat?
    return wire (((timers s ds).find? (·.token.n == t)).map (·.due))
  | _ => none

private def begin (kind : Account.PolicyKind) (scale : Nat) : State Nat :=
  initial {kind, gapWaitMillis := 2000, channelLimit := 100, refreshScalePerMille := scale}

private def play (base : State Nat) (events : List String) : Option String := do
  let mut s := base
  let mut effects : Array (Effect Nat) := #[]
  let mut frames := #[]
  for event in events do
    match event.splitOn ":" with
    | ["show", fields] =>
      let observed ← (fields.splitOn ",").mapM (showField s effects)
      frames := frames ++ observed.toArray
    | ["seedTimer", d, t, delta, k, wall] =>
      let k := if k == "connected" then ClockKind.connected else .up
      s := s.addTimer (← domain d) ⟨← t.toNat?⟩ k (s.now k + (← delta.toNat?)) (← optNat wall)
    | ["launchHold", value] => s := {s with glue := {s.glue with launchHold := ← bit value}}
    | ["priorityHeld", value] => s := {s with sync := {s.sync with priority := {s.sync.priority with held := ← bit value}}}
    | ["inChain", value] => s := s.withPage {s.glue.page with inChain := ← bit value}
    | ["configExtension"] => s := {s with config := {s.config with kind := .notificationExtension}}
    | ["release", capped] =>
      let result := s.release (← bit capped)
      s := result.state
      effects := result.effects
    | ["priorityGlue", capped] =>
      let result := s.priorityGlue (.release .background (← bit capped))
      s := result.state
      effects := result.effects
    | ["glueIdle"] =>
      let result := s.glueOne (.account (.status .idle))
      s := result.state
      effects := result.effects
    | ["glueRead", t, peer] =>
      let result := s.glueOne (.channels (.readState ⟨← t.toNat?⟩ ⟨← peer.toNat?⟩))
      s := result.state
      effects := result.effects
    | ["glueEnded", t] => effects := glueEffects s (.account (.endChain ⟨← t.toNat?⟩ #[]))
    | ["glueSettled"] => effects := glueEffects s (.channels .resetsSettled)
    | ["prescan", t] =>
      let result := s.preScanAll #[.status .idle, .readPollInputs ⟨← t.toNat?⟩]
      s := result.state
      effects := result.effects
    | "raw" :: event =>
      let result := call (Sync.State.step s.sync) (← syncInput event)
      s := {s with sync := result.state}
      effects := result.effects.map (Effect.machine ∘ MachineEffect.of)
    | "at" :: up :: connected :: wall :: event =>
      let result := call (s.step ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩) (← input event)
      s := result.state
      effects := result.effects
    | fields =>
      let result := call (s.step ⟨0, 0, 0⟩) (← input fields)
      s := result.state
      effects := result.effects
  return String.intercalate "~" frames.toList


private def channelRow (s : String) : Option (ChannelId × Channels.Channel Nat) := do
  match s.splitOn "." with
  | [peer, "read", t, reset] =>
    return (⟨← peer.toNat?⟩, {running := some (.read ⟨← t.toNat?⟩ (← bit reset))})
  | [peer, "view", t] => return (⟨← peer.toNat?⟩, {viewTimer := some ⟨← t.toNat?⟩})
  | [peer, "poll", excluded] => return (⟨← peer.toNat?⟩, {wantPoll := true, excluded := ← bit excluded})
  | _ => none

private def prioritySeed (events : List String) : Option Priority.State := do
  let mut state := Priority.initial {}
  for event in events do
    match event.splitOn ":" with
    | ["begin"] => state := (state.step .chainStarted).state
    | ["end"] => state := (state.step .chainEnded).state
    | ["page", peers, holeAbove, pending] =>
      state := (state.step (.firstPage (← ids peers) (← bit holeAbove) (← ids pending))).state
    | ["pending", peers] => state := (state.step (.pending (← ids peers))).state
    | ["seedPage", peers] => state := {state with firstPage := ← ids peers}
    | _ => none
  return state

private def priorityRead (mode seed payload setup : String) : Option String := do
  let channels ← (list seed ",").mapM channelRow
  let state : Channels.State Nat := {policy := {}, accountAsked := [], nextToken := 9, channels}
  if mode == "pending" then return channelIds (Priority.pendingAmong state (← ids payload))
  let modeFields := payload.splitOn "."
  let [t, peer] := modeFields | none
  let effect : Channels.Effect Nat := .readState ⟨← t.toNat?⟩ ⟨← peer.toNat?⟩
  match mode with
  | "reset" => return wire (Priority.startsReset state effect)
  | "hold" => return toString (Priority.holdsChannelEffect (← prioritySeed (list setup "+")) state effect)
  | _ => none

private def priorityReadState (mode seed event : String) : Option String := do
  let .readState initial ← syncInput (seed.splitOn ":") | none
  let state := (ReadState.initial.step initial).state
  let .readState tested ← syncInput (event.splitOn ":") | none
  match mode with
  | "raw" => return wire (state.step tested)
  | "0" => return wire (state.stepHeld false tested)
  | "1" => return wire (state.stepHeld true tested)
  | "initial" => return wire state
  | "classified" => return toString (Priority.readStateInputHeld tested)
  | _ => none

private def evaluate (s : String) : Option String := do
  match s.splitOn ";" with
  | "main" :: scale :: events => play (begin .mainApp (← scale.toNat?)) events
  | "ext" :: events => play (begin .notificationExtension 1000) events
  | ["rank", page, named, tops, size] =>
    return channelIds (rankedFirstPage (← (list page ",").mapM pageEntry) (← ids named)
      (← (list tops ",").mapM channelTop) (← size.toNat?))
  | ["priorityRead", mode, seed, payload] => priorityRead mode seed payload "-"
  | ["priorityRead", mode, seed, payload, setup] => priorityRead mode seed payload setup
  | ["readHeld", mode, seed, event] => priorityReadState mode seed event
  | ["outHeld", event] =>
    let .outbox input ← syncInput (event.splitOn ":") | none
    return toString (Priority.outboxInputHeld input)
  | ["tagBackground", kind] => return toString (Outbox.Tag.rule (← tag kind)).background
  | ["entryHeld", kind, pull] => return toString (Priority.outboxEntryHeld (← tag kind) (← bit pull))
  | ["historyClass", kind] => return wire (Priority.historyClass (← source kind))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := evaluate arg | throw (IO.userError s!"Unknown guard input {arg}")
    IO.println observation
