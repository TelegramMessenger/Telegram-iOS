import SyncCore.Types

/-!
The chat list's boundary (design section 6.4; M4 plan decision 2): the chat-list holes the views want, the page a hole
asks for (`getDialogs` from the hole's index, `getPinnedDialogs` at a list's top, the archive's first page with a root
page: the host's request), what comes back, and the page's write. A page commits guarded by its hole: the hole must
still be in the store, so a page that crosses an account reset (which rebuilds the holes) writes nothing. A page's
channel pts are not the chat list's to write: the host gives them to the channel machine (decision 3).
-/

namespace SyncCore.ChatList

/-- A chat-list index (`ChatListIndex`'s message index): the top message's date and id, then the peer, compared in
that order (`ManagedChatListHoles` fills the highest hole first). -/
structure HoleIndex where
  timestamp : Nat
  messageId : Nat
  peer : Nat
  deriving DecidableEq, Repr, Inhabited

def HoleIndex.key (i : HoleIndex) : Nat × Nat × Nat := (i.timestamp, i.messageId, i.peer)

/-- `i` is above `j`: later date, then larger id, then larger peer key. -/
def HoleIndex.above (i j : HoleIndex) : Bool :=
  i.timestamp > j.timestamp || (i.timestamp == j.timestamp &&
    (i.messageId > j.messageId || (i.messageId == j.messageId && i.peer > j.peer)))

/-- A chat-list hole: its list (`PeerGroupId`: 0 the root, 1 the archive) and its upper index. -/
structure Hole where
  folder : Nat
  index : HoleIndex
  deriving DecidableEq, Repr, Inhabited

/-- What a page request came back with. `notModified` (`dialogsNotModified`) closes the hole and writes nothing else;
`stale` (older than `FetchedAnswerAge`) writes nothing and is asked again; a page's content is the host's. -/
inductive Answer (H : Type) where
  | page (content : H)
  | notModified
  | stale
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

/-- A page's write, guarded by its hole: the page's content (none: close the hole only). -/
structure Plan (H : Type) where
  hole : Hole
  content : Option H
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  | applied
  /-- The hole was no longer in the store (a reset or another fill replaced it): nothing was written. -/
  | holeGone
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- A view shows the hole (`ManagedChatListHoles`' entries); `unwanted` when none does any more. -/
  | wanted (hole : Hole)
  | unwanted (hole : Hole)
  | answered (token : Token) (answer : Answer H)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  /-- The hole's page. -/
  | send (token : Token) (hole : Hole)
  | commit (token : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  /-- The request no view wants any more is dropped (its answer is not fed), as the manager disposes a fill. -/
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.ChatList
