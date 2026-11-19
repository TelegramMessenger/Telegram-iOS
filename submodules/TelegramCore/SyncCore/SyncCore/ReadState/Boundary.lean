import SyncCore.Types

/-!
The read state's boundary (M6 plan decision 2): a slot per chat or thread (`Key`: a peer, and a thread for a forum
topic, a comment thread or a saved dialog), what the store asks of it (a push of its local read mark, or a validation
of the server's read state), the request that goes out (`readHistory` / `channels.readHistory` / `readDiscussion` /
`readSavedHistory` for a push; `getPeerDialogs` for a validation: the host's), what comes back, and the commit. Every
answer that ends a slot commits through the host's guard: the store's local mark must be at or below the plan's mark
(a newer local read, or a newer server read update since the request went out, wins), so nothing writes a server read
state below the local mark.
-/

namespace SyncCore.ReadState

/-- A read-state slot: a peer, and a thread (a forum topic, a comment thread, a monoforum's saved dialog) or none (the
chat itself). -/
structure Key where
  peer : Nat
  thread : Option Nat
  deriving DecidableEq, Repr, Inhabited

/-- What a slot sends: a push of a local read mark, or a validation (the server's read state). -/
inductive Request where
  | push (mark : Nat)
  | validate
  deriving DecidableEq, Repr, Inhabited

/-- What a request came back with: a push the server took (its content is the host's: what it sent), the server's
read state (its read mark; the content is the host's: the unread count and the rest of the state), or a failure. -/
inductive Answer (H : Type) where
  | pushed (content : H)
  | state (mark : Nat) (content : H)
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

/-- A slot's commit, guarded by the store's local mark (at or below `mark`, else nothing is written):
- `pushed`: the server has `mark`; the stored operation is settled.
- `validated`: the server's read state, read at `mark`: written (the local mark raised to it), the operation settled.
- `rejected`: a definite answer (logged by the host): the operation is settled, nothing else written. -/
inductive Plan (H : Type) where
  | pushed (key : Key) (mark : Nat) (content : H)
  | validated (key : Key) (mark : Nat) (content : H)
  | rejected (key : Key) (mark : Nat) (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  | applied
  /-- The store's local mark was above the plan's (a newer local read, or a read update from the server): nothing was
  written, and the stored operation stays. -/
  | superseded
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- A local read moved the slot's mark (the stored operation is a push of `mark`). -/
  | changed (key : Key) (mark : Nat)
  /-- Something asks the slot to be checked against the server (the stored operation is a validation; `mark` is the
  local mark). -/
  | validate (key : Key) (mark : Nat)
  /-- The slot is gone (its chat removed): forgotten, its request dropped. -/
  | dropped (key : Key)
  | answered (token : Token) (answer : Answer H)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  /-- The slot's request: a push of its mark, or a validation. -/
  | send (token : Token) (key : Key) (request : Request)
  | commit (token : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  /-- The request of a slot that is gone is dropped (its answer is not fed). -/
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.ReadState
