import SyncCore.History.Step

open SyncCore.History

private def entry : Entry := ⟨⟨17, some 9, 3⟩, .around 30, 9, { aroundInfers := true, reconciles := true }⟩

private def entryOf (variant : String) : Option Entry :=
  match variant with
  | "base" => some entry
  | "peer" => some { entry with key := ⟨18, some 9, 3⟩ }
  | "thread" => some { entry with key := ⟨17, none, 3⟩ }
  | "space" => some { entry with key := ⟨17, some 9, 4⟩ }
  | "anchor" => some { entry with direction := .around 31 }
  | "up" => some { entry with direction := .range 10 50 }
  | "down" => some { entry with direction := .range 50 10 }
  | "limit" => some { entry with count := 8 }
  | "infer" => some { entry with shape := { entry.shape with aroundInfers := false } }
  | "sparse" => some { entry with shape := { entry.shape with sparseAround := true } }
  | "implicit" => some { entry with shape := { entry.shape with implicit := true } }
  | "direct" => some { entry with shape := { entry.shape with reconciles := false } }
  | "validate" => some { entry with shape := { entry.shape with validates := true } }
  | "occupied" => some { entry with shape := { entry.shape with occupied := true } }
  | _ => none

private def answerOf (variant : String) : Option (Answer Nat) :=
  match variant with
  | "base" => some (.page 0 [33,30,24] (some 4) (some 2) false)
  | "content" => some (.page 9 [33,30,24] (some 4) (some 2) false)
  | "order" => some (.page 0 [30,33,24] (some 4) (some 2) false)
  | "total" => some (.page 0 [33,30,24] (some 3) (some 2) false)
  | "offset" => some (.page 0 [33,30,24] (some 4) none false)
  | "inexact" => some (.page 0 [33,30,24] (some 4) (some 2) true)
  | "empty" => some (.page 0 [] none none false)
  | "unchanged" => some .notModified
  | "unavailable" => some .unavailable
  | "fail" => some (.failed .transient)
  | "denied" => some (.failed (.definite 403 "DENIED"))
  | _ => none

private def planOf (variant : String) : Option (Plan Nat) := do
  let base : Plan Nat := ⟨entry, some 0, (24,33), [27,31]⟩
  match variant with
  | "absent" => return { base with content := none }
  | "content" => return { base with content := some 1 }
  | "low" => return { base with closed := (25,33) }
  | "high" => return { base with closed := (24,32) }
  | "gone" => return { base with gone := [31,27] }
  | _ => return { base with entry := ← entryOf variant }

private def tokenOf (s : String) : Option SyncCore.Token := do
  return ⟨← s.toNat?⟩

private def inputOf (value : String) : Option (Input Nat) := do
  match value.splitOn "/" with
  | ["want", e] => return .wanted .view (← entryOf e)
  | ["drop", e] => return .unwanted .view (← entryOf e)
  | ["answer", t, a] => return .answered (← tokenOf t) (← answerOf a)
  | ["read", t] => return .candidates (← tokenOf t) [31,27,29]
  | ["gone", t] => return .confirmed (← tokenOf t) [27,31]
  | ["failed", t] => return .confirmFailed (← tokenOf t) .transient
  | ["done", t] => return .committed (← tokenOf t) .applied
  | ["stale", t] => return .committed (← tokenOf t) .stale
  | ["guard", t] => return .committed (← tokenOf t) .guarded
  | ["race", t] => return .committed (← tokenOf t) .raced
  | ["fire", t] => return .timerFired (← tokenOf t)
  | ["reset", peer] => return .resetPeer (← peer.toNat?)
  | _ => none

private def contentText (c : Option Nat) := (c.map toString).getD "-"

private def effectText : Effect Nat → String
  | .send t _ b => s!"send/{t.n}/{b.offsetId}/{b.addOffset}/{b.limit}/{b.maxId}/{b.minId}"
  | .readCandidates t _ r ids c => s!"read/{t.n}/{contentText c}/{r.1}..{r.2}/{ids}"
  | .confirm t _ ids c => s!"confirm/{t.n}/{contentText c}/{ids}"
  | .commit t p => s!"commit/{t.n}/{contentText p.content}/{p.closed.1}..{p.closed.2}/{p.gone}"
  | .startTimer t ms => s!"timer/{t.n}/{ms}"
  | .cancel t => s!"cancel/{t.n}"

private def effects (inputs : List (Input Nat)) : List (Effect Nat) := Id.run do
  let mut state : State Nat := initial
  let mut result := #[]
  for event in inputs do
    let next := state.step event
    result := result ++ next.effects
    state := next.state
  return result.toList

private def flowOf (s : String) : Option (List (Effect Nat)) := do
  return effects (← (s.splitOn ",").mapM inputOf)

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["plan", a, b] => return toString (decide ((← planOf a) = (← planOf b)))
  | ["answer", a, b] => return toString (decide ((← answerOf a) = (← answerOf b)))
  | ["input", a, b] => return toString (decide ((← inputOf a) = (← inputOf b)))
  | ["commit", a, b] =>
    let x : Effect Nat := .commit ⟨7⟩ (← planOf a)
    return toString (decide (x = .commit ⟨7⟩ (← planOf b)))
  | ["effects", a, b] => return toString (decide ((← flowOf a) = (← flowOf b)))
  | ["flow", value] => return String.intercalate ";" ((← flowOf value).map effectText)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
