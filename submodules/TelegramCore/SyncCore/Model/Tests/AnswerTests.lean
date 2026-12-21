import Model.Answers

/-! `Server.answer` against `TruthAnswers.swift`'s rules (`TruthWorldTests`, and the plan's Review Focus). A failing
`#guard` fails the build of `ModelLeanTests`. -/

open Model

namespace Model.Tests.AnswerTests

def B : Nat := 1700000000
def w0 : Server := Server.make Shape.small B

def receiveN (server : Server) (chat : Peer) : Nat → Server
  | 0 => server
  | n + 1 => receiveN (server.receive chat none).1 chat n
def ask (server : Server) (request : WireRequest) : Option WireAnswer := (server.answer Limits.standard request).2
def asked (server : Server) (request : WireRequest) : Server := (server.answer Limits.standard request).1

def entryIds (entries : Array MessageEntry) : List Nat :=
  entries.toList.map fun
    | .message m => m.id
    | .empty id => id
def wireIds (messages : Array WireMessage) : List Nat := messages.toList.map (·.id)
def dialogPeers (dialogs : Array Dialog) : List Peer := dialogs.toList.map (·.peer)
def history (server : Server) (peer : Peer) (offsetId : Nat) (addOffset : Int) (limit maxId minId : Nat) :
    Option WireAnswer :=
  ask server (.getHistory peer offsetId addOffset limit maxId minId)
def slice? : Option WireAnswer → Option (Nat × Nat × List Nat)
  | some (.messagesSlice count offset messages) => some (count, offset, entryIds messages)
  | _ => none
def delivered (server : Server) (id : Nat) : Option Nat :=
  (server.summary.channels.toList.find? (·.channelId == id)).map (·.delivered)
def incoming (peer : Peer) (id date author : Nat) : WireMessage :=
  { peer, id, date, outgoing := false, fromId := some author, post := false, editDate := none }

-- dialogsPageOnATieByOffsetPeer
def tie : Server := (((w0.setHoldsClock true).receive (.user 201) none).1.receive (.channel 301) none).1
#guard match ask tie (.getDialogs none 0 0 none 1) with
  | some (.dialogsSlice 2 dialogs _) => dialogPeers dialogs == [.channel 301]
  | _ => false
#guard match ask tie (.getDialogs none B 1 (some (.channel 301)) 1) with
  | some (.dialogsSlice 2 dialogs _) => dialogPeers dialogs == [.user 201]
  | _ => false

-- dialogsMarkChannelsDelivered
def marked : Server := ((w0.receive (.channel 301) none).1.receive (.user 201) none).1
#guard ask marked (.getDifference 1 none none 0 0) ==
  some (.difference #[incoming (.user 201) 1 (B + 2) 201] #[.channelTooLong 301 2] ⟨2, 0, B + 2, 1⟩)
#guard ask (asked marked (.getDialogs none 0 0 none 100)) (.getDifference 1 none none 0 0) ==
  some (.difference #[incoming (.user 201) 1 (B + 2) 201] #[] ⟨2, 0, B + 2, 1⟩)

-- historyWindows
def five : Server := receiveN w0 (.user 201) 5
#guard slice? (history five (.user 201) 0 0 2 0 0) == some (5, 6, [5, 4])
#guard slice? (history five (.user 201) 3 (-1) 3 0 0) == some (5, 3, [3, 2, 1])
#guard slice? (history five (.user 201) 3 (-10) 3 0 0) == some (5, 3, [])
#guard slice? (history five (.user 201) 0 0 0 0 0) == some (5, 6, [])
#guard slice? (history five (.user 201) 0 0 100 4 1) == some (5, 3, [3, 2])
#guard slice? (history five (.user 201) 9 0 2 0 0) == some (5, 1, [5, 4])
#guard slice? (history five (.user 201) 1 0 2 0 0) == some (5, 5, [])
#guard match history five (.user 201) 0 0 100 0 0 with
  | some (.messages messages) => entryIds messages == [5, 4, 3, 2, 1]
  | _ => false
#guard match history (receiveN w0 (.channel 301) 3) (.channel 301) 0 0 100 0 0 with
  | some (.channelMessages 4 3 (some 4) messages) => entryIds messages == [3, 2, 1]
  | _ => false

-- differenceBoundaries
def twenty : Server := receiveN w0 (.user 201) 20
def twentyOne : Server := receiveN w0 (.user 201) 21
#guard match ask twenty (.getDifference 1 none none 0 0) with
  | some (.difference messages _ _) => messages.size == 20
  | _ => false
#guard match ask twentyOne (.getDifference 1 none none 0 0) with
  | some (.differenceSlice messages _ state) => messages.size == 20 && state == ⟨21, 0, B + 21, 1⟩
  | _ => false
#guard match ask twentyOne (.getDifference 2 none (some 20) 0 0) with
  | some (.difference messages _ _) => messages.size == 20
  | _ => false
#guard ask twentyOne (.getDifference 1 none (some 20) 0 0) == some (.differenceTooLong 22)
#guard ask twentyOne (.getDifference 22 none none 0 0) == some (.differenceEmpty (B + 21) 1)
#guard ask twentyOne (.getDifference 30 none none 0 0) == some (.differenceEmpty (B + 21) 1)
def createdThenEdited : Server := ((w0.receive (.user 201) none).1.edit (.user 201) 1).1
#guard ask createdThenEdited (.getDifference 1 none none 0 0) ==
  some (.difference #[{ incoming (.user 201) 1 (B + 1) 201 with editDate := some (B + 2) }] #[] ⟨3, 0, B + 2, 1⟩)
#guard ask createdThenEdited (.getDifference 2 none none 0 0) ==
  some (.difference #[] #[.editMessage { incoming (.user 201) 1 (B + 1) 201 with editDate := some (B + 2) } 3 1]
    ⟨3, 0, B + 2, 1⟩)
#guard ask ((w0.receive (.user 201) none).1.delete (.user 201) #[1]).1 (.getDifference 1 none none 0 0) ==
  some (.difference #[] #[.deleteMessages #[1] 3 1] ⟨3, 0, B + 1, 1⟩)

-- channelDifferenceBoundaries
def sixtyOne : Server := receiveN w0 (.channel 301) 61
def tooLongDialog : Dialog :=
  { peer := .channel 301, topMessage := 61, readInboxMaxId := 61, readOutboxMaxId := 61, unreadCount := 0,
    pts := some 62 }
#guard match ask sixtyOne (.getChannelDifference 301 1 100) with
  | some (.channelDifferenceTooLong dialog messages) =>
    dialog == tooLongDialog && wireIds messages == (List.range 20).map (61 - ·)
  | _ => false
#guard match ask sixtyOne (.getChannelDifference 301 2 100) with
  | some (.channelDifference 62 true messages _) => wireIds messages == (List.range 60).map (· + 2)
  | _ => false
#guard match ask sixtyOne (.getChannelDifference 301 2 0) with
  | some (.channelDifference 3 false messages _) => wireIds messages == [2]
  | _ => false
#guard ask sixtyOne (.getChannelDifference 301 62 100) == some (.channelDifferenceEmpty 62)
#guard delivered (asked sixtyOne (.getChannelDifference 301 62 100)) 301 == some 62
#guard delivered (asked sixtyOne (.getChannelDifference 301 1 100)) 301 == some 62
#guard delivered (asked sixtyOne (.getChannelDifference 301 2 0)) 301 == some 3
#guard ask sixtyOne (.getChannelDifference 999 5 100) == some (.channelDifferenceEmpty 0)

-- messagesById
def oneEach : Server := ((w0.receive (.user 201) none).1.receive (.channel 301) none).1
#guard match ask oneEach (.getMessages #[1, 7]) with
  | some (.messages messages) => entryIds messages == [1, 7] && messages[1]? == some (MessageEntry.empty 7)
  | _ => false
#guard match ask oneEach (.channelsGetMessages 301 #[1, 5]) with
  | some (.channelMessages 2 2 none messages) => entryIds messages == [1, 5]
  | _ => false

-- dialogsAndFolders
def three : Server := (((w0.receive (.user 201) none).1.receive (.chat 801) none).1.receive (.channel 302) none).1
#guard match ask three (.getDialogs none 0 0 none 100) with
  | some (.dialogs dialogs _) => dialogs.size == 3
  | _ => false
#guard match ask three (.getDialogs (some 0) 0 0 none 100) with
  | some (.dialogs dialogs _) => dialogs.size == 3
  | _ => false
#guard match ask three (.getDialogs none 0 0 none 2) with
  | some (.dialogsSlice 3 dialogs _) => dialogPeers dialogs == [.channel 302, .chat 801]
  | _ => false
#guard ask three (.getDialogs (some 1) 0 0 none 100) == some (.dialogs #[] #[])

-- clearedTopIsAHistoryClear
def cleared : Server := ((receiveN w0 (.user 201) 2).clearHistory (.user 201)).1
#guard match ask cleared (.getDialogs none 0 0 none 100) with
  | some (.dialogs dialogs messages) =>
    dialogs.toList.map (fun d => (d.peer, d.topMessage)) == [(.user 201, 2)] &&
      messages.toList == [.historyClear (.user 201) 2 (B + 2)]
  | _ => false

-- peerDialogsInOrder
#guard match ask oneEach (.getPeerDialogs #[.channel 301, .selfUser, .user 202, .user 201]) with
  | some (.peerDialogs dialogs _ state) => dialogPeers dialogs == [.channel 301, .user 201] && state == ⟨2, 0, B + 2, 1⟩
  | _ => false
#guard delivered (asked oneEach (.getPeerDialogs #[.channel 301])) 301 == some 2
#guard delivered oneEach 301 == some 1
#guard ask oneEach (.getPinnedDialogs 0) == some (.peerDialogs #[] #[] ⟨2, 0, B + 2, 1⟩)
#guard ask oneEach .getState == some (.state ⟨2, 0, B + 2, 1⟩)
#guard ask oneEach .other == none

/-! Forum topics and saved dialogs (M5c): megagroup 302 is a forum, the account has saved messages. -/

def forumShape : Shape := { Shape.small with forums := #[302], savedMessages := true }
def f0 : Server := Server.makeWith forumShape B
/-- General 1 (forum id 1), topic 2 (root id 2), a message in it (3), topic 4 (root 4), a General message (5). -/
def f1 : Server :=
  let s := (f0.receiveInTopic 302 none (some 201)).1
  let s := (s.createTopic 302 (some 202) false false true).1
  let s := (s.receiveInTopic 302 (some 2) (some 203)).1
  let s := (s.createTopic 302 (some 201) true false false).1
  (s.receiveInTopic 302 none (some 202)).1
def topicIds : Option WireAnswer → List Nat
  | some (.forumTopics _ _ topics _) => topics.toList.map fun
    | .topic t => t.id
    | .deleted id => id
  | _ => []
def topicTops : Option WireAnswer → List Nat
  | some (.forumTopics _ _ _ messages) => wireIds messages
  | _ => []

#guard (f1.topicsOf 302).map (·.id) == [1, 2, 4]
#guard topicIds (ask f1 (.getForumTopics (.channel 302) 0 0 0 100)) == [1, 4, 2]
#guard topicTops (ask f1 (.getForumTopics (.channel 302) 0 0 0 100)) == [5, 4, 3]
-- The next page starts below the last topic of the first.
#guard topicIds (ask f1 (.getForumTopics (.channel 302) (B + 4) 4 4 100)) == [2]
#guard topicIds (ask f1 (.getForumTopics (.channel 302) (B + 3) 3 2 100)) == []
#guard topicIds (ask f1 (.getForumTopics (.channel 301) 0 0 0 100)) == []
-- A topic deleted with its messages is `forumTopicDeleted` by id; its read id stays the highest it held.
def f2 : Server := (f1.deleteTopic 302 2).1
#guard (f2.topicMessages 302 2).isEmpty
def topic4 : WireTopic :=
  { id := 4, date := B + 4, topMessage := 4, readInboxMaxId := 4, readOutboxMaxId := 4, unreadCount := 0,
    closed := true, hidden := false, pinned := false }
#guard ask f2 (.getForumTopicsByID (.channel 302) #[2, 4]) ==
  some (.forumTopics 2 8 #[.deleted 2, .topic topic4] #[(f1.message? (.channel 302) 4).get!.wire])
#guard (f1.deleteTopic 302 1).2 == none
#guard (f1.receiveInTopic 302 (some 9) none).2 == none
-- Saved dialogs: newest top first, each by the user its messages were saved from.
def s1 : Server :=
  let s := (f0.saveMessage 201).1
  let s := (s.saveMessage 202).1
  (s.saveMessage 201).1
def savedPeers : Option WireAnswer → List Nat
  | some (.savedDialogs dialogs _) | some (.savedDialogsSlice _ dialogs _) => dialogs.toList.map (·.peer)
  | _ => []
#guard savedPeers (ask s1 (.getSavedDialogs 0 0 100)) == [201, 202]
#guard (match ask s1 (.getSavedDialogs 0 0 1) with | some (.savedDialogsSlice 2 _ _) => true | _ => false)
#guard savedPeers (ask s1 (.getSavedDialogs (B + 2) 2 100)) == []
#guard savedPeers (ask s1 (.getSavedDialogsByID #[.user 202, .user 203])) == [202]
#guard (s1.existing .selfUser).toList.map (·.savedPeer) == [some 201, some 202, some 201]
-- The chat list lists the saved messages too.
#guard (match (s1.answerExt Limits.standard (.getDialogs none 0 0 none 100)).2 with
  | some (.dialogs dialogs _) => dialogPeers dialogs == [.selfUser]
  | _ => false)

/-! Read state (M6a): user 201 with three messages, then everything read and two more. -/

def readShape : Shape := { Shape.small with readStates := true }
def r1 : Server :=
  let s := receiveN (Server.make readShape B) (.user 201) 3
  receiveN s.markAllRead (.user 201) 2
def dialogOf : Option WireAnswer → Option Dialog
  | some (.peerDialogs dialogs _ _) => dialogs[0]?
  | _ => none

#guard r1.marksOf (.user 201) == some (3, 3, false)
#guard (dialogOf (r1.answerExt Limits.standard (.getPeerDialogs #[.user 201])).2).map (fun d => (d.readInboxMaxId, d.unreadCount)) == some (3, 2)
-- Without read states everything is read, as before.
#guard (dialogOf (r1.answer Limits.standard (.getPeerDialogs #[.user 201])).2).map (fun d => (d.readInboxMaxId, d.unreadCount)) == some (5, 0)
-- readHistory moves the mark with one pts entry; asked again it moves nothing.
def r2 : Server := (r1.answerExt Limits.standard (.readHistory (.user 201) 4)).1
#guard (r1.answerExt Limits.standard (.readHistory (.user 201) 4)).2 == some (.affectedMessages 7 1)
#guard (r2.answerExt Limits.standard (.readHistory (.user 201) 4)).2 == some (.affectedMessages 7 0)
#guard r2.marksOf (.user 201) == some (4, 3, false)
-- The difference interleaves the read with the messages, by pts.
#guard (match r2.answerExt Limits.standard (.getDifference 6 none none 0 0) |>.2 with
  | some (.difference #[] #[.readHistoryInbox (.user 201) 4 1 7 1] _) => true
  | _ => false)
-- A read elsewhere: a private chat's is a pts entry, a channel's has none; a lower mark moves nothing.
#guard (r2.readElsewhere (.user 201) true 5).2 == some { pts := 8, ptsCount := 1, chat := .user 201, outbox := true, maxId := 5 }
#guard (r2.readElsewhere (.user 201) false 2).2 == none
#guard ((r2.answerExt Limits.standard (.channelsReadHistory 301 9)).1.marksOf (.channel 301)) == some (9, 0, false)
#guard ((r2.answerExt Limits.standard (.markDialogUnread (.user 201) true)).1.marksOf (.user 201)) == some (4, 3, true)

/-! The outbox (M6b): user 201, 202 and basic group 801 with messages. -/

def outboxShape : Shape := { Shape.small with outbox := true }
def o1 : Server :=
  receiveN (receiveN (receiveN (Server.make outboxShape B) (.user 201) 2) (.user 202) 2) (.chat 801) 1
def askExt (server : Server) (request : WireRequest) : Server × Option WireAnswer :=
  server.answerExt Limits.standard request

-- Pinned chats lead the root list's first page, flagged; an unknown chat is left out of the order.
def o2 : Server := (askExt o1 (.reorderPinnedDialogs 0 #[.chat 801, .user 999, .user 201])).1
#guard o2.pinned == [.chat 801, .user 201]
#guard match (askExt o2 (.getDialogs none 0 0 none 100)).2 with
  | some (.dialogs dialogs _) => dialogPeers dialogs == [.chat 801, .user 201, .user 202] &&
      dialogs.toList.map (·.pinned) == [true, true, false]
  | _ => false
#guard match (askExt o2 (.getPinnedDialogs 0)).2 with
  | some (.peerDialogs dialogs _ _) => dialogPeers dialogs == [.chat 801, .user 201]
  | _ => false
-- An archive move is an entry of the account's pts, in the difference; the archive lists the chat, the root does not.
def o3 : Server := (askExt o2 (.editPeerFolders #[{ peer := .user 202, folderId := 1 }])).1
#guard (askExt o2 (.editPeerFolders #[{ peer := .user 202, folderId := 1 }])).2 ==
  some (.boxedUpdates #[.folderPeers #[{ peer := .user 202, folderId := 1 }] 7 1])
#guard (askExt o3 (.editPeerFolders #[{ peer := .user 202, folderId := 1 }])).2 == some (.boxedUpdates #[])
-- A root order naming an archived chat (one queued before another device archived it) leaves it out.
#guard (askExt o3 (.reorderPinnedDialogs 0 #[.user 202, .chat 801])).1.pinned == [.chat 801]
#guard match (askExt o3 (.getDialogs (some 1) 0 0 none 100)).2 with
  | some (.dialogs dialogs _) => dialogPeers dialogs == [.user 202] && dialogs.toList.map (·.folderId) == [some 1]
  | _ => false
#guard match (askExt o3 (.getDifference 6 none none 0 0)).2 with
  | some (.difference #[] #[.folderPeers #[{ peer := .user 202, folderId := 1 }] 7 1] _) => true
  | _ => false
-- Archiving a pinned chat unpins it.
#guard ((askExt o2 (.editPeerFolders #[{ peer := .user 201, folderId := 1 }])).1.pinned) == [.chat 801]
-- Drafts: set, cleared; elsewhere only when it changes.
#guard ((askExt o3 (.saveDraft (.user 201) "hi")).1.draftOf (.user 201)) == "hi"
#guard ((((askExt o3 (.saveDraft (.user 201) "hi")).1.saveDraft (.user 201) "").draftOf (.user 201))) == ""
#guard (o3.draftElsewhere (.user 201) "").2 == none
#guard (o3.draftElsewhere (.user 201) "x").2 == some { chat := .user 201, text := "x" }
-- Deletions: the ids that exist, once; nothing left to delete answers the pts with no count.
#guard (askExt o3 (.deleteMessages #[1, 1, 99] true)).2 == some (.affectedMessages 8 1)
#guard (askExt (askExt o3 (.deleteMessages #[1] true)).1 (.deleteMessages #[1] true)).2 == some (.affectedMessages 8 0)
-- A clear up to the top empties the chat and keeps its top as the cleared top.
#guard (askExt o3 (.deleteHistory (.chat 801) 5 true false)).2 == some (.affectedHistory 8 1 0)
#guard ((askExt o3 (.deleteHistory (.chat 801) 5 true false)).1.clearedTop (.chat 801)).map (·.id) == some 5

end Model.Tests.AnswerTests
