import Lean
import Model.ChatListWorld
import Model.TopicListWorld

open Lean Model SyncCore

private def key (i : ChatList.HoleIndex) := [i.timestamp,i.messageId,i.peer]
private def chatView (w : ChatListWorld) := Json.mkObj [
  ("dialogs",toJson (w.dialogs.map fun d => (d.peer,key d.key))),
  ("holes",toJson (w.store.holes.map key)), ("included",toJson w.store.included),
  ("listed",toJson w.store.listed), ("requests",toJson w.requests.length),
  ("answered",toJson w.answered.length), ("timers",toJson w.timers.length)]

private def chatChoices (w : ChatListWorld) (s : String) : List ClChoice :=
  match s with
  | "unwant" => [.unwant]
  | "want" => [.want]
  | "deliver" => (List.range w.inbox.length).map .deliver
  | "perform" => (List.range w.effects.length).map .perform
  | "answer" => (List.range w.requests.length).map .answer
  | "fire" => (List.range w.timers.length).map .fire
  | _ => panic! "unknown scheduler choice"

private def chats (commands : List String) : Json := Id.run do
  let mut w : ChatListWorld := { dialogs := [], nextDate := commands.head!.toNat! }
  let mut rows := #[]
  for word in commands.tail do
    let a := word.splitOn ":"
    let n (i : Nat) := a[i]!.toNat!
    match a.head! with
    | "dialog" => w := { w with dialogs := w.dialogs ++ [⟨n 1,⟨n 2,n 2,n 1⟩⟩] }
    | "launch" => if w.core.isNone then w := w.launched
    | "kill" => w := w.killed
    | "reset" => w := w.resetHoles
    | "view" => w := {w with viewing := true}
    | "snap" => rows := rows.push (chatView w)
    | "settle" =>
      for _ in [:n 1] do
        let some next := ((a.drop 2).flatMap (chatChoices w)).findSome? (w.next ·) | break
        w := next
    | cmd =>
      let choice : ClChoice := match cmd with
        | "toggle" => if w.viewing then .viewOff else .viewOn
        | "move" => .move (n 1)
        | "fail" => .fail (n 1)
        | "deliver" => .deliver (n 1)
        | "answer" => .answer (n 1)
        | "perform" => .perform (n 1)
        | "fire" => .fire (n 1)
        | "want" => .want
        | "unwant" => .unwant
        | _ => panic! "unknown chat command"
      w := (w.next choice).getD w
  return Json.arr (rows.push (chatView w))

private def item (t : TlTopic) := [t.peer,t.thread,t.key.timestamp,t.key.messageId,t.key.thread,t.readId]
private def topicView (w : TopicListWorld) := Json.mkObj [
  ("server",toJson (w.topics.map item)), ("stored",toJson (w.store.topics.map item)),
  ("boundaries",toJson (w.store.boundaries.map fun (p,b) => match b with
    | .top => [p,0]
    | .complete => [p,1]
    | .at k => [p,2,k.timestamp,k.messageId,k.thread])),
  ("requests",toJson w.requests.length), ("effects",toJson w.effects.length), ("timers",toJson w.timers.length)]

private def topicChoices (w : TopicListWorld) (s : String) : List TlChoice :=
  match s with
  | "unwant" => [.unwant]
  | "want" => w.viewing.map .want
  | "deliver" => (List.range w.inbox.length).map .deliver
  | "perform" => (List.range w.effects.length).map .perform
  | "answer" => (List.range w.requests.length).map .answer
  | "confirm" => (List.range w.confirms.length).map .answerConfirm
  | "fire" => (List.range w.timers.length).map .fire
  | _ => panic! "unknown scheduler choice"

private def topics (commands : List String) : Json := Id.run do
  let mut w : TopicListWorld := { topics := [], nextDate := commands.head!.toNat! }
  let mut rows := #[]
  for word in commands.tail do
    let a := word.splitOn ":"
    let n (i : Nat) := a[i]!.toNat!
    match a.head! with
    | "topic" | "stored" =>
      let t : TlTopic := {peer := n 1, thread := n 2, key := ⟨n 3,n 3,n 2⟩, readId := n 4}
      if a.head! == "topic" then w := {w with topics := w.topics ++ [t]}
      else w := {w with store := {w.store with topics := w.store.topics ++ [t]}}
    | "deleted" => w := {w with deleted := w.deleted ++ [(n 1,n 2)]}
    | "launch" => if w.core.isNone then w := w.launched
    | "kill" => w := w.killed
    | "reset" => w := w.resetLists
    | "clear" => w := {w with store := {w.store with boundaries := []}}
    | "boundary" => w := {w with store := w.store.setBoundary (n 1) (.at ⟨n 2,n 3,n 4⟩)}
    | "view" => w := {w with viewing := a.tail.map String.toNat!}
    | "snap" => rows := rows.push (topicView w)
    | "settle" =>
      for _ in [:n 1] do
        let some next := ((a.drop 2).flatMap (topicChoices w)).findSome? (w.next ·) | break
        w := next
    | cmd =>
      let choice : TlChoice := match cmd with
        | "toggle" => if w.viewing.contains (n 1) then .viewOff (n 1) else .viewOn (n 1)
        | "move" => .move (n 1) (n 2)
        | "create" => .create (n 1) (n 2)
        | "delete" => .delete (n 1) (n 2)
        | "read" => .read (n 1) (n 2) w.nextDate
        | "fail" => .fail (n 1)
        | "failConfirm" => .failConfirm (n 1)
        | "deliver" => .deliver (n 1)
        | "answer" => .answer (n 1)
        | "confirm" => .answerConfirm (n 1)
        | "perform" => .perform (n 1)
        | "fire" => .fire (n 1)
        | "want" => .want (n 1)
        | "unwant" => .unwant
        | _ => panic! "unknown topic command"
      w := (w.next choice).getD w
  return Json.arr (rows.push (topicView w))

def main (args : List String) : IO Unit := do
  for arg in args do
    let commands := arg.splitOn " "
    IO.println (if commands.head! == "topics" then topics commands.tail else chats commands.tail).compress
