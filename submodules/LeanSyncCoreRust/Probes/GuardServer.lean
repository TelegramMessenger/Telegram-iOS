import Model.Answers

open Model

def peerOf (s : String) : Peer :=
  match s with
  | "self" => .selfUser
  | "801" => .chat 801
  | "301" | "302" => .channel s.toNat!
  | _ => .user s.toNat!

def ids (ns : List Nat) := String.intercalate "," (ns.map toString)
def opt (n : Option Nat) := (n.map toString).getD "-"
def state (s : WireState) := ids [s.pts,s.qts,s.date,s.seq]

def showAnswer : Option WireAnswer → String
  | none => "none"
  | some a =>
    let entries (es : Array MessageEntry) := String.intercalate "," (es.toList.map fun
      | .message m => toString m.id
      | .empty id => "e" ++ toString id)
    let peers (ds : Array Dialog) := ids (ds.toList.map (·.peer.orderKey))
    match a with
    | .messages es => "messages:" ++ entries es
    | .messagesSlice c o es => s!"slice:{c}:{o}:" ++ entries es
    | .channelMessages p c o es => s!"channel:{p}:{c}:{opt o}:" ++ entries es
    | .difference ms _ _ => s!"difference:{ms.size}"
    | .differenceSlice ms _ s => s!"partial:{ms.size}:{state s}"
    | .differenceEmpty d seq => s!"empty:{d}:{seq}"
    | .differenceTooLong p => s!"long:{p}"
    | .channelDifferenceEmpty p => s!"emptyChannel:{p}"
    | .channelDifference p last ms _ => s!"channelDiff:{p}:{last}:" ++ ids (ms.toList.map (·.id))
    | .channelDifferenceTooLong d ms => s!"longChannel:{d.peer.orderKey}:{d.topMessage}:{d.readInboxMaxId}:{d.readOutboxMaxId}:{d.unreadCount}:{opt d.pts}:{d.unreadMark}:{d.pinned}:{opt d.folderId}:{d.archiveFolder}:" ++ ids (ms.toList.map (·.id))
    | .state s => "state:" ++ state s
    | .dialogs ds ms => s!"dialogs:{ds.size}:{ms.size}:{peers ds}"
    | .dialogsSlice n ds _ => s!"dialogsSlice:{n}:{peers ds}"
    | .peerDialogs ds ms s => s!"peers:{peers ds}:{ms.size}:{state s}"
    | _ => "other"

def render (s : Server) (entry : Option LogEntry) (answer : Option WireAnswer) : String :=
  let items (p : Peer) := ids ((s.existing p).toList.map (·.id))
  let log := match entry with
    | none => "entry=none"
    | some e =>
      let fields := match e.event with
        | .newMessage m | .edit m => s!"author={opt m.author} date={m.date} outgoing={m.outgoing} edited={opt m.editDate}"
        | .delete p ns => s!"deleted={p.orderKey}:{ids ns.toList}"
      s!"entry={e.pts},{e.ptsCount} {fields}"
  let top := ((s.clearedTop (.user 201)).map fun t => ids [t.id,t.date]).getD "-"
  let channels := s.summary.channels.toList.map fun c => s!"pts{c.channelId}={c.pts} delivered{c.channelId}={c.delivered}"
  let summary := (reprStr s.summary).replace "\n" "" |>.replace " " ""
  String.intercalate " " ([log, s!"pts={s.pts}", s!"clock={s.date}", s!"top={top}", "u=" ++ items (.user 201),
    "g=" ++ items (.chat 801), "c=" ++ items (.channel 301), "dates=" ++ ids ((s.existing (.user 201)).toList.map (·.date)),
    "summary=" ++ summary, "answer=" ++ showAnswer answer] ++ channels)

def request (a : List String) : WireRequest :=
  let n (i : Nat) := a[i]!.toNat!
  match a.head! with
  | "history" => .getHistory (peerOf a[1]!) (n 2) a[3]!.toInt! (n 4) (n 5) (n 6)
  | "diff" => .getDifference (n 1) none (a[2]?.map String.toNat!) 0 0
  | "cd" => .getChannelDifference (n 1) (n 2) (n 3)
  | "dialogs" => .getDialogs a[2]!.toNat? (n 3) (n 4) (a[5]?.map peerOf) (n 1)
  | "peers" => .getPeerDialogs (a.tail.map peerOf).toArray
  | "messages" => .getMessages (a.tail.map String.toNat!).toArray
  | "channel" => .channelsGetMessages (n 1) ((a.drop 2).map String.toNat!).toArray
  | "pinned" => .getPinnedDialogs (n 1)
  | "state" => .getState
  | _ => .other

def main (args : List String) : IO Unit := do
  for arg in args do
    let words := arg.splitOn " "
    let mut s := Server.make Shape.small words.head!.toNat!
    let mut entry := none
    let mut ans := none
    let mut keys := []
    for word in words.tail do
      let a := word.splitOn ":"
      let p := peerOf (a[1]?.getD "0")
      match a.head! with
      | "hold" => s := s.setHoldsClock true
      | "note" => s := s.noteDelivered a[1]!.toNat! a[2]!.toNat!
      | "keys" => keys := a.tail.map (fun k => (peerOf k).orderKey)
      | "rx" =>
        for _ in [0:(a[2]?.getD "1").toNat!] do
          let r := s.receive p (a[3]?.map String.toNat!)
          s := r.1
          entry := r.2
      | "edit" | "clear" | "del" | "send" =>
        let r := match a.head! with
          | "edit" => s.edit p a[2]!.toNat!
          | "clear" => s.clearHistory p
          | "del" => s.delete p ((a.drop 2).map String.toNat!).toArray
          | _ => s.sendFromOtherDevice p
        s := r.1
        entry := r.2
      | _ =>
        let r := s.answer Limits.standard (request a)
        s := r.1
        ans := r.2
    IO.println (render s entry ans ++ " keys=" ++ ids keys)
