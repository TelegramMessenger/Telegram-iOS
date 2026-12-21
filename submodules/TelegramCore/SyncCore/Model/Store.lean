import Model.Translate
import SyncCore.Channels.Boundary

/-!
The store model (design section 7, `Model/Store`): the account state and the account domain's messages, as Postbox
holds them for this domain. A commit is one transaction that checks its guard first (`ReplayRejection.verify`); an
edit replaces a stored message only (`applyEditMessage` stores nothing for a message it does not have).
-/

namespace Model

open SyncCore

structure StoredMessage where
  peer : PeerId
  date : Nat
  editDate : Option Nat
  deriving DecidableEq, Repr, Inhabited

def StoredMessage.ofRecord (r : MessageRecord H) : StoredMessage :=
  { peer := r.key.peer, date := r.date, editDate := r.editDate }

def StoredMessage.ofMessage (m : Message) : StoredMessage :=
  { peer := m.chat.toPeerId, date := m.date, editDate := m.editDate }

/-- The server's message `id` (account-wide) as the store would hold it. -/
def Server.record (server : Server) (id : Nat) : Option StoredMessage :=
  (server.accountMessage? id).map StoredMessage.ofMessage

/-- The channel domain's part of the store: each channel's state, its messages by channel and id, its holes, and the
channels owed a reset (`invalidatedChannels`, which survives a kill). -/
structure ChannelStore where
  states : List (Nat × Channels.ChannelState) := []
  messages : List ((Nat × Nat) × StoredMessage) := []
  /-- History of a channel the store does not vouch for: every id below the bound, or every id without one. A reset or
  a too-long answer makes them. -/
  holes : List (Nat × Option Nat) := []
  owed : List Nat := []
  deriving DecidableEq, Repr, Inhabited

structure Store where
  state : Option AccountState
  /-- By account-wide id, one entry per id. -/
  messages : List (Nat × StoredMessage)
  /-- History the store does not vouch for, per chat: every id below the bound, or every id without one. Only the
  account reset makes them (the first launch's too), and nothing fills them before history moves into the core (M5). -/
  holes : List (PeerId × Option Nat) := []
  channels : ChannelStore := {}
  deriving DecidableEq, Repr, Inhabited

/-- A store no first launch has written yet (M8a): no state, no message, no hole, nothing of channels. -/
def FreshStore (store : Store) : Prop :=
  store.state = none ∧ store.messages = [] ∧ store.holes = [] ∧ store.channels = {}

def FreshStore.b (store : Store) : Bool :=
  store.state.isNone && store.messages.isEmpty && store.holes.isEmpty && store.channels == {}

def Store.message (store : Store) (id : Nat) : Option StoredMessage :=
  (store.messages.find? (·.1 == id)).map (·.2)

/-- The stored pts, 0 without a state. -/
def Store.pts (store : Store) : Nat := (store.state.map (·.pts)).getD 0

def Store.erase (store : Store) (id : Nat) : Store :=
  { store with messages := store.messages.filter (·.1 != id) }

def Store.put (store : Store) (r : MessageRecord H) : Store :=
  { store with messages := (r.key.id, StoredMessage.ofRecord r) :: (store.erase r.key.id).messages }

def Store.edit (store : Store) (r : MessageRecord H) : Store :=
  if (store.message r.key.id).isSome then store.put r else store

def Store.applyUpdate (store : Store) (u : UpdateRecord H) : Store :=
  match u.kind with
  | .newMessage r => store.put r
  | .edit r => store.edit r
  | .delete ids => ids.foldl Store.erase store
  | .webPage | .other => store

/-- The plan's writes, unguarded: its messages, its updates in order, then its state. -/
def Store.apply (store : Store) (plan : Account.WritePlan H) : Store :=
  let content := plan.updates.foldl Store.applyUpdate (plan.messages.foldl Store.put store)
  match plan.state with
  | some state => { content with state := some state }
  | none => content

/-- Id `id` of chat `peer` is in one of the store's holes. -/
def Store.inHole (store : Store) (peer : PeerId) (id : Nat) : Bool :=
  store.holes.any fun hole => hole.1 == peer && hole.2.all (id < ·)

/-- A chat's top as the reset's dialogs answer gives it: the top id (none for a chat without one) and the message to
store (none for a cleared chat's history-clear top). `listed`: the answer's first page lists the chat (M8a); one it
leaves out is the server's top as of the answer, which the app never learns: the model's bound for the chat's hole. -/
structure ResetTop where
  peer : PeerId
  top : Option Nat
  message : Option StoredMessage
  listed : Bool := true
  deriving DecidableEq, Repr, Inhabited

/-- The highest id the store holds in chat `peer`, 0 without one. -/
def Store.maxStoredId (store : Store) (peer : PeerId) : Nat :=
  store.messages.foldl (fun acc m => if m.2.peer == peer then max acc m.1 else acc) 0

/-- The hole the reset leaves in a chat: below a listed chat's top (over its whole history without a top); in a chat
the page leaves out, over every id up to the higher of its top and its newest stored id. Postbox's hole there is the
whole history, cut above at the first message stored after (`addMessages`' `.UpperHistoryBlock`), and every message
created after the answer has a higher id: this hole is part of that one, so what the model claims of the store outside
its holes, Postbox's store has too. -/
def ResetTop.hole (store : Store) (t : ResetTop) : PeerId × Option Nat :=
  if t.listed then (t.peer, t.top) else (t.peer, some (max (t.top.getD 0) (store.maxStoredId t.peer) + 1))

/-- Deletes the chat's stored ids above its top, every one of them without a top (the ghost tail,
`storedCloudMessagesAboveTopMessages`). -/
def Store.dropGhostTail (store : Store) (t : ResetTop) : Store :=
  { store with messages := store.messages.filter fun m => !(m.2.peer == t.peer && t.top.all (· < m.1)) }

/-- The chat's top stored; a cleared chat's top id holds the history-clear service message, which the model (as the
truth server's oracle) counts as absent, so whatever the store held under that id goes. -/
def Store.putTop (store : Store) (t : ResetTop) : Store :=
  match t.top, t.message with
  | some id, some m => { store with messages := (id, m) :: (store.messages.filter (·.1 != id)) }
  | some id, none => { store with messages := store.messages.filter (·.1 != id) }
  | none, _ => store

/-- The account reset's write (`_internal_resetAccountState`, one transaction): each listed chat's ghost tail deleted,
its top stored and a hole below it (over its whole history without a top), every other chat under its hole
(`ResetTop.hole`), then the stored pts becomes `pts`, qts, date and seq kept. -/
def Store.resetTo (store : Store) (tops : List ResetTop) (pts : Nat) : Store :=
  let written := tops.foldl (fun s t => if t.listed then (s.dropGhostTail t).putTop t else s) store
  { written with holes := written.holes ++ tops.map (ResetTop.hole store),
                 state := store.state.map fun s => { s with pts } }

/-- The account reset's write when the store's pts is past the answer's (the core path keeps the higher pts,
`keepsHigherStoredPts`: another writer moved the account past the answer while the reset ran): the stored pts kept, each
listed chat's top stored with nothing above it deleted (that writer may have stored newer messages, or deleted the top
since: its next fill confirms it), and every chat, listed or not, under a hole over every id up to the higher of its top
and its newest stored id (Postbox's whole hole, which in-order delivery from the kept pts clears only above the chat's
anchor at its newest stored message). -/
def Store.resetPastTo (store : Store) (tops : List ResetTop) : Store :=
  let written := tops.foldl (fun s t => if t.listed then s.putTop t else s) store
  { written with holes := written.holes ++ tops.map fun t => (t.peer, some (max (t.top.getD 0) (store.maxStoredId t.peer) + 1)) }

/-- The account reset's write of the account's part: past the answer's pts (`resetPastTo`) or not (`resetTo`). -/
def Store.accountResetWrite (store : Store) (tops : List ResetTop) (pts : Nat) : Store :=
  if pts < store.pts then store.resetPastTo tops else store.resetTo tops pts

/-- A first launch's write (M8a: `_internal_resetAccountState(…, installing:)`): the reset's, installing the whole
`state` (getState's answer) into a store without one. -/
def Store.firstLaunchTo (store : Store) (tops : List ResetTop) (state : AccountState) : Store :=
  { store.resetTo tops state.pts with state := some state }

def _root_.SyncCore.StateGuard.holds (guard : StateGuard) (state : Option AccountState) : Bool :=
  match guard with
  | .unguarded => true
  | .noState => state.isNone
  | .state s => state == some s

structure Committed where
  store : Store
  result : Account.CommitResult Unit
  deriving DecidableEq, Repr, Inhabited

/-- One transaction: nothing unless the guard holds; events when it wrote a message or an update. -/
def Store.commit (store : Store) (plan : Account.WritePlan Unit) : Committed :=
  if plan.guard.holds store.state then
    { store := store.apply plan,
      result := .applied (if plan.messages.isEmpty && plan.updates.isEmpty then none else some ()) false }
  else { store, result := .rejected store.state }

/-! ### Channels -/

namespace ChannelStore

def state (cs : ChannelStore) (ch : Nat) : Option Channels.ChannelState := cs.states.lookup ch

def setState (cs : ChannelStore) (ch : Nat) (st : Channels.ChannelState) : ChannelStore :=
  { cs with states := (ch, st) :: cs.states.filter (·.1 != ch) }

def message (cs : ChannelStore) (ch id : Nat) : Option StoredMessage :=
  (cs.messages.find? (·.1 == (ch, id))).map (·.2)

def erase (cs : ChannelStore) (ch id : Nat) : ChannelStore :=
  { cs with messages := cs.messages.filter (·.1 != (ch, id)) }

def put (cs : ChannelStore) (ch : Nat) (r : MessageRecord H) : ChannelStore :=
  { cs with messages := ((ch, r.key.id), StoredMessage.ofRecord r) :: (cs.erase ch r.key.id).messages }

def edit (cs : ChannelStore) (ch : Nat) (r : MessageRecord H) : ChannelStore :=
  if (cs.message ch r.key.id).isSome then cs.put ch r else cs

def applyUpdate (cs : ChannelStore) (ch : Nat) (u : UpdateRecord H) : ChannelStore :=
  match u.kind with
  | .newMessage r => cs.put ch r
  | .edit r => cs.edit ch r
  | .delete ids => ids.foldl (fun cs id => cs.erase ch id) cs
  | .webPage | .other => cs

/-- A too-long answer's or a reset's write: the stored ids above the top go (the ghost tail), every one without a top,
and a hole is left below it. -/
def writeHole (cs : ChannelStore) (ch : Nat) (top : Option Nat) : ChannelStore :=
  { cs with messages := cs.messages.filter (fun m => !(m.1.1 == ch && top.all (· < m.1.2))),
            holes := cs.holes ++ [(ch, top)] }

/-- The plan's writes, unguarded: the hole, its messages, its updates in order, its state; a reset's commit also
clears the channel's owed reset. -/
def apply (cs : ChannelStore) (plan : Channels.WritePlan H) : ChannelStore :=
  let ch := plan.channel.id
  let holed := match plan.hole with
    | some top => cs.writeHole ch top
    | none => cs
  let content := plan.updates.foldl (fun cs u => cs.applyUpdate ch u) (plan.messages.foldl (fun cs r => cs.put ch r) holed)
  let written := content.setState ch plan.state
  match plan.origin with
  | .reset => { written with owed := written.owed.filter (· != ch) }
  | _ => written

/-- One transaction, guarded by the channel's state alone. -/
def commit (cs : ChannelStore) (plan : Channels.WritePlan H) : ChannelStore × Channels.CommitResult :=
  if cs.state plan.channel.id == plan.guard then (cs.apply plan, .applied)
  else (cs, .rejected (cs.state plan.channel.id))

/-- The highest id the store holds in channel `ch`, 0 without one. -/
def maxStoredId (cs : ChannelStore) (ch : Nat) : Nat :=
  cs.messages.foldl (fun acc m => if m.1.1 == ch then max acc m.1.2 else acc) 0

/-- The channel's top (`message`, when the answer carries it) stored over whatever the store held under its id. -/
def putTopIn (cs : ChannelStore) (ch : Nat) (top : Option Nat) (message : Option StoredMessage) : ChannelStore :=
  match top, message with
  | some id, some m => { cs with messages := ((ch, id), m) :: (cs.erase ch id).messages }
  | _, _ => cs

/-- The account reset's write of a channel (`_internal_resetAccountState`'s `channelStates`, the core path): one whose
stored pts is past the answer's (another writer committed past the page's pts while the reset ran) keeps its state and
everything it stores, its top stored, under a hole over every id up to the higher of its top and its newest stored id
(the reset's whole hole, cut above the top when nothing is stored above it, as the top's `.UpperHistoryBlock` store cuts
it: posts above the top may be that writer's newer ones); one at the answer's pts gets its top and a
hole below it, its state unchanged; one behind gets its top and a hole below it, the dialog's pts, and `invalidatedPts`
raised to it (never lowered); one without a state (a first launch's every channel, M8a) its top, a hole below it and the
dialog's pts, `invalidatedPts` the dialog's pts only when it stored posts before. Past the answer, a top the store took a
newer write of since the answer (`touched lo hi id`: deleted or edited at a pts in `(lo, hi]`, the answer's pts and the
stored one) is left as the store holds it, as the host's records of recent deletions and edits leave it. A post kept above the top by the host
at or behind the answer is deleted here: this store is coarser than the host's (owner, 2026-12-01, phase C2: C3's finer
store keeps it). -/
def resetChannel (cs : ChannelStore) (ch pts : Nat) (top : Option Nat) (message : Option StoredMessage)
    (touched : Nat → Nat → Nat → Bool) : ChannelStore :=
  match cs.state ch with
  | some current =>
    if pts < current.pts then
      let newest := cs.maxStoredId ch
      let bound := if newest ≤ top.getD 0 then top.getD 0 else newest + 1
      let holed := { cs with holes := cs.holes ++ [(ch, some bound)] }
      if top.any (touched pts current.pts ·) then holed else holed.putTopIn ch top message
    else
      let topped := (cs.writeHole ch top).putTopIn ch top message
      if current.pts == pts then topped
      else topped.setState ch { pts, invalidated := some (max (current.invalidated.getD pts) pts) }
  | none =>
    let stored := cs.messages.any (·.1.1 == ch)
    ((cs.writeHole ch top).putTopIn ch top message).setState ch { pts, invalidated := if stored then some pts else none }

/-- The account reset's write of a channel its page leaves out: its state kept, a hole over every id up to the higher of
its top as of the answer and its newest stored id (as `ResetTop.hole`). -/
def resetUnlisted (cs : ChannelStore) (ch : Nat) (top : Option Nat) : ChannelStore :=
  { cs with holes := cs.holes ++ [(ch, some (max (top.getD 0) (cs.maxStoredId ch) + 1))] }

def inHole (cs : ChannelStore) (ch id : Nat) : Bool :=
  cs.holes.any fun h => h.1 == ch && h.2.all (id < ·)

end ChannelStore

end Model
