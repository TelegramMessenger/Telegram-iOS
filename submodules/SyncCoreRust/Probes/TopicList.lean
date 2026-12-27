import SyncCore.TopicList.Step

open SyncCore SyncCore.TopicList

namespace TopicProbe

def boundary (raw : String) : TopicIndex :=
  match raw.splitOn "/" with
  | [date, msg, topic] => ⟨date.toNat!, msg.toNat!, topic.toNat!⟩
  | _ => panic! "invalid topic index"

def hole (raw : String) : Hole :=
  match raw.splitOn "@" with
  | [p] => ⟨p.toNat!, none⟩
  | [p, i] => ⟨p.toNat!, some (boundary i)⟩
  | _ => panic! "invalid topic hole"

def parseInput (raw : String) : Input Nat :=
  match raw.splitOn ":" with
  | ["want", h] => .wanted (hole h)
  | ["drop", h] => .unwanted (hole h)
  | "page" :: t :: x :: ids => .answered ⟨t.toNat!⟩ (.page x.toNat! (ids.map String.toNat!))
  | "gone" :: t :: h :: ids => .confirmed ⟨t.toNat!⟩ (hole h) (ids.map String.toNat!)
  | ["fail", t] => .answered ⟨t.toNat!⟩ (.failed .transient)
  | ["stale", t] => .answered ⟨t.toNat!⟩ .stale
  | ["retry", t] => .confirmFailed ⟨t.toNat!⟩ .transient
  | ["done", t] => .committed ⟨t.toNat!⟩ .applied
  | ["moved", t] => .committed ⟨t.toNat!⟩ .boundaryMoved
  | ["timer", t] => .timerFired ⟨t.toNat!⟩
  | _ => panic! "invalid topic event"

def holeText (h : Hole) : String :=
  match h.index with
  | none => toString h.peer
  | some i => s!"{h.peer}@{i.timestamp}/{i.messageId}/{i.thread}"

def idsText (ids : List Nat) : String :=
  "[" ++ String.intercalate "/" (ids.map toString) ++ "]"

def effectText : Effect Nat → String
  | .send t h => s!"send:{t.n}:{holeText h}"
  | .confirm t h ids => s!"confirm:{t.n}:{holeText h}:{idsText ids}"
  | .commit t p => s!"commit:{t.n}:{holeText p.hole}:{p.content}:{idsText p.removed}"
  | .startTimer t ms => s!"timer:{t.n}:{ms}"
  | .cancel t => s!"cancel:{t.n}"

def observe (script : String) : String :=
  match script.splitOn ":" with
  | ["above", i, j] => toString ((boundary i).above (boundary j))
  | _ =>
    let result := (script.splitOn ",").foldl (fun (acc : Stepped Nat) event =>
      acc.andThen (fun s => s.step (parseInput event))) (Stepped.none initial)
    let s := result.state
    let events := String.intercalate "," (result.effects.toList.map effectText)
    s!"{events}|{s.wanted.length}/{s.running.length}/{s.waiting.length}"

end TopicProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (TopicProbe.observe arg)
