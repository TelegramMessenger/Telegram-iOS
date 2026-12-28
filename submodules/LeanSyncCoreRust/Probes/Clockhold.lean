import Lean
import SyncCore.One.Step

open Lean SyncCore SyncCore.One

private def ids (xs : List ChannelId) : List Nat := xs.map (·.id)
private def csv (xs : List Nat) : String := String.intercalate "," (xs.map toString)
private def natText (n : Option Nat) : String := (n.map toString).getD "-"
private def parseOptional (s : String) : Option (Option Nat) :=
  if s == "-" then some none else some <$> s.toNat?

private def parseBool : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def parseIds (s : String) : Option (List ChannelId) :=
  (s.splitOn ",").mapM fun part => ChannelId.mk <$> part.toNat?

private def parseKind : String → Option Refs.Kind
  | "reply" => some .reply
  | "story" => some .story
  | _ => none

private def domainName (d : Domain) : String :=
  (reprStr d).replace "SyncCore.One.Domain." ""

private def historyText (source : History.Source) (e : History.Entry) : String :=
  let name := (reprStr source).replace "SyncCore.History.Source." ""
  let range := match e.direction with
    | .range lo hi => s!"{lo}/{hi}"
    | .around anchor => s!"around/{anchor}"
  s!"{name}/{e.key.peer}/{natText e.key.thread}/{e.key.space}/{range}/{e.count}"

private def validationText (k : ReadState.Key) : String := s!"{k.peer}/{natText k.thread}"

private def refsText (k : Refs.Key) : String :=
  s!"{(reprStr k.kind).replace "SyncCore.Refs.Kind." ""}/{k.peer}"

private def slotText (slot : Outbox.Slot) : String :=
  let tag := (reprStr slot.tag).replace "SyncCore.Outbox.Tag." ""
  match slot.key with
  | .thread peer thread => s!"{tag}/{peer}/{natText thread}"
  | key => s!"{tag}/{reprStr key}"

private def outboxText (e : Outbox.Entry) : String := s!"{slotText e.slot}/{e.first}/{e.last}"

private def parseInput : List String → Option (Input Nat)
  | ["stored"] => some (.host (.storedStateRead true none))
  | ["enable"] => some (.host .refreshEnabled)
  | ["launch"] => some (.host .launched)
  | ["run"] => some .run
  | ["wake"] => some (.host .wake)
  | ["connected", on] => do return .host (.connected (← parseBool on))
  | ["owed", channels] => do return .host (.owedResets (← parseIds channels))
  | ["page", channels, above] => do
    let entries : List PageEntry := (← parseIds channels).map fun id => ⟨some id, [id.id]⟩
    return .host (.firstPage entries (← parseBool above))
  | ["end", generation] => do return .host (.firstPageChainEnd (← generation.toNat?))
  | ["history", tag, peer, lo, hi, count] => do
    let entry : History.Entry :=
      { key := ⟨← peer.toNat?, none, 0⟩, direction := .range (← lo.toNat?) (← hi.toNat?),
        count := ← count.toNat? }
    return .post (.history (.wanted .preload entry)) (← tag.toNat?)
  | ["validate", tag, peer, thread, mark] => do
    return .post (.readState (.validate ⟨← peer.toNat?, ← parseOptional thread⟩ (← mark.toNat?))) (← tag.toNat?)
  | ["ref", tag, kind, peer, mark] => do
    return .post (.refs (.wanted ⟨← peer.toNat?, ← parseKind kind⟩ (← mark.toNat?) false)) (← tag.toNat?)
  | ["draft", tag, peer, thread, lo, hi, pull] => do
    let slot : Outbox.Slot := ⟨.drafts, .thread (← peer.toNat?) (← parseOptional thread)⟩
    let entry : Outbox.Entry := ⟨slot, ← lo.toNat?, ← hi.toNat?⟩
    return .post (.outbox (.added entry (← parseBool pull))) (← tag.toNat?)
  | ["cap", tag, token] => do
    return .post (.priority (.timerFired ⟨← token.toNat?⟩)) (← tag.toNat?)
  | _ => none

private def inputText (x : Sync.Input Nat) : String :=
  match x with
  | .account .launched => "launch"
  | .priority .chainStarted => "begin"
  | .priority .chainEnded => "end"
  | .priority (.firstPage channels above pending) =>
    s!"page/{csv (ids channels)}/{above}/{csv (ids pending)}"
  | .channels (.resetAsked channels context) => s!"reset/{csv (ids channels)}/{context}"
  | .refs (.wanted key mark visible) => s!"ref/{refsText key}/{mark}/{visible}"
  | .outbox (.added entry pull) => s!"add/{outboxText entry}/{pull}"
  | _ => match timerToken x with
    | some token => s!"timer/{domainName (inputDomain x)}/{token.n}"
    | none => s!"unexpectedInput/{reprStr x}"

private def posting (p : Posted Nat) : String := s!"{inputText p.input}@{natText p.tag}"

private def headText : Option (Head Nat) → String
  | none => "-"
  | some (.posted tag) => s!"post/{tag}"
  | some .launched => "launch"
  | some (.made domain) => s!"made/{domainName domain}"
  | some (.fired domain token) => s!"fired/{domainName domain}/{token.n}"

private def readText : Channels.Effect Nat → String
  | .readState token id => s!"read/{token.n}/{id.id}"
  | effect => s!"unexpectedChannelEffect/{reprStr effect}"

private def classText (cls : Priority.Class) : String :=
  (reprStr cls).replace "SyncCore.Priority.Class." ""

private def statusText (status : Priority.Status) : String :=
  (reprStr status).replace "SyncCore.Priority.Status." ""

private def effectText : Effect Nat → String
  | .more => "more"
  | .chainStarted => "chain"
  | .readFirstPage chain => s!"firstPage/{natText chain}"
  | .machine (.account (.readPollInputs token)) => s!"poll/{token.n}"
  | .machine (.priority (.hold cls)) => s!"hold/{classText cls}"
  | .machine (.priority (.release cls capped)) => s!"release/{classText cls}/{capped}"
  | .machine (.priority (.status status)) => s!"status/{statusText status}"
  | .machine (.channels effect) => readText effect
  | .machine (.outbox (.send token entry)) => s!"send/{token.n}/{outboxText entry}"
  | .reoffer (.history source entry) => s!"offer/history/{historyText source entry}"
  | .reoffer (.readState key) => s!"offer/validate/{validationText key}"
  | .reoffer (.refs key) => s!"offer/ref/{refsText key}"
  | .reoffer (.outbox entry pull) => s!"offer/outbox/{outboxText entry}/{pull}"
  | .refreshLaunched held => s!"refreshLaunched/{held}"
  | .refreshHeld held => s!"refreshHeld/{held}"
  | .released capped => s!"released/{capped}"
  | .wake up connected => s!"wake/{natText up}/{natText connected}"
  | effect => s!"unexpectedEffect/{effect.ctorIdx}"

private def timerView (t : Timer) : Json :=
  let kind := match t.kind with
    | .up => "up"
    | .connected => "connected"
  Json.arr #[toJson (domainName t.domain), toJson t.token.n, toJson kind,
             toJson t.due, toJson t.wallAt, toJson t.seq]

private def channelView (row : ChannelId × Channels.Channel Nat) : Json :=
  let (id, channel) := row
  let running := channel.running.map fun
    | .read token reset => s!"read/{token.n}/{reset}"
    | other => reprStr other
  Json.arr #[toJson id.id, toJson running, toJson (channel.stored.map (·.pts)),
             toJson channel.wantReset, toJson channel.wantPoll]

private def outboxView (s : Outbox.State) : Json :=
  let wait := s.waiting.map fun w =>
    Json.arr #[toJson (slotText w.slot), toJson (w.timer.map (·.n)), toJson w.failures]
  let running := s.running.map fun o =>
    Json.arr #[toJson (outboxText o.entry), toJson o.token.n, toJson o.request.n, toJson o.failures,
               toJson ((reprStr o.stage).replace "SyncCore.Outbox.Stage." "")]
  Json.mkObj [("wanted", toJson (s.wanted.map outboxText)), ("waiting", toJson wait),
              ("running", toJson running), ("nextToken", toJson s.nextToken)]

private def observe (s : State Nat) (effects : Array (Effect Nat)) : Json :=
  let g := s.glue
  let p := s.sync.priority
  let k := g.kept
  let h := s.sync.history
  let r := s.sync.readState
  let f := s.sync.refs
  Json.mkObj [
    ("clock", toJson [s.clock.wall, s.clock.up, s.clock.connected]),
    ("effects", toJson (effects.map effectText)),
    ("head", toJson (headText s.head)), ("inbox", toJson (g.pending.map posting)),
    ("early", toJson (g.beforeStart.map posting)), ("paced", toJson (g.paced.map posting)),
    ("started", toJson g.started), ("launchHold", toJson g.launchHold),
    ("held", toJson s.held), ("connected", toJson g.connectedNow),
    ("refreshLaunched", toJson g.refreshLaunched),
    ("page", toJson (ids g.page.channels)), ("pagePending", toJson (ids g.page.lastPending)),
    ("generation", toJson g.page.generation),
    ("priority", Json.mkObj [
      ("phase", toJson (statusText p.phase)), ("held", toJson p.held),
      ("committed", toJson p.committed), ("known", toJson p.known), ("hole", toJson p.holeAbove),
      ("page", toJson (ids p.firstPage)), ("pending", toJson (ids p.pending)),
      ("cap", toJson (p.timer.map (·.n))), ("nextToken", toJson p.nextToken)]),
    ("channels", toJson (s.sync.channels.channels.map channelView)),
    ("channelNextToken", toJson s.sync.channels.nextToken),
    ("owed", toJson (ids g.askedOwed)),
    ("kept", Json.mkObj [
      ("reads", toJson (k.channelEffects.map readText)),
      ("history", toJson (k.history.map fun (source, entry) => historyText source entry)),
      ("validations", toJson (k.readStates.map validationText)), ("refs", toJson (k.refs.map refsText)),
      ("outbox", toJson (k.outbox.map fun (entry, pull) => s!"{outboxText entry}/{pull}")),
      ("waiting", toJson (k.waitingForIdle.map fun (entry, pull) => s!"{outboxText entry}/{pull}"))]),
    ("domainCounts", toJson [
      [h.nextToken, h.wanted.length, h.running.length, h.waiting.length],
      [r.nextToken, r.wanted.length, r.running.length, r.waiting.length],
      [f.nextToken, f.wanted.length, f.running.length, f.waiting.length]]),
    ("outbox", outboxView s.sync.outbox),
    ("timers", toJson (g.timers.map timerView)), ("timerSeq", toJson g.timerSeq),
    ("holdStart", toJson g.holdStart), ("lastWake", toJson [g.lastWake.1, g.lastWake.2]),
    ("delayOf", toJson (g.delayOf.map fun (slot, token) => s!"{slotText slot}/{token.n}"))]

@[noinline, nospecialize]
private def invoke (f : α → β) (x : α) : β := f x

private def replay (cap : Nat) (events : List String) : Option (Array Json) := do
  let mut state : State Nat := initial {kind := .mainApp, capMillis := cap, gapWaitMillis := 2000, channelLimit := 100}
  let mut frames := #[]
  for event in events do
    let wall :: up :: connected :: fields := event.splitOn ":" | none
    let clock : Clock := ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩
    let result := invoke (state.step clock) (← parseInput fields)
    state := result.state
    frames := frames.push (observe state result.effects)
  return frames

def main (args : List String) : IO Unit := do
  for arg in args do
    let output := do
      let cap :: events := arg.splitOn ";" | none
      replay (← cap.toNat?) events
    let some frames := output | throw (IO.userError s!"Invalid Clockhold input: {arg}")
    IO.println (toJson frames).compress
