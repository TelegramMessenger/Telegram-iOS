import SyncCore.Types

/-!
The reference follow-ups' boundary (M7b, the addendum's "Per-kind rules", approved 2026-11-03). On the core path a commit
(a pushed batch, a difference slice, a channel commit, a chat-list page) stores its messages first; what they reference
and the store does not hold (a reply target, another referenced message, a story, a custom emoji file, a topic's info
whose resolve failed) is written as a persisted want in the same transaction and fetched afterwards. A want is a key (a
chat and a kind, or the one emoji key) at a generation: every commit that registers references under a key moves its
generation up, and the host keeps the ids per generation. A request fetches everything registered under its key up to
its generation; its commit, guarded by the host (absent-only writes, the record of recent deletions and edits,
`FetchedAnswerAge`), settles the key up to that generation. A definite answer ends the generation too (the host logs it:
its ids are definitely missing). Two classes: `visible` (an open chat's, a first-page chat's top message's, a topic
retry) and the rest (`refs`, held by the priority machine until `chatListCurrent` or the cap).
-/

namespace SyncCore.Refs

/-- What a key fetches: reply targets, other referenced messages, stories, topic infos (a forum's), emoji files. -/
inductive Kind where
  | reply
  | message
  | story
  | topic
  | emoji
  deriving DecidableEq, Repr, Inhabited

/-- A key: a chat and a kind (the emoji key's chat is 0: emoji files are fetched across chats). -/
structure Key where
  peer : Nat
  kind : Kind
  deriving DecidableEq, Repr, Inhabited

/-- What a request fetches: everything registered under its key up to `gen`. -/
structure Request where
  gen : Nat
  deriving DecidableEq, Repr, Inhabited

inductive Answer (H : Type) where
  /-- The server answered: its content (what was found, and so what is definitely missing) is the host's. -/
  | resolved (content : H)
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

/-- A key's commit, guarded by the host:
- `resolved`: the answer's found ids written where absent and not recently deleted, the rest settled as definitely
  missing, the persisted want settled up to `gen`, the sources redrawn;
- `rejected`: a definite answer (logged): the want settled up to `gen`, nothing written but the redraw. -/
inductive Plan (H : Type) where
  | resolved (key : Key) (gen : Nat) (content : H)
  | rejected (key : Key) (gen : Nat) (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  | applied
  /-- The answer was older than the record of recent deletions keeps one (`FetchedAnswerAge`): nothing was written, and
  the want is asked again. -/
  | tooOld
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- A commit registered references under `key` up to `gen` (or the host feeds a persisted want at launch or at the
  release); `visible` when the source is in an open chat or a first-page chat's top message. -/
  | wanted (key : Key) (gen : Nat) (visible : Bool)
  /-- Every source of the key is gone: its want forgotten, its request dropped. -/
  | dropped (key : Key)
  | answered (token : Token) (answer : Answer H)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  | send (token : Token) (key : Key) (request : Request)
  | commit (token : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Refs
