import Lean
import Model.SyncWorld

open Lean Model SyncCore SyncCore.History

deriving instance FromJson, ToJson for MsgSpaces, HStore, HChat, Token
deriving instance FromJson for ChannelResetHow, HChoice
deriving instance FromJson, ToJson for Key, Direction, SyncCore.History.Shape, Entry, Bounds, PageRec, CommitResult
deriving instance FromJson for Plan

private inductive Move where
  | next (choice : HChoice)
  | firstEnabled (choices : List HChoice) (limit : Nat)
  | beginViews
  | commit (token : Nat) (plan : Plan Token)
  deriving FromJson

private structure WorldInput where
  chats : List HChat
  nextId : Nat
  stores : List (Nat × HStore) := []
  launched : Bool := false
  deleted : List (Nat × Nat) := []
  gaps : Nat := 0
  answered : List PageRec := []
  viewing : List (Nat × Space) := []
  spaces : List (Nat × MsgSpaces) := []
  observeViews : Bool := false
  moves : List Move
  deriving FromJson

private def inputRow (input : History.Input Token) : Json :=
  match input with
  | .committed t result => Json.arr #[toJson "committed", toJson t.n, toJson result]
  | other => toJson other.ctorIdx

private def world (i : WorldInput) : Json := Id.run do
  let mut w : HistoryWorld := {
    chats := i.chats, nextId := i.nextId, stores := i.stores,
    deleted := i.deleted, gaps := i.gaps, answered := i.answered, viewing := i.viewing, spaces := i.spaces }
  if i.launched then w := w.launched
  let mut accepted := #[]
  let mut shown := []
  let mut observing := false
  for action in i.moves do
    if let .firstEnabled choices limit := action then
      for _ in [:limit] do
        let expanded := choices.flatMap fun c => match c with
          | .deliver _ => (List.range w.inbox.length).map HChoice.deliver
          | .perform _ => (List.range w.effects.length).map HChoice.perform
          | .answer _ => (List.range w.requests.length).map HChoice.answer
          | .confirmAnswer _ => (List.range w.confirms.length).map HChoice.confirmAnswer
          | .fire _ => (List.range w.timers.length).map HChoice.fire
          | other => [other]
        let some next := expanded.findSome? (fun c => w.next c) | break
        w := next
      continue
    if let .beginViews := action then
      observing := true
      continue
    let next := match action with
      | .firstEnabled .. | .beginViews => none
      | .next c => w.next c
      | .commit t plan => some (w.commit ⟨t⟩ plan)
    accepted := accepted.push next.isSome
    w := next.getD w
    if i.observeViews && observing && next.isSome then shown := w.updateViews shown
  return Json.mkObj [
    ("accepted", toJson accepted), ("chats", toJson w.chats), ("nextId", toJson w.nextId),
    ("stores", toJson (w.chats.map fun c => (c.peer, w.store c.peer))),
    ("gaps", toJson w.gaps), ("spaces", toJson w.spaces), ("deleted", toJson w.deleted), ("shown", toJson shown),
    ("viewing", toJson w.viewing), ("inbox", toJson (w.inbox.map inputRow)),
    ("effects", toJson w.effects.length), ("requests", toJson w.requests.length),
    ("timers", toJson w.timers.length), ("confirms", toJson w.confirms.length)]

private inductive StoreMove where
  | rehole (sp : Space) (channel : Bool) (range closed : Nat × Nat) (reopened : List Nat)
  | setHoles (sp : Space) (ranges : List (Nat × Nat))
  | page (ids : List Nat) (closed : Nat × Nat)
  | close (ids : List Nat) (closed : Nat × Nat) (newest : Nat)
  | foreign (id : Nat)
  | inOrder (ids : List Nat)
  | deliver (ids : List Nat)
  | dialog (reconciles newState : Bool) (top : Nat)
  | pageIn (sp : Space) (ids : List Nat) (closed : Nat × Nat)
  | tooLong (server : List Nat) (count : Nat)
  | dialogsReset (top : Nat) (ids : List Nat)
  | accountResetNoTop
  | topicReset (threads : List Nat)
  | raise
  | commitIn (sp : Space) (channel : Bool) (ids gone page : List Nat) (closed : Nat × Nat) (newest : Nat)
  deriving FromJson

private structure StoreInput where
  store : HStore
  spaces : List (Nat × List Space) := []
  moves : List StoreMove := []
  querySpaces : List Space := []
  thread : Option Nat := none
  deriving FromJson

private def stepStore (m : Nat → List Space) (s : HStore) : StoreMove → HStore
  | .rehole sp ch range closed reopened => s.reholeAfter sp ch range closed reopened
  | .setHoles sp ranges => s.withHolesIn sp ranges
  | .page ids closed => s.storePage ids closed
  | .close ids closed newest => s.closeFill ids closed newest
  | .foreign id => s.storeOutFresh id
  | .inOrder ids => s.deliverInOrder ids
  | .deliver ids => s.deliverAll m ids
  | .dialog reconciles newState top => s.dialogTopAll m reconciles newState top
  | .pageIn sp ids closed => s.storePageIn m sp ids closed
  | .tooLong server count => tooLongStoreAll m s server count
  | .dialogsReset top ids => dialogsResetStoreAll m s top ids
  | .accountResetNoTop => accountResetNoTopAll m s
  | .topicReset threads => s.topicListReset m threads
  | .raise => s.raised
  | .commitIn sp ch ids gone page closed newest => commitStoreIn m sp ch s ids gone page closed newest

private def store (i : StoreInput) : Json :=
  let m := fun id => Space.main :: (i.spaces.lookup id).getD []
  let s := i.moves.foldl (stepStore m) i.store
  Json.mkObj [("store", toJson s), ("ranges", toJson (i.querySpaces.map s.holesIn)),
    ("topicLower", toJson (i.thread.map (s.topicLower m)))]

private structure ValidationInput where
  world : WorldInput
  peer : Nat
  spaces : List Space
  deriving FromJson

private def validation (i : ValidationInput) : Json :=
  let w : HistoryWorld := {
    chats := i.world.chats, nextId := i.world.nextId, stores := i.world.stores,
    viewing := i.world.viewing, spaces := i.world.spaces }
  let s := w.store i.peer
  Json.mkObj [("mainIds", toJson s.toValidate), ("mainEntry", toJson (w.validationEntry i.peer)),
    ("ids", toJson (i.spaces.map (s.toValidateIn w.spacesOf))),
    ("entries", toJson (i.spaces.map (w.validationEntryIn i.peer)))]

deriving instance FromJson for Peer
deriving instance FromJson, ToJson for AccountState, Channels.ChannelState

private structure MessageInput where
  peer : Peer
  id : Nat
  date : Nat
  editDate : Option Nat
  deriving FromJson

private def MessageInput.record (m : MessageInput) : MessageRecord Unit :=
  { key := { peer := m.peer.toPeerId, id := m.id }, date := m.date, editDate := m.editDate, content := () }

private inductive Edit where
  | edit (message : MessageInput)
  | add (message : MessageInput)
  | delete (ids : Array Nat)
  deriving FromJson

private def Edit.record (e : Edit) : UpdateRecord Unit :=
  let kind := match e with
    | .edit m => .edit m.record
    | .add m => .newMessage m.record
    | .delete ids => .delete ids
  { span := none, kind, content := () }

private structure TopInput where
  message : MessageInput
  listed : Bool
  deriving FromJson

private def TopInput.top (i : TopInput) : ResetTop :=
  { peer := i.message.peer.toPeerId, top := some i.message.id,
    message := some (StoredMessage.ofRecord i.message.record), listed := i.listed }

private structure DialogInput where
  channel : Nat
  pts : Nat
  top : TopInput
  deriving FromJson

private inductive Write where
  | account (token : Nat) (guardMissing : Bool) (state : AccountState) (messages : Array MessageInput) (updates : Array Edit)
  | channel (token id : Nat) (guard : Option Channels.ChannelState) (state : Channels.ChannelState)
    (messages : Array MessageInput) (updates : Array Edit) (hole : Option Nat)
  | accountReset (token pts : Nat) (tops : List TopInput) (dialogs : List DialogInput)
  | firstLaunch (token : Nat) (state : AccountState) (tops : List TopInput) (dialogs : List DialogInput)
  | deliverHistory (peer : Peer) (ids : List Nat)
  deriving FromJson

private structure WriteInput where
  fresh : Bool
  moves : List Write
  deriving FromJson

private def applyWrite (w : World) (r : RStore) (input : Write) : Option (World × RStore) := do
  if let .deliverHistory p ids := input then
    return (w, { r with chats := r.chats.map fun (key, c) =>
      (key, if key == p.toPeerId then c.deliverHistory r.spacesOf ids else c) })
  let (before, move) := match input with
    | .account token missing state msgs updates =>
      let plan : Account.WritePlan Unit := {
        origin := .difference, guard := if missing then .noState else .unguarded,
        sources := #[], merges := #[], messages := msgs.map MessageInput.record,
        updates := updates.map Edit.record, updatesDate := none, state := some state }
      ({ w with effects := [.commit ⟨token⟩ plan] }, Choice.perform 0)
    | .channel token id guard state msgs updates hole =>
      let plan : Channels.WritePlan Unit := {
        origin := if hole.isSome then .tooLong else .difference,
        channel := ⟨id⟩, guard, sources := #[], messages := msgs.map MessageInput.record,
        updates := updates.map Edit.record, hole := hole.map some, state }
      ({ w with chan := { w.chan with effects := [.commit ⟨token⟩ plan] } }, .chPerform 0)
    | .accountReset token pts tops dialogs =>
      let ds := dialogs.map fun (d : DialogInput) => (d.channel, d.pts, d.top.top)
      ({ w with
          accountResetAnswers := [(⟨token⟩, pts, tops.map TopInput.top)]
          chan := { w.chan with resetDialogs := [(⟨token⟩, ds)] } }, .commitAccountReset 0)
    | .firstLaunch token state tops dialogs =>
      let ds := dialogs.map fun (d : DialogInput) => (d.channel, d.pts, d.top.top)
      ({ w with
          firstLaunchAnswers := [(⟨token⟩, state, tops.map TopInput.top)]
          chan := { w.chan with resetDialogs := [(⟨token⟩, ds)] } }, .commitFirstLaunch 0)
    | .deliverHistory .. => (w, .perform 0)
  let after ← before.next move
  return (after, r.afterMain before move after)

private def peerView : PeerId → Nat × Nat
  | .user id => (0, id.id)
  | .chat id => (1, id.id)
  | .channel id => (2, id.id)

private def dateView (entry : Nat × StoredMessage) : Json :=
  .arr #[toJson entry.1, toJson (peerView entry.2.peer), toJson entry.2.date, toJson entry.2.editDate]

private def rchat (c : RChat) : Json :=
  Json.mkObj [("history", toJson c.history), ("dates", toJson (c.dates.map dateView))]

private def stores (w : World) (r : RStore) : Json :=
  let s := w.store
  Json.mkObj [
    ("coarse", Json.mkObj [
      ("state", toJson s.state), ("messages", toJson (s.messages.map dateView)),
      ("holes", toJson (s.holes.map fun (p, bound) => (peerView p, bound))),
      ("channels", toJson (s.channels.messages.map fun ((id, msg), record) => (id, dateView (msg, record)))),
      ("channelStates", toJson s.channels.states), ("channelHoles", toJson s.channels.holes), ("owed", toJson s.channels.owed)]),
    ("fine", Json.mkObj [
      ("state", toJson r.state), ("chats", toJson (r.chats.map fun (p,c) => (peerView p, rchat c))),
      ("channels", toJson (r.channels.map fun (id,c) => (id, rchat c))),
      ("channelStates", toJson r.channelStates), ("owed", toJson r.owed), ("kept", toJson r.kept),
      ("gone", toJson (r.gone.map fun (p,id) => (peerView p, id))), ("spaces", toJson r.spaces)])]

private def writes (i : WriteInput) : Except String Json := do
  let mut w := if i.fresh then World.fresh Shape.small 1700000000 Limits.small {} none
    else World.initial Shape.small 1700000000 Limits.small {} none
  let mut r := RStore.ofStore w.store
  let mut frames := #[stores w r]
  for input in i.moves do
    let some (next, fine) := applyWrite w r input | throw "Write move rejected"
    w := next
    r := fine
    frames := frames.push (stores w r)
  return toJson frames

private inductive Probe where
  | history (input : WorldInput)
  | index (input : StoreInput)
  | validation (input : ValidationInput)
  | validated (spaces : List Space)
  | tooLongHole (anchor : Option Nat) (server : List Nat)
  | holeRunStart (ranges : List (Nat × Nat)) (id : Nat)
  | writes (input : WriteInput)
  deriving FromJson

private def observe : Probe → Except String Json
  | .history i => pure (world i)
  | .index i => pure (store i)
  | .validation i => pure (validation i)
  | .validated spaces => pure (toJson (spaces.map Space.validated))
  | .tooLongHole anchor server => pure (toJson (tooLongHole anchor server))
  | .holeRunStart ranges id => pure (toJson (holeRunStart ranges id))
  | .writes i => writes i

def main (args : List String) : IO Unit := do
  for arg in args do
    match ((Json.parse arg).bind (fromJson? (α := Probe))).bind observe with
    | .ok result => IO.println result.compress
    | .error msg => throw (IO.userError msg)
