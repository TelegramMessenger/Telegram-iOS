import SyncCore.Types

/-!
The topic lists' boundary (M5c plan decision 1): the topic-list holes the views want (a forum's topics, the account's
saved dialogs, a monoforum's dialogs: `ForumTopicListHolesEntry`), the page a hole asks for (`getForumTopics` or
`getSavedDialogs` from the hole's boundary: the host's request), what comes back, the confirmation of the stored topics
a page leaves out, and the page's write. A page commits guarded: the peer's stored boundary must be the one it was asked
from (a reset or a topic reset in between wins), and the answer young enough to store. It removes only the topics its
confirmation found deleted. A forum page's pts is not the topic list's to write: the host gives it to the channel
machine.
-/

namespace SyncCore.TopicList

/-- A topic-list index (`StoredPeerThreadCombinedState.Index`): the top message's date and id, then the thread, compared
in that order (a page's topics run down from its boundary). -/
structure TopicIndex where
  timestamp : Nat
  messageId : Nat
  thread : Nat
  deriving DecidableEq, Repr, Inhabited

/-- `i` is above `j`: later date, then larger id, then larger thread. -/
def TopicIndex.above (i j : TopicIndex) : Bool :=
  i.timestamp > j.timestamp || (i.timestamp == j.timestamp &&
    (i.messageId > j.messageId || (i.messageId == j.messageId && i.thread > j.thread)))

/-- A topic list's hole: its peer and its boundary (none: from the top). A peer has one hole at a time. -/
structure Hole where
  peer : Nat
  index : Option TopicIndex
  deriving DecidableEq, Repr, Inhabited

/-- What a page request came back with: the page (its content is the host's) and the stored topics inside its span it
leaves out, which are confirmed before the page commits; `stale` (older than `FetchedAnswerAge`) writes nothing and is
asked again. -/
inductive Answer (H : Type) where
  | page (content : H) (leftOut : List Nat)
  | stale
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

/-- A page's write, guarded by its hole's boundary: the page's content, and the topics its confirmation found deleted,
which it removes. -/
structure Plan (H : Type) where
  hole : Hole
  content : H
  removed : List Nat
  deriving DecidableEq, Repr, Inhabited

inductive CommitResult where
  | applied
  /-- The peer's stored boundary was no longer the hole's (a reset, a topic reset or another page moved it), or the
  answer was too old to store: nothing was written. -/
  | boundaryMoved
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- A view shows the hole (`managedForumTopicListHoles`' entries); `unwanted` when none does any more. -/
  | wanted (hole : Hole)
  | unwanted (hole : Hole)
  | answered (token : Token) (answer : Answer H)
  /-- The confirmation's answer for its hole: of the topics asked, those the server has deleted. -/
  | confirmed (token : Token) (hole : Hole) (gone : List Nat)
  | confirmFailed (token : Token) (error : RequestError)
  | committed (token : Token) (result : CommitResult)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  /-- The hole's page. -/
  | send (token : Token) (hole : Hole)
  /-- `getForumTopicsByID` / `getSavedDialogsByID` over the topics a page left out, sent once. -/
  | confirm (token : Token) (hole : Hole) (ids : List Nat)
  | commit (token : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  /-- The request or confirmation no view wants any more is dropped (its answer is not fed). -/
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.TopicList
