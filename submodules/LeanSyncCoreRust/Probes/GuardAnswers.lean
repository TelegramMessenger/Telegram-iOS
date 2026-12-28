import Lean
import Model.Answers

open Lean Model

deriving instance ToJson for Peer, WireMessage, MessageEntry, TopMessage, Dialog, FolderPeer, WireUpdate, WireState, WireTopic, ForumTopicEntry, SavedDialog, WireAnswer, Draft, ReadEntry

private def peer (s : String) : Peer :=
  match s with
  | "g" => .chat 801
  | "c" => .channel 301
  | "f" => .channel 302
  | _ => .user s.toNat!

private def request (xs : List String) : WireRequest :=
  let n (i : Nat) := xs[i]!.toNat!
  match xs.head! with
  | "diff" => .getDifference (n 1) none none 0 0
  | "dialogs" => .getDialogs (xs[1]?.bind String.toNat?) 0 0 none 100
  | "peers" => .getPeerDialogs (xs.tail.map peer).toArray
  | "pinned" => .getPinnedDialogs (n 1)
  | "pin" => .reorderPinnedDialogs 0 (xs.tail.map peer).toArray
  | "archive" => .editPeerFolders #[⟨peer xs[1]!, 1⟩]
  | "topics" => .getForumTopics (peer xs[1]!) (n 2) (n 3) (n 4) (n 5)
  | "topicsBy" => .getForumTopicsByID (peer xs[1]!) ((xs.drop 2).map String.toNat!).toArray
  | "saved" => .getSavedDialogs (n 1) (n 2) (n 3)
  | "savedBy" => .getSavedDialogsByID (xs.tail.map peer).toArray
  | "read" => .readHistory (peer xs[1]!) (n 2)
  | "readChannel" => .channelsReadHistory (n 1) (n 2)
  | "unread" => .markDialogUnread (peer xs[1]!) true
  | "draft" => .saveDraft (peer xs[1]!) xs[2]!
  | "delete" => .deleteMessages (xs.tail.map String.toNat!).toArray true
  | "erase" => .deleteHistory (peer xs[1]!) (n 2) true false
  | _ => panic! "unknown request"

private def observe (arg : String) : Json := Id.run do
  let words := arg.splitOn " "
  let base := words.head!.toNat!
  let mut server := match words[1]! with
    | "forum" => Server.makeWith { Shape.small with forums := #[302], savedMessages := true } base
    | "read" => Server.make { Shape.small with readStates := true } base
    | "outbox" => Server.make { Shape.small with outbox := true } base
    | _ => Server.make Shape.small base
  let mut answer := Json.null
  for word in words.drop 2 do
    let xs := word.splitOn ":"
    let n (i : Nat) := xs[i]!.toNat!
    match xs.head! with
    | "rx" =>
      for _ in [0:n 2] do server := (server.receive (peer xs[1]!) none).1
    | "edit" => server := (server.edit (peer xs[1]!) (n 2)).1
    | "del" => server := (server.delete (peer xs[1]!) #[n 2]).1
    | "clear" => server := (server.clearHistory (peer xs[1]!)).1
    | "mark" => server := server.markAllRead
    | "post" =>
      let r := server.receiveInTopic (n 1) xs[2]!.toNat? xs[3]!.toNat?
      server := r.1
      answer := toJson r.2.isSome
    | "create" => server := (server.createTopic (n 1) (some (n 2)) (n 3 == 1) (n 4 == 1) (n 5 == 1)).1
    | "drop" =>
      let r := server.deleteTopic (n 1) (n 2)
      server := r.1
      answer := toJson r.2.isSome
    | "save" => server := (server.saveMessage (n 1)).1
    | "remoteRead" => answer := toJson (server.readElsewhere (peer xs[1]!) (n 2 == 1) (n 3)).2
    | "remoteDraft" => answer := toJson (server.draftElsewhere (peer xs[1]!) xs[2]!).2
    | "saveDraft" => server := server.saveDraft (peer xs[1]!) xs[2]!
    | "ask" | "ext" =>
      let r := if xs.head! == "ext" then server.answerExt Limits.standard (request xs.tail)
               else server.answer Limits.standard (request xs.tail)
      server := r.1
      answer := toJson r.2
    | _ => panic! "unknown operation"
  return Json.mkObj [
    ("answer",answer), ("pinned",toJson server.pinned), ("marks",toJson (server.marksOf (.user 201))),
    ("channelMarks",toJson (server.marksOf (.channel 301))), ("draft",toJson (server.draftOf (.user 201))),
    ("top",toJson ((server.clearedTop (.chat 801)).map (·.id))),
    ("saved",toJson ((server.existing .selfUser).toList.map (·.savedPeer))),
    ("topics",toJson ((server.topicsOf 302).map (·.id))),
    ("remaining",toJson (server.topicMessages 302 2).length)]

def main (args : List String) : IO Unit := do
  for arg in args do IO.println (observe arg).compress
