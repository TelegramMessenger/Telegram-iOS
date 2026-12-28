import Lean
import Model.RefsWorld
import Model.ReadStateWorld

open Lean Model SyncCore

deriving instance ToJson for RsOp, ReadState.Key, RsChat, RfOp, Refs.Kind, Refs.Key, RfTarget, RfChat

private def readChat (s : String) : RsChat :=
  let a := s.splitOn ":"
  {key := ⟨a[0]!.toNat!,a[1]!.toNat?⟩,server := a[2]!.toNat!,top := a[3]!.toNat!,localMark := a[4]!.toNat!,
   pending := if a[5]? == some "validate" then some .validate else none}

private def refsChat (s : String) : RfChat :=
  let a := s.splitOn ":"
  let kind : Refs.Kind := match a[1]! with | "r" => .reply | "s" => .story | _ => .emoji
  {key := ⟨a[0]!.toNat!,kind⟩,gen := 0,settled := 0}

private def readView (w : ReadStateWorld) := Json.mkObj [
  ("chats",toJson w.chats), ("timers",toJson w.timers.length),("requests",toJson w.requests.length),
  ("effects",toJson (w.effects.map fun e => match e with
    | .send t k (.push m) => Json.arr #[toJson t.n,toJson k,toJson m]
    | _ => toJson (reprStr e))),
  ("inbox",toJson (w.inbox.map fun e => match e with
    | .committed t .superseded => Json.arr #[toJson t.n,toJson "superseded"]
    | _ => toJson (reprStr e)))]

private def refsView (w : RefsWorld) := Json.mkObj [
  ("chats",toJson w.chats), ("timers",toJson w.timers.length),("requests",toJson w.requests.length),
  ("effects",toJson w.effects.length),("inbox",toJson w.inbox.length)]

private def readChoice (w : ReadStateWorld) (s : String) : List RsChoice :=
  match s with
  | "want" => w.chats.map (fun c => .want c.key)
  | "deliver" => (List.range w.inbox.length).map .deliver
  | "perform" => (List.range w.effects.length).map .perform
  | "answer" => (List.range w.requests.length).map .answer
  | "fire" => (List.range w.timers.length).map .fire
  | _ => panic! "unknown scheduler command"

private def readSteps (args : List String) : Json := Id.run do
  let initial := (args.head!.splitOn ",").map readChat
  let mut w : ReadStateWorld := {chats := initial}
  let mut rows := #[]
  for word in args.tail do
    let a := word.splitOn ":"
    let n (i : Nat) := a[i]!.toNat!
    match a.head! with
    | "launch" => if w.core.isNone then w := w.launched
    | "kill" => w := w.killed
    | "snap" => rows := rows.push (readView w)
    | "reset" => w := w.resetMarks
    | "settle" =>
      for _ in [:n 1] do
        let some next := ((a.drop 2).flatMap (readChoice w)).findSome? (w.next ·) | break
        w := next
    | cmd =>
      let k := initial[n 1]!.key
      let c := (w.chatOf k).getD default
      let index (size : Nat) := n 1 % max size 1
      let choice : RsChoice := match cmd with
        | "local" => .readLocal k (n 2)
        | "localPlus" => .readLocal k (c.localMark + n 2)
        | "remote" => .readElsewhere k (n 2) (n 3 == 1)
        | "remotePlus" => .readElsewhere k (c.server + n 2) (n 3 == 1)
        | "validate" => .askValidate k
        | "arrive" => .arrive k
        | "deliver" => .deliver (index w.inbox.length)
        | "answer" => .answer (index w.requests.length)
        | "fail" => .fail (index w.requests.length)
        | "perform" => .perform (index w.effects.length)
        | "fire" => .fire (index w.timers.length)
        | "want" => .want k
        | _ => panic! "unknown slot command"
      w := (w.next choice).getD w
  return Json.arr (rows.push (readView w))

private def refsChoice (w : RefsWorld) (s : String) : List RfChoice :=
  match s with
  | "want" => w.chats.map (fun c => .want c.key)
  | "deliver" => (List.range w.inbox.length).map .deliver
  | "perform" => (List.range w.effects.length).map .perform
  | "answer" => (List.range w.requests.length).map .answer
  | "fire" => (List.range w.timers.length).map .fire
  | _ => panic! "unknown scheduler command"

private def refsSteps (args : List String) : Json := Id.run do
  let initial := (args.head!.splitOn ",").map refsChat
  let mut w : RefsWorld := {chats := initial}
  let mut rows := #[]
  for word in args.tail do
    let a := word.splitOn ":"
    let n (i : Nat) := a[i]!.toNat!
    match a.head! with
    | "launch" => if w.core.isNone then w := w.launched
    | "kill" => w := w.killed
    | "snap" => rows := rows.push (refsView w)

    | "settle" =>
      for _ in [:n 1] do
        let some next := ((a.drop 2).flatMap (refsChoice w)).findSome? (w.next ·) | break
        w := next
    | cmd =>
      let k := initial[n 1]!.key
      let c := (w.chatOf k).getD default
      let index (size : Nat) := n 1 % max size 1
      let choice : RfChoice := match cmd with
        | "register" => .register k (n 2) (n 3 == 1) (n 4 == 1)
        | "next" => .register k (c.targets.length + n 2) (n 3 == 1) (n 4 == 1)
        | "edit" => .serverEdit k (n 2 + c.targets.length % (n 3))
        | "delete" => .serverDelete k (n 2 + c.targets.length % (n 3))
        | "app" => .appDelete k (n 2 + c.targets.length % (n 3))
        | "elsewhere" => .storeElsewhere k (n 2 + c.targets.length % (n 3))
        | "refuse" => .refuse (index w.requests.length)
        | "deliver" => .deliver (index w.inbox.length)
        | "answer" => .answer (index w.requests.length)
        | "fail" => .fail (index w.requests.length)
        | "perform" => .perform (index w.effects.length)
        | "fire" => .fire (index w.timers.length)
        | "want" => .want k
        | _ => panic! "unknown slot command"
      w := (w.next choice).getD w
  return Json.arr (rows.push (refsView w))

def main (args : List String) : IO Unit := do
  for arg in args do
    let words := arg.splitOn " "
    IO.println (if words.head! == "refs" then refsSteps words.tail else readSteps words.tail).compress
