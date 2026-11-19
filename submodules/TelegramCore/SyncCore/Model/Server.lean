import Model.Wire

/-!
The model server's state and the environment's mutations, as `TruthWorld.swift` has them: private chats and basic
groups take their ids from one account-wide counter and share the account's pts; each channel has its own counter, pts
and log. A new message, an edit and a deletion are one log entry each.

Where the Swift world would stop on a precondition (a chat outside the shape, an absent id, nothing to delete, a
channel or an empty chat cleared), a mutation returns `none` and leaves the server as it was.
-/

namespace Model

/-- The chats a world has (`TruthShape`, without the initial messages, which a session adds as mutations). -/
structure Shape where
  users : Array Nat
  basicGroups : Array Nat
  broadcastChannels : Array Nat
  megagroups : Array Nat
  /-- Who writes in the groups and megagroups besides the account. -/
  groupMembers : Array Nat
  /-- The megagroups that are forums (M5c): their messages are in topics (`Server.createTopic`). -/
  forums : Array Nat := #[]
  /-- Whether the account's saved messages are a chat (M5c, `Server.makeWith`). -/
  savedMessages : Bool := false
  /-- Whether the server keeps each chat's and topic's read marks (M6a): dialogs and topics answer them
  (`Server.answerExt`); without, everything is read. -/
  readStates : Bool := false
  /-- Whether the server keeps the outbox's copies (M6b): the archive and the pinned chats change and dialogs page by
  them, each chat has a draft (`Server.answerExt`). -/
  outbox : Bool := false
  /-- The chat list's arrangement at the start (`TruthWorld.arrangeChatList`, M8b): the root list's pinned chats in
  order, and the archived chats. A run keeps it (no move pins or archives a chat in the M3 world). -/
  pinned : Array Peer := #[]
  archived : Array Peer := #[]
  deriving DecidableEq, Repr, Inhabited

/-- `TruthShape.small`: three private chats, a basic group, a broadcast channel and a megagroup. -/
def Shape.small : Shape :=
  { users := #[201, 202, 203], basicGroups := #[801], broadcastChannels := #[301], megagroups := #[302],
    groupMembers := #[201, 202, 203] }

/-- The shape's channels, broadcast ones first (`TruthWorld.channels`). -/
def Shape.channels (shape : Shape) : List Nat :=
  shape.broadcastChannels.toList ++ shape.megagroups.toList

/-- The chats that share the account's pts and ids: users, basic groups. -/
def Shape.accountChats (shape : Shape) : List Peer :=
  shape.users.toList.map .user ++ shape.basicGroups.toList.map .chat

/-- Every chat, in `TruthWorld.chats()`'s order: users, basic groups, channels. -/
def Shape.chats (shape : Shape) : List Peer :=
  shape.accountChats ++ shape.channels.map .channel

/-- A cleared chat's old top, which the chat list keeps as a history-clear service message. -/
structure ClearedTop where
  id : Nat
  date : Nat
  deriving DecidableEq, Repr, Inhabited

/-- One chat: its messages, ascending ids; its cleared top (dropped by its next message); every id that was its
cleared top. -/
structure ChatState where
  peer : Peer
  messages : List Message
  clearedTop : Option ClearedTop
  /-- Kept for the history domain's oracle (M5), which excuses these ids; nothing reads it yet. -/
  historyClearIds : List Nat
  /-- The account's read marks (M6a): incoming read up to, outgoing read by the other side up to, marked unread. -/
  readInbox : Nat := 0
  readOutbox : Nat := 0
  markedUnread : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A read in the account's pts (M6a): a private chat's or basic group's mark moved, by the account (`readHistory`) or
elsewhere; a channel's read elsewhere is one with no pts (0, 0), never logged. -/
structure ReadEntry where
  pts : Nat
  ptsCount : Nat
  chat : Peer
  outbox : Bool
  maxId : Nat
  deriving DecidableEq, Repr, Inhabited

/-- Chats moved to or from the archive (M6b): an entry of the account's pts. -/
structure FolderEntry where
  pts : Nat
  ptsCount : Nat
  peers : Array FolderPeer
  deriving DecidableEq, Repr, Inhabited

/-- A chat's draft as the server keeps it (M6b). -/
structure Draft where
  chat : Peer
  text : String
  deriving DecidableEq, Repr, Inhabited

/-- The outbox's copies as the differential test compares them (M6b): the root list's pinned chats in order, the
archived chats and the drafts in `TruthWorld.chats()`'s order. -/
structure OutboxCopies where
  pinned : Array Peer
  archived : Array Peer
  drafts : Array Draft
  deriving DecidableEq, Repr, Inhabited

/-- A chat's read marks as the differential test compares them (M6a). -/
structure ReadMarks where
  chat : Peer
  readInbox : Nat
  readOutbox : Nat
  markedUnread : Bool
  deriving DecidableEq, Repr, Inhabited

/-- A forum's topic (M5c, `TruthTopic`): the General topic (id 1) is made by its first message and never removed;
any other is made by its root (`createsTopic`), whose id it takes, and removed with all its messages. `maxId`, the
highest id it ever held, only rises: the topic's read ids. -/
structure Topic where
  id : Nat
  date : Nat
  closed : Bool
  hidden : Bool
  pinned : Bool
  maxId : Nat
  /-- The account's read mark in the topic (M6a; answered only with `Shape.readStates`). -/
  read : Nat := 0
  deriving DecidableEq, Repr, Inhabited

/-- One channel: its pts, the pts the app has been sent so far (by pushes, channel differences and dialogs), its next
message id, its log, oldest first, and its messages, ascending ids. -/
structure ChannelState where
  id : Nat
  pts : Nat
  delivered : Nat
  nextId : Nat
  log : List LogEntry
  messages : List Message := []
  /-- A forum's topics, in the order they were made (M5c). -/
  topics : List Topic := []
  /-- The account's read marks (M6a), as `ChatState`'s. -/
  readInbox : Nat := 0
  readOutbox : Nat := 0
  markedUnread : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A channel as a chat: its messages; a channel is never cleared. -/
def ChannelState.chat (c : ChannelState) : ChatState :=
  { peer := .channel c.id, messages := c.messages, clearedTop := none, historyClearIds := [] }

structure Server where
  shape : Shape
  pts : Nat
  qts : Nat
  seq : Nat
  /-- Every message and edit advances it by one, unless `holdsClock` holds it for a message (not for an edit). -/
  date : Nat
  holdsClock : Bool
  nextAccountId : Nat
  /-- The account's log, oldest first. -/
  accountLog : List LogEntry
  /-- Each channel's pts, log and messages. -/
  channels : List ChannelState
  /-- The private chats and basic groups (`Shape.accountChats`); a channel's chat is in `channels`. -/
  chats : List ChatState
  /-- The private chats' and basic groups' reads in the account's pts (M6a), apart from `accountLog`, which the
  account's machine reads; `Server.differenceExt` interleaves them. -/
  readLog : List ReadEntry := []
  /-- The outbox's copies (M6b): the root list's pinned chats in order, the archived chats, the drafts, and the archive
  moves in the account's pts (apart from `accountLog`, as `readLog`). -/
  pinned : List Peer := []
  archived : List Peer := []
  drafts : List Draft := []
  folderLog : List FolderEntry := []
  deriving DecidableEq, Repr, Inhabited

/-- A world with the shape's chats and no message: pts 1, qts 0, seq 1, every channel at pts 1 and delivered; the
shape's arrangement of the chat list. -/
def Server.make (shape : Shape) (baseDate : Nat) : Server :=
  { shape, pts := 1, qts := 0, seq := 1, date := baseDate, holdsClock := false, nextAccountId := 1,
    accountLog := [],
    channels := shape.channels.map fun id => { id, pts := 1, delivered := 1, nextId := 1, log := [] },
    chats := shape.accountChats.map fun peer => { peer, messages := [], clearedTop := none, historyClearIds := [] },
    pinned := shape.pinned.toList, archived := shape.archived.toList }

def Server.channel? (server : Server) (id : Nat) : Option ChannelState :=
  server.channels.find? (·.id == id)

def Server.chat? (server : Server) (peer : Peer) : Option ChatState :=
  match peer with
  | .channel id => (server.channel? id).map ChannelState.chat
  | _ => server.chats.find? (·.peer == peer)

/-- The chat's messages, ascending ids (`TruthWorld.existing`); none for a chat outside the shape. -/
def Server.messagesOf (server : Server) (chat : Peer) : List Message :=
  match server.chat? chat with
  | some state => state.messages
  | none => []

/-- `messagesOf` as the bindings export it. -/
def Server.existing (server : Server) (chat : Peer) : Array Message :=
  (server.messagesOf chat).toArray

def Server.message? (server : Server) (chat : Peer) (id : Nat) : Option Message :=
  (server.messagesOf chat).find? (·.id == id)

/-- The private-chat or basic-group message with account-wide id `id` (`TruthWorld.accountMessage`). -/
def Server.accountMessage? (server : Server) (id : Nat) : Option Message :=
  (server.chats.filter (!·.peer.isChannel)).findSome? fun state => state.messages.find? (·.id == id)

def Server.clearedTop (server : Server) (chat : Peer) : Option ClearedTop :=
  (server.chat? chat).bind (·.clearedTop)

def Server.isBroadcast (server : Server) (chat : Peer) : Bool :=
  match chat with
  | .channel id => server.shape.broadcastChannels.contains id
  | _ => false

/-- Who writes in a chat besides the account (`TruthWorld.members`). -/
def Server.members (server : Server) (chat : Peer) : Array Nat :=
  match chat with
  | .user id => #[id]
  | .chat _ | .channel _ => server.shape.groupMembers
  | .selfUser => #[]

def Server.updateChannel (server : Server) (id : Nat) (f : ChannelState → ChannelState) : Server :=
  { server with channels := server.channels.map fun state => if state.id == id then f state else state }

/-- Changes a chat's messages (and, for an account chat, its cleared top). -/
def Server.updateChat (server : Server) (peer : Peer) (f : ChatState → ChatState) : Server :=
  match peer with
  | .channel id => server.updateChannel id fun c => { c with messages := (f c.chat).messages }
  | _ => { server with chats := server.chats.map fun state => if state.peer == peer then f state else state }

/-- Appends `event` to the account's log or to its channel's, advancing that pts by `ptsCount`. -/
def Server.append (server : Server) (chat : Peer) (ptsCount : Nat) (event : LogEvent) : Server × LogEntry :=
  match chat with
  | .channel id =>
    let pts := ((server.channel? id).map (·.pts)).getD 0 + ptsCount
    let entry : LogEntry := { pts, ptsCount, event }
    (server.updateChannel id fun state => { state with pts, log := state.log ++ [entry] }, entry)
  | _ =>
    let entry : LogEntry := { pts := server.pts + ptsCount, ptsCount, event }
    ({ server with pts := entry.pts, accountLog := server.accountLog ++ [entry] }, entry)

def withEntry (result : Server × LogEntry) : Server × Option LogEntry :=
  (result.1, some result.2)

/-- The id a new message in `chat` takes, and the server with that counter advanced. -/
def Server.takeId (server : Server) (chat : Peer) : Server × Nat :=
  match chat with
  | .channel id =>
    let next := ((server.channel? id).map (·.nextId)).getD 1
    (server.updateChannel id fun state => { state with nextId := next + 1 }, next)
  | _ => ({ server with nextAccountId := server.nextAccountId + 1 }, server.nextAccountId)

/-- A new message (`TruthWorld.addMessage`): the clock advances unless held, the chat's counter gives the id, the
chat's cleared top goes. -/
def Server.addMessage (server : Server) (chat : Peer) (author : Option Nat) (outgoing : Bool) :
    Server × Option LogEntry :=
  let date := if server.holdsClock then server.date else server.date + 1
  let taken := { server with date }.takeId chat
  let message : Message := { id := taken.2, chat, author, outgoing, date, editDate := none }
  let stored := taken.1.updateChat chat fun state =>
    { state with messages := state.messages ++ [message], clearedTop := none }
  withEntry (stored.append chat 1 (.newMessage message))

/-- A message from `fromUser`, or from the member the clock picks; a broadcast channel's post has no author. -/
def Server.receive (server : Server) (chat : Peer) (fromUser : Option Nat) : Server × Option LogEntry :=
  if (server.chat? chat).isNone then (server, none)
  else
    let author :=
      if server.isBroadcast chat then none
      else match fromUser with
        | some user => some user
        | none =>
          let members := server.members chat
          if members.size == 0 then none else members[server.date % members.size]?
    server.addMessage chat author false

/-- The account's own message, sent from another device; a broadcast channel takes a post instead. -/
def Server.sendFromOtherDevice (server : Server) (chat : Peer) : Server × Option LogEntry :=
  if (server.chat? chat).isNone then (server, none)
  else if server.isBroadcast chat then server.receive chat none
  else server.addMessage chat (some accountId) true

/-- An edit advances the clock even while it is held, and stamps the message's `editDate` with it. -/
def Server.edit (server : Server) (chat : Peer) (id : Nat) : Server × Option LogEntry :=
  match server.message? chat id with
  | none => (server, none)
  | some message =>
    let date := server.date + 1
    let edited := { message with editDate := some date }
    let stored := { server with date }.updateChat chat fun state =>
      { state with messages := state.messages.map fun (m : Message) => if m.id == id then edited else m }
    withEntry (stored.append chat 1 (.edit edited))

/-- Deletes `ids`, each of which must exist and none twice; one entry with `ptsCount` the ids' count. -/
def Server.delete (server : Server) (chat : Peer) (ids : Array Nat) : Server × Option LogEntry :=
  let all := ids.toList
  if all.isEmpty || all.eraseDups.length != all.length || all.any (fun id => (server.message? chat id).isNone) then
    (server, none)
  else
    let stored := server.updateChat chat fun state =>
      { state with messages := state.messages.filter fun (m : Message) => !all.contains m.id }
    withEntry (stored.append chat ids.size (.delete chat ids))

/-- Deletes every message of a private chat or basic group as one entry; the old top stays in the chat list. -/
def Server.clearHistory (server : Server) (chat : Peer) : Server × Option LogEntry :=
  if chat.isChannel then (server, none)
  else match (server.messagesOf chat).getLast? with
    | none => (server, none)
    | some top =>
      let deleted := server.delete chat ((server.existing chat).map (·.id))
      let cleared := deleted.1.updateChat chat fun state =>
        { state with
          clearedTop := some { id := top.id, date := top.date },
          historyClearIds := if state.historyClearIds.contains top.id then state.historyClearIds
            else state.historyClearIds ++ [top.id] }
      (cleared, deleted.2)

def Server.setHoldsClock (server : Server) (holds : Bool) : Server :=
  { server with holdsClock := holds }

/-- A push of the channel up to `pts` reached the app (`TruthSessionDriver.deliverPushes`): delivered only rises. -/
def Server.noteDelivered (server : Server) (channelId pts : Nat) : Server :=
  server.updateChannel channelId fun state => { state with delivered := max state.delivered pts }

/-- An answer told the app the channel's pts (`truthDialog`, an empty or too long channel difference): delivered is
overwritten. -/
def Server.setDelivered (server : Server) (channelId pts : Nat) : Server :=
  server.updateChannel channelId fun state => { state with delivered := pts }

/-! ### Forums and saved messages (M5c)

Forum topics and the account's saved messages, as `TruthWorld.swift` has them. None of the account's or channels'
machines reads them: `Server.make` and the mutations above never make a topic or a saved message. -/

def Server.isForum (server : Server) (chat : Peer) : Bool :=
  match chat with
  | .channel id => server.shape.forums.contains id
  | _ => false

/-- `Server.make` with the shape's saved messages (`Shape.savedMessages`): the account's own chat, `selfUser`, whose
messages take account ids and the account's pts as a private chat's do. -/
def Server.makeWith (shape : Shape) (baseDate : Nat) : Server :=
  let server := Server.make shape baseDate
  if shape.savedMessages then
    { server with chats := server.chats ++ [{ peer := .selfUser, messages := [], clearedTop := none, historyClearIds := [] }] }
  else server

/-- The chat list's arrangement as `TruthWorld.arrangeChatList` draws it: the root list's pinned chats, in order, and
the archived chats; no pts moves (the truth world sets them directly). -/
def Server.arrange (server : Server) (pinned archived : Array Peer) : Server :=
  { server with pinned := pinned.toList, archived := archived.toList }

/-- The forum's topics, in the order they were made. -/
def Server.topicsOf (server : Server) (forum : Nat) : List Topic :=
  ((server.channel? forum).map (·.topics)).getD []

/-- `topicsOf` as the bindings export it. -/
def Server.topics (server : Server) (forum : Nat) : Array Topic :=
  (server.topicsOf forum).toArray

/-- The topic a forum message is in: a root's own, its `topic`, or General (1). -/
def Message.topicId (m : Message) : Nat :=
  if m.createsTopic then m.id else m.topic.getD 1

/-- The topic's messages, ascending ids. -/
def Server.topicMessages (server : Server) (forum topic : Nat) : List Message :=
  (server.messagesOf (.channel forum)).filter (·.topicId == topic)

def Server.updateTopics (server : Server) (forum : Nat) (f : List Topic → List Topic) : Server :=
  server.updateChannel forum fun c => { c with topics := f c.topics }

/-- A new message as `addMessage` makes one, built by `make` from its id and date (so it can carry a topic or a saved
peer); the server, the message and its entry. -/
def Server.addMessageWith (server : Server) (chat : Peer) (make : Nat → Nat → Message) : Server × Message × LogEntry :=
  let date := if server.holdsClock then server.date else server.date + 1
  let taken := { server with date }.takeId chat
  let message := make taken.2 date
  let stored := taken.1.updateChat chat fun state =>
    { state with messages := state.messages ++ [message], clearedTop := none }
  let appended := stored.append chat 1 (.newMessage message)
  (appended.1, message, appended.2)

/-- `receive`'s author: `fromUser`, or the member the clock picks. -/
def Server.memberAuthor (server : Server) (chat : Peer) (fromUser : Option Nat) : Option Nat :=
  match fromUser with
  | some user => some user
  | none =>
    let members := server.members chat
    if members.size == 0 then none else members[server.date % members.size]?

/-- A new topic (`TruthWorld.createTopic`): its root, a service message from a member, which makes the topic. -/
def Server.createTopic (server : Server) (forum : Nat) (fromUser : Option Nat) (closed hidden pinned : Bool) :
    Server × Option LogEntry :=
  if !server.isForum (.channel forum) then (server, none)
  else
    let author := server.memberAuthor (.channel forum) fromUser
    let added := server.addMessageWith (.channel forum) fun id date =>
      { id, chat := .channel forum, author, outgoing := false, date, editDate := none, createsTopic := true }
    let topic : Topic := { id := added.2.1.id, date := added.2.1.date, closed, hidden, pinned, maxId := added.2.1.id }
    (added.1.updateTopics forum (· ++ [topic]), some added.2.2)

/-- A member's message in the topic (`TruthWorld.receiveInTopic`; none: General, made by its first message); none
for a topic the forum does not have. The topic's `maxId` rises to it. -/
def Server.receiveInTopic (server : Server) (forum : Nat) (topic : Option Nat) (fromUser : Option Nat) :
    Server × Option LogEntry :=
  let known := match topic with
    | some t => (server.topicsOf forum).any (·.id == t)
    | none => true
  if !server.isForum (.channel forum) || !known then (server, none)
  else
    let author := server.memberAuthor (.channel forum) fromUser
    let added := server.addMessageWith (.channel forum) fun id date =>
      { id, chat := .channel forum, author, outgoing := false, date, editDate := none, topic }
    let m := added.2.1
    let target := topic.getD 1
    let raised := added.1.updateTopics forum fun topics =>
      if topics.any (·.id == target) then
        topics.map fun (t : Topic) => if t.id == target then { t with maxId := max t.maxId m.id } else t
      else topics ++ [{ id := 1, date := m.date, closed := false, hidden := false, pinned := false, maxId := m.id }]
    (raised, some added.2.2)

/-- Deletes a topic other than General with all its messages, as one deletion (`TruthWorld.deleteTopic`). -/
def Server.deleteTopic (server : Server) (forum topic : Nat) : Server × Option LogEntry :=
  if topic == 1 || !(server.topicsOf forum).any (·.id == topic) then (server, none)
  else
    let deleted := server.delete (.channel forum) ((server.topicMessages forum topic).map (·.id)).toArray
    match deleted.2 with
    | none => (server, none)
    | some entry => (deleted.1.updateTopics forum (·.filter (·.id != topic)), some entry)

/-- The account's message in its saved messages, saved from `savedPeer` (`TruthWorld.saveMessage`); none without
saved messages. -/
def Server.saveMessage (server : Server) (savedPeer : Nat) : Server × Option LogEntry :=
  if (server.chat? .selfUser).isNone then (server, none)
  else
    let added := server.addMessageWith .selfUser fun id date =>
      { id, chat := .selfUser, author := some accountId, outgoing := true, date, editDate := none,
        savedPeer := some savedPeer }
    (added.1, some added.2.2)

structure ChannelSummary where
  channelId : Nat
  pts : Nat
  delivered : Nat
  deriving DecidableEq, Repr, Inhabited

/-- What the differential test compares after every operation. -/
structure Summary where
  pts : Nat
  qts : Nat
  seq : Nat
  date : Nat
  holdsClock : Bool
  channels : Array ChannelSummary
  deriving DecidableEq, Repr, Inhabited

def Server.summary (server : Server) : Summary :=
  { pts := server.pts, qts := server.qts, seq := server.seq, date := server.date, holdsClock := server.holdsClock,
    channels := (server.channels.map fun state =>
      ({ channelId := state.id, pts := state.pts, delivered := state.delivered } : ChannelSummary)).toArray }

end Model
