/-!
The truth server's types (`submodules/TelegramCore/Tests/StateSync/TruthServer/`), for the model server
(`Model/Server.lean`, `Model/Answers.lean`): its chats, the messages it holds, the log entries that say how they got
there. Never linked into the app; linked into `TelegramCoreTests`, where `ServerModelDifferentialTests` checks the model
against `TruthWorld`/`TruthAnswers`.
-/

namespace Model

/-- A chat as the truth server names it (`TruthPeer`); `selfUser` is `inputPeerSelf`, the account's own chat. -/
inductive Peer where
  | user (id : Nat)
  | chat (id : Nat)
  | channel (id : Nat)
  | selfUser
  deriving DecidableEq, Repr, Inhabited

/-- The account's own user id (`TruthWorld.accountId`). -/
def accountId : Nat := 1000

/-- Postbox's `PeerId.toInt64()` (`Peer.swift`) for a non-negative id: the id's high 32 bits above bit 35, the
namespace in bits 32–34, the id's low 32 bits. -/
def peerKey (ns id : Nat) : Nat :=
  (id / 2 ^ 32) * 2 ^ 35 + ns * 2 ^ 32 + id % 2 ^ 32

/-- The chat list's tie-break (`TruthAnswers.swift`, `getDialogs`): `TruthPeer.peerId.toInt64()`; users are namespace
0, basic groups 1, channels 2, and `selfUser` is the account's user. -/
def Peer.orderKey : Peer → Nat
  | .user id => peerKey 0 id
  | .chat id => peerKey 1 id
  | .channel id => peerKey 2 id
  | .selfUser => peerKey 0 accountId

def Peer.isChannel : Peer → Bool
  | .channel _ => true
  | _ => false

/-- A message as the server holds it now (`TruthMessage`, without its text). `author` is nil for a broadcast post;
`editDate` is the server's `edit_date`, nil if never edited. -/
structure Message where
  id : Nat
  chat : Peer
  author : Option Nat
  outgoing : Bool
  date : Nat
  editDate : Option Nat
  /-- The forum topic it is in (M5c): its root's id, for a forum message outside the General topic that is not the
  root itself. -/
  topic : Option Nat := none
  /-- A forum topic's root, `messageActionTopicCreate` (M5c): the topic's id is the message's. -/
  createsTopic : Bool := false
  /-- A saved message's dialog, `saved_peer_id` (a user; M5c). -/
  savedPeer : Option Nat := none
  deriving DecidableEq, Repr, Inhabited

/-- What one log entry did (`TruthEvent`). -/
inductive LogEvent where
  | newMessage (m : Message)
  | edit (m : Message)
  | delete (chat : Peer) (ids : Array Nat)
  deriving DecidableEq, Repr, Inhabited

/-- One entry of the account's log or of a channel's (`TruthLogEntry`): `pts` is the pts after the entry, which
covers `pts - ptsCount + 1 … pts`. -/
structure LogEntry where
  pts : Nat
  ptsCount : Nat
  event : LogEvent
  deriving DecidableEq, Repr, Inhabited

/-- `message#7600b9d3` as an answer carries it, without its text (`TruthApi.message`). -/
structure WireMessage where
  peer : Peer
  id : Nat
  date : Nat
  outgoing : Bool
  /-- `from_id`: the author, except an outgoing private message's and a broadcast post's. -/
  fromId : Option Nat
  /-- A broadcast post: a channel message without an author. -/
  post : Bool
  editDate : Option Nat
  /-- `reply_to` with `forum_topic`: the topic's root (M5c). -/
  topic : Option Nat := none
  /-- `messageService` with `messageActionTopicCreate` (M5c). -/
  createsTopic : Bool := false
  /-- `saved_peer_id` (M5c). -/
  savedPeer : Option Nat := none
  deriving DecidableEq, Repr, Inhabited

/-- One message of a `messages`/`channelMessages` answer: `getMessages` answers `messageEmpty` for an absent id. -/
inductive MessageEntry where
  | message (m : WireMessage)
  | empty (id : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- A dialog's top message: the newest message, or a cleared chat's `messageActionHistoryClear` service message. -/
inductive TopMessage where
  | message (m : WireMessage)
  | historyClear (peer : Peer) (id date : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- `dialog#…` as the truth server sends it: everything read; a channel's carries its pts. -/
structure Dialog where
  peer : Peer
  topMessage : Nat
  readInboxMaxId : Nat
  readOutboxMaxId : Nat
  unreadCount : Nat
  pts : Option Nat
  /-- `unread_mark` (M6a): the chat marked unread. -/
  unreadMark : Bool := false
  /-- `pinned` (M6b): one of the root list's pinned chats. -/
  pinned : Bool := false
  /-- `folder_id` (M6b): 1 for an archived chat. -/
  folderId : Option Nat := none
  /-- `dialogFolder` (M7b; owner, 2026-11-03: "Reset sees the archive (Recommended)"): the archive's entry in the root
  list, `peer` its newest chat and `topMessage` that chat's top; no other field is read. -/
  archiveFolder : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A chat and the folder it goes to (M6b, `inputFolderPeer` / `folderPeer`): 1 the archive, 0 the root list. -/
structure FolderPeer where
  peer : Peer
  folderId : Nat
  deriving DecidableEq, Repr, Inhabited

/-- An `other_updates` entry of a difference or channel difference. -/
inductive WireUpdate where
  | editMessage (m : WireMessage) (pts ptsCount : Nat)
  | editChannelMessage (m : WireMessage) (pts ptsCount : Nat)
  | deleteMessages (ids : Array Nat) (pts ptsCount : Nat)
  | deleteChannelMessages (channelId : Nat) (ids : Array Nat) (pts ptsCount : Nat)
  | channelTooLong (channelId pts : Nat)
  /-- A private chat's or basic group's read (M6a): `updateReadHistoryInbox` with the messages still unread above
  it, `updateReadHistoryOutbox`. -/
  | readHistoryInbox (peer : Peer) (maxId stillUnread pts ptsCount : Nat)
  | readHistoryOutbox (peer : Peer) (maxId pts ptsCount : Nat)
  /-- Chats moved to or from the archive (M6b): `updateFolderPeers`, in the account's pts. -/
  | folderPeers (peers : Array FolderPeer) (pts ptsCount : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- `updates.state`. -/
structure WireState where
  pts : Nat
  qts : Nat
  date : Nat
  seq : Nat
  deriving DecidableEq, Repr, Inhabited

/-- `forumTopic#…` as the truth server sends it (M5c): its read ids are the highest id the topic ever held, nothing
unread. -/
structure WireTopic where
  id : Nat
  date : Nat
  topMessage : Nat
  readInboxMaxId : Nat
  readOutboxMaxId : Nat
  unreadCount : Nat
  closed : Bool
  hidden : Bool
  pinned : Bool
  deriving DecidableEq, Repr, Inhabited

/-- One topic of a `messages.forumTopics` answer: `forumTopicDeleted` names an id the forum does not have. -/
inductive ForumTopicEntry where
  | topic (t : WireTopic)
  | deleted (id : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- `savedDialog#…` (M5c): a saved-messages dialog, by the user its messages were saved from. -/
structure SavedDialog where
  peer : Nat
  topMessage : Nat
  deriving DecidableEq, Repr, Inhabited

/-- A request the truth server answers, with the arguments it answers from (`TruthRequest`). -/
inductive WireRequest where
  | getState
  | getDifference (pts : Nat) (ptsLimit ptsTotalLimit : Option Nat) (date qts : Nat)
  | getChannelDifference (channelId pts limit : Nat)
  | getHistory (peer : Peer) (offsetId : Nat) (addOffset : Int) (limit maxId minId : Nat)
  | getMessages (ids : Array Nat)
  | channelsGetMessages (channelId : Nat) (ids : Array Nat)
  | getDialogs (folderId : Option Nat) (offsetDate offsetId : Nat) (offsetPeer : Option Peer) (limit : Nat)
  | getPinnedDialogs (folderId : Nat)
  | getPeerDialogs (peers : Array Peer)
  /-- A forum's topic list page (M5c), from the first topic below the offset. -/
  | getForumTopics (peer : Peer) (offsetDate offsetId offsetTopic limit : Nat)
  | getForumTopicsByID (peer : Peer) (topics : Array Nat)
  /-- The account's saved dialogs (M5c; no parent peer: monoforums are not modelled), from the first below the
  offset. -/
  | getSavedDialogs (offsetDate offsetId limit : Nat)
  | getSavedDialogsByID (ids : Array Peer)
  /-- Reads (M6a): `messages.readHistory` (a private chat or basic group), `channels.readHistory`,
  `messages.markDialogUnread`, `messages.readDiscussion` (a forum topic). -/
  | readHistory (peer : Peer) (maxId : Nat)
  | channelsReadHistory (channelId maxId : Nat)
  | markDialogUnread (peer : Peer) (unread : Bool)
  | readDiscussion (peer : Peer) (msgId readMaxId : Nat)
  /-- The outbox (M6b): `messages.reorderPinnedDialogs`, `folders.editPeerFolders`, `messages.saveDraft` (a chat's
  plain-text draft, empty clears it), `messages.deleteMessages`, `channels.deleteMessages`, `messages.deleteHistory`. -/
  | reorderPinnedDialogs (folderId : Nat) (order : Array Peer)
  | editPeerFolders (peers : Array FolderPeer)
  | saveDraft (peer : Peer) (text : String)
  | deleteMessages (ids : Array Nat) (revoke : Bool)
  | channelsDeleteMessages (channelId : Nat) (ids : Array Nat)
  | deleteHistory (peer : Peer) (maxId : Nat) (justClear revoke : Bool)
  /-- A function the truth server does not answer. -/
  | other
  deriving DecidableEq, Repr, Inhabited

/-- The request's `Repr` text (the bindings' test reads its signs and options back). -/
def WireRequest.describe (request : WireRequest) : String :=
  toString (repr request)

/-- An answer, of the constructor the function's result type has (`truthAnswer`), without its `chats`/`users`. -/
inductive WireAnswer where
  | state (s : WireState)
  | differenceEmpty (date seq : Nat)
  | differenceTooLong (pts : Nat)
  | difference (newMessages : Array WireMessage) (otherUpdates : Array WireUpdate) (state : WireState)
  | differenceSlice (newMessages : Array WireMessage) (otherUpdates : Array WireUpdate)
      (intermediateState : WireState)
  | channelDifferenceEmpty (pts : Nat)
  | channelDifferenceTooLong (dialog : Dialog) (messages : Array WireMessage)
  | channelDifference (pts : Nat) (isFinal : Bool) (newMessages : Array WireMessage)
      (otherUpdates : Array WireUpdate)
  | messages (messages : Array MessageEntry)
  | messagesSlice (count offsetIdOffset : Nat) (messages : Array MessageEntry)
  | channelMessages (pts count : Nat) (offsetIdOffset : Option Nat) (messages : Array MessageEntry)
  | dialogs (dialogs : Array Dialog) (messages : Array TopMessage)
  | dialogsSlice (count : Nat) (dialogs : Array Dialog) (messages : Array TopMessage)
  | peerDialogs (dialogs : Array Dialog) (messages : Array TopMessage) (state : WireState)
  /-- `messages.forumTopics` (M5c): the forum's topic count, its pts, the topics and their top messages. -/
  | forumTopics (count pts : Nat) (topics : Array ForumTopicEntry) (messages : Array WireMessage)
  | savedDialogs (dialogs : Array SavedDialog) (messages : Array WireMessage)
  | savedDialogsSlice (count : Nat) (dialogs : Array SavedDialog) (messages : Array WireMessage)
  /-- `messages.affectedMessages` (M6a, `readHistory`). -/
  | affectedMessages (pts ptsCount : Nat)
  /-- `Bool` (M6a: `channels.readHistory`, `markDialogUnread`, `readDiscussion`). -/
  | bool (value : Bool)
  /-- `messages.affectedHistory` (M6b, `deleteHistory`). -/
  | affectedHistory (pts ptsCount offset : Nat)
  /-- `updates` (M6b, `folders.editPeerFolders`): its updates, without `chats`/`users`, date and seq. -/
  | boxedUpdates (updates : Array WireUpdate)
  deriving DecidableEq, Repr, Inhabited

end Model
