import SyncCore.Types

/-!
The channel domain's boundary (design section 4, the channel sequences; M3 plan decision 2): what it asks the server
for one channel, what comes back, what one channel's transaction writes, and the inputs and effects of
`SyncCore.Channels.State.step`. Each channel is its own domain: its plans are guarded by that channel's state only, so
one channel never rejects another's write or the account's (decision 3). The account's part of a pushed container
goes to the account machine; the host splits a push by domain.
-/

namespace SyncCore.Channels

/-- `ChannelState` as sync decides on it: the channel's pts and the pts a too-long answer left a hole at
(`invalidatedPts`). `synchronizedUntilMessageId` is the history's anchor, which the host's executor keeps; the history
model has it (`HStore.synced`, `HInv.tooLong`). -/
structure ChannelState where
  pts : Nat
  invalidated : Option Nat
  deriving DecidableEq, Repr, Inhabited

inductive Request where
  /-- `updates.getChannelDifference` from `pts` (1 when the channel has no state) with `limit`. -/
  | difference (channel : ChannelId) (pts : Nat) (limit : Nat)
  /-- `messages.getPeerDialogs` for the channel: its reset. -/
  | dialog (channel : ChannelId)
  deriving DecidableEq, Repr, Inhabited

def Request.channel : Request → ChannelId
  | .difference channel _ _ | .dialog channel => channel

inductive Answer (H : Type) where
  /-- `channelDifference` (`channelDifferenceEmpty` alike, with nothing): the pts it ends at, `final`, the server's
  `timeout` (none: 30 s), and what sync reads of its messages and other updates. -/
  | difference (pts : Nat) (final : Bool) (timeout : Option Nat) (messages : Array (MessageRecord H))
      (updates : Array (UpdateRecord H)) (content : H)
  /-- `channelDifferenceTooLong`: the dialog's pts (none when the dialog carries none, C8), its top message id and the
  newest messages it carries. -/
  | tooLong (dialogPts : Option Nat) (top : Option Nat) (timeout : Option Nat) (messages : Array (MessageRecord H))
      (content : H)
  /-- `getPeerDialogs`' dialog for the channel: its pts (none when the answer has no dialog with a pts), its top
  message id and the top message. -/
  | dialog (pts : Option Nat) (top : Option Nat) (messages : Array (MessageRecord H)) (content : H)
  /-- CHANNEL_PRIVATE or CHANNEL_INVALID. -/
  | unavailable
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

inductive PlanOrigin where
  /-- A pushed span prefix. -/
  | push
  | difference
  /-- `channelDifferenceTooLong`: the hole, the top message and the read state (invariant 29). -/
  | tooLong
  /-- A reset's dialog: it also drops the channel from `invalidatedChannels`. -/
  | reset
  deriving DecidableEq, Repr, Inhabited

/-- One channel's transaction: the host builds it from `sources` (the pushed records' or the answer's content), stores
`messages`, applies `updates` in order and writes `state`; a too-long answer or a reset (`hole`, the dialog's top
message id) first deletes the stored ids above the top and leaves a hole below it (over the whole history without a
top). It writes nothing if the channel's state is not `guard` (none: no state), answering what it holds. -/
structure WritePlan (H : Type) where
  origin : PlanOrigin
  channel : ChannelId
  guard : Option ChannelState
  sources : Array H
  messages : Array (MessageRecord H)
  updates : Array (UpdateRecord H)
  hole : Option (Option Nat)
  state : ChannelState
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  | applied
  | rejected (found : Option ChannelState)
  deriving DecidableEq, Repr, Inhabited

/-- One channel's part of a push (`UpdateGroup.ensurePeerHasLocalState`, the channel cases): its records, with
`reachable` false when the store has no access hash for it (`ChannelPollOutcome.noInputChannel`: nothing is asked);
`stored` is the channel's state as the push's snapshot read it. -/
inductive ChannelGroup (H : Type) where
  | updates (channel : ChannelId) (stored : Option ChannelState) (reachable : Bool) (records : Array (UpdateRecord H))
  /-- `updateChannelTooLong`, with its pts if it has one. -/
  | tooLong (channel : ChannelId) (stored : Option ChannelState) (reachable : Bool) (pts : Option Nat)
  deriving DecidableEq, Repr, Inhabited

def ChannelGroup.channel : ChannelGroup H → ChannelId
  | .updates channel .. | .tooLong channel .. => channel

inductive Input (H : Type) where
  /-- A channel's pushed part and the push's source. -/
  | pushed (group : ChannelGroup H) (source : H)
  /-- Reset these channels (`getPeerDialogs`): a committed difference's channels (`fromAccount`, the coordinator's
  context), or those `invalidatedChannels` holds at launch. -/
  | resetAsked (channels : List ChannelId) (fromAccount : Bool)
  /-- The store saw the channel again (a dialog, a new message, joining): an excluded channel is included. -/
  | sighted (channel : ChannelId)
  /-- A view watches the channel (`AccountViewTracker.polledChannel`), or stops. -/
  | watched (channel : ChannelId)
  | unwatched (channel : ChannelId)
  /-- A chat opened on the channel: one poll (the view's first, which is what brings a channel whose pushes were lost
  up to date). -/
  | opened (channel : ChannelId)
  /-- The channel's state as the host read it after another writer may have moved it. -/
  | storeChanged (channel : ChannelId) (stored : Option ChannelState)
  /-- The channel's state as the store holds it, read before a poll or a reset asks (`readState`). -/
  | stateRead (token : Token) (stored : Option ChannelState)
  /-- The answer to the request sent with `token`, and that request (the host knows what it sent): the core takes an
  answer only for the request it runs. -/
  | answered (token : Token) (request : Request) (answer : Answer H)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

/-- The host performs a channel's commits in the order they are emitted; different channels' commits are
independent. -/
inductive Effect (H : Type) where
  /-- Read the channel's state from the store (one row), as the account's poll reads its inputs: what the request asks
  from and what its write is guarded by, whoever else wrote the channel meanwhile. -/
  | readState (token : Token) (channel : ChannelId)
  | send (token : Token) (request : Request)
  | commit (token : Token) (plan : WritePlan H)
  | startTimer (token : Token) (millis : Nat)
  /-- The resets the account's difference asked for have all ended (the coordinator's `cycleEnded`). -/
  | resetsSettled
  deriving DecidableEq, Repr, Inhabited

def Effect.token? : Effect H → Option Token
  | .readState token _ | .send token _ | .commit token _ | .startTimer token _ => some token
  | .resetsSettled => none

inductive PolicyKind where
  | mainApp
  /-- No view polls (the extension has no views). -/
  | notificationExtension
  deriving DecidableEq, Repr, Inhabited

structure Policy where
  /-- `pollChannel`'s limit. -/
  limit : Nat := 100
  kind : PolicyKind := .mainApp
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Channels
