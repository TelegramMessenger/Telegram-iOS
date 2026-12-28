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
  | ["fail", t, "flood", seconds] => .answered ⟨t.toNat!⟩ (.failed (.floodWait seconds.toNat!))
  | ["fail", t, "definite", code] => .answered ⟨t.toNat!⟩ (.failed (.definite code.toNat! "fixture"))
  | ["stale", t] => .answered ⟨t.toNat!⟩ .stale
  | ["retry", t] => .confirmFailed ⟨t.toNat!⟩ .transient
  | ["retry", t, "definite", code] => .confirmFailed ⟨t.toNat!⟩ (.definite code.toNat! "fixture")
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

private def stageText : Stage Nat → String
  | .request => "request"
  | .confirming content => s!"confirm({content})"
  | .committing => "commit"

private def fillText (fill : Fill Nat) : String :=
  s!"{fill.token.n}:{holeText fill.hole}:{stageText fill.stage}:{fill.failures}"

private def waitingText (waiting : Waiting) : String :=
  let timer := (waiting.timer.map fun t => toString t.n).getD "-"
  s!"{holeText waiting.hole}:{timer}:{waiting.failures}"

private def snapshot (state : State Nat) (effects : Array String) : String :=
  let wanted := String.intercalate "," (state.wanted.map holeText)
  let running := String.intercalate "," (state.running.map fillText)
  let waiting := String.intercalate "," (state.waiting.map waitingText)
  let events := String.intercalate "," effects.toList
  s!"{events}~next={state.nextToken};wanted=[{wanted}];running=[{running}];waiting=[{waiting}]"

private def trace (script : String) : String := Id.run do
  let mut state : State Nat := initial
  let mut effects : Array String := #[]
  let mut states : List String := []
  for event in script.splitOn "," do
    if event.startsWith "queue:" then
      state := { state with wanted := (event.splitOn ":").tail.map hole }
    else if event.startsWith "feed" then
      let result := ((event.splitOn ";").tail.map parseInput).foldl (fun (acc : Stepped Nat) x =>
        acc.andThen (fun s => s.step x)) (Stepped.none state)
      state := result.state
      effects := effects ++ result.effects.map effectText
    else if event == "start" then
      let result := state.start
      state := result.state
      effects := effects ++ result.effects.map effectText
    else if event == "check" then
      states := snapshot state effects :: states
      effects := #[]
    else
      let result := state.step (parseInput event)
      state := result.state
      effects := effects ++ result.effects.map effectText
  return String.intercalate "|" (states.reverse ++ [snapshot state effects])

def observe (script : String) : String :=
  match script.splitOn ":" with
  | ["above", i, j] => toString ((boundary i).above (boundary j))
  | "trace" :: parts => trace (String.intercalate ":" parts)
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
