import Lean
import Model.HoleStoreRun
import Model.SyncWorld

open Lean Model SyncCore SyncCore.History

deriving instance FromJson, ToJson for Token, RequestError, HChat, HStore, MsgSpaces
deriving instance FromJson, ToJson for Key, Direction, SyncCore.History.Shape, Entry, Bounds, Source, Plan, PageRec
deriving instance FromJson, ToJson for ChannelResetHow, HChoice
deriving instance FromJson for HoleMsg, HoleRunConfig, HoleOp
deriving instance ToJson for Answer, CommitResult, Input, Effect, Stage, Fill, Waiting, State, HistoryWorld
deriving instance FromJson for Peer, Model.Message, LogEvent, LogEntry
deriving instance ToJson for AccountState, Channels.ChannelState

private inductive Selection where
  | deleteAt (peer index : Nat)
  | gapEven (peer lo hi : Nat)
  | gapLast (peer width : Nat)
  | toggleView (peer : Nat) (sp : Space)
  | foreignAt (peer reverseIndex : Nat)
  | linkAt (peer : Nat) (sp : Space) (reverseIndex : Nat)
  | resetPastAt (peer reverseIndex : Nat)
  | channelResetAt (peer reverseIndex mode : Nat) (preferDrop : Bool)
  | tooLongModulo (peer divisor residue : Nat)
  deriving FromJson

private def select (w : HistoryWorld) : Selection → Option HChoice
  | .deleteAt p i => some (.delete p ((w.serverIds p).getD i 0))
  | .gapEven p lo hi => some (.gap p lo hi ((w.serverIds p).filter fun id => lo ≤ id && id ≤ hi && id % 2 == 0))
  | .gapLast p width => (w.serverIds p).getLast?.map fun top => .gap p (top - width) top [top]
  | .toggleView p sp => some (if w.viewing.contains (p,sp) then .viewOff p sp else .viewOn p sp)
  | .foreignAt p i =>
    let ids := w.serverIds p
    some (.foreignWrite p (ids.getD (ids.length - 1 - i) 0))
  | .linkAt p sp i =>
    let ids := w.serverIn p sp
    some (.link p sp (ids.getD (ids.length - 1 - i) 0))
  | .resetPastAt p i =>
    let ids := w.serverIds p
    some (.resetPast p (ids.getD (ids.length - 1 - i) 0))
  | .channelResetAt p i mode preferDrop =>
    let ids := w.serverIds p
    let top := ids.getD (ids.length - 1 - i) 0
    let how := if preferDrop && ids.all (w.store p).behind.contains then .dropAnchor
      else match mode with
      | 0 => .unlisted | 1 => .past top | 2 => .atAnswer top | 3 => .ahead top | 4 => .fresh top | _ => .dropAnchor
    some (.channelReset p how)
  | .tooLongModulo p d r => some (.tooLong p ((w.serverIds p).filter fun id => id % d == r))

private inductive Move where
  | next (choice : HChoice)
  | commit (token : Token) (plan : Plan Token)
  | drain (candidates : List (HChoice × Bool)) (limit : Nat)
  | selectMove (selection : Selection)
  | kill
  | launch
  | views (views : List (Nat × Space))
  | clearShown
  | mark
  | drainSpace (candidates : List (HChoice × Bool)) (limit : Nat) (peer : Nat) (sp : Space)
  deriving FromJson

private structure WorldInput where
  chats : List HChat
  stores : List (Nat × HStore)
  nextId : Nat
  spaces : List (Nat × MsgSpaces)
  launched : Bool
  viewing : List (Nat × Space)
  answered : List PageRec
  query : List (Nat × Space)
  trace : Bool
  session : Bool
  moves : List Move
  deriving FromJson

private def expand (w : HistoryWorld) (action : HChoice × Bool) : List HChoice :=
  if !action.2 then [action.1]
  else match action.1 with
  | .deliver _ => (List.range w.inbox.length).map HChoice.deliver
  | .perform _ => (List.range w.effects.length).map HChoice.perform
  | .answer _ => (List.range w.requests.length).map HChoice.answer
  | .confirmAnswer _ => (List.range w.confirms.length).map HChoice.confirmAnswer
  | .fire _ => (List.range w.timers.length).map HChoice.fire
  | .want .. => w.viewing.map fun (p,sp) => .want p sp
  | .validate .. => w.viewing.map fun (p,sp) => .validate p sp
  | .deliverOwed .. => w.chats.map fun c => .deliverOwed c.peer 0
  | other => [other]

private def frame (w : HViewWorld) (query : List (Nat × Space)) (compact : Bool := false) : Json :=
  let h := w.h
  let state := if compact then Json.mkObj [
    ("chats", toJson h.chats), ("nextId", toJson h.nextId),
    ("gaps", toJson h.gaps), ("viewing", toJson h.viewing), ("sentNewest", toJson h.sentNewest),
    ("answered", toJson h.answered), ("effects", toJson h.effects), ("requests", toJson h.requests)]
    else toJson h
  Json.mkObj [
    ("world", state), ("shown", toJson w.shown),
    ("stores", toJson (w.h.chats.map fun c => (c.peer, w.h.store c.peer))),
    ("queries", toJson (query.map fun (p,sp) => ((p,sp), (w.h.store p).holesIn sp))),
    ("records", toJson (w.h.answered.map fun r => (r.justified, bounds r.entry.direction r.entry.count))),
    ("eligible", toJson (w.h.chats.map fun c => (c.peer, (w.h.store c.peer).toValidate)))]

private def changed [BEq α] [ToJson α] (key : String) (before after : α) : List (String × Json) :=
  if before == after then [] else [(key, toJson after)]

private def delta (before after : HViewWorld) : Json :=
  let a := before.h
  let b := after.h
  let world := changed "chats" a.chats b.chats ++ changed "nextId" a.nextId b.nextId ++
    changed "gaps" a.gaps b.gaps ++ changed "viewing" a.viewing b.viewing ++
    changed "sentNewest" a.sentNewest b.sentNewest ++ changed "answered" a.answered b.answered ++
    changed "effects" a.effects b.effects ++ changed "requests" a.requests b.requests
  let stores := b.chats.filterMap fun c =>
    let s := b.store c.peer
    if a.store c.peer == s then none else some (c.peer,s)
  let records := if a.answered == b.answered then [] else
    [("records", toJson (b.answered.map fun r => (r.justified, bounds r.entry.direction r.entry.count)))]
  Json.mkObj ([("world",Json.mkObj world),("stores",toJson stores)] ++
    changed "shown" before.shown after.shown ++ records)

private def drainWorld (initial : HViewWorld) (candidates : List (HChoice × Bool)) (limit : Nat)
    (trace session : Bool) (rows : Array Json) : HViewWorld × Array Json := Id.run do
  let mut w := initial
  let mut rows := rows
  for _ in [:limit] do
    let some (choice, next) := (candidates.flatMap (expand w.h)).findSome?
      (fun c => (w.next c).map fun next => (c, next)) | break
    if trace then rows := rows.push (Json.arr #[toJson choice, frame w [], frame next []])
    if session then rows := rows.push (Json.arr #[toJson "measured", toJson choice, delta w next])
    w := next
  return (w, rows)

private def world (input : WorldInput) : Json := Id.run do
  let h : HistoryWorld := {
    chats := input.chats, stores := input.stores, nextId := input.nextId,
    spaces := input.spaces, viewing := input.viewing, answered := input.answered }
  let mut w : HViewWorld := { h := if input.launched then h.launched else h }
  let mut accepted := #[]
  let mut rows := if input.session then #[Json.arr #[toJson "initial",Json.null,frame w [] true]] else #[]
  for move in input.moves do
    match move with
    | .next c =>
      let next := w.next c
      accepted := accepted.push next.isSome
      if let some after := next then
        if input.session then rows := rows.push (Json.arr #[toJson "choice", toJson c, delta w after])
        w := after
    | .selectMove spec =>
      if let some c := select w.h spec then
        if let some next := w.next c then
          if input.session then rows := rows.push (Json.arr #[toJson "choice", toJson c, delta w next])
          w := next
    | .commit t p =>
      let next := w.h.commit t p
      w := { h := next, shown := next.updateViews w.shown }
    | .kill =>
      let after := { w with h := w.h.killed }
      if input.session then rows := rows.push (Json.arr #[toJson "environment",Json.null,delta w after])
      w := after
    | .launch =>
      if w.h.core.isNone then
        let after := { w with h := w.h.launched }
        if input.session then rows := rows.push (Json.arr #[toJson "environment",Json.null,delta w after])
        w := after
    | .views views =>
      let after := { w with h := { w.h with viewing := views } }
      if input.session then rows := rows.push (Json.arr #[toJson "environment",Json.null,delta w after])
      w := after
    | .clearShown =>
      let after := { w with shown := [] }
      if input.session then rows := rows.push (Json.arr #[toJson "environment",Json.null,delta w after])
      w := after
    | .mark => if input.session then rows := rows.push (Json.arr #[toJson "boundary", Json.null, Json.null])
    | .drain candidates limit =>
      let (next, report) := drainWorld w candidates limit input.trace input.session rows
      w := next
      rows := report
    | .drainSpace candidates limit peer sp =>
      if !(w.h.serverIn peer sp).isEmpty then
        let (next, report) := drainWorld w candidates limit input.trace input.session rows
        w := next
        rows := report
  return Json.mkObj [("final", frame w input.query), ("accepted", toJson accepted), ("drained", Json.arr rows)]

private inductive StoreMove where
  | tooLong (server : List Nat) (raise : Bool)
  | oldTooLong (server : List Nat) (anchor : Option Nat)
  | reset (forum : Bool)
  | host (op : HoleOp)
  | commitIn (sp : Space) (page : List Nat) (closed : Nat × Nat)
  | replaceStored (stored : List Nat)
  | deliver (ids : List Nat)
  deriving FromJson

private def store (s : HStore) (cfg : HoleRunConfig) (spaces : List (Nat × MsgSpaces))
    (moves : List StoreMove) (query : List Space) : Json :=
  let m (id : Nat) := match spaces.lookup id with | some e => e.spaces | none => cfg.spacesOf id
  let result := moves.foldl (fun s move => match move with
    | .tooLong server raise =>
      let updated := tooLongStoreAll m s server
      if raise then updated.raised else updated
    | .oldTooLong server anchor => { tooLongStore s server with holes := s.holes ++ (tooLongHole anchor server).toList }
    | .reset forum => (channelResetWrite m s .unlisted forum).raised
    | .host op => cfg.apply s op
    | .commitIn sp page closed => commitStoreIn m sp cfg.channel s page [] page closed 0
    | .replaceStored ids => { s with stored := ids }
    | .deliver ids => s.deliverAll m ids) s
  Json.mkObj [("store", toJson result), ("canonical", toJson (cfg.canonical result 10)),
    ("holesIn", toJson (query.map result.holesIn))]

private def peerView : PeerId → Nat × Nat
  | .user id => (0, id.id)
  | .chat id => (1, id.id)
  | .channel id => (2, id.id)

private def dateView : Nat × StoredMessage → Json
  | (id, m) =>
  .arr #[toJson id, toJson (peerView m.peer), toJson m.date, toJson m.editDate]

private def chatView (c : RChat) : Json :=
  Json.mkObj [("stored", toJson c.history.stored), ("dates", toJson (c.dates.map dateView))]

private def stores (s : Store) (r : RStore) : Json :=
  Json.mkObj [
    ("coarse", Json.mkObj [
      ("state", toJson s.state), ("messages", toJson (s.messages.map dateView)),
      ("channels", toJson (s.channels.messages.map fun ((id, msg), record) => (id, dateView (msg, record)))),
      ("channelStates", toJson s.channels.states), ("owed", toJson s.channels.owed)]),
    ("fine", Json.mkObj [
      ("state", toJson r.state), ("chats", toJson (r.chats.map fun (p,c) => (peerView p, chatView c))),
      ("channels", toJson (r.channels.map fun (id,c) => (id, chatView c))),
      ("channelStates", toJson r.channelStates), ("owed", toJson r.owed), ("kept", toJson r.kept),
      ("gone", toJson (r.gone.map fun (p,id) => (peerView p, id)))])]

private def freshRun (seed steps size epoch resetPage : Nat) (d c m : Nat) : Json := Id.run do
  let main := World.fresh Model.Shape.small epoch
    { differenceSlice := d, channelDifferenceTooLong := c, channelTooLongMessages := m } {} none resetPage
  let mut w : SyncWorld := { main, rstore := RStore.ofStore main.store }
  let mut rng : Rng := { state := seed.toUInt64 }
  let mut rows := #[stores w.main.store w.rstore]
  let mut firstLaunchWrites := #[]
  for step in [:steps] do
    let (next, rng', _, choice) := w.randomStep rng size false
    if next.main.store != w.main.store || next.rstore != w.rstore then
      rows := rows.push (stores next.main.store next.rstore)
    if next.main.store != w.main.store then
      if let some (.commitFirstLaunch index) := choice then
        firstLaunchWrites := firstLaunchWrites.push (Json.arr #[
          toJson step, toJson index, toJson w.main.store.state, toJson next.main.store.state])
    w := next
    rng := rng'
  return Json.mkObj [("frames", Json.arr rows), ("firstLaunchWrites", Json.arr firstLaunchWrites), ("steps", toJson steps)]

private def readArg [FromJson α] (args : Array Json) (index : Nat) : Except String α := do
  let some value := args[index]? | throw s!"Missing argument {index}"
  fromJson? value

def observe (input : String) : Except String Json := do
  let args ← (← Json.parse input).getArr?
  let arg {α : Type} [FromJson α] (i : Nat) : Except String α := readArg args i
  match (← arg 0 : String) with
  | "world" => return world (← arg 1)
  | "store" => return store (← arg 1) (← arg 2) (← arg 3) (← arg 4) (← arg 5)
  | "customValidation" =>
    let sp := Space.custom (← arg 1) (← arg 2) (← arg 3)
    return toJson (sp, sp.validated)
  | "uncovered" => return toJson (uncovered (← arg 1) (← arg 2) (← arg 3))
  | "chatWitnesses" =>
    let s : HStore ← arg 1
    let ids : List Nat ← arg 2
    let log : List LogEntry ← arg 3
    return Json.mkObj [("covered", toJson (ids.filter s.inHole)),
      ("logIds", toJson (log.map fun e => (e.pts, e.ids)))]
  | "freshRun" => return freshRun (← arg 1) (← arg 2) (← arg 3) (← arg 4) (← arg 5) (← arg 6) (← arg 7) (← arg 8)
  | name => throw s!"Unknown history observation: {name}"

def main (args : List String) : IO Unit :=
  for input in args do
    match observe input with
    | .ok result => IO.println result.compress
    | .error message => throw (IO.userError message)
