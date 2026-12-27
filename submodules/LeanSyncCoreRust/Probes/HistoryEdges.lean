import SyncCore.History.Step

open SyncCore SyncCore.History

private def listOf (value : String) : Option (List Nat) :=
  if value == "-" then some [] else (value.splitOn ",").mapM String.toNat?

private def optOf (value : String) : Option (Option Nat) :=
  if value == "-" then some none else value.toNat?.map some

private def inexactOf : String → Option Bool
  | "exact" => some false
  | "inexact" => some true
  | _ => none

private def directionOf (value : String) : Option Direction := do
  match value.splitOn "/" with
  | [anchor] => return .around (← anchor.toNat?)
  | [first, last] => return .range (← first.toNat?) (← last.toNat?)
  | _ => none

private def shapeOf : String → Option Shape
  | "plain" => some {}
  | "sparseOccupied" => some { sparseAround := true, occupied := true }
  | "implicitOccupied" => some { implicit := true, occupied := true }
  | _ => none

private def commitOf : String → Option CommitResult
  | "applied" => some .applied
  | "stale" => some .stale
  | "guarded" => some .guarded
  | "raced" => some .raced
  | _ => none

private def rangeText (value : Nat × Nat) : String := s!"{value.1}..{value.2}"

private def listText (value : List Nat) : String := String.intercalate "," (value.map toString)

private def optText (value : Option Nat) : String := (value.map toString).getD "-"

private def boundsText (value : Bounds) : String :=
  s!"{value.offsetId},{value.addOffset},{value.limit},{value.maxId},{value.minId},{value.lo},{value.hi}"

private def entryOf : String → Option Entry
  | "a" => some ⟨⟨7, none, 0⟩, .around 30, 12, {}⟩
  | "b" => some ⟨⟨7, some 0, 0⟩, .around 40, 12, {}⟩
  | "c" => some ⟨⟨8, none, 0⟩, .around 50, 12, {}⟩
  | "d" => some ⟨⟨7, none, 1⟩, .around 60, 12, {}⟩
  | "check" => some ⟨⟨19, none, 0⟩, .around 300, 100, { reconciles := true }⟩
  | _ => none

private def eventOf (value : String) : Option (Input Nat) := do
  match value.splitOn "/" with
  | ["want", name] => return .wanted .view (← entryOf name)
  | ["unavailable", token] => return .answered ⟨← token.toNat?⟩ .unavailable
  | ["unchanged", token] => return .answered ⟨← token.toNat?⟩ .notModified
  | ["fail", token] => return .answered ⟨← token.toNat?⟩ (.failed .transient)
  | ["page", token, content, ids] =>
    return .answered ⟨← token.toNat?⟩ (.page (← content.toNat?) (← listOf ids) none none false)
  | ["stored", token, ids] => return .candidates ⟨← token.toNat?⟩ (← listOf ids)
  | ["gone", token, ids] => return .confirmed ⟨← token.toNat?⟩ (← listOf ids)
  | ["commit", token, result] => return .committed ⟨← token.toNat?⟩ (← commitOf result)
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | ["reset", peer] => return .resetPeer (← peer.toNat?)
  | _ => none

private def keyText (key : Key) : String := s!"{key.peer}/{optText key.thread}/{key.space}"

private def effectText : Effect Nat → String
  | .send token entry b => s!"send:{token.n}:{keyText entry.key}:{b.offsetId}"
  | .readCandidates token entry closed ids handle =>
    s!"read:{token.n}:{keyText entry.key}:{rangeText closed}:{listText ids}:{optText handle}"
  | .confirm token entry batch handle => s!"confirm:{token.n}:{keyText entry.key}:{listText batch}:{optText handle}"
  | .commit token plan =>
    s!"commit:{token.n}:{keyText plan.entry.key}:{rangeText plan.closed}:{listText plan.gone}:{optText plan.content}"
  | .startTimer token millis => s!"timer:{token.n}:{millis}"
  | .cancel token => s!"cancel:{token.n}"

private def fillText (fill : Fill Nat) : String :=
  let stage := match fill.stage with
    | .request failures => s!"request/{failures}"
    | .reading _ closed failures => s!"read/{rangeText closed}/{failures}"
    | .confirming _ closed failures => s!"confirm/{rangeText closed}/{failures}"
    | .committing => "commit"
  s!"{fill.token.n}:{keyText fill.entry.key}:{stage}"

private def trace (events : List (Input Nat)) : String :=
  let result := events.foldl (fun acc event => acc.andThen (·.step event)) (Stepped.none initial)
  let effects := String.intercalate ";" (result.effects.toList.map effectText)
  let running := String.intercalate ";" (result.state.running.map fillText)
  let paused := String.intercalate "," (result.state.paused.map fun (entry, token) => s!"{keyText entry.key}:{token.n}")
  let waiting := String.intercalate "," (result.state.waiting.map fun w =>
    s!"{keyText w.entry.key}:{optText (w.timer.map (·.n))}:{w.failures}")
  s!"{effects}|R={running}|P={paused}|W={waiting}|N={result.state.nextToken}"

@[noinline, nospecialize]
private def equalText [DecidableEq α] (left right : α) : String := toString (decide (left = right))

private def observe (arg : String) : Option String := do
  match arg.splitOn " " with
  | ["bounds", dir, count] => return boundsText (bounds (← directionOf dir) (← count.toNat?))
  | ["around", anchor, ids, total, offset, inexact] =>
    let range := aroundRange (← anchor.toNat?) (← listOf ids) (← optOf total) (← optOf offset) (← inexactOf inexact)
    return (range.map rangeText).getD "none"
  | ["close", dir, count, shape, ids, total, offset, inexact] =>
    let entry : Entry := ⟨⟨19, none, 0⟩, ← directionOf dir, ← count.toNat?, ← shapeOf shape⟩
    let b := bounds entry.direction entry.count
    return rangeText (closedBy entry b (← listOf ids) (← optOf total) (← optOf offset) (← inexactOf inexact))
  | ["confirm", dir, lo, hi, limit, ids] =>
    let plan := confirmPlan (← directionOf dir) (← lo.toNat?, ← hi.toNat?) (← listOf ids) (← limit.toNat?)
    return s!"{listText plan.1}:{rangeText plan.2}"
  | ["commit", left, right] => return equalText (← commitOf left) (← commitOf right)
  | ["flow", events] => return trace (← (events.splitOn ";").mapM eventOf)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
