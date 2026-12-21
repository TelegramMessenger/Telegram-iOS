import Model.Server

/-!
The model server's answers, as `TruthAnswers.swift` gives them (`truthAnswer`), quirks included. Answering reads the
server and marks the channel pts it hands out as delivered, so `Server.answer` returns the server too.
-/

namespace Model

/-- How much one answer carries (`TruthLimits`). -/
structure Limits where
  /-- Log entries per `getDifference` answer; more makes it a `differenceSlice`. -/
  differenceSlice : Nat
  /-- A channel this many pts behind gets `channelDifferenceTooLong`. -/
  channelDifferenceTooLong : Nat
  /-- Messages a `channelDifferenceTooLong` carries, newest first. -/
  channelTooLongMessages : Nat
  deriving DecidableEq, Repr, Inhabited

def Limits.standard : Limits :=
  { differenceSlice := 20, channelDifferenceTooLong := 60, channelTooLongMessages := 20 }

/-- The message on the wire (`TruthApi.message`). -/
def Message.wire (m : Message) : WireMessage :=
  let post := m.chat.isChannel && m.author.isNone
  let fromId := match m.chat with
    | .user _ => if m.outgoing then none else m.author
    | .chat _ | .channel _ => m.author
    | .selfUser => none
  { peer := m.chat, id := m.id, date := m.date, outgoing := m.outgoing, fromId := if post then none else fromId,
    post, editDate := m.editDate, topic := m.topic, createsTopic := m.createsTopic, savedPeer := m.savedPeer }

def Message.entry (m : Message) : MessageEntry :=
  .message m.wire

def Server.state (server : Server) : WireState :=
  { pts := server.pts, qts := server.qts, date := server.date, seq := server.seq }

def Server.channelPts? (server : Server) (id : Nat) : Option Nat :=
  (server.channel? id).map (·.pts)

/-- An answer and the server after it. -/
structure Answered where
  server : Server
  answer : WireAnswer

/-! ### Differences -/

/-- What the taken log entries of a difference carry, gathered in log order. -/
structure Gathered where
  /-- Messages created by the entries gathered so far: their later edits are not sent (the message goes as it is). -/
  created : List Nat
  newMessages : Array WireMessage
  otherUpdates : Array WireUpdate

def Gathered.empty : Gathered :=
  { created := [], newMessages := #[], otherUpdates := #[] }

/-- One entry: a new message as it is now (absent once deleted), an edit of an older message that still exists, every
deletion. `current` finds a message as it is now; `editUpdate`/`deleteUpdate` build the domain's update kinds. -/
def Gathered.add (current : Nat → Option Message) (editUpdate : WireMessage → Nat → Nat → WireUpdate)
    (deleteUpdate : Array Nat → Nat → Nat → WireUpdate) (gathered : Gathered) (entry : LogEntry) : Gathered :=
  match entry.event with
  | .newMessage m =>
    { gathered with
      created := m.id :: gathered.created,
      newMessages := match current m.id with
        | some now => gathered.newMessages.push now.wire
        | none => gathered.newMessages }
  | .edit m =>
    if gathered.created.contains m.id then gathered
    else match current m.id with
      | some now => { gathered with otherUpdates := gathered.otherUpdates.push (editUpdate now.wire entry.pts entry.ptsCount) }
      | none => gathered
  | .delete _ ids =>
    { gathered with otherUpdates := gathered.otherUpdates.push (deleteUpdate ids entry.pts entry.ptsCount) }

def Gathered.ofEntries (current : Nat → Option Message) (editUpdate : WireMessage → Nat → Nat → WireUpdate)
    (deleteUpdate : Array Nat → Nat → Nat → WireUpdate) (entries : List LogEntry) : Gathered :=
  entries.foldl (Gathered.add current editUpdate deleteUpdate) Gathered.empty

/-- `updateChannelTooLong` for every channel with entries the app has not been sent, in the shape's order. -/
def Server.channelsTooLong (server : Server) : Array WireUpdate :=
  (server.channels.filter (fun c => c.pts > c.delivered)).toArray.map fun c => .channelTooLong c.id c.pts

def isTooLong (gap : Nat) (ptsTotalLimit : Option Nat) : Bool :=
  match ptsTotalLimit with
  | some limit => gap > limit
  | none => false

/-- `updates.getDifference` (`truthDifference`): empty at the server's pts; too long past `ptsTotalLimit`; else the
log after `pts`, at most `differenceSlice` entries; a slice carries the state at its last entry. -/
def Server.difference (server : Server) (limits : Limits) (pts : Nat) (ptsTotalLimit : Option Nat) : WireAnswer :=
  if pts ≥ server.pts then .differenceEmpty server.date server.seq
  else if isTooLong (server.pts - pts) ptsTotalLimit then .differenceTooLong server.pts
  else
    let entries := server.accountLog.filter (·.pts > pts)
    let taken := entries.take limits.differenceSlice
    let gathered := Gathered.ofEntries server.accountMessage? .editMessage .deleteMessages taken
    let otherUpdates := gathered.otherUpdates ++ server.channelsTooLong
    if taken.length < entries.length then
      .differenceSlice gathered.newMessages otherUpdates
        { server.state with pts := ((taken.getLast?).map (·.pts)).getD pts }
    else .difference gathered.newMessages otherUpdates server.state

/-- A chat's top in the chat list: its newest message, or its cleared top; none when it has neither. -/
structure Top where
  id : Nat
  date : Nat
  message : TopMessage

def Server.top? (server : Server) (chat : Peer) : Option Top :=
  match (server.messagesOf chat).getLast? with
  | some m => some { id := m.id, date := m.date, message := .message m.wire }
  | none => (server.clearedTop chat).map fun t => { id := t.id, date := t.date, message := .historyClear chat t.id t.date }

/-- A dialog, everything read; a channel's carries its pts, which marks it delivered (`truthDialog`). -/
structure Dialogged where
  server : Server
  dialog : Dialog

def Server.dialog (server : Server) (chat : Peer) (top : Nat) : Dialogged :=
  let pts := match chat with
    | .channel id => server.channelPts? id
    | _ => none
  let marked := match chat, pts with
    | .channel id, some p => server.setDelivered id p
    | _, _ => server
  { server := marked,
    dialog := { peer := chat, topMessage := top, readInboxMaxId := top, readOutboxMaxId := top, unreadCount := 0, pts } }

/-- `updates.getChannelDifference` (`truthChannelDifference`). Asked from below the channel's pts when its log has no
entry above that pts (the truth server traps there), the model answers `channelDifference p true [] []` at the asked
pts `p`; what the core should get there is decided with the channel domain, in M3. -/
def Server.channelDifference (server : Server) (limits : Limits) (channelId pts limit : Nat) : Answered :=
  let channelPts := (server.channelPts? channelId).getD 0
  let chat := Peer.channel channelId
  if pts ≥ channelPts then
    { server := server.setDelivered channelId channelPts, answer := .channelDifferenceEmpty channelPts }
  else if channelPts - pts > limits.channelDifferenceTooLong then
    let messages := (server.messagesOf chat)
    let newest := (messages.drop (messages.length - limits.channelTooLongMessages)).reverse.map Message.wire
    let top := ((messages.getLast?).map (·.id)).getD 0
    let dialogged := server.dialog chat top
    { server := dialogged.server, answer := .channelDifferenceTooLong dialogged.dialog newest.toArray }
  else
    let entries := (((server.channel? channelId).map (·.log)).getD []).filter (·.pts > pts)
    let taken := entries.take (max 1 limit)
    let gathered := Gathered.ofEntries (server.message? chat) .editChannelMessage (.deleteChannelMessages channelId) taken
    let newPts := ((taken.getLast?).map (·.pts)).getD pts
    { server := server.noteDelivered channelId newPts,
      answer := .channelDifference newPts (taken.length == entries.length) gathered.newMessages gathered.otherUpdates }

/-! ### History and messages -/

def keeps (maxId minId : Nat) (m : Message) : Bool :=
  (maxId == 0 || m.id < maxId) && (minId == 0 || m.id > minId)

/-- `messages.getHistory` (`truthHistory`): inside `minId < id < maxId`, newest first, the window from the first id
below `offsetId` (0: the newest) moved by `addOffset`, `limit` long. -/
def Server.history (server : Server) (peer : Peer) (offsetId : Nat) (addOffset : Int) (limit maxId minId : Nat) :
    WireAnswer :=
  let all := (server.messagesOf peer)
  let filtered := all.reverse.filter (keeps maxId minId)
  let index : Nat := if offsetId == 0 then 0 else (filtered.findIdx? (·.id < offsetId)).getD filtered.length
  let count : Int := filtered.length
  let lower : Int := max 0 (min count (index + addOffset))
  let upper : Int := max lower (min count (index + addOffset + limit))
  let window := ((filtered.drop lower.toNat).take (upper - lower).toNat).map Message.entry
  let offsetIdOffset := 1 + (filtered.filter (·.id > offsetId)).length
  match peer with
  | .channel id => .channelMessages ((server.channelPts? id).getD 0) all.length (some offsetIdOffset) window.toArray
  | _ =>
    if window.length == all.length then .messages window.toArray
    else .messagesSlice all.length offsetIdOffset window.toArray

def entryOf (found : Option Message) (id : Nat) : MessageEntry :=
  match found with
  | some m => m.entry
  | none => .empty id

/-! ### Dialogs -/

/-- The dialogs of `chats` that have a top, in order, with their top messages; channels marked delivered. -/
structure Dialogs where
  server : Server
  dialogs : Array Dialog
  messages : Array TopMessage

def Dialogs.add (acc : Dialogs) (chat : Peer) : Dialogs :=
  match acc.server.top? chat with
  | none => acc
  | some top =>
    let dialogged := acc.server.dialog chat top.id
    { server := dialogged.server, dialogs := acc.dialogs.push dialogged.dialog,
      messages := acc.messages.push top.message }

def Server.dialogsOf (server : Server) (chats : List Peer) : Dialogs :=
  chats.foldl Dialogs.add { server, dialogs := #[], messages := #[] }

/-- `Dialogs.add` for the pinned chats' answer (`truthDialogs(includesTopless:)`; owner, 2026-11-03: "Server includes
it"): a chat with no top is listed too, its top message 0 and no message. -/
def Dialogs.addPinned (acc : Dialogs) (chat : Peer) : Dialogs :=
  match acc.server.top? chat with
  | none =>
    let dialogged := acc.server.dialog chat 0
    { acc with server := dialogged.server, dialogs := acc.dialogs.push dialogged.dialog }
  | some _ => acc.add chat

/-- `messages.getPinnedDialogs`' dialogs: every chat of `chats`, in order, one with no top too. -/
def Server.pinnedDialogsOf (server : Server) (chats : List Peer) : Dialogs :=
  chats.foldl Dialogs.addPinned { server, dialogs := #[], messages := #[] }

/-- A dialog's place in the chat list: newest top first, then the top's id, then the peer (`offset_peer` names it). -/
structure DialogKey where
  date : Nat
  id : Nat
  peer : Nat
  deriving DecidableEq, Repr, Inhabited

/-- `a` sorts after `b` in the newest-first order. -/
def DialogKey.lt (a b : DialogKey) : Bool :=
  a.date < b.date || (a.date == b.date && (a.id < b.id || (a.id == b.id && a.peer < b.peer)))

/-- Below the offset `(date, id, peer)`; without an offset peer nothing ties below it (`Int64.min`). -/
def DialogKey.below (key : DialogKey) (date id : Nat) (peer : Option Nat) : Bool :=
  key.date < date || (key.date == date && (key.id < id || (key.id == id && match peer with
    | some p => key.peer < p
    | none => false)))

structure Ranked where
  chat : Peer
  key : DialogKey

def Server.ranked (server : Server) : List Ranked :=
  let withTops := server.shape.chats.filterMap fun chat =>
    (server.top? chat).map fun top => ({ chat, key := { date := top.date, id := top.id, peer := chat.orderKey } } : Ranked)
  withTops.mergeSort fun a b => !a.key.lt b.key

/-- `messages.getDialogs` (`truthAnswer`): the archive (`folderId` other than 0) is empty; the chat list newest top
first, paged from the first dialog below the offset. -/
def Server.getDialogs (server : Server) (folderId : Option Nat) (offsetDate offsetId : Nat) (offsetPeer : Option Peer)
    (limit : Nat) : Answered :=
  match folderId with
  | some folder =>
    if folder != 0 then { server, answer := .dialogs #[] #[] }
    else getDialogsPage server offsetDate offsetId offsetPeer limit
  | none => getDialogsPage server offsetDate offsetId offsetPeer limit
where
  getDialogsPage (server : Server) (offsetDate offsetId : Nat) (offsetPeer : Option Peer) (limit : Nat) : Answered :=
    let ordered := server.ranked
    let start :=
      if offsetDate != 0 || offsetId != 0 || offsetPeer.isSome then
        (ordered.findIdx? fun r => r.key.below offsetDate offsetId (offsetPeer.map Peer.orderKey)).getD ordered.length
      else 0
    let page := (ordered.drop start).take limit
    let built := server.dialogsOf (page.map (·.chat))
    if start == 0 && page.length == ordered.length then
      { server := built.server, answer := .dialogs built.dialogs built.messages }
    else { server := built.server, answer := .dialogsSlice ordered.length built.dialogs built.messages }

/-! ### Forum topics and saved dialogs (M5c) -/

/-- A topic the forum lists (it holds a message) and its top, its newest message. -/
structure ListedTopic where
  topic : Topic
  top : Message

/-- The topic on the wire: read up to the highest id it held, nothing unread; with read states (M6a) its inbox read
mark is the account's and the messages above it are unread. -/
def ListedTopic.wire (t : ListedTopic) (readStates : Bool) (unread : Nat) : WireTopic :=
  { id := t.topic.id, date := t.topic.date, topMessage := t.top.id,
    readInboxMaxId := if readStates then t.topic.read else t.topic.maxId,
    readOutboxMaxId := t.topic.maxId, unreadCount := if readStates then unread else 0, closed := t.topic.closed,
    hidden := t.topic.hidden, pinned := t.topic.pinned }

/-- The topic, when the forum lists it. -/
def Server.listedTopic? (server : Server) (forum topic : Nat) : Option ListedTopic :=
  match (server.topicsOf forum).find? (·.id == topic), (server.topicMessages forum topic).getLast? with
  | some t, some top => some { topic := t, top }
  | _, _ => none

/-- `a` sorts after `b` newest first: by the top's date, then its id, then the topic. -/
def topicBefore (a b : ListedTopic) : Bool :=
  let ka := (a.top.date, a.top.id, a.topic.id)
  let kb := (b.top.date, b.top.id, b.topic.id)
  ka.1 > kb.1 || (ka.1 == kb.1 && (ka.2.1 > kb.2.1 || (ka.2.1 == kb.2.1 && ka.2.2 > kb.2.2)))

/-- Below the offset `(date, id, topic)`. -/
def ListedTopic.below (t : ListedTopic) (date id topic : Nat) : Bool :=
  t.top.date < date || (t.top.date == date && (t.top.id < id || (t.top.id == id && t.topic.id < topic)))

/-- The forum's listed topics, newest top first. -/
def Server.rankedTopics (server : Server) (forum : Nat) : List ListedTopic :=
  ((server.topicsOf forum).filterMap fun t => server.listedTopic? forum t.id).mergeSort topicBefore

def Server.forumPts (server : Server) (peer : Peer) : Nat :=
  match peer with
  | .channel id => (server.channelPts? id).getD 0
  | _ => 0

def Server.forumId (peer : Peer) : Nat :=
  match peer with
  | .channel id => id
  | _ => 0

/-- The listed topic on the wire (`ListedTopic.wire`), its unread messages counted. -/
def Server.topicWire (server : Server) (forum : Nat) (t : ListedTopic) : WireTopic :=
  t.wire server.shape.readStates
    ((server.topicMessages forum t.topic.id).filter fun m => !m.outgoing && m.id > t.topic.read).length

/-- `messages.getForumTopics` (`truthForumTopics`): the forum's listed topics newest top first, from the first below
the offset (none: from the top), `limit` long, with their tops; the count is every listed topic, the pts the
channel's (not marked delivered). A peer that is no forum lists none. -/
def Server.getForumTopics (server : Server) (peer : Peer) (offsetDate offsetId offsetTopic limit : Nat) : WireAnswer :=
  let ordered := if server.isForum peer then server.rankedTopics (Server.forumId peer) else []
  let start :=
    if offsetDate != 0 || offsetId != 0 || offsetTopic != 0 then
      (ordered.findIdx? fun t => t.below offsetDate offsetId offsetTopic).getD ordered.length
    else 0
  let page := (ordered.drop start).take limit
  .forumTopics ordered.length (server.forumPts peer)
    (page.map fun t => ForumTopicEntry.topic (server.topicWire (Server.forumId peer) t)).toArray
    (page.map (·.top.wire)).toArray

/-- `messages.getForumTopicsByID`: each asked topic the forum lists, `forumTopicDeleted` for any other, in the asked
order; the tops of those listed. -/
def Server.getForumTopicsByID (server : Server) (peer : Peer) (topics : Array Nat) : WireAnswer :=
  let found := topics.toList.map fun id =>
    if server.isForum peer then server.listedTopic? (Server.forumId peer) id else none
  let entries := (topics.toList.zip found).map fun (id, t) => match t with
    | some t => ForumTopicEntry.topic (server.topicWire (Server.forumId peer) t)
    | none => .deleted id
  .forumTopics entries.length (server.forumPts peer) entries.toArray (found.filterMap (·.map (·.top.wire))).toArray

/-- A saved dialog and its top: the newest saved message from its peer. -/
structure SavedTop where
  peer : Nat
  top : Message

/-- The account's saved dialogs, newest top first. -/
def Server.savedTops (server : Server) : List SavedTop :=
  let messages := server.messagesOf .selfUser
  let peers := (messages.filterMap (·.savedPeer)).eraseDups
  let tops := peers.filterMap fun peer =>
    ((messages.filter (·.savedPeer == some peer)).getLast?).map fun top => ({ peer, top } : SavedTop)
  tops.mergeSort fun a b => a.top.date > b.top.date || (a.top.date == b.top.date && a.top.id > b.top.id)

def SavedTop.dialog (t : SavedTop) : SavedDialog :=
  { peer := t.peer, topMessage := t.top.id }

/-- `messages.getSavedDialogs` (`truthSavedDialogs`): newest top first, from the first below `(offsetDate, offsetId)`
(none: from the top), `limit` long; all of them `savedDialogs`, a part `savedDialogsSlice` with the count. -/
def Server.getSavedDialogs (server : Server) (offsetDate offsetId limit : Nat) : WireAnswer :=
  let ordered := server.savedTops
  let start :=
    if offsetDate != 0 || offsetId != 0 then
      (ordered.findIdx? fun t => t.top.date < offsetDate || (t.top.date == offsetDate && t.top.id < offsetId)).getD
        ordered.length
    else 0
  let page := (ordered.drop start).take limit
  let dialogs := (page.map SavedTop.dialog).toArray
  let messages := (page.map (·.top.wire)).toArray
  if start == 0 && page.length == ordered.length then .savedDialogs dialogs messages
  else .savedDialogsSlice ordered.length dialogs messages

/-- `messages.getSavedDialogsByID`: the asked users' dialogs that exist, in the asked order, with their tops. -/
def Server.getSavedDialogsByID (server : Server) (ids : Array Peer) : WireAnswer :=
  let tops := server.savedTops
  let found := ids.toList.filterMap fun
    | .user id => tops.find? (·.peer == id)
    | _ => none
  .savedDialogs (found.map SavedTop.dialog).toArray (found.map (·.top.wire)).toArray

/-! ### Read state (M6a) -/

/-- The chat's read marks: inbox, outbox, marked unread; none for a chat the server does not have. -/
def Server.marksOf (server : Server) (chat : Peer) : Option (Nat × Nat × Bool) :=
  match chat with
  | .channel id => (server.channel? id).map fun c => (c.readInbox, c.readOutbox, c.markedUnread)
  | _ => (server.chats.find? (·.peer == chat)).map fun s => (s.readInbox, s.readOutbox, s.markedUnread)

def Server.setMarks (server : Server) (chat : Peer) (f : Nat × Nat × Bool → Nat × Nat × Bool) : Server :=
  match chat with
  | .channel id => server.updateChannel id fun c =>
    let r := f (c.readInbox, c.readOutbox, c.markedUnread)
    { c with readInbox := r.1, readOutbox := r.2.1, markedUnread := r.2.2 }
  | _ => { server with chats := server.chats.map fun s =>
    if s.peer == chat then
      let r := f (s.readInbox, s.readOutbox, s.markedUnread)
      { s with readInbox := r.1, readOutbox := r.2.1, markedUnread := r.2.2 }
    else s }

/-- The chat's incoming messages above `mark`: what is unread. -/
def Server.unreadAbove (server : Server) (chat : Peer) (mark : Nat) : Nat :=
  ((server.messagesOf chat).filter fun m => !m.outgoing && m.id > mark).length

/-- Everything read (`TruthWorld.markAllRead`): each chat's marks at its newest message (0 with none), each topic's
at the highest id it held. -/
def Server.markAllRead (server : Server) : Server :=
  { server with
    chats := server.chats.map fun s =>
      let top := ((s.messages.getLast?).map (·.id)).getD 0
      { s with readInbox := top, readOutbox := top }
    channels := server.channels.map fun c =>
      let top := ((c.messages.getLast?).map (·.id)).getD 0
      { c with readInbox := top, readOutbox := top, topics := c.topics.map fun t => { t with read := t.maxId } } }

/-- Every chat's marks, in `TruthWorld.chats()`'s order (the shape's, then the saved messages). -/
def Server.readMarks (server : Server) : Array ReadMarks :=
  ((server.shape.chats ++ (if server.shape.savedMessages then [Peer.selfUser] else [])).filterMap fun chat =>
    (server.marksOf chat).map fun (i, o, u) => ({ chat, readInbox := i, readOutbox := o, markedUnread := u } : ReadMarks)).toArray

/-- A private chat's or basic group's mark moved: one entry of the account's pts. -/
def Server.logRead (server : Server) (chat : Peer) (outbox : Bool) (maxId : Nat) : Server × ReadEntry :=
  let entry : ReadEntry := { pts := server.pts + 1, ptsCount := 1, chat, outbox, maxId }
  ({ server with pts := entry.pts, readLog := server.readLog ++ [entry] }, entry)

/-- `messages.readHistory` (`truthReadHistory`): a private chat's or basic group's inbox mark rises to `maxId`, one pts
entry when it moved; the chat is no longer marked unread. A channel or an unknown chat moves nothing. -/
def Server.readHistoryOf (server : Server) (chat : Peer) (maxId : Nat) : Server × WireAnswer :=
  match chat.isChannel, server.marksOf chat with
  | false, some (inbox, _, _) =>
    let cleared := server.setMarks chat fun (i, o, _) => (i, o, false)
    if maxId > inbox then
      let logged := (cleared.setMarks chat fun (_, o, u) => (maxId, o, u)).logRead chat false maxId
      (logged.1, .affectedMessages logged.2.pts 1)
    else (cleared, .affectedMessages server.pts 0)
  | _, _ => (server, .affectedMessages server.pts 0)

/-- A forum's read up to `maxId` reads its topics too: each topic's mark rises to its newest message at or below it
(nothing for another channel). -/
def Server.readTopicsUpTo (server : Server) (channelId maxId : Nat) : Server :=
  if !server.isForum (.channel channelId) then server
  else server.updateTopics channelId fun topics => topics.map fun (t : Topic) =>
    let below := ((server.topicMessages channelId t.id).filter (·.id ≤ maxId)).map (·.id)
    { t with read := below.foldl max t.read }

/-- `channels.readHistory`: the channel's inbox mark rises, no pts; no longer marked unread; a forum's topics are read
up to it. -/
def Server.channelReadHistory (server : Server) (channelId maxId : Nat) : Server :=
  (server.setMarks (.channel channelId) fun (i, o, _) => (max i maxId, o, false)).readTopicsUpTo channelId maxId

/-- `messages.readDiscussion` of a forum topic: its mark rises (nothing for another peer or topic). -/
def Server.readTopic (server : Server) (peer : Peer) (topic maxId : Nat) : Server × Bool :=
  if !server.isForum peer || !(server.topicsOf (Server.forumId peer)).any (·.id == topic) then (server, false)
  else
    let moved := (server.topicsOf (Server.forumId peer)).any fun t => t.id == topic && t.read < maxId
    (server.updateTopics (Server.forumId peer) fun topics =>
      topics.map fun (t : Topic) => if t.id == topic then { t with read := max t.read maxId } else t, moved)

/-- A read elsewhere (`TruthWorld.readElsewhere`): another device of the account reads the chat up to `maxId`, or
(outbox) the other side reads the account's messages. The mark rises; a private chat's or basic group's read is an
entry of the account's pts, a channel's one with no pts. None when the mark would not move. -/
def Server.readElsewhere (server : Server) (chat : Peer) (outbox : Bool) (maxId : Nat) : Server × Option ReadEntry :=
  match server.marksOf chat with
  | none => (server, none)
  | some (i, o, _) =>
    if maxId ≤ (if outbox then o else i) then (server, none)
    else
      let marked := server.setMarks chat fun (i, o, u) => if outbox then (i, maxId, u) else (maxId, o, u)
      let marked := match chat, outbox with
        | .channel id, false => marked.readTopicsUpTo id maxId
        | _, _ => marked
      if chat.isChannel then (marked, some { pts := 0, ptsCount := 0, chat, outbox, maxId })
      else
        let logged := marked.logRead chat outbox maxId
        (logged.1, some logged.2)

/-- A forum topic read elsewhere: its mark rises (`updateReadChannelDiscussionInbox`); the mark, none when it would
not move. -/
def Server.readTopicElsewhere (server : Server) (forum topic maxId : Nat) : Server × Option Nat :=
  let read := server.readTopic (.channel forum) topic maxId
  (read.1, if read.2 then some maxId else none)

/-- A dialog with the chat's read marks and unread count (M6a). -/
def Server.dialogWithMarks (server : Server) (d : Dialog) : Dialog :=
  match server.marksOf d.peer with
  | some (i, o, u) =>
    { d with readInboxMaxId := i, readOutboxMaxId := o, unreadCount := server.unreadAbove d.peer i, unreadMark := u }
  | none => d

/-- Every dialog of an answer with its chat's read marks (M6a). -/
def Server.withReadMarks (server : Server) : WireAnswer → WireAnswer
  | .dialogs dialogs messages => .dialogs (dialogs.map server.dialogWithMarks) messages
  | .dialogsSlice count dialogs messages => .dialogsSlice count (dialogs.map server.dialogWithMarks) messages
  | .peerDialogs dialogs messages state => .peerDialogs (dialogs.map server.dialogWithMarks) messages state
  | .channelDifferenceTooLong dialog messages => .channelDifferenceTooLong (server.dialogWithMarks dialog) messages
  | answer => answer

/-- One entry of the account's pts: a message log entry, a read, or an archive move (M6b). -/
inductive AccountEntry where
  | log (e : LogEntry)
  | read (e : ReadEntry)
  | folder (e : FolderEntry)

def AccountEntry.pts : AccountEntry → Nat
  | .log e => e.pts
  | .read e => e.pts
  | .folder e => e.pts

/-- `Gathered.add` for an entry of either kind: a read is its update (still unread: what is above its mark now). -/
def Server.gatherAccountEntry (server : Server) (gathered : Gathered) : AccountEntry → Gathered
  | .log e => Gathered.add server.accountMessage? .editMessage .deleteMessages gathered e
  | .read e =>
    let update : WireUpdate :=
      if e.outbox then .readHistoryOutbox e.chat e.maxId e.pts e.ptsCount
      else .readHistoryInbox e.chat e.maxId (server.unreadAbove e.chat e.maxId) e.pts e.ptsCount
    { gathered with otherUpdates := gathered.otherUpdates.push update }
  | .folder e => { gathered with otherUpdates := gathered.otherUpdates.push (.folderPeers e.peers e.pts e.ptsCount) }

/-- `Server.difference` over the account's log, its reads and its archive moves (M6b), in pts order (`truthDifference`
with read and folder entries). -/
def Server.differenceExt (server : Server) (limits : Limits) (pts : Nat) (ptsTotalLimit : Option Nat) : WireAnswer :=
  if pts ≥ server.pts then .differenceEmpty server.date server.seq
  else if isTooLong (server.pts - pts) ptsTotalLimit then .differenceTooLong server.pts
  else
    let all := ((server.accountLog.map AccountEntry.log) ++ (server.readLog.map AccountEntry.read) ++
      (server.folderLog.map AccountEntry.folder)).mergeSort fun a b => a.pts ≤ b.pts
    let entries := all.filter (·.pts > pts)
    let taken := entries.take limits.differenceSlice
    let gathered := taken.foldl server.gatherAccountEntry Gathered.empty
    let otherUpdates := gathered.otherUpdates ++ server.channelsTooLong
    if taken.length < entries.length then
      .differenceSlice gathered.newMessages otherUpdates
        { server.state with pts := ((taken.getLast?).map (·.pts)).getD pts }
    else .difference gathered.newMessages otherUpdates server.state

/-! ### The outbox (M6b) -/

/-- The chats the server has, in `TruthWorld.chats()`'s order: the shape's, then the saved messages. -/
def Server.knownChats (server : Server) : List Peer :=
  server.shape.chats ++ (if server.shape.savedMessages then [Peer.selfUser] else [])

/-- `folders.editPeerFolders` (`TruthWorld.editFolders`): each named chat the server has goes to its folder (1 the
archive, which unpins it, anything else the root list); one entry of the account's pts for the chats that moved, none
when none did. -/
def Server.editFolders (server : Server) (peers : Array FolderPeer) : Server × Option FolderEntry :=
  let step := fun (acc : List Peer × List FolderPeer) (item : FolderPeer) =>
    if !server.knownChats.contains item.peer then acc
    else
      let archive := item.folderId == 1
      if acc.1.contains item.peer != archive then
        (if archive then acc.1 ++ [item.peer] else acc.1.filter (· != item.peer),
          acc.2 ++ [{ peer := item.peer, folderId := if archive then 1 else 0 }])
      else acc
  let result := peers.toList.foldl step (server.archived, [])
  if result.2.isEmpty then (server, none)
  else
    let entry : FolderEntry := { pts := server.pts + 1, ptsCount := 1, peers := result.2.toArray }
    let archivedNow := (result.2.filter (·.folderId == 1)).map (·.peer)
    let pinned := server.pinned.filter fun chat => !archivedNow.contains chat
    ({ server with archived := result.1, pinned, pts := entry.pts, folderLog := server.folderLog ++ [entry] },
      some entry)

/-- `messages.reorderPinnedDialogs` of the root list with `force` (`TruthWorld.reorderPinned`): the pinned chats become
the order's chats the server has, in order, each once. An archived chat is not in the root list and is left out
(archiving one unpins it: no chat is pinned and archived at once). -/
def Server.reorderPinned (server : Server) (order : Array Peer) : Server :=
  let keeps (acc : List Peer) (chat : Peer) : Bool :=
    server.knownChats.contains chat && !server.archived.contains chat && !acc.contains chat
  { server with pinned := order.toList.foldl (fun acc chat => if keeps acc chat then acc ++ [chat] else acc) [] }

/-- The pinned chats set elsewhere (`TruthWorld.pinnedElsewhere`): the new order, none when it did not change. -/
def Server.pinnedElsewhere (server : Server) (order : Array Peer) : Server × Option (Array Peer) :=
  let after := server.reorderPinned order
  (after, if after.pinned != server.pinned then some after.pinned.toArray else none)

/-- The chat's draft, empty without one. -/
def Server.draftOf (server : Server) (chat : Peer) : String :=
  ((server.drafts.find? (·.chat == chat)).map (·.text)).getD ""

/-- `messages.saveDraft` (`TruthWorld.saveDraft`): the chat's draft becomes `text`; empty clears it. -/
def Server.saveDraft (server : Server) (chat : Peer) (text : String) : Server :=
  let rest := server.drafts.filter (·.chat != chat)
  { server with drafts := if text.isEmpty then rest else rest ++ [{ chat, text }] }

/-- A draft set elsewhere (`TruthWorld.draftElsewhere`): of a chat the server has, when it changes; the draft (empty
text: cleared), none when nothing changed. -/
def Server.draftElsewhere (server : Server) (chat : Peer) (text : String) : Server × Option Draft :=
  if !server.knownChats.contains chat || server.draftOf chat == text then (server, none)
  else (server.saveDraft chat text, some { chat, text })

/-- The ids, each once, ascending. -/
def uniqueSorted (ids : Array Nat) : List Nat :=
  ids.toList.eraseDups.mergeSort (· ≤ ·)

/-- `messages.deleteMessages` (`TruthWorld.deleteFromApp`): the ids the private chats and basic groups (and the saved
messages) still have, one entry per chat in their order; the account's pts after, and the count deleted. -/
def Server.deleteFromApp (server : Server) (ids : Array Nat) : Server × WireAnswer :=
  let unique := uniqueSorted ids
  let result := server.chats.foldl (fun (acc : Server × Nat) state =>
    let existing := unique.filter fun id => (acc.1.message? state.peer id).isSome
    if existing.isEmpty then acc
    else ((acc.1.delete state.peer existing.toArray).1, acc.2 + existing.length)) (server, 0)
  (result.1, .affectedMessages result.1.pts result.2)

/-- `channels.deleteMessages` (`TruthWorld.deleteFromApp(channelId:)`): the ids the channel still has, one entry of
its pts; the pts and the count (nothing deleted: the channel's pts, 0 for a channel the server does not have). -/
def Server.channelDeleteFromApp (server : Server) (channelId : Nat) (ids : Array Nat) : Server × WireAnswer :=
  let existing := (uniqueSorted ids).filter fun id => (server.message? (.channel channelId) id).isSome
  match server.channel? channelId with
  | none => (server, .affectedMessages 0 0)
  | some c =>
    if existing.isEmpty then (server, .affectedMessages c.pts 0)
    else match server.delete (.channel channelId) existing.toArray with
      | (s, some e) => (s, .affectedMessages e.pts e.ptsCount)
      | (s, none) => (s, .affectedMessages c.pts 0)

def addClearId (ids : List Nat) (id : Nat) : List Nat :=
  if ids.contains id then ids else ids ++ [id]

/-- `messages.deleteHistory` of a private chat or basic group (`TruthWorld.clearHistoryFromApp`): every message up to
`maxId` deleted as one entry; a chat left empty keeps its old top as its cleared top. The pts, the count, offset 0. -/
def Server.clearHistoryFromApp (server : Server) (chat : Peer) (maxId : Nat) : Server × WireAnswer :=
  if chat.isChannel || (server.chat? chat).isNone then (server, .affectedHistory server.pts 0 0)
  else
    let noted := server.updateChat chat fun state => { state with historyClearIds := addClearId state.historyClearIds maxId }
    let all := noted.messagesOf chat
    let deleted := all.filter (·.id ≤ maxId)
    match deleted.getLast? with
    | none => (noted, .affectedHistory noted.pts 0 0)
    | some top =>
      match noted.delete chat (deleted.map (·.id)).toArray with
      | (s, some e) =>
        let cleared := if deleted.length == all.length then
            s.updateChat chat fun state => { state with
              clearedTop := some { id := top.id, date := top.date },
              historyClearIds := addClearId state.historyClearIds top.id }
          else s
        (cleared, .affectedHistory e.pts e.ptsCount 0)
      | (s, none) => (s, .affectedHistory s.pts 0 0)

/-- The outbox's copies (M6b): the pinned chats in order, the archived chats and the drafts in the chats' order. -/
def Server.outboxCopies (server : Server) : OutboxCopies :=
  { pinned := server.pinned.toArray,
    archived := (server.knownChats.filter server.archived.contains).toArray,
    drafts := (server.knownChats.filterMap fun chat =>
      (server.drafts.find? (·.chat == chat))).toArray }

/-- `messages.getDialogs` with the archive and the pinned chats (M6b, `truthAnswer`): the root list (no folder, or 0)
or the archive (1, empty unless something is archived; any other folder is empty); the root's first page lists its
pinned chats with a top first, in order; the rest of a list is its unpinned chats by top, paged as `dialogsPageOf`;
the count of a slice counts the pinned ones too. -/
def Server.chatListPage (server : Server) (folderId : Option Nat) (offsetDate offsetId : Nat)
    (offsetPeer : Option Peer) (limit : Nat) : Answered :=
  let inArchive := folderId == some 1
  if (folderId.getD 0) != 0 && !(inArchive && !server.archived.isEmpty) then { server, answer := .dialogs #[] #[] }
  else
    let pinned := if inArchive then [] else server.pinned.filter fun chat => (server.top? chat).isSome
    let listed := server.knownChats.filter fun chat => server.archived.contains chat == inArchive && !server.pinned.contains chat
    let withTops := listed.filterMap fun chat =>
      (server.top? chat).map fun top => ({ chat, key := { date := top.date, id := top.id, peer := chat.orderKey } } : Ranked)
    let ordered := withTops.mergeSort fun a b => !a.key.lt b.key
    let firstPage := offsetDate == 0 && offsetId == 0 && offsetPeer.isNone
    let start :=
      if !firstPage then
        (ordered.findIdx? fun r => r.key.below offsetDate offsetId (offsetPeer.map Peer.orderKey)).getD ordered.length
      else 0
    let page := (ordered.drop start).take limit
    let built := server.dialogsOf ((if firstPage then pinned else []) ++ page.map (·.chat))
    -- The root list's first page names a non-empty archive first (`dialogFolder`, M7b): its newest chat and top.
    let archiveNewest := ((server.knownChats.filter fun chat => server.archived.contains chat && !server.pinned.contains chat).filterMap
      fun chat => (server.top? chat).map fun top => ({ chat, key := { date := top.date, id := top.id, peer := chat.orderKey } } : Ranked))
      |>.mergeSort fun a b => !a.key.lt b.key
    let folder : Array Dialog := match archiveNewest.head?, !inArchive && firstPage with
      | some newest, true =>
        #[{ peer := newest.chat, topMessage := newest.key.id, readInboxMaxId := 0, readOutboxMaxId := 0, unreadCount := 0,
            pts := none, archiveFolder := true }]
      | _, _ => #[]
    let dialogs := folder ++ built.dialogs
    if start == 0 && page.length == ordered.length then
      { server := built.server, answer := .dialogs dialogs built.messages }
    else { server := built.server, answer := .dialogsSlice (pinned.length + ordered.length) dialogs built.messages }

/-- A dialog flagged as the server lists it (M6b): pinned, archived. -/
def Server.dialogInList (server : Server) (d : Dialog) : Dialog :=
  if d.archiveFolder then d
  else { d with pinned := server.pinned.contains d.peer, folderId := if server.archived.contains d.peer then some 1 else none }

/-- Every dialog of an answer flagged as the server lists it (M6b). -/
def Server.withChatList (server : Server) : WireAnswer → WireAnswer
  | .dialogs dialogs messages => .dialogs (dialogs.map server.dialogInList) messages
  | .dialogsSlice count dialogs messages => .dialogsSlice count (dialogs.map server.dialogInList) messages
  | .peerDialogs dialogs messages state => .peerDialogs (dialogs.map server.dialogInList) messages state
  | .channelDifferenceTooLong dialog messages => .channelDifferenceTooLong (server.dialogInList dialog) messages
  | answer => answer

/-! ### The answer -/

def answered (result : Answered) : Server × Option WireAnswer :=
  (result.server, some result.answer)

/-- The server's answer to `request` and the server after it; `none` for a function the truth server does not
answer. -/
def Server.answer (server : Server) (limits : Limits) (request : WireRequest) : Server × Option WireAnswer :=
  match request with
  | .getState => (server, some (.state server.state))
  | .getDifference pts _ ptsTotalLimit _ _ => (server, some (server.difference limits pts ptsTotalLimit))
  | .getChannelDifference channelId pts limit => answered (server.channelDifference limits channelId pts limit)
  | .getHistory peer offsetId addOffset limit maxId minId =>
    (server, some (server.history peer offsetId addOffset limit maxId minId))
  | .getMessages ids => (server, some (.messages (ids.map fun id => entryOf (server.accountMessage? id) id)))
  | .channelsGetMessages channelId ids =>
    (server, some (.channelMessages ((server.channelPts? channelId).getD 0) ids.size none
      (ids.map fun id => entryOf (server.message? (.channel channelId) id) id)))
  | .getDialogs folderId offsetDate offsetId offsetPeer limit =>
    answered (server.getDialogs folderId offsetDate offsetId offsetPeer limit)
  | .getPinnedDialogs _ => (server, some (.peerDialogs #[] #[] server.state))
  | .getPeerDialogs peers =>
    let built := server.dialogsOf peers.toList
    (built.server, some (.peerDialogs built.dialogs built.messages built.server.state))
  | .getForumTopics peer offsetDate offsetId offsetTopic limit =>
    (server, some (server.getForumTopics peer offsetDate offsetId offsetTopic limit))
  | .getForumTopicsByID peer topics => (server, some (server.getForumTopicsByID peer topics))
  | .getSavedDialogs offsetDate offsetId limit => (server, some (server.getSavedDialogs offsetDate offsetId limit))
  | .getSavedDialogsByID ids => (server, some (server.getSavedDialogsByID ids))
  -- The reads (M6a) change the server, so only `answerExt` answers them: `Server.answer`, the world's, keeps every
  -- server (`pts_answer`).
  | .readHistory .. | .channelsReadHistory .. | .markDialogUnread .. | .readDiscussion .. => (server, none)
  -- So do the outbox's (M6b).
  | .reorderPinnedDialogs .. | .editPeerFolders .. | .saveDraft .. | .deleteMessages .. | .channelsDeleteMessages ..
  | .deleteHistory .. => (server, none)
  | .other => (server, none)

/-- `getDialogs` over `chats`, ranked as `Server.ranked` ranks the shape's (`getDialogs.getDialogsPage`'s paging). -/
def Server.dialogsPageOf (server : Server) (chats : List Peer) (offsetDate offsetId : Nat) (offsetPeer : Option Peer)
    (limit : Nat) : Answered :=
  let withTops := chats.filterMap fun chat =>
    (server.top? chat).map fun top => ({ chat, key := { date := top.date, id := top.id, peer := chat.orderKey } } : Ranked)
  let ordered := withTops.mergeSort fun a b => !a.key.lt b.key
  let start :=
    if offsetDate != 0 || offsetId != 0 || offsetPeer.isSome then
      (ordered.findIdx? fun r => r.key.below offsetDate offsetId (offsetPeer.map Peer.orderKey)).getD ordered.length
    else 0
  let page := (ordered.drop start).take limit
  let built := server.dialogsOf (page.map (·.chat))
  if start == 0 && page.length == ordered.length then
    { server := built.server, answer := .dialogs built.dialogs built.messages }
  else { server := built.server, answer := .dialogsSlice ordered.length built.dialogs built.messages }

/-- `Server.answer` for a server made by `makeWith` (what the differential test asks, M5c): with saved messages the
chat list lists the account's own chat too, after the shape's chats (`TruthWorld.chats()`). -/
def Server.answerExt (server : Server) (limits : Limits) (request : WireRequest) : Server × Option WireAnswer :=
  let result := match request with
    | .getDialogs folderId offsetDate offsetId offsetPeer limit =>
      if server.shape.outbox then answered (server.chatListPage folderId offsetDate offsetId offsetPeer limit)
      else if server.shape.savedMessages && (folderId.getD 0) == 0 then
        answered (server.dialogsPageOf (server.shape.chats ++ [.selfUser]) offsetDate offsetId offsetPeer limit)
      else server.answer limits request
    | .getDifference pts _ ptsTotalLimit _ _ =>
      if server.shape.readStates || server.shape.outbox then (server, some (server.differenceExt limits pts ptsTotalLimit))
      else server.answer limits request
    | .getPinnedDialogs folderId =>
      if server.shape.outbox then
        let built := server.pinnedDialogsOf (if folderId == 0 then server.pinned else [])
        (built.server, some (.peerDialogs built.dialogs built.messages built.server.state))
      else server.answer limits request
    | .reorderPinnedDialogs folderId order =>
      (if folderId == 0 then server.reorderPinned order else server, some (.bool true))
    | .editPeerFolders peers =>
      let moved := server.editFolders peers
      (moved.1, some (.boxedUpdates (match moved.2 with
        | some e => #[.folderPeers e.peers e.pts e.ptsCount]
        | none => #[])))
    | .saveDraft peer text => (server.saveDraft peer text, some (.bool true))
    | .deleteMessages ids _ =>
      let deleted := server.deleteFromApp ids
      (deleted.1, some deleted.2)
    | .channelsDeleteMessages channelId ids =>
      let deleted := server.channelDeleteFromApp channelId ids
      (deleted.1, some deleted.2)
    | .deleteHistory peer maxId _ _ =>
      let cleared := server.clearHistoryFromApp peer maxId
      (cleared.1, some cleared.2)
    | .readHistory peer maxId =>
      let read := server.readHistoryOf peer maxId
      (read.1, some read.2)
    | .channelsReadHistory channelId maxId => (server.channelReadHistory channelId maxId, some (.bool true))
    | .markDialogUnread peer unread => (server.setMarks peer (fun (i, o, _) => (i, o, unread)), some (.bool true))
    | .readDiscussion peer msgId readMaxId => ((server.readTopic peer msgId readMaxId).1, some (.bool true))
    | _ => server.answer limits request
  -- With read states (M6a) every dialog answers its chat's marks, read on the server the answer left; every dialog is
  -- flagged pinned and archived as the server lists it (M6b; neither, without the outbox's copies).
  let marked := if server.shape.readStates then (result.1, result.2.map result.1.withReadMarks) else result
  (marked.1, marked.2.map marked.1.withChatList)

end Model
