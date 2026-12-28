import Lean
import Model.SyncWorld

open Lean Model SyncCore

deriving instance FromJson for Peer, Mutation, Choice, ChannelResetHow, MsgSpaces, HChoice

private inductive Event where
  | move (choice : Choice)
  | page (channels : List Nat) (hole : Bool)
  | chain (index : Nat)
  | tick (wall up connected : Nat)
  | run
  | answer (channel : Nat)
  | observe (index : Nat)
  | history (choice : Option HChoice)
  deriving FromJson

private structure Script where
  fresh : Bool
  limit : Option Nat
  resetPage : Nat
  events : Array Event
  deriving FromJson

private def Event.choice : Event → Option SChoice
  | .move c => some (.main c)
  | .page channels hole => some (.firstPage channels hole)
  | .chain i => some (.chainEnd i)
  | .tick wall up connected => some (.tick ⟨wall, up, connected⟩)
  | .run => some .run
  | .answer ch => some (.answerPage ch)
  | .observe i => some (.observe i)
  | .history c => c.map SChoice.hs

private def peer : PeerId → Nat × Nat
  | .user id => (0, id.id)
  | .chat id => (1, id.id)
  | .channel id => (2, id.id)

private def accountState (s : AccountState) : List Nat := [s.pts, s.qts, s.date, s.seq]
private def channelState (s : Channels.ChannelState) : Nat × Option Nat := (s.pts, s.invalidated)

private def recordView (entry : Nat × StoredMessage) : Json :=
  .arr #[toJson entry.1, toJson (peer entry.2.peer), toJson entry.2.date, toJson entry.2.editDate]

private def logView (e : LogEntry) : Json := .arr #[toJson e.pts, toJson e.event.ctorIdx, toJson e.ids]

private def chatView (c : RChat) : Json := Json.mkObj [
  ("dates", toJson (c.dates.map recordView)), ("stored", toJson c.history.stored),
  ("holes", toJson c.history.holes), ("anchor", toJson c.history.synced),
  ("unverified", toJson c.history.unverified), ("spaceHoles", toJson c.history.spaceHoles),
  ("marks", toJson c.history.marks)]

private def stores (w : SyncWorld) (retags : Bool) : Json :=
  let s := w.main.store
  let r := w.rstore
  let server := w.main.server
  let messageIds := (server.chats.flatMap fun c => c.messages.map (·.id)) ++
    (server.channels.flatMap fun c => c.messages.map (·.id)) ++
    (r.chats.flatMap fun c => c.2.history.stored) ++ (r.channels.flatMap fun c => c.2.history.stored)
  Json.mkObj [
    ("account", Json.mkObj [
      ("state", toJson (s.state.map accountState)), ("fineState", toJson (r.state.map accountState)),
      ("pts", toJson server.pts), ("log", toJson (server.accountLog.map logView)),
      ("messages", toJson (s.messages.map recordView)),
      ("holes", toJson (s.holes.map fun (p, bound) => (peer p, bound))),
      ("server", toJson (server.chats.map fun c => Json.arr #[toJson (peer c.peer.toPeerId),
        toJson (c.messages.map fun m => recordView (m.id, StoredMessage.ofMessage m)), toJson c.historyClearIds])),
      ("fine", toJson (r.chats.map fun (p, c) => (peer p, chatView c))),
      ("resetReplies", toJson (w.main.accountResets.map (·.2) ++ w.main.accountResetAnswers.map (·.2.1)))]),
    ("channels", Json.mkObj [
      ("states", toJson (s.channels.states.map fun (id, state) => (id, channelState state))),
      ("fineStates", toJson (r.channelStates.map fun (id, state) => (id, channelState state))),
      ("owed", toJson s.channels.owed), ("fineOwed", toJson r.owed), ("kept", toJson r.kept),
      ("left", toJson w.main.chan.left), ("holes", toJson s.channels.holes),
      ("messages", toJson (s.channels.messages.map fun ((ch, id), m) => (ch, recordView (id, m)))),
      ("fine", toJson (r.channels.map fun (id, c) => (id, chatView c))),
      ("server", toJson (server.channels.map fun c => Json.arr #[toJson c.id, toJson c.pts, toJson (c.log.map logView),
        toJson (c.messages.map fun m => recordView (m.id, StoredMessage.ofMessage m))]))]),
    ("gone", toJson (r.gone.map fun (p, id) => (peer p, id))),
    ("spaces", toJson (if retags then messageIds.eraseDups.map fun id => (id,r.spacesOf id) else (r.spaces.filter fun (id, _) => messageIds.contains id).map fun (id, s) => (id, s.spaces)))]

private def inputView (x : Sync.Input Unit) : Json :=
  match x with
  | .priority (.firstPage ids hole pending) =>
    .arr #[toJson "page", toJson (ids.map (·.id)), toJson hole, toJson (pending.map (·.id))]
  | .priority .chainEnded => toJson ("chain", (0 : Nat))
  | .priority (.timerFired t) => toJson ("cap", t.n)
  | .priority p => toJson ("priority", p.ctorIdx)
  | _ => toJson ("other", x.ctorIdx)

private def effectRow (kind : String) (token channel : Option Nat) : Json :=
  .arr #[toJson kind, toJson token, toJson channel]

private def channelEffect (e : Channels.Effect Unit) : Json :=
  match e with
  | .readState t id => effectRow "read" (some t.n) (some id.id)
  | .send t req => effectRow "send" (some t.n) (some req.channel.id)
  | .commit t plan => effectRow "commit" (some t.n) (some plan.channel.id)
  | .startTimer t _ => effectRow "timer" (some t.n) none
  | .resetsSettled => effectRow "settled" none none

private def channelView (id : Nat) (c : Channels.Channel Unit) : Json :=
  let reset := c.running.bind fun
    | .read _ reset => some reset
    | _ => none
  Json.mkObj [
    ("id", toJson id), ("stored", toJson (c.stored.map channelState)),
    ("running", toJson (c.running.map fun r => Json.arr #[toJson r.ctorIdx, toJson r.token.n, toJson reset])),
    ("excluded", toJson c.excluded), ("wantReset", toJson c.wantReset), ("wantPoll", toJson c.wantPoll),
    ("held", toJson c.held.size), ("watchers", toJson c.watchers), ("viewWant", toJson c.viewWant),
    ("viewTimer", toJson (c.viewTimer.map (·.n)))]

private def snapshot (w : SyncWorld) (retags : Bool := false) : Json :=
  let g := w.glue
  let p := w.prio
  let main := w.main
  Json.mkObj [
    ("stores", stores w retags), ("running", toJson main.core.isSome),
    ("channelCore", toJson main.chan.core.isSome), ("started", toJson g.started),
    ("phase", toJson p.phase.ctorIdx), ("held", toJson p.held), ("launchHold", toJson g.launchHold),
    ("committed", toJson p.committed), ("cap", toJson (p.timer.map (·.n))),
    ("nextToken", toJson p.nextToken), ("priorityKnown", toJson p.known),
    ("priorityPage", toJson (p.firstPage.map (·.id))), ("priorityHole", toJson p.holeAbove),
    ("priorityPending", toJson (p.pending.map (·.id))),
    ("known", toJson g.page.known), ("hole", toJson g.page.holeAbove),
    ("page", toJson (g.page.channels.map (·.id))), ("lastPending", toJson (g.page.lastPending.map (·.id))),
    ("generation", toJson g.page.generation), ("ends", toJson w.chainEnds),
    ("pending", toJson (g.pending.map fun p => inputView p.input)),
    ("beforeStart", toJson (g.beforeStart.map fun p => inputView p.input)),
    ("paced", toJson (g.paced.map fun p => inputView p.input)),
    ("clock", toJson [w.clock.wall, w.clock.up, w.clock.connected]),
    ("timers", toJson (g.timers.map fun t => Json.arr #[toJson t.domain.ctorIdx, toJson t.token.n,
      toJson t.kind.ctorIdx, toJson t.due, toJson t.wallAt, toJson t.seq])),
    ("positions", toJson (main.pages.map fun p => Json.arr #[toJson p.channel.id,
      toJson (p.stored.map channelState), toJson p.reachable, toJson p.pts])),
    ("channels", toJson (main.chan.core.map fun core =>
      main.server.shape.channels.map fun id => channelView id (core.get ⟨id⟩))),
    ("kept", toJson (g.kept.channelEffects.map channelEffect)),
    ("channelEffects", toJson (main.chan.effects.map channelEffect)),
    ("channelRequests", toJson (main.chan.requests.map fun (t, r) => (t.n, r.channel.id))),
    ("channelInbox", toJson (main.chan.inbox.map (·.ctorIdx))),
    ("channelTimers", toJson (main.chan.timers.map (·.n))),
    ("channelPushes", toJson (main.chan.pushes.map fun (c, e) => (c, e.pts))),
    ("accountEffects", toJson (main.effects.map fun e => (e.ctorIdx, e.token?.map (·.n)))),
    ("accountRequests", toJson (main.requests.map fun (t, r) => (t.n, r.ctorIdx))),
    ("accountInbox", toJson (main.inbox.map (·.ctorIdx))),
    ("accountTimers", toJson (main.timers.map (·.n))),
    ("accountPushes", toJson main.pushes.length), ("owedResets", toJson main.owedResets)]

private def replay (s : Script) : Json := Id.run do
  let main := if s.fresh then World.fresh Shape.small 1700000000 Limits.small {} s.limit s.resetPage
    else { World.initial Shape.small 1700000000 Limits.small {} s.limit with resetPage := s.resetPage }
  let mut w : SyncWorld := { main, rstore := { RStore.ofStore main.store with spaces := oneRunSpaces } }
  let initial := snapshot w
  let mut frames := #[]
  for event in s.events do
    let next := event.choice.bind w.next
    w := next.getD w
    frames := frames.push (toJson (next.isSome, snapshot w))
  return Json.mkObj [("initial", initial), ("frames", toJson frames)]

private def writeEvent (w : World) (c : Option Choice) : Json :=
  match c with
  | some (.perform i) => match w.effects[i]? with
    | some (.commit ..) => toJson "account"
    | _ => Json.null
  | some (.extPerform i) => match w.extEffects[i]? with
    | some (.commit ..) => toJson "extension"
    | _ => Json.null
  | some (.chPerform i) => match w.chan.effects[i]? with
    | some (.commit _ p) => toJson ("channel", p.hole.isSome)
    | _ => Json.null
  | some (.commitAccountReset i) => toJson ("reset", w.accountResetAnswers[i]?.map (·.2.1))
  | some (.commitFirstLaunch _) => toJson "login"
  | _ => Json.null

private def finalView (w : SyncWorld) : Json :=
  let h := (w.hist.at w.rstore).project (oneChats w.rstore w.main.server)
  let live := (oneFacts w.rstore w.main.server).filter fun f => w.main.chan.left.all fun c => f.chat.peer != .channel ⟨c⟩
  let proj := (w.hist.at w.rstore).project (live.map (·.chat))
  let rows := live.map fun f =>
    let s := f.chat.history
    Json.arr #[toJson f.chat.chat.server,toJson s.stored,toJson s.holes,toJson s.synced,toJson s.unverified,
      toJson f.chat.chat.reconciles,toJson f.cleared,toJson f.chat.next,toJson s.behind.length]
  Json.mkObj [
    ("end",snapshot w true),("choice",toJson (w.main.quiescentChoice?.map reprStr)),
    ("head",toJson (w.view.next.map fun p => inputView p.input)),("held",toJson w.view.held),
    ("views",toJson (h.viewing.map fun v => (v.1,(h.store v.1).holesIn v.2))),
    ("left",toJson (w.main.chan.left.map fun c => histKey (.channel ⟨c⟩))),
    ("chats",toJson rows),("answers",toJson (proj.answered.map (·.ids))),
    ("deleted",toJson (proj.deleted.map fun d => Json.arr #[toJson d.2,toJson (proj.serverIds d.1),toJson (proj.store d.1).stored])),
    ("rs",toJson (w.rs.chats.map fun c => Json.arr #[toJson c.localMark,toJson c.server,toJson c.pending.isSome])),
    ("rf",toJson (w.rf.chats.map fun c => Json.arr #[toJson c.gen,toJson c.settled,toJson c.pending.isSome])),
    ("rx",toJson (w.rx.entries.map (·.owed.isSome))),
    ("out",toJson [w.ob.changes.length,w.ob.stored.length])]

private def seeded (args : List String) : Json := Id.run do
  let seed := args[1]!.toNat!
  let mode := args[2]!
  let limit := args[3]!.toNat?
  let page := args[4]!.toNat!
  let limits : Limits := { differenceSlice := 2, channelDifferenceTooLong := 5, channelTooLongMessages := 2 }
  let main := if mode == "fresh" then World.fresh Shape.small 1700000000 limits {} limit page
    else { World.initial Shape.small 1700000000 limits {} limit with resetPage := page }
  let mut w : SyncWorld := if mode == "moves" then {main} else {main,rstore := {RStore.ofStore main.store with spaces := oneRunSpaces}}
  let mut rng : Rng := ⟨seed.toUInt64⟩
  let mut frames := #[snapshot w true]
  let mut events := #[]
  for _ in [:args[5]!.toNat!] do
    let before := w
    let history := mode == "history" && (rng.below 2).value == 0
    if mode == "history" then rng := (rng.below 2).rng
    let state := rng.state
    let mut picked : Option Choice := none
    if history then
      let (c,next) := w.randomHistory rng
      w := (c.bind fun x => w.next (.hs x)).getD w
      rng := next
    else
      let (after,next,_,c) := w.randomStep rng args[6]!.toNat! (mode == "overtake")
      w := after
      rng := next
      picked := c
    let moved := if mode == "moves" then toJson (reprStr w.prio,reprStr w.glue) else Json.null
    events := events.push (Json.arr #[toJson (if history then none else some state.toNat),writeEvent before.main picked,moved,toJson (w.view.next.map fun p => inputView p.input)])
    frames := frames.push (snapshot w true)
  let fuel := args[7]!.toNat!
  let q := w.quiesce (4*w.main.bound+4*w.glue.timers.length+2*w.main.pages.length+2*w.chainEnds.length+16+fuel)
  let v := q.revalidateQ false fuel
  let ended := v.quiesce (4*v.main.bound+4*v.glue.timers.length+16+fuel)
  return Json.arr #[.arr frames,.arr events,finalView ended]

def main (args : List String) : IO Unit := do
  for arg in args do
    if arg.startsWith "seed:" then
      IO.println (seeded (arg.splitOn ":")).compress
      continue
    let .ok script := (Json.parse arg).bind (fromJson? (α := Script))
      | throw (IO.userError "Invalid world script")
    IO.println (replay script).compress
