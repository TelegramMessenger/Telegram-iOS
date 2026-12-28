import Lean
import SyncCore.One.Step
import SyncCore.Priority.Hold

open Lean SyncCore SyncCore.One

private abbrev Parse := Option

private def natural := String.toNat?
private def optionalNat (s : String) : Parse (Option Nat) :=
  if s == "-" then some none else some <$> natural s

private def flag : String → Parse Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def parts (s sep : String) : List String :=
  if s == "-" then [] else s.splitOn sep

private def token (s : String) : Parse Token := Token.mk <$> natural s
private def channel (s : String) : Parse ChannelId := ChannelId.mk <$> natural s
private def channels (s : String) : Parse (List ChannelId) := (parts s ",").mapM channel
private def channelNumbers (ids : List ChannelId) : List Nat := ids.map (·.id)

private def domain : String → Parse Domain
  | "history" => some .history
  | "priority" => some .priority
  | "refresh" => some .refresh
  | "readState" => some .readState
  | "outbox" => some .outbox
  | "channels" => some .channels
  | _ => none

private def clockKind : String → Parse ClockKind
  | "up" => some .up
  | "connected" => some .connected
  | _ => none

private def kind : String → Parse Refs.Kind
  | "reply" => some .reply
  | "message" => some .message
  | "story" => some .story
  | "topic" => some .topic
  | "emoji" => some .emoji
  | _ => none

private def slot (tag peer thread : String) : Parse Outbox.Slot := do
  let key := Outbox.EntryKey.thread (← natural peer) (← optionalNat thread)
  match tag with
  | "drafts" => return ⟨.drafts, key⟩
  | "stickers" => return ⟨.installedStickers, .global⟩
  | "masks" => return ⟨.installedMasks, .global⟩
  | "emoji" => return ⟨.installedEmoji, .global⟩
  | _ => none

private def hole (s : String) : Parse ChatList.Hole := do
  match s.splitOn "." with
  | [folder, date, message, peer] =>
    return {folder := ← natural folder, index := ⟨← natural date, ← natural message, ← natural peer⟩}
  | _ => none

private def position (s : String) : Parse (Position Nat) := do
  match s.splitOn "." with
  | [id, stored, hint, body] =>
    let id ← channel id
    let stored ← natural stored
    let hint ← natural hint
    let body ← natural body
    return {
      channel := id
      stored := some ⟨stored, none⟩
      reachable := true
      pts := some hint
      source := body
    }
  | _ => none

private def outInput (xs : List String) : Parse (Outbox.Input Nat) := do
  match xs with
  | ["out", tag, peer, thread, first, last, pull] =>
    return .added ⟨← slot tag peer thread, ← natural first, ← natural last⟩ (← flag pull)
  | ["remove", tag, peer, thread] => return .removed (← slot tag peer thread)
  | ["timer", t] => return .timerFired (← token t)
  | ["outOk", t, body] => return .answered (← token t) (.ok (← natural body))
  | ["outCommit", t] => return .committed (← token t)
  | _ => none

private def readInput (xs : List String) : Parse (ReadState.Input Nat) := do
  match xs with
  | ["validate", peer, thread, mark] =>
    return .validate ⟨← natural peer, ← optionalNat thread⟩ (← natural mark)
  | ["changed", peer, thread, mark] =>
    return .changed ⟨← natural peer, ← optionalNat thread⟩ (← natural mark)
  | ["timer", t] => return .timerFired (← token t)
  | ["readFail", t] => return .answered (← token t) (.failed .transient)
  | ["readOk", t, body] => return .answered (← token t) (.pushed (← natural body))
  | ["readCommit", t] => return .committed (← token t) .applied
  | _ => none

private def historySource : String → Parse History.Source
  | "view" => some .view
  | "preload" => some .preload
  | _ => none

private def historyInput (xs : List String) : Parse (History.Input Nat) := do
  match xs with
  | [op, source, peer, lo, hi, count] =>
    let entry : History.Entry :=
      {key := ⟨← natural peer, none, 0⟩, direction := .range (← natural lo) (← natural hi), count := ← natural count}
    let source ← historySource source
    if op == "want" then return .wanted source entry
    else if op == "drop" then return .unwanted source entry
    else none
  | ["timer", t] => return .timerFired (← token t)
  | ["historyFail", t] => return .answered (← token t) (.failed .transient)
  | _ => none

private def syncInput (xs : List String) : Parse (Sync.Input Nat) := do
  match xs with
  | ["accountCommit", t] => return .account (.committed (← token t) (.applied none false))
  | ["chatCommit", t] => return .chatList (.committed (← token t) .applied)
  | ["chatWant", value] => return .chatList (.wanted (← hole value))
  | ["rawPage", peers, above, pending] => return .priority (.firstPage (← channels peers) (← flag above) (← channels pending))
  | ["begin"] => return .priority .chainStarted
  | ["ref", k, peer, mark, visible] => return .refs (.wanted ⟨← natural peer, ← kind k⟩ (← natural mark) (← flag visible))
  | ["refDrop", k, peer] => return .refs (.dropped ⟨← natural peer, ← kind k⟩)
  | ["launchRefresh", held] => return .refresh (.launched (← flag held))
  | ["refreshAnswer", t, next] => return .refresh (.answered (← token t) (← optionalNat next))
  | ["opened", id] => return .channels (.opened (← channel id))
  | ["channelRead", t, pts] => return .channels (.stateRead (← token t) (some ⟨← natural pts, none⟩))
  | "history" :: xs => return .history (← historyInput xs)
  | "read" :: xs => return .readState (← readInput xs)
  | "outbox" :: xs => return .outbox (← outInput xs)
  | _ => none

private def hostInput (xs : List String) : Parse (HostInput Nat) := do
  match xs with
  | ["stored", found, holes] =>
    let values ← if holes == "-" then some none
      else if holes == "empty" then some (some #[])
      else some <$> ((parts holes ",").mapM hole).map List.toArray
    return .storedStateRead (← flag found) values
  | ["pageCommit", tag, moved, child, t] =>
    return .pageCommitted (← syncInput [child, t]) (← natural tag) (← (parts moved ",").mapM position)
  | ["firstPage", ids, above] =>
    let entries := (← channels ids).map fun id => ({channel := some id, rank := [id.id]} : PageEntry)
    return .firstPage entries (← flag above)
  | ["pageEnd", n] => return .firstPageChainEnd (← natural n)
  | ["named", ids, context] => return .namedResets (← channels ids) [] (← flag context)
  | ["owed", ids] => return .owedResets (← channels ids)
  | ["connected", yes] => return .connected (← flag yes)
  | ["enable"] => return .refreshEnabled
  | ["launch"] => return .launched
  | ["wake"] => return .wake
  | ["foreground"] => return .foreground
  | _ => none

private def input : List String → Parse (Input Nat)
  | ["run"] => some .run
  | "host" :: xs => Input.host <$> hostInput xs
  | "post" :: tag :: xs => do return .post (← syncInput xs) (← natural tag)
  | _ => none

@[noinline, nospecialize]
private def invoke (f : α → β) (x : α) := f x

@[noinline, nospecialize]
private def wire [Repr α] (x : α) : String :=
  let s := (((repr x).pretty 1000000).replace "\n" " ").replace "SyncCore." ""
  String.intercalate " " ((s.splitOn " ").filter (· != ""))

private def refText (k : Refs.Key) : String := s!"{k.kind.ctorIdx}/{k.peer}"
private def opt (n : Option Nat) := (n.map toString).getD "-"
private def keyText (k : ReadState.Key) : String := s!"{k.peer}/{opt k.thread}"
private def domainText (d : Domain) := (wire d).replace "One.Domain." ""
private def refreshText (e : Refresh.Entry) := (wire e).replace "Refresh.Entry." ""

private def historyEntry (e : History.Entry) : String :=
  match e.direction with
  | .range lo hi => s!"{e.key.peer}/{lo}/{hi}/{e.count}"
  | .around n => s!"{e.key.peer}/around/{n}/{e.count}"

private def historyEffect : History.HostEffect Nat → String
  | .send t e b => s!"historySend/{t.n}/{historyEntry e}/{b.offsetId}/{b.addOffset}/{b.limit}/{b.maxId}/{b.minId}/{b.lo}/{b.hi}"
  | .cancel t => s!"historyCancel/{t.n}"
  | .startTimer t ms => s!"historyTimer/{t.n}/{ms}"
  | .readCandidates t e r ids h => s!"historyRead/{t.n}/{historyEntry e}/{r.lo}/{r.hi}/{wire ids}/{opt h}"
  | .confirm t e ids h => s!"historyConfirm/{t.n}/{historyEntry e}/{wire ids}/{opt h}"
  | .commit t p => s!"historyCommit/{t.n}/{historyEntry p.entry}/{p.closed.lo}/{p.closed.hi}/{wire p.gone}/{opt p.content}"

private def machine : MachineEffect Nat → String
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
  | .refresh (.send t entry hash) => s!"refreshSend/{t.n}/{refreshText entry}/{hash}"
  | .refresh e => wire e

private def effect : Effect Nat → String
  | .machine m => machine m
  | .more => "more"
  | .readStoredStateForStart => "readStored"
  | .chainEnded t taken => s!"chainEnded/{t.n}/{taken}"
  | .channelResetsEnded => "channelResetsEnded"
  | .chainStarted => "chainStarted"
  | .readFirstPage n => s!"readFirstPage/{opt n}"
  | .reoffer (.history source e) => s!"history/{wire source}/{historyEntry e}"
  | .reoffer (.refs k) => "ref/" ++ refText k
  | .reoffer (.readState k) => "read/" ++ keyText k
  | .reoffer x => wire x
  | .refreshLaunched held => s!"refreshLaunched/{held}"
  | .refreshHeld on => s!"refreshHeld/{on}"
  | .released capped => s!"released/{capped}"
  | .wake up connected => s!"wake/{opt up}/{opt connected}"

private def inputLabel (x : Sync.Input Nat) : String :=
  match x with
  | .channels (.resetAsked ids context) => s!"reset/{wire (channelNumbers ids)}/{context}"
  | .priority (.firstPage ids above pending) => s!"page/{wire (channelNumbers ids)}/{above}/{wire (channelNumbers pending)}"
  | .priority .chainStarted => "begin"
  | .priority .chainEnded => "end"
  | .account .launched => "launch"
  | .account (.committed t _) => s!"accountCommit/{t.n}"
  | .chatList (.committed t _) => s!"chatCommit/{t.n}"
  | .chatList (.wanted h) => s!"chatWant/{h.folder}/{h.index.timestamp}/{h.index.messageId}/{h.index.peer}"
  | .refresh (.held on) => s!"refreshHeld/{on}"
  | .channels (.opened id) => s!"opened/{id.id}"
  | .channels (.stateRead t state) => s!"channelRead/{t.n}/{opt (state.map (·.pts))}"
  | .refs (.wanted k _ _) => "ref/" ++ refText k
  | .refs (.dropped k) => "refDrop/" ++ refText k
  | x => match timerToken x with
    | some t => s!"timer/{domainText (inputDomain x)}/{t.n}"
    | none => wire x

private def posting (p : Posted Nat) := s!"{inputLabel p.input}@{opt p.tag}"

private def head : Option (Head Nat) → String
  | none => "-"
  | some (.posted tag) => s!"post/{tag}"
  | some .launched => "launch"
  | some (.made d) => "made/" ++ domainText d
  | some (.fired d t) => s!"fired/{domainText d}/{t.n}"

private def oneView (s : State Nat) (effects : Array (Effect Nat)) : Json :=
  let g := s.glue
  let p := s.sync.priority
  Json.mkObj [
    ("effects", toJson (effects.toList.map effect)), ("head", toJson (head s.head)),
    ("queue", toJson (g.pending.map posting)), ("early", toJson (g.beforeStart.map posting)),
    ("paced", toJson (g.paced.map posting)), ("started", toJson g.started),
    ("asked", toJson g.startReadAsked), ("owed", toJson (channelNumbers g.askedOwed)),
    ("context", toJson (channelNumbers s.sync.channels.accountAsked)), ("phase", toJson p.phase.ctorIdx),
    ("page", toJson (channelNumbers g.page.channels)), ("named", toJson (channelNumbers g.page.named)),
    ("generation", toJson g.page.generation), ("committed", toJson p.committed),
    ("priKnown", toJson p.known), ("priPage", toJson (channelNumbers p.firstPage)),
    ("priHole", toJson p.holeAbove), ("priPending", toJson (channelNumbers p.pending)),
    ("held", toJson s.held), ("cap", toJson (p.timer.map (·.n))),
    ("resume", toJson g.resumeUntil), ("resuming", toJson g.resumeHold),
    ("refresh", toJson g.refreshLaunched), ("machineRefreshHeld", toJson s.sync.refresh.held),
    ("connected", toJson g.connectedNow),
    ("refreshEntries", toJson (s.sync.refresh.entries.map fun e =>
      Json.arr #[toJson (refreshText e.entry), toJson e.due, toJson (e.inFlight.map (·.n)),
                 toJson (e.timer.map (·.n)), toJson e.failures, toJson e.expired])),
    ("channels", toJson (s.sync.channels.channels.map fun (pair : ChannelId × Channels.Channel Nat) =>
      let (id, c) := pair
      Json.arr #[toJson id.id, toJson (c.running.map wire), toJson (c.stored.map Channels.ChannelState.pts)])),
    ("clock", toJson [s.clock.wall, s.clock.up, s.clock.connected]),
    ("timers", toJson (g.timers.map fun t =>
      Json.arr #[toJson (domainText t.domain), toJson t.token.n, toJson t.kind.ctorIdx,
                 toJson t.due, toJson t.wallAt, toJson t.seq])),
    ("validations", toJson (g.kept.readStates.map keyText)), ("refs", toJson (g.kept.refs.map refText)),
    ("history", toJson (g.kept.history.map fun (source, e) => s!"{wire source}/{historyEntry e}")),
    ("channelReads", toJson (g.kept.channelEffects.map wire)), ("waiting", toJson (g.kept.waitingForIdle.map wire)),
    ("outbox", toJson (g.kept.outbox.map wire))]

private def replay (kind : Account.PolicyKind) (cap : Nat) (events : List String) : Parse Json := do
  let mut s : State Nat := initial {kind, capMillis := cap, gapWaitMillis := 2000, channelLimit := 100}
  let mut frames := #[]
  for event in events do
    match event.splitOn ":" with
    | ["seedTimer", dom, t, k, due, wall] =>
      s := s.addTimer (← domain dom) (← token t) (← clockKind k) (← natural due) (← optionalNat wall)
      frames := frames.push (oneView s #[])
    | ["seedResume", n] =>
      s := {s with glue := {s.glue with resumeUntil := some (← natural n), resumeHold := true}}
      frames := frames.push (oneView s #[])
    | "at" :: wall :: up :: conn :: fields =>
      let result := invoke (s.step ⟨← natural wall, ← natural up, ← natural conn⟩) (← input fields)
      s := result.state
      frames := frames.push (oneView s result.effects)
    | fields =>
      let result := invoke (s.step s.clock) (← input fields)
      s := result.state
      frames := frames.push (oneView s result.effects)
  return toJson frames

private def replayHeld (name : String) (events : List String) : Parse Json := do
  let mut history : History.State Nat := History.initial
  let mut readState := ReadState.initial
  let mut outbox := Outbox.initial
  let mut frames := #[]
  for event in events do
    let held :: xs := event.splitOn ":" | none
    let held ← flag held
    let mut frame := Json.null
    if name == "history" then
      let result := invoke (history.stepHeld held) (← historyInput xs)
      history := result.state
      frame := Json.mkObj [("effects", toJson (result.effects.toList.map (historyEffect ∘ History.Effect.toHost))),
        ("state", toJson (wire history))]
    else if name == "readState" then
      let result := invoke (readState.stepHeld held) (← readInput xs)
      readState := result.state
      frame := Json.mkObj [("effects", toJson (result.effects.toList.map wire)), ("state", toJson (wire readState))]
    else if name == "outbox" then
      let result := invoke (outbox.stepHeld held) (← outInput xs)
      outbox := result.state
      frame := Json.mkObj [("effects", toJson (result.effects.toList.map wire)), ("state", toJson (wire outbox))]
    else none
    frames := frames.push frame
  return toJson frames

private def evaluate (s : String) : Parse Json := do
  match s.splitOn ";" with
  | "main" :: cap :: events => replay .mainApp (← natural cap) events
  | "ext" :: cap :: events => replay .notificationExtension (← natural cap) events
  | "held" :: name :: events => replayHeld name events
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := evaluate arg | throw (IO.userError s!"Unknown branch input {arg}")
    IO.println output.compress
