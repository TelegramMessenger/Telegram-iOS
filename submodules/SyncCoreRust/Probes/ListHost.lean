import SyncCore.ChatList.Host
import SyncCore.TopicList.Host

open SyncCore

namespace ListProbe

def chatEvent (event : String) : Option (ChatList.Input Handle) :=
  match event.splitOn ":" with
  | ["want", f, n] => some (.wanted ⟨f.toNat!, ⟨n.toNat!, 1, 1⟩⟩)
  | ["drop", f, n] => some (.unwanted ⟨f.toNat!, ⟨n.toNat!, 1, 1⟩⟩)
  | ["same", t] => some (.answered ⟨t.toNat!⟩ .notModified)
  | ["fail", t] => some (.answered ⟨t.toNat!⟩ (.failed .transient))
  | ["stale", t] => some (.answered ⟨t.toNat!⟩ .stale)
  | ["timer", t] => some (.timerFired ⟨t.toNat!⟩)
  | ["gone", t] => some (.committed ⟨t.toNat!⟩ .holeGone)
  | ["done", t] => some (.committed ⟨t.toNat!⟩ .applied)
  | _ => none

def topicEvent (event : String) : Option (TopicList.Input Handle) :=
  match event.splitOn ":" with
  | ["want", p] => some (.wanted ⟨p.toNat!, none⟩)
  | ["want", p, n] => some (.wanted ⟨p.toNat!, some ⟨n.toNat!, 1, 1⟩⟩)
  | ["drop", p] => some (.unwanted ⟨p.toNat!, none⟩)
  | ["fail", t] => some (.answered ⟨t.toNat!⟩ (.failed .transient))
  | ["stale", t] => some (.answered ⟨t.toNat!⟩ .stale)
  | ["timer", t] => some (.timerFired ⟨t.toNat!⟩)
  | ["moved", t] => some (.committed ⟨t.toNat!⟩ .boundaryMoved)
  | ["confirmFail", t] => some (.confirmFailed ⟨t.toNat!⟩ .transient)
  | _ => none

def chatEffect : ChatList.Effect Handle → String
  | .send t h => s!"send:{t.n}:{h.folder}/{h.index.timestamp}"
  | .commit t p => s!"commit:{t.n}:{p.hole.folder}/{p.hole.index.timestamp}:{p.content.isSome}"
  | .startTimer t ms => s!"timer:{t.n}:{ms}"
  | .cancel t => s!"cancel:{t.n}"

def topicEffect : TopicList.Effect Handle → String
  | .send t h =>
    let atIndex := match h.index with
      | none => "top"
      | some i => toString i.timestamp
    s!"send:{t.n}:{h.peer}/{atIndex}"
  | .commit t p => s!"commit:{t.n}:{p.hole.peer}"
  | .confirm t h _ => s!"confirm:{t.n}:{h.peer}"
  | .startTimer t ms => s!"timer:{t.n}:{ms}"
  | .cancel t => s!"cancel:{t.n}"

def observe (input : String) : String := Id.run do
  let mut chats := ChatList.Host.chatListInitial
  let mut topics := TopicList.Host.topicListInitial
  let mut events : Array String := #[]
  for command in input.splitOn "," do
    match command.splitOn "." with
    | ["c", e] =>
      let some event := chatEvent e | return "invalid command"
      let (state, effects) := ChatList.Host.chatListStep chats event
      chats := state
      events := events ++ effects.map (fun x => "c." ++ chatEffect x)
    | ["t", e] =>
      let some event := topicEvent e | return "invalid command"
      let (state, effects) := TopicList.Host.topicListStep topics event
      topics := state
      events := events ++ effects.map (fun x => "t." ++ topicEffect x)
    | _ => return "invalid command"
  let output := String.intercalate "," events.toList
  return s!"{output}|{chats.wanted.length}/{chats.waiting.length}|{topics.wanted.length}/{topics.waiting.length}"

end ListProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (ListProbe.observe arg)
