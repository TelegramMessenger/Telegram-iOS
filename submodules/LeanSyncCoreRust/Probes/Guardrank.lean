import Lean
import Model.PriorityWorld
import Model.RefreshWorld

open Lean SyncCore Model

deriving instance FromJson for UserId, ChatId, ChannelId, PeerId, Peer, Mutation, Choice, PChoice
deriving instance FromJson for ReadState.Key, RsOp, RsChat, RsChoice, RChoice, RHChoice
deriving instance FromJson for Outbox.Tag, Outbox.EntryKey, Outbox.Slot, ObChoice, OChoice, OHChoice
deriving instance FromJson for Refresh.Entry, RxChoice, RXChoice

private def fields := Json.mkObj
private def row (values : Array Json) := Json.arr values

private def peer (p : PeerId) : Nat × Nat :=
  match p with
  | .user id => (0, id.id)
  | .chat id => (1, id.id)
  | .channel id => (2, id.id)

private def record (m : Nat × StoredMessage) : Json :=
  row #[toJson m.1, toJson (peer m.2.peer), toJson m.2.date, toJson m.2.editDate]

private def records (ms : List Model.Message) : List Json :=
  ms.map fun m => record (m.id, StoredMessage.ofMessage m)

private def logRows (log : List LogEntry) : List Json :=
  log.map fun e => row #[toJson e.pts, toJson e.event.ctorIdx, toJson e.ids]

private def mainRows (w : World) : Json :=
  let st := w.store
  fields [
    ("pts", toJson (st.state.map (·.pts))), ("serverPts", toJson w.server.pts),
    ("core", toJson w.core.isSome), ("resets", toJson w.owedResets),
    ("local", toJson (st.messages.map record)), ("server", toJson (w.server.chats.flatMap fun c => records c.messages)),
    ("log", toJson (logRows w.server.accountLog)), ("holes", toJson (st.holes.map fun (p,b) => (peer p,b))),
    ("left", toJson w.chan.left),
    ("channels", toJson (w.server.channels.map fun c => fields [
      ("id", toJson c.id), ("pts", toJson ((st.channels.state c.id).map (·.pts))), ("serverPts", toJson c.pts),
      ("local", toJson (st.channels.messages.filterMap fun ((id,m),v) => if id == c.id then some (record (m,v)) else none)),
      ("server", toJson (records c.messages)), ("log", toJson (logRows c.log)),
      ("holes", toJson (st.channels.holes.filterMap fun (id,h) => if id == c.id then some h else none))]))]

private def terminalRows (w : World) : Json :=
  fields [("next", toJson (w.quiescentChoice?.map reprStr)), ("work", toJson w.work),
    ("channelWork", toJson [w.chan.effects.length, w.chan.requests.length, w.chan.inbox.length,
      w.chan.timers.length, w.chan.pushes.length, w.chan.watches.length])]

private def prioView (w : PWorld) : Json :=
  let p := w.prio
  let c := w.main.chan
  fields [("main", mainRows w.main), ("phase", toJson p.phase.ctorIdx),
    ("held", toJson p.held), ("timer", toJson (p.timer.map (·.n))), ("timers", toJson (w.timers.map (·.n))),
    ("committed", toJson p.committed), ("known", toJson p.known), ("hole", toJson p.holeAbove),
    ("page", toJson (p.firstPage.map (·.id))),
    ("rows", toJson ((c.core.map (·.channels)).getD [] |>.map fun (id,r) => row #[
      toJson id.id, toJson r.excluded, toJson (r.running.map reprStr), toJson r.wantReset, toJson r.wantPoll,
      toJson r.held.size])),
    ("heldReads", toJson ((List.range c.effects.length).filter (fun i => w.holds (.chPerform i)))),
    ("requests", toJson (w.main.requests.map reprStr)), ("effects", toJson (w.main.effects.map reprStr)),
    ("chRequests", toJson (c.requests.map fun (t,r) => (t.n, r.ctorIdx, r.channel.id))),
    ("prio", toJson (reprStr p))]

private def rxEffect : Refresh.Effect → Json
  | .send t e h => row #[toJson "send", toJson t.n, toJson e.ctorIdx, toJson h]
  | .startTimer t ms => row #[toJson "timer", toJson t.n, toJson ms]

private def rxMessage : RxMsg → Json
  | .answered t e v => row #[toJson "answer", toJson t.n, toJson e.ctorIdx, toJson v]
  | .failed t => row #[toJson "fail", toJson t.n]
  | .timerFired t => row #[toJson "fire", toJson t.n]

private def rxView (w : RXWorld) : Json :=
  let x := w.rx
  fields [("core", toJson (x.core.map fun c => fields [
      ("held",toJson c.held), ("launched",toJson c.launched), ("next",toJson c.nextToken),
      ("active",toJson c.active), ("inFlight",toJson c.inFlight),
      ("entries",toJson (c.entries.map fun e => row #[toJson e.entry.ctorIdx, toJson e.due,
        toJson (e.inFlight.map (·.n)), toJson e.failures, toJson (e.timer.map (·.n)), toJson e.expired]))])),
    ("entries",toJson (x.entries.map fun e => row #[toJson e.entry.ctorIdx,toJson e.serverVersion,
      toJson e.stored, toJson e.owed])),
    ("held",toJson x.held), ("effects",toJson (x.effects.map rxEffect)),
    ("requests",toJson (x.requests.map fun (t,e) => (t.n,e.ctorIdx))),
    ("inbox",toJson (x.inbox.map rxMessage)), ("timers",toJson (x.timers.map (·.n))),
    ("pushes",toJson (x.pushes.map (·.ctorIdx))),
    ("mainCore", toJson w.main.core.isSome), ("mainPts", toJson (w.main.store.state.map (·.pts))),
    ("resets", toJson w.main.owedResets)]

private def rxFinal (w : RXWorld) : Json :=
  fields [("rx", rxView w), ("main",mainRows w.main), ("terminal",terminalRows w.main)]

private structure Setup where
  shape : String
  date : Nat
  fresh : Bool
  page : Nat
  limit : Option Nat
  deriving FromJson

private def world (s : Setup) : World :=
  let shape := if s.shape == "small" then Shape.small else if s.shape == "account" then Shape.account else Shape.oneChat
  if s.fresh then World.fresh shape s.date Limits.small {} s.limit s.page
  else World.initial shape s.date Limits.small {} s.limit

private inductive PMove where
  | next (choice : PChoice)
  | untilPhaseChanges (fuel : Nat) (candidates : List Choice)
  | quiet (fuel : Nat)
  deriving FromJson

private def advanceP (w : PWorld) : PMove → Option PWorld
  | .next c => w.next c
  | .quiet fuel => some (w.quiesce fuel)
  | .untilPhaseChanges fuel candidates => some (Id.run do
    let mut current := w
    for _ in [:fuel] do
      if current.prio.phase != .catchingUp then break
      let moves := candidates ++ (List.range current.main.chan.effects.length).map Choice.chPerform
      let some next := moves.findSome? (fun c => current.next (.main c)) | break
      current := next
    return current)

private def stalled (w : RXWorld) (c : RxChoice) : Option RXWorld :=
  match c with
  | .deliver i => match w.rx.inbox[i]? with
    | some (.timerFired _) => w.next (.rx c)
    | _ => none
  | .perform _ | .fire _ | .release => w.next (.rx c)
  | _ => none

private def stallOptions (w : RXWorld) : List (RxChoice × RXWorld) :=
  let moves := (List.range w.rx.effects.length).map RxChoice.perform ++ (List.range w.rx.timers.length).map RxChoice.fire ++
    [RxChoice.release] ++ (List.range w.rx.inbox.length).map RxChoice.deliver
  moves.filterMap fun c => (stalled w c).map (c, ·)

private def stallNext (w : RXWorld) : Option (RxChoice × RXWorld) :=
  if w.rx.held then (stalled w .release).map (.release, ·)
  else if !w.rx.effects.isEmpty then (stalled w (.perform 0)).map (.perform 0, ·)
  else if !w.rx.timers.isEmpty then (stalled w (.fire 0)).map (.fire 0, ·)
  else (List.range w.rx.inbox.length).findSome? fun i => (stalled w (.deliver i)).map (.deliver i, ·)

private def stallFrame (choice : RxChoice) (w : RXWorld) : Json :=
  let index := match choice with
    | .perform i | .fire i | .deliver i => some i
    | _ => none
  row #[toJson choice.ctorIdx, toJson index, rxView w]

private def stallTrace (w : RXWorld) (fuel : Nat) : RXWorld × Array Json := Id.run do
  let mut current := w
  let mut frames := #[]
  for _ in [:fuel] do
    let some (choice, next) := stallNext current | break
    current := next
    frames := frames.push (stallFrame choice current)
  return (current, frames)

private inductive XMove where
  | next (choice : RXChoice)
  | quiet (fuel : Nat)
  | fireOwed
  | stall (fuel : Nat)
  deriving FromJson

private def rxMove (w : RXWorld) : XMove → Option (RXWorld × Json)
  | .next c => (w.next c).map fun x => (x, Json.null)
  | .quiet fuel => some (w.quiesce fuel, Json.null)
  | .fireOwed => do
    let i ← w.owedTimer?
    let fired ← w.next (.rx (.fire i))
    let next ← fired.next (.rx (.deliver w.rx.inbox.length))
    return (next, Json.null)
  | .stall fuel =>
    let (next, frames) := stallTrace w fuel
    some (next, toJson frames)

private def playP (w : PWorld) (moves : List PMove) (size : Nat) : Json := Id.run do
  let mut last := w
  let mut frames := #[]
  for move in moves do
    let next := advanceP last move
    last := next.getD last
    frames := frames.push (row #[toJson next.isSome, prioView last, toJson (last.drawnPage size)])
  return fields [("initial",prioView w), ("frames",toJson frames), ("end",terminalRows last.main)]

private def playRx (w : RXWorld) (moves : List XMove) : Json := Id.run do
  let mut last := w
  let mut frames := #[]
  for move in moves do
    let next := rxMove last move
    last := (next.map (·.1)).getD last
    frames := frames.push (row #[toJson next.isSome, rxView last, (next.map (·.2)).getD Json.null])
  return fields [("frames",toJson frames), ("end",rxFinal last)]

private structure HistorySetup where
  peer : Nat
  ids : List Nat
  nextId : Nat
  reconciles : Bool
  deriving FromJson

private inductive HMove where
  | hold
  | release
  | viewOn (peer : Nat) (space : Space)
  | validate (peer : Nat) (space : Space)
  | rawValidate (peer : Nat) (space : Space)
  deriving FromJson

private def history (x : HistorySetup) (moves : List HMove) : Json := Id.run do
  let h : HChat := {peer := x.peer, server := x.ids, reconciles := x.reconciles}
  let start : HistoryWorld := {chats := [h], nextId := x.nextId, stores := []}
  let mut w : HHeldWorld := {h := start.launched}
  let mut results := #[]
  for c in moves do
    let next := match c with
      | .hold => w.next .hold
      | .release => w.next .release
      | .viewOn peer space => w.next (.inner (.viewOn peer space))
      | .validate peer space => w.next (.inner (.validate peer space))
      | .rawValidate peer space => (w.h.next (.validate peer space)).map (fun h => {w with h})
    w := next.getD w
    results := results.push (toJson (next.isSome, w.held))
  return toJson results

private def readHeld (main : World) (chats : List RsChat) (moves : List RHChoice) : Json := Id.run do
  let mut w : RHeldWorld := {w := {main, rs := {chats}}}
  let mut results := #[]
  for c in moves do
    let next := w.next c
    w := next.getD w
    results := results.push (row #[toJson next.isSome, toJson w.held, toJson w.w.rs.core.isSome])
  return toJson results

private def outHeld (main : World) (moves : List OHChoice) : Json := Id.run do
  let mut w : OHeldWorld := {w := {main, ob := {}}}
  let mut results := #[]
  for c in moves do
    let next := w.next c
    w := next.getD w
    results := results.push (row #[toJson next.isSome, toJson w.held, toJson w.w.ob.stored.length,
      toJson w.w.ob.localChanges.length])
  return toJson results

private structure Tape where
  draws : Array Nat
  mainWeights : Array Nat
  refreshWeights : Array Nat
  steps : Nat
  stallSteps : Nat
  size : Nat
  deriving FromJson

private def pick (counts : Nat → Nat) (weights : Array Nat) (kindRoll indexRoll : Nat) : Nat × Nat :=
  let enabled := (List.range weights.size).filterMap fun k =>
    if counts k == 0 then none else some (k, weights[k]!)
  let total := enabled.foldl (fun acc e => acc + e.2) 0
  let kind := pickKind enabled (kindRoll % total)
  (kind, indexRoll % counts kind)

private def mainDraw (w : World) (tape : Tape) (offset : Nat) : Choice :=
  let (k,i) := pick w.choicesOf tape.mainWeights tape.draws[offset]! tape.draws[offset + 1]!
  choiceOf w k i

private def prioritySessions (base : World) (tape : Tape) : Json := Id.run do
  let mut w : PWorld := {main := base}
  let mut offset := 0
  let mut frames := #[]
  for _ in [:tape.steps] do
    let mode := tape.draws[offset]! % 20
    offset := offset + 1
    let choice ←
      if mode == 0 then pure (.firstPage (w.drawnPage tape.size) false : PChoice)
      else if mode == 1 && !w.timers.isEmpty then pure (.fireCap 0)
      else
        let c := mainDraw w.main tape offset
        offset := offset + 2
        pure (.main c)
    w := (w.next choice).getD w
    frames := frames.push (prioView w)
  let final := w.quiesce (2 * w.main.bound + 2 * w.timers.length + 4)
  return fields [("frames",toJson frames),("end",prioView final),("terminal",terminalRows final.main)]

private def refreshSessions (base : World) (tape : Tape) (stall : Bool) : Json := Id.run do
  let mut w : RXWorld := {main := base, rx := RefreshWorld.start}
  let mut offset := 0
  let mut frames := #[]
  for _ in [:tape.steps] do
    let side := tape.draws[offset]! % 2
    let choice := if side == 0 then RXChoice.main (mainDraw w.main tape (offset + 1))
      else
        let (k,i) := pick w.rxChoicesOf tape.refreshWeights tape.draws[offset + 1]! tape.draws[offset + 2]!
        rxChoiceOf k i
    offset := offset + 3
    w := (w.next choice).getD w
    frames := frames.push (rxView w)
  if stall then
    let mut randomized := #[]
    for _ in [:tape.stallSteps] do
      let moves := stallOptions w
      let selection := moves[tape.draws[offset]! % moves.length]?
      offset := offset + 1
      if let some (choice, next) := selection then
        w := next
        randomized := randomized.push (stallFrame choice w)
    let (last, drained) := stallTrace w 2000
    return fields [("frames",toJson frames),("random",toJson randomized),("drained",toJson drained),("end",rxFinal last)]
  let fuel := 2 * w.main.bound + 40 * (w.rx.effects.length + w.rx.requests.length +
    w.rx.inbox.length + w.rx.pushes.length + 10)
  return fields [("frames",toJson frames), ("end",rxFinal (w.quiesce fuel))]

private inductive Probe where
  | priority (setup : Setup) (moves : List PMove) (size : Nat)
  | refresh (setup : Setup) (moves : List XMove)
  | history (setup : HistorySetup) (moves : List HMove)
  | readHeld (setup : Setup) (chats : List RsChat) (moves : List RHChoice)
  | outHeld (setup : Setup) (moves : List OHChoice)
  | priorityTape (setup : Setup) (tape : Tape)
  | refreshTape (setup : Setup) (tape : Tape) (stall : Bool)
  deriving FromJson

private def observe : Probe → Json
  | .priority s moves size => playP {main := world s} moves size
  | .refresh s moves => playRx {main := world s, rx := RefreshWorld.start} moves
  | .history s moves => history s moves
  | .readHeld s chats moves => readHeld (world s) chats moves
  | .outHeld s moves => outHeld (world s) moves
  | .priorityTape s tape => prioritySessions (world s) tape
  | .refreshTape s tape stall => refreshSessions (world s) tape stall

def main (args : List String) : IO Unit := do
  for arg in args do
    let decoded : Except String Probe := (Json.parse arg).bind fromJson?
    match decoded with
    | .ok req => IO.println (observe req).compress
    | .error error => throw (IO.userError error)
