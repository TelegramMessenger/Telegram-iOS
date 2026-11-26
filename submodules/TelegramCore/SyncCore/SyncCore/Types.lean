import SyncCore.Sequence

/-!
The core's vocabulary (design section 4): typed ids, the account state, tokens, and the structured part of a
classified update. Ids are the core's own: a channel id is not a message id, and nothing here copies Postbox's
`PeerId` encoding. Everything the host's content carries that a decision reads is a field here; the content itself is
an `H`, which the core never inspects (`H := Handle` when it ships).
-/

namespace SyncCore

structure UserId where
  id : Nat
  deriving DecidableEq, Repr, Inhabited

structure ChatId where
  id : Nat
  deriving DecidableEq, Repr, Inhabited

structure ChannelId where
  id : Nat
  deriving DecidableEq, Repr, Inhabited

inductive PeerId where
  | user (id : UserId)
  | chat (id : ChatId)
  | channel (id : ChannelId)
  deriving DecidableEq, Repr, Inhabited

/-- A message: its chat and its id there (account-wide for private chats and basic groups). -/
structure MessageId where
  peer : PeerId
  id : Nat
  deriving DecidableEq, Repr, Inhabited

/-- `AuthorizedAccountState.State`: the account's pts, qts, date and seq. -/
structure AccountState where
  pts : Nat
  qts : Nat
  date : Nat
  seq : Nat
  deriving DecidableEq, Repr, Inhabited

/-- Names an effect whose result comes back as an input; an input whose token the core does not wait for is ignored. -/
structure Token where
  n : Nat
  deriving DecidableEq, Repr, Inhabited

/-- What replaces `isUpdating` (design section 6.7): `catchingUp` until a poll cycle ends. -/
inductive SyncStatus where
  | catchingUp
  | idle
  deriving DecidableEq, Repr, Inhabited

/-- What a write plan was decided against (`ReplayRejection.verify`): nothing, no stored state, or this one. -/
inductive StateGuard where
  | unguarded
  | noState
  | state (s : AccountState)
  deriving DecidableEq, Repr, Inhabited

/-- How a request failed: no answer (a timeout, a lost connection), a flood wait, or a definite server answer. -/
inductive RequestError where
  | transient
  | floodWait (seconds : Nat)
  | definite (code : Nat) (description : String)
  deriving DecidableEq, Repr, Inhabited

/-- A message as an update or an answer carries it: what decisions read, and the host's content. -/
structure MessageRecord (H : Type) where
  key : MessageId
  date : Nat
  /-- The server's `edit_date`, none if never edited. -/
  editDate : Option Nat
  content : H
  deriving DecidableEq, Repr, Inhabited

/-- What an update does to the store's messages, as far as sync decides. -/
inductive UpdateKind (H : Type) where
  | newMessage (message : MessageRecord H)
  | edit (message : MessageRecord H)
  /-- Account-wide ids: `updateDeleteMessages` names no chat. -/
  | delete (ids : Array Nat)
  /-- `updateWebPage`: collected even when its pts span is already applied. -/
  | webPage
  | other
  deriving DecidableEq, Repr, Inhabited

def UpdateKind.isWebPage : UpdateKind H → Bool
  | .webPage => true
  | _ => false

/-- A classified update (`UpdateRecord` of design section 4): its pts or qts span where it has one. -/
structure UpdateRecord (H : Type) where
  span : Option Span
  kind : UpdateKind H
  content : H
  deriving DecidableEq, Repr, Inhabited

/-- `UpdateGroup.swift`'s account cases: what one pushed container (or `updatesTooLong`, or an RPC result's pts)
becomes. A `withPts` record without a span is skipped, as `apiUpdatePtsRange` returning nil. `peers` is the
container's chats and users, which an applied span merges (`mergeChats`, `mergeUsers`); `.updatePts`' are empty.
`updateChannelPts` and `ensurePeerHasLocalState` have no case: they reach the host's executor only through the push's
source (`Input.pushed`). -/
inductive UpdateGroup (H : Type) where
  | withPts (updates : Array (UpdateRecord H)) (peers : H)
  | withQts (updates : Array (UpdateRecord H)) (peers : H)
  /-- An `updates`/`updatesCombined` container's other updates, gated by its seq span; it also carries the date. -/
  | withSeq (updates : Array (UpdateRecord H)) (span : Span) (date : Nat) (peers : H)
  | withDate (updates : Array (UpdateRecord H)) (date : Nat) (peers : H)
  | reset
  /-- A session reset the running poll will answer (launch sync time, Part 2): the engine listed that poll's request as
  still valid in the new session, so its answer covers whatever the reset could have lost. Sequenced as nothing: not
  `isReset`, no span, no follow-up poll. -/
  | coveredReset
  /-- `.updatePts`: a pts span without an update. -/
  | updatePts (span : Span) (peers : H)
  deriving DecidableEq, Repr, Inhabited

def UpdateGroup.isReset : UpdateGroup H → Bool
  | .reset => true
  | _ => false

end SyncCore
