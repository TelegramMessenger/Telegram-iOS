import SyncCore.Types

/-!
The unread counters' boundary (unread counters plan 3): a key per chat or thread and kind (`Key`: a peer, a forum topic
or a monoforum's saved peer or none, and one of mentions, reactions, poll votes), what the host asks the machine (the
keys on screen, a key's confirmed bit, a jump's fill of a hole, a stored read-all), the requests that go out
(`getPeerDialogs` or `getForumTopicsByID` for a confirmation, `getUnreadMentions`/`Reactions`/`PollVotes` for a fill,
`readMentions`/`Reactions`/`PollVotes` for a read-all: the host's), what comes back, and the commit. Every commit goes
through the host's guard: a key whose Postbox version moved since its request went out takes nothing from the answer
(raced), a key with a local read not yet acknowledged keeps its count unconfirmed; the commit names both, to be asked
again (`again`). A confirmation batch the server
answers with a definite error is split in halves by the host's executor until one chat (or one forum) is left, whose
keys end (`ended`) until they leave the screen.
-/

namespace SyncCore.Counters

inductive Kind where
  | mention
  | reaction
  | pollVote
  deriving DecidableEq, Repr, Inhabited

/-- A counter key: a peer, a thread (a forum topic, a monoforum's saved peer) or none (the chat), and its kind. -/
structure Key where
  peer : Nat
  thread : Option Nat
  kind : Kind
  deriving DecidableEq, Repr, Inhabited

inductive Request where
  /-- One request for `keys`: chat keys (no thread) of at most `chatBatch` peers, or one peer's topic keys. -/
  | confirm (keys : List Key)
  /-- A page of the key's members in `[lo, hi]`, from its bottom. -/
  | fill (key : Key) (lo hi : Nat)
  /-- The server reads all of the key's kind; `version` is the key's when the read-all was stored. -/
  | readAll (key : Key) (version : Nat)
  deriving DecidableEq, Repr, Inhabited

inductive Answer (H : Type) where
  | answered (content : H)
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

inductive Plan (H : Type) where
  | confirmed (keys : List Key) (content : H)
  | filled (key : Key) (lo hi : Nat) (content : H)
  | read (key : Key) (version : Nat) (content : H)
  /-- A definite answer: the host writes nothing (a read-all's stored operation goes). -/
  | rejected (request : Request) (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  /-- Written: `again`, the keys to ask again (a confirmation's: raced, an update touched them while the request was in
  flight and they took nothing, or left unconfirmed by a local read not yet acknowledged; a fill's: raced); `ended`, the
  keys of a chat or forum a definite error ended within the host's halving. The commit names them so that asking again
  does not hang on the order in which the host's other inputs arrive. -/
  | done (again : List Key) (ended : List Key)
  /-- A read-all whose answer says the server has more to read (`offset ≠ 0`): asked again. -/
  | more
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- The keys on screen now (every context's, joined). -/
  | visible (keys : List Key)
  /-- A shown key's confirmed bit, when it changed or after a confirmation's commit. -/
  | stats (key : Key) (confirmed : Bool)
  /-- A jump wants the key's hole `[lo, hi]` filled (the lowest one). -/
  | jump (key : Key) (lo hi : Nat)
  /-- A stored read-all of the key, at the version it carries. -/
  | readAll (key : Key) (version : Nat)
  | answered (token : Token) (answer : Answer H)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  | send (token : Token) (request : Request)
  | commit (token : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Counters
