import Model.Answers
import SyncCore.Account.Boundary
import SyncCore.Channels.Boundary

/-!
The model server's values as the core receives them: what the host's classification (design section 4) makes of a
push or an answer, for the account domain. Content is `Unit`: the store model reads only the structured fields.
-/

namespace Model

open SyncCore

def Peer.toPeerId : Peer → PeerId
  | .user id => .user ⟨id⟩
  | .chat id => .chat ⟨id⟩
  | .channel id => .channel ⟨id⟩
  | .selfUser => .user ⟨accountId⟩

def WireMessage.record (m : WireMessage) : MessageRecord Unit :=
  { key := { peer := m.peer.toPeerId, id := m.id }, date := m.date, editDate := m.editDate, content := () }

def LogEvent.kind : LogEvent → UpdateKind Unit
  | .newMessage m => .newMessage m.wire.record
  | .edit m => .edit m.wire.record
  | .delete _ ids => .delete ids

/-- The update a push of the entry carries (`updateNewMessage`, `updateEditMessage`, `updateDeleteMessages`). -/
def LogEntry.update (e : LogEntry) : UpdateRecord Unit :=
  { span := some ⟨e.pts, e.ptsCount⟩, kind := e.event.kind, content := () }

/-- The push of one entry: an `updates` container without seq, holding the entry's update. -/
def LogEntry.group (e : LogEntry) : UpdateGroup Unit := .withPts #[e.update] ()

/-- A difference's `other_updates` entry (`accountUpdates` has taken the channels' notices out). -/
def WireUpdate.record : WireUpdate → UpdateRecord Unit
  | .editMessage m pts ptsCount => { span := some ⟨pts, ptsCount⟩, kind := .edit m.record, content := () }
  | .deleteMessages ids pts ptsCount => { span := some ⟨pts, ptsCount⟩, kind := .delete ids, content := () }
  | _ => { span := none, kind := .other, content := () }

def WireUpdate.isChannelTooLong : WireUpdate → Bool
  | .channelTooLong .. => true
  | _ => false

/-- The account's part of a difference's other updates: the channels' too-long notices go to the channel domain
(`World.tooLongChannels`, the coordinator's context), not into the account's plan. -/
def accountUpdates (updates : Array WireUpdate) : Array WireUpdate := updates.filter (!·.isChannelTooLong)

def WireState.toState (s : WireState) : AccountState := { pts := s.pts, qts := s.qts, date := s.date, seq := s.seq }

/-- The request as the model server takes it: getDifference without `pts_limit`, with the poll's
`pts_total_limit`. -/
def _root_.SyncCore.Account.Request.wire : Account.Request → WireRequest
  | .firstPage .. => .getState
  | .getDifference s limit => .getDifference s.pts none limit s.date s.qts

/-- The answer as the core takes it; none for the kinds the account domain never asks for. -/
def WireAnswer.toAnswer : WireAnswer → Option (Account.Answer Unit)
  | .state s => some (.firstPage s.toState)
  | .differenceEmpty date seq => some (.differenceEmpty date seq ())
  | .difference newMessages otherUpdates wireState =>
    some (.difference (newMessages.map WireMessage.record) ((accountUpdates otherUpdates).map WireUpdate.record)
      wireState.toState ())
  | .differenceSlice newMessages otherUpdates wireState =>
    some (.differenceSlice (newMessages.map WireMessage.record) ((accountUpdates otherUpdates).map WireUpdate.record)
      wireState.toState ())
  | .differenceTooLong pts => some (.differenceTooLong pts)
  | _ => none

/-! ### Channels -/

/-- The channel an entry belongs to, none for the account's. -/
def LogEntry.channel? (e : LogEntry) : Option Nat :=
  match e.event with
  | .newMessage m | .edit m => match m.chat with
    | .channel id => some id
    | _ => none
  | .delete chat _ => match chat with
    | .channel id => some id
    | _ => none

/-- A channel difference's `other_updates` entry. -/
def WireUpdate.channelRecord : WireUpdate → UpdateRecord Unit
  | .editChannelMessage m pts ptsCount => { span := some ⟨pts, ptsCount⟩, kind := .edit m.record, content := () }
  | .deleteChannelMessages _ ids pts ptsCount => { span := some ⟨pts, ptsCount⟩, kind := .delete ids, content := () }
  | _ => { span := none, kind := .other, content := () }

/-- The channels a difference names with `updateChannelTooLong`. -/
def WireAnswer.tooLongChannels : WireAnswer → List Nat
  | .difference _ updates _ | .differenceSlice _ updates _ => updates.toList.filterMap fun
    | .channelTooLong id _ => some id
    | _ => none
  | _ => []

def _root_.SyncCore.Channels.Request.wire : Channels.Request → WireRequest
  | .difference channel pts limit => .getChannelDifference channel.id pts limit
  | .dialog channel => .getPeerDialogs #[.channel channel.id]

def TopMessage.record? : TopMessage → Option (MessageRecord Unit)
  | .message m => some m.record
  | .historyClear .. => none

/-- A channel answer as the core takes it; `peerDialogs` without the channel's dialog gives none (the world decides what
that means for a member). -/
def WireAnswer.toChannelAnswer (channel : Nat) : WireAnswer → Option (Channels.Answer Unit)
  | .channelDifferenceEmpty pts => some (.difference pts true none #[] #[] ())
  | .channelDifference pts final newMessages otherUpdates =>
    some (.difference pts final none (newMessages.map WireMessage.record) (otherUpdates.map WireUpdate.channelRecord) ())
  | .channelDifferenceTooLong dialog newest =>
    -- A top message id of 0 is the model's empty channel: no top, the hole is the whole history.
    some (.tooLong dialog.pts (if dialog.topMessage == 0 then none else some dialog.topMessage) none
      (newest.map WireMessage.record) ())
  | .peerDialogs listed tops _ =>
    (listed.find? (·.peer == .channel channel)).map fun dialog =>
      .dialog dialog.pts (some dialog.topMessage) (tops.filterMap TopMessage.record? |>.filter (·.key.id == dialog.topMessage)) ()
  | _ => none

end Model
