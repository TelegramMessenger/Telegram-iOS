import SyncCore.Types

/-!
The account domain's boundary (design section 4, restricted to the account sequence): what it asks the server,
what comes back, what one transaction writes, and the inputs and effects of `SyncCore.Account.State.step`. From M2 the
core owns every kind of today's operation queue: event deliveries, custom operations, the barrier and prebuilt replays
are entries too, and the work whose decisions move later (the interpretation, channel recovery and resolve stages of a
batch, the difference's channel resets, the reset itself) runs as the host's effects, with today's code.
-/

namespace SyncCore.Account

inductive Request where
  /-- The first launch's batch (M8b): `updates.getState`, then the root list's and the archive's top pages
  (`messages.getDialogs`, `rootLimit` and `archiveLimit` dialogs), each sent with `invokeAfterMsg` to the state, so the
  server computes both after the state. -/
  | firstPage (rootLimit archiveLimit : Nat)
  /-- `updates.getDifference` with the state's pts, qts and date and the poll's `pts_total_limit` (none sends no
  limit); the state is also what the answer's write plan is guarded by. -/
  | getDifference (state : AccountState) (ptsTotalLimit : Option Nat)
  deriving DecidableEq, Repr, Inhabited

/-- The batch a first launch sends: the root's first page of 50 and the archive's of 32 (the model's `resetPage` and
`World.archivePage`). -/
def Request.firstLaunchBatch : Request := .firstPage 50 32

/-- A request's answer. A difference carries the host's content (the raw answer), which its plan hands back to the
executor; its message and update records are what the model reads (the host may leave them empty: no row reads
them). -/
inductive Answer (H : Type) where
  /-- The batch's answer: the server's state. Its pages are the host's, held with the batch until its commit. -/
  | firstPage (state : AccountState)
  | differenceEmpty (date seq : Nat) (content : H)
  | difference (messages : Array (MessageRecord H)) (updates : Array (UpdateRecord H)) (state : AccountState)
      (content : H)
  | differenceSlice (messages : Array (MessageRecord H)) (updates : Array (UpdateRecord H)) (state : AccountState)
      (content : H)
  /-- `updates.differenceTooLong`: the server's pts, which the reset installs. -/
  | differenceTooLong (pts : Nat)
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

/-- Which executor a plan is for. -/
inductive PlanOrigin where
  | batch
  | difference
  deriving DecidableEq, Repr, Inhabited

/-- One transaction: store `messages`, interpret `updates` in order, then write `state` (invariant 18). A store whose
state is not `guard`'s writes nothing and answers what it holds. `sources` is the host's content the executor builds
from (a batch's pushed groups in arrival order, a difference's answer); `merges` the chats and users it merges first,
in order; `updatesDate` the earliest date group's date (`updatesDate`, typing's freshness). -/
structure WritePlan (H : Type) where
  origin : PlanOrigin
  guard : StateGuard
  sources : Array H
  merges : Array H
  messages : Array (MessageRecord H)
  updates : Array (UpdateRecord H)
  updatesDate : Option Nat
  state : Option AccountState
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult (H : Type) where
  /-- Written; the events the host's replay produced, none when they are empty. `forcesPoll`: the executor's own
  reason to poll after (`AccountFinalState.shouldPoll`: a channel answered CHANNEL_PRIVATE or CHANNEL_INVALID, or a
  reference stage failed). -/
  | applied (events : Option H) (forcesPoll : Bool)
  | rejected (found : Option AccountState)
  /-- Nothing written, a poll follows (`AccountFinalState.discard`: the resolve stages failed). -/
  | discarded
  deriving DecidableEq, Repr, Inhabited

/-- What a poll reads before it asks, in one transaction (`fetchAndApplyDifference(.mainApp)`): the stored state and
the `pts_total_limit` to send. -/
structure PollInputs where
  stored : Option AccountState
  ptsTotalLimit : Option Nat
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- The host (re)started state management (`reset()`). -/
  | launched
  /-- The stored state as the host read it after another process may have written it (the app came to the
  foreground). -/
  | storeChanged (stored : Option AccountState)
  /-- One push's groups and the host's source of them (the snapshot's input). -/
  | pushed (groups : Array (UpdateGroup H)) (source : H)
  | pollInputs (token : Token) (inputs : PollInputs)
  | answered (token : Token) (answer : Answer H)
  | committed (token : Token) (result : CommitResult H)
  | timerFired (token : Token)
  /-- The reset ended; the stored state after it (unchanged when it wrote nothing, as on `dialogsNotModified`). -/
  | resetDone (token : Token) (stored : Option AccountState)
  /-- An event delivery ended; the incoming message ids it delivered, for the barrier. -/
  | dispatched (token : Token) (incoming : Option H)
  /-- The coordinator answered a chain's end: `taken` when a channel-reset context took the events. -/
  | chainEnded (token : Token) (taken : Bool)
  /-- The coordinator's context ended (`cycleEnded`), with the events it held. -/
  | channelResetsEnded (events : Option H)
  | customAdded (id : Nat)
  | customDone (token : Token)
  | barrierAdded (subscriber : Nat)
  | barrierRemoved (subscriber : Nat)
  | probed (token : Token)
  | prebuiltAdded (finalState : H)
  deriving DecidableEq, Repr, Inhabited

/-- The host performs store effects (`commit`, `replayPrebuilt`, `dispatch`) one at a time, in the order they are
emitted. -/
inductive Effect (H : Type) where
  | readPollInputs (token : Token)
  | send (token : Token) (request : Request)
  | commit (token : Token) (plan : WritePlan H)
  | replayPrebuilt (token : Token) (finalState : H)
  | startTimer (token : Token) (millis : Nat)
  /-- Wait before the `n`-th reset in a row (`AccountStateManager.consecutiveResetDelay(n)`), then fire. -/
  | waitBeforeReset (token : Token) (n : Nat)
  /-- `_internal_resetAccountState` to `pts`. -/
  | resetAccount (token : Token) (pts : Nat)
  /-- A first launch (no stored state): `_internal_resetAccountState` installing `state` with the pages the batch
  `batch` answered (M8b), in one transaction that writes nothing unless the record has no state yet (M8a). -/
  | firstLaunchCommit (token : Token) (batch : Token) (state : AccountState)
  /-- Deliver these events to `AccountStateEventHub`, in order (the host unions them). -/
  | dispatch (token : Token) (events : Array H)
  /-- Offer the chain's events to the channel-reset coordinator (`endDifferenceChain`). -/
  | endChain (token : Token) (events : Array H)
  | runCustom (token : Token) (id : Nat)
  /-- The barrier's `help.test`. -/
  | probe (token : Token)
  /-- Call these `pollStateUpdateCompletion` subscribers with these incoming ids. -/
  | barrierPassed (subscribers : Array Nat) (incoming : Array H)
  /-- `isUpdating` is `status == catchingUp`; each `idle` also fires `significantStateUpdateCompleted`. -/
  | status (status : SyncStatus)
  deriving DecidableEq, Repr, Inhabited

/-- The token whose result the effect comes back with, if it has one. -/
def Effect.token? : Effect H → Option Token
  | .readPollInputs token | .send token _ | .commit token _ | .replayPrebuilt token _ | .startTimer token _
  | .waitBeforeReset token _ | .resetAccount token _ | .firstLaunchCommit token _ _ | .dispatch token _
  | .endChain token _ | .runCustom token _ | .probe token => some token
  | .barrierPassed _ _ | .status _ => none

/-- Who polls (`DifferencePolicy`): the app, or the notification extension (`standalonePollDifference`). -/
inductive PolicyKind where
  | mainApp
  | notificationExtension
  deriving DecidableEq, Repr, Inhabited

structure Policy where
  /-- `AccountStateManager.defaultGapWaitTimeout`. -/
  gapWaitMillis : Nat := 2000
  kind : PolicyKind := .mainApp
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Account
