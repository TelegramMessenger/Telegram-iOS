import Lean
import Model.SyncWorld
import Model.Run

open Lean Model SyncCore

deriving instance FromJson, ToJson for AccountState, Token, Channels.ChannelState
deriving instance FromJson, ToJson for Counters.Kind, Counters.Key, Counters.Request
deriving instance FromJson for UserId, ChatId, ChannelId, PeerId, Peer, Mutation, Choice, CtChoice, PushKind
deriving instance FromJson, ToJson for CounterIndex
deriving instance FromJson for CtChat, CtPush
deriving instance ToJson for RequestError, CtRow, CtAnswer, Counters.Want, Counters.Slot, Counters.Stage, Counters.Op,
  Counters.Waiting, Counters.State, Counters.CommitResult, Counters.Answer, Counters.Plan, Counters.Input, Counters.Effect

private def peerView : PeerId → Nat × Nat
  | .user id => (0, id.id)
  | .chat id => (1, id.id)
  | .channel id => (2, id.id)

private def message (m : Nat × StoredMessage) : Json :=
  .arr #[toJson m.1, toJson (peerView m.2.peer), toJson m.2.date, toJson m.2.editDate]

private def records (xs : List Model.Message) : List Json :=
  xs.map fun m => message (m.id, StoredMessage.ofMessage m)

private def logRows (l : List LogEntry) : List Json :=
  l.map fun e => .arr #[toJson e.pts, toJson e.event.ctorIdx, toJson e.ids]

private def request : Account.Request → Json
  | .firstPage root archive => .arr #[toJson "firstPage", toJson root, toJson archive]
  | .getDifference state limit => .arr #[toJson "difference", toJson state, toJson limit]

private def effect (e : Account.Effect Unit) : Json :=
  match e with
  | .send t r => .arr #[toJson "send", toJson t.n, request r]
  | .startTimer t ms => .arr #[toJson "timer", toJson t.n, toJson ms]
  | .firstLaunchCommit t batch s => .arr #[toJson "install", toJson t.n, toJson batch.n, toJson s]
  | .resetAccount t pts => .arr #[toJson "reset", toJson t.n, toJson pts]
  | _ => .arr #[toJson e.ctorIdx, toJson (e.token?.map (·.n))]

private def accountInput : Account.Input Unit → Json
  | .resetDone t s => .arr #[toJson "resetDone", toJson t.n, toJson s]
  | .answered t a => .arr #[toJson "answered", toJson t.n, toJson a.ctorIdx]
  | i => toJson i.ctorIdx

private def core (s : Account.State Unit) : Json :=
  let running := match s.queue.head?.bind (·.running) with
    | some (.request t r _) => Json.arr #[toJson "request", toJson t.n, request r]
    | some r => toJson r.ctorIdx
    | none => Json.null
  Json.mkObj [("stored", toJson s.stored), ("nextToken", toJson s.nextToken), ("queue", toJson s.queue.length),
    ("status", toJson s.status.ctorIdx), ("running", running)]

private def snapshot (w : World) : Json :=
  let s := w.store
  let c := w.chan
  Json.mkObj [
    ("state", toJson s.state), ("serverPts", toJson w.server.pts), ("core", toJson (w.core.map core)),
    ("ext", toJson (w.ext.map core)), ("effects", toJson (w.effects.map effect)),
    ("requests", toJson (w.requests.map fun (t,r) => (t.n, request r))),
    ("inbox", toJson (w.inbox.map accountInput)), ("timers", toJson (w.timers.map (·.n))),
    ("pushes", toJson w.pushes.length), ("owedResets", toJson w.owedResets), ("nextLegacyId", toJson w.nextLegacyId),
    ("dropToken", toJson w.dropToken), ("dropMark", toJson w.dropMark),
    ("resetRequests", toJson (w.accountResets.map fun (t,p) => (t.n,p))),
    ("resetAnswers", toJson (w.accountResetAnswers.map fun r => (r.1.n,r.2.1))),
    ("launches", toJson (w.firstLaunches.map fun (t,s) => (t.n,s))),
    ("batchPages", toJson w.batchPages.length), ("firstLaunchAnswers", toJson w.firstLaunchAnswers.length),
    ("extEffects", toJson (w.extEffects.map effect)), ("extInbox", toJson (w.extInbox.map accountInput)),
    ("extRequests", toJson (w.extRequests.map fun (t,r) => (t.n, request r))), ("extTimers", toJson w.extTimers.length),
    ("floor", toJson w.floor), ("bound", toJson w.bound),
    ("messages", toJson (s.messages.map message)), ("holes", toJson (s.holes.map fun (p,h) => (peerView p,h))),
    ("server", toJson (w.server.chats.flatMap fun c => records c.messages)), ("log", toJson (logRows w.server.accountLog)),
    ("channelStates", toJson s.channels.states),
    ("channelMessages", toJson (s.channels.messages.map fun ((id,m), v) => (id,message (m,v)))),
    ("channelHoles", toJson s.channels.holes), ("channelOwed", toJson s.channels.owed),
    ("channelServer", toJson (w.server.channels.map fun ch =>
      Json.arr #[toJson ch.id, toJson ch.pts, toJson (records ch.messages), toJson (logRows ch.log)])),
    ("channelCore", toJson (c.core.map reprStr)), ("left", toJson c.left), ("channelPushes", toJson c.pushes.length),
    ("channelWork", toJson (c.core.map fun core => w.server.shape.channels.map fun id =>
      let ch := core.get ⟨id⟩
      Json.arr #[toJson id, toJson (ch.running.map (·.ctorIdx)), toJson ch.wantPoll,
        toJson ch.wantReset, toJson ch.held.size])),
    ("channelEffects", toJson (c.effects.map fun
      | .commit t plan => Json.arr #[toJson "commit", toJson t.n, toJson plan.origin.ctorIdx, toJson plan.guard]
      | e => Json.arr #[toJson e.ctorIdx, toJson (e.token?.map Token.n)])),
    ("channelRequests", toJson c.requests.length), ("channelInbox", toJson c.inbox.length),
    ("channelTimers", toJson c.timers.length), ("watches", toJson c.watches),
    ("pages", toJson (w.pages.map fun p =>
      Json.arr #[toJson p.channel.id, toJson p.stored, toJson p.reachable, toJson p.pts]))]

private inductive WorldMove where
  | next (choice : Choice)
  | storedState (state : AccountState)
  | feedPosition (index : Nat)
  deriving FromJson

private structure WorldInput where
  shape : String
  date : Nat
  slice : Option Nat
  small : Bool
  fresh : Bool
  resetPage : Nat
  limit : Option Nat
  deriving FromJson

private def makeWorld (i : WorldInput) : World :=
  let shape := if i.shape == "one" then Shape.oneChat else if i.shape == "account" then Shape.account else Shape.small
  let limits := if i.small then Limits.small else Limits.standard
  let limits := { limits with differenceSlice := i.slice.getD limits.differenceSlice }
  if i.fresh then World.fresh shape i.date limits {} i.limit i.resetPage
  else { World.initial shape i.date limits {} i.limit with resetPage := i.resetPage }

private def advanceWorld (w : World) : WorldMove → Option World
  | .next c => w.next c
  | .storedState s => some { w with store := { w.store with state := some s } }
  | .feedPosition i => w.pages[i]?.map fun p =>
    ({ w with pages := w.pages.eraseIdx i } : World).chFeed (observeInput p)

private structure Phase (Move : Type) where
  events : List Move
  drain : List Move
  fuel : Nat
  stop : Option String
  deriving FromJson

private def frames {State Move : Type} (advance : State → Move → Option State)
    (view : State → Json) (halt : State → Option String → Bool)
    (initial : State) (phases : List (Phase Move)) : Json := Id.run do
  let mut w := initial
  let mut results := #[]
  for phase in phases do
    let mut explicit := #[]
    for action in phase.events do
      let next := advance w action
      w := next.getD w
      explicit := explicit.push (toJson (next.isSome, view w))
    let start := view w
    let mut drained := #[]
    for _ in List.range phase.fuel do
      if halt w phase.stop then break
      let some (i,next) := (phase.drain.zipIdx).findSome? (fun (move,i) => (advance w move).map (i, ·)) | break
      w := next
      drained := drained.push (toJson (i, view w))
    results := results.push (Json.mkObj [("events", toJson explicit), ("start", start),
      ("drained", toJson drained), ("end", view w)])
  return Json.mkObj [("initial", view initial), ("phases", toJson results)]

private structure CounterInput where
  chats : List CtChat
  running : Bool
  deriving FromJson

private inductive CounterMove where
  | next (choice : CtChoice)
  | launch
  | kill
  | resetListed (peers : List PeerId)
  | applyPush (key : Counters.Key) (push : CtPush)
  | ackHead (key : Counters.Key)
  | seedIndex (key : Counters.Key) (version top count : Nat) (confirmed : Bool) (seen : List Nat)
  | noteKill
  | noteLaunch
  | noteReset (peers : List PeerId)
  deriving FromJson

private def counterAdvance (w : CounterWorld) : CounterMove → Option CounterWorld
  | .next c => w.move c
  | .launch => some w.launched
  | .kill => some w.killed
  | .resetListed peers => some (w.resetListed peers)
  | .applyPush key push => some (w.update key (fun c => CounterWorld.applyPush c push))
  | .ackHead key => do
    let c ← w.chatOf key
    let id ← c.pendingReads.head?
    w.move (.ack key id)
  | .seedIndex key version top count confirmed seen =>
    some (w.update key (fun c => { c with index := some (CounterIndex.resetFrom version top count confirmed seen) }))
  | .noteKill => some (w.noteStats w.killed)
  | .noteLaunch => if w.core.isNone then some (w.noteStats w.launched) else none
  | .noteReset peers => some (w.noteStats (w.resetListed peers))

private def counterView (w : CounterWorld) : Json :=
  Json.mkObj [
    ("chats", toJson (w.chats.map fun c => Json.mkObj [
      ("key", toJson c.key), ("server", toJson c.server), ("top", toJson c.top),
      ("index", toJson c.index), ("pendingReads", toJson c.pendingReads), ("readAll", toJson c.readAll),
      ("excused", toJson c.excused), ("lastEvent", toJson c.lastEvent), ("cleared", toJson c.cleared)])),
    ("uncoveredHits", toJson w.uncoveredHits), ("visible", toJson w.visible), ("seq", toJson w.seq),
    ("core", toJson w.core), ("readyRequest", toJson (w.core.bind Counters.State.nextRequest)),
    ("effects", toJson w.effects.length), ("effectItems", toJson w.effects),
    ("requests", toJson (w.requests.map fun r => (r.1.n,r.2.1))), ("inbox", toJson w.inbox.length),
    ("pushes", toJson (w.pushes.map fun p => Json.arr #[toJson p.key,toJson p.id,toJson p.kind.ctorIdx,toJson p.seq])),
    ("log", toJson w.log), ("timers", toJson w.timers.length), ("timerItems", toJson w.timers),
    ("inboxItems", toJson w.inbox), ("answered", toJson w.answered), ("told", toJson w.told)]

private inductive SyncMove where
  | next (choice : Choice)
  | page (ids : List Nat) (hole : Bool)
  | chain (index : Nat)
  | tick (wall up connected : Nat)
  | run
  | answer (id : Nat)
  | observe (index : Nat)
  | top (peer : Nat) (newState : Bool)
  deriving FromJson

private def syncAdvance (w : SyncWorld) : SyncMove → Option SyncWorld
  | .next c => w.next (.main c)
  | .page ids hole => w.next (.firstPage ids hole)
  | .chain i => w.next (.chainEnd i)
  | .tick wall up connected => w.next (.tick ⟨wall,up,connected⟩)
  | .run => w.next .run
  | .answer id => w.next (.answerPage id)
  | .observe index => w.next (.observe index)
  | .top peer newState => w.next (.hs (.dialogTop peer newState))

private def syncView (w : SyncWorld) : Json :=
  Json.mkObj [("main", snapshot w.main), ("launched", toJson w.glue.launched),
    ("started", toJson w.glue.started), ("launchHold", toJson w.glue.launchHold),
    ("held", toJson w.prio.held), ("phase", toJson w.prio.phase.ctorIdx),
    ("timer", toJson (w.prio.timer.map (·.n))), ("timers", toJson (w.glue.timers.map fun t => (t.token.n,t.due))),
    ("pending", toJson (w.glue.pending.map (fun p => reprStr p.input))),
    ("kept", toJson (w.glue.kept.channelEffects.map reprStr)), ("ends", toJson w.chainEnds),
    ("counter", counterView w.ct), ("fineAccount", toJson (w.rstore.chats.map fun (p,r) => (peerView p,r.history.stored))),
    ("fineChannels", toJson (w.rstore.channels.map fun (id,r) => (id,r.history.stored))),
    ("historyPeers", toJson ((oneChats w.rstore w.main.server).map (·.chat.peer)))]

private def refusal (page named : Nat) (left : List Nat) : Json :=
  let t : Token := ⟨0⟩
  let e : History.Entry := default
  let entry := { e with key := { e.key with peer := page } }
  let p := { (default : PageRec) with token := t, entry }
  let h : OneHistory := { world := {
    chats := [], nextId := 0, stores := [], gaps := 1,
    answered := [p], confirms := [(t, some t, named, [])] } }
  toJson ((h.refused left (.confirmAnswer 0)).map reprStr)

deriving instance FromJson for ChatList.HoleIndex, ClDialog, TopicList.TopicIndex, TlTopic, ReadState.Key, RsOp, RsChat
deriving instance FromJson for Refs.Kind, Refs.Key, Outbox.Tag, Outbox.EntryKey, Outbox.Slot, Refresh.Entry
deriving instance FromJson for ClChoice, TlChoice, RsChoice, ObChoice, RfChoice, RxChoice

private structure ProjectionInput where
  world : WorldInput
  dialogs : List ClDialog
  nextDialogDate : Nat
  topics : List TlTopic
  nextTopicDate : Nat
  reads : List RsChat
  refs : List (Refs.Key × Nat × Nat)
  counters : List CtChat
  deriving FromJson

private inductive ProjectMove where
  | main (choice : Choice)
  | answer (id : Nat)
  | observe (index : Nat)
  | cl (choice : ClChoice)
  | tl (choice : TlChoice)
  | rs (choice : RsChoice)
  | ob (choice : ObChoice)
  | rf (choice : RfChoice)
  | rx (choice : RxChoice)
  | ct (choice : CtChoice)
  deriving FromJson

private def projected (w : SyncWorld) (c : Choice) : List (Option String) :=
  [w.cWorld.next (.main c) |>.map reprStr, w.tWorld.next (.main c) |>.map reprStr,
    w.rWorld.next (.main c) |>.map reprStr, w.oWorld.next (.main c) |>.map reprStr,
    w.fWorld.next (.main c) |>.map reprStr, w.rxWorld.next (.main c) |>.map reprStr,
    w.uWorld.next (.main c) |>.map reprStr]

private def projectStep (w : SyncWorld) : ProjectMove → Option SyncWorld × List (Option String)
  | .main c => (w.next (.main c), projected w c)
  | .answer id => (w.next (.answerPage id), projected w (.recordPage id))
  | .observe i => (w.next (.observe i), projected w (.observe i))
  | .cl c => (w.next (.cl c), [w.cWorld.next (.cl c) |>.map reprStr])
  | .tl c => (w.next (.tl c), [w.tWorld.next (.tl c) |>.map reprStr])
  | .rs c => (w.next (.rs c), [w.rWorld.next (.rs c) |>.map reprStr])
  | .ob c => (w.next (.ob c), [w.oWorld.next (.ob c) |>.map reprStr])
  | .rf c => (w.next (.rf c), [w.fWorld.next (.rf c) |>.map reprStr])
  | .rx c => (w.next (.rx c), [w.rxWorld.next (.rx c) |>.map reprStr])
  | .ct c => (w.next (.ct c), [w.uWorld.next (.ct c) |>.map reprStr])

private def projectionView (w : SyncWorld) : Json :=
  let empty : SyncWorld := { main := w.main }
  Json.mkObj [
    ("projects", toJson [reprStr w.cWorld, reprStr w.tWorld, reprStr w.rWorld, reprStr w.oWorld,
      reprStr w.fWorld, reprStr w.rxWorld, reprStr w.uWorld]),
    ("cores", toJson [w.cl.core.isSome, w.tl.core.isSome, w.rs.core.isSome, w.ob.core.isSome,
      w.rf.core.isSome, w.rx.core.isSome, w.ct.core.isSome]),
    ("domains", toJson [reprStr w.cl, reprStr w.tl, reprStr w.rs, reprStr w.ob, reprStr w.rf, reprStr w.rx, reprStr w.ct]),
    ("outside", toJson (reprStr { w with
      cl := empty.cl, tl := empty.tl, rs := empty.rs, ob := empty.ob,
      rf := empty.rf, rx := empty.rx, ct := empty.ct }))]

private def project (i : ProjectionInput) (moves : List ProjectMove) : Json := Id.run do
  let mut w : SyncWorld := {
    main := makeWorld i.world, cl := { dialogs := i.dialogs, nextDate := i.nextDialogDate },
    tl := { topics := i.topics, nextDate := i.nextTopicDate }, rs := { chats := i.reads },
    rf := { chats := i.refs.map fun (key, settled, gen) => { key, settled, gen } },
    ct := { chats := i.counters } }
  let initial := projectionView w
  let mut rows := #[]
  for move in moves do
    let (next, direct) := projectStep w move
    w := next.getD w
    rows := rows.push (Json.arr #[toJson next.isSome, toJson direct, projectionView w])
  return Json.mkObj [("initial", initial), ("rows", toJson rows)]

private inductive Probe where
  | account (input : WorldInput) (phases : List (Phase WorldMove))
  | counter (input : CounterInput) (phases : List (Phase CounterMove))
  | integrated (input : WorldInput) (fine : Bool) (phases : List (Phase SyncMove))
  | peers (peers : List Peer)
  | translated (input : WorldInput) (chat : Peer) (id : Nat)
  | launchRequest
  | classification (choices : List Choice)
  | refusal (page named : Nat) (left : List Nat)
  | project (input : ProjectionInput) (moves : List ProjectMove)
  deriving FromJson

private def observe : Probe → Json
  | .account i p => frames advanceWorld snapshot
      (fun w stop => if stop == some "request" then !w.requests.isEmpty
        else if stop == some "reset" then !w.accountResets.isEmpty else false) (makeWorld i) p
  | .counter i p => frames counterAdvance counterView
      (fun w stop => stop == some "request" && !w.requests.isEmpty)
      { chats := i.chats, core := if i.running then some Counters.initial else none } p
  | .integrated i fine p =>
    let w := makeWorld i
    frames syncAdvance syncView (fun _ _ => false) {
      main := w,
      rstore := if fine then RStore.ofStore w.store else { state := none } } p
  | .peers peers => toJson (peers.map fun p => peerView p.toPeerId)
  | .translated i chat id =>
    let s := ((makeWorld i).server.receive chat none).1
    Json.arr #[toJson ((s.record id).map fun m => message (id,m)),
      toJson ((s.accountMessage? id).map fun m => message (id,StoredMessage.ofRecord m.wire.record))]
  | .launchRequest => request Account.Request.firstLaunchBatch
  | .classification choices => toJson (choices.map Choice.quiescent)
  | .refusal page named left => refusal page named left
  | .project i moves => project i moves

private inductive StreamInput where
  | world (input : WorldInput)
  | counters (input : CounterInput)
  | worldMoves (moves : List WorldMove)
  | counterMoves (moves : List CounterMove)
  deriving FromJson

private def stream : IO Unit := do
  let stdin ← IO.getStdin
  let stdout ← IO.getStdout
  let mut w : Option World := none
  let mut c : Option CounterWorld := none
  repeat
    let line ← stdin.getLine
    if line.isEmpty then break
    let .ok input := (Json.parse line).bind (fromJson? (α := StreamInput)) | throw (IO.userError "Invalid stream input")
    let result ← match input with
      | .world i =>
        let initial := makeWorld i
        w := some initial
        pure (snapshot initial)
      | .counters i =>
        let initial : CounterWorld := { chats := i.chats, core := if i.running then some Counters.initial else none }
        c := some initial
        pure (counterView initial)
      | .worldMoves moves =>
        let some before := w | throw (IO.userError "Missing world input")
        let next := moves.findSome? (advanceWorld before)
        w := some (next.getD before)
        pure (Json.arr #[toJson next.isSome, snapshot (next.getD before)])
      | .counterMoves moves =>
        let some before := c | throw (IO.userError "Missing counter input")
        let next := moves.findSome? (counterAdvance before)
        c := some (next.getD before)
        pure (Json.arr #[toJson next.isSome, counterView (next.getD before)])
    stdout.putStrLn result.compress
    stdout.flush

def main (args : List String) : IO Unit := do
  if args == ["stream"] then
    stream
    return
  for arg in args do
    match (Json.parse arg).bind (fromJson? (α := Probe)) with
    | .ok p => IO.println (observe p).compress
    | .error e => throw (IO.userError e)
