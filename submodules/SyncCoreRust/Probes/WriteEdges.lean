import SyncCore.Writes.Host

open SyncCore.Writes
open SyncCore.Index (Space IdRange)

@[noinline, nospecialize]
private def same [DecidableEq α] (left right : α) : String :=
  toString (decide (left = right))

@[noinline, nospecialize]
private def dispatch {α β : Type} {P : Nat → Type} (ctorIdx : α → Nat)
    (eliminate : (n : Nat) → (value : α) → n = ctorIdx value → P n → β)
    (fallback : β) (index : Nat) (value : α) (projection : P index) : β :=
  if valid : index = ctorIdx value then eliminate index value valid projection else fallback

private def numbers (value : String) : Option (List Nat) :=
  if value == "-" then some [] else (value.splitOn ".").mapM String.toNat?

private def rangeOf (value : String) : Option IdRange := do
  match value.splitOn "-" with
  | [lo, hi] => return ⟨← lo.toNat?, ← hi.toNat?⟩
  | _ => none

private def rangesOf (value : String) : Option (List IdRange) :=
  if value == "-" then some [] else (value.splitOn ".").mapM rangeOf

private def spaceOf (value : String) : Option Space := do
  match value.splitOn "." with
  | [thread, tag, custom] => return ⟨← thread.toNat?, ← tag.toNat?, ← custom.toNat?⟩
  | _ => none

private def optionOf (value : String) : Option (Option Nat) :=
  if value == "-" then some none else value.toNat?.map some

private def bitOf : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def callOf (value : String) : Option L1Call := do
  match value.splitOn "/" with
  | ["upper", ids] => return .storeUpper (← numbers ids)
  | ["hole", space, lo, hi] => return .addHole (← spaceOf space) (← lo.toNat?) (← hi.toNat?)
  | ["all", lo, hi] => return .addHoleEverywhere (← lo.toNat?) (← hi.toNat?)
  | ["anchor", anchor] => return .setAnchor (← anchor.toNat?)
  | ["fill", space, ids, range] => return .storeFill (← spaceOf space) (← numbers ids) (← rangeOf range).pair
  | ["delete", ids] => return .deleteIds (← numbers ids)
  | ["unverified", ids] => return .markUnverified (← numbers ids)
  | ["close", space, lo, hi] => return .closeRange (← spaceOf space) (← lo.toNat?) (← hi.toNat?)
  | ["mark", thread, ranges, top] => return .raiseMark (← thread.toNat?) ((← rangesOf ranges).map (·.pair)) (← top.toNat?)
  | ["random", ids] => return .storeRandom (← numbers ids)
  | ["received", ids] => return .deleteAsReceived (← numbers ids)
  | ["drop"] => return .dropAnchor
  | ["invalidate"] => return .markUnverifiedAll
  | _ => none

private def recover (call : L1Call) : L1Call :=
  let project := dispatch L1Call.ctorIdx (@L1Call.ctorElim (fun _ => L1Call)) call
  match call.ctorIdx with
  | 0 => project 0 call (PULift.up L1Call.storeUpper)
  | 1 => project 1 call (PULift.up L1Call.addHole)
  | 2 => project 2 call (PULift.up L1Call.addHoleEverywhere)
  | 3 => project 3 call (PULift.up L1Call.setAnchor)
  | 4 => project 4 call (PULift.up L1Call.storeFill)
  | 5 => project 5 call (PULift.up L1Call.deleteIds)
  | 6 => project 6 call (PULift.up L1Call.markUnverified)
  | 7 => project 7 call (PULift.up L1Call.closeRange)
  | 8 => project 8 call (PULift.up L1Call.raiseMark)
  | 9 => project 9 call (PULift.up L1Call.storeRandom)
  | 10 => project 10 call (PULift.up L1Call.deleteAsReceived)
  | 11 => project 11 call (PULift.up L1Call.dropAnchor)
  | 12 => project 12 call (PULift.up L1Call.markUnverifiedAll)
  | _ => call

private def idsText (value : List Nat) : String :=
  if value.isEmpty then "-" else String.intercalate "." (value.map toString)

private def spaceText (space : Space) : String :=
  s!"{space.thread}.{space.tag}.{space.custom}"

private def rangeText (range : IdRange) : String :=
  s!"{range.lo}-{range.hi}"

private def rangesText (ranges : List IdRange) : String :=
  if ranges.isEmpty then "-" else String.intercalate "." (ranges.map rangeText)

private def callText (call : Call) : String :=
  let project := dispatch Call.ctorIdx (@Call.ctorElim (fun _ => String)) "unknown call"
  match call.ctorIdx with
  | 0 => project 0 call <| PULift.up fun ids => s!"upper/{idsText ids}"
  | 1 => project 1 call <| PULift.up fun space lo hi => s!"hole/{spaceText space}/{lo}/{hi}"
  | 2 => project 2 call <| PULift.up fun lo hi => s!"all/{lo}/{hi}"
  | 3 => project 3 call <| PULift.up fun anchor => s!"anchor/{anchor}"
  | 4 => project 4 call <| PULift.up fun space page closed => s!"fill/{spaceText space}/{idsText page}/{rangeText closed}"
  | 5 => project 5 call <| PULift.up fun ids => s!"delete/{idsText ids}"
  | 6 => project 6 call <| PULift.up fun ids => s!"unverified/{idsText ids}"
  | 7 => project 7 call <| PULift.up fun space lo hi => s!"close/{spaceText space}/{lo}/{hi}"
  | 8 => project 8 call <| PULift.up fun thread closed top => s!"mark/{thread}/{rangesText closed}/{top}"
  | 9 => project 9 call <| PULift.up fun ids => s!"random/{idsText ids}"
  | 10 => project 10 call <| PULift.up fun ids => s!"received/{idsText ids}"
  | 11 => project 11 call (PULift.up "drop")
  | 12 => project 12 call (PULift.up "invalidate")
  | _ => "unknown call"

private def stepOf (value : String) : Option WriteStep := do
  match value.splitOn "|" with
  | ["call", call] => return .call (← callOf call)
  | ["close", space, ids, range, newest, channel] =>
    return .closeFill (← spaceOf space) (← numbers ids) (← rangeOf range).pair (← newest.toNat?) (← bitOf channel)
  | ["raise", n] => return .raiseOverMainHoles (← n.toNat?)
  | _ => none

private def recoverStep (step : WriteStep) : Step :=
  let fallback := Step.ofStep step
  let project := dispatch WriteStep.ctorIdx (@WriteStep.ctorElim (fun _ => Step)) fallback
  match step.ctorIdx with
  | 0 => project 0 step <| PULift.up fun call => .call (.ofCall (recover call))
  | 1 => project 1 step <| PULift.up fun space ids closed newest channel => .closeFill space ids (toRange closed) newest channel
  | 2 => project 2 step (PULift.up Step.raiseOverMainHoles)
  | _ => fallback

private def stepText (step : Step) : String :=
  let project := dispatch Step.ctorIdx (@Step.ctorElim (fun _ => String)) "unknown step"
  match step.ctorIdx with
  | 0 => project 0 step <| PULift.up fun call => "call/" ++ callText call
  | 1 => project 1 step <| PULift.up fun space ids closed newest channel =>
           s!"close/{spaceText space}/{idsText ids}/{rangeText closed}/{newest}/{channel}"
  | 2 => project 2 step <| PULift.up fun n => s!"raise/{n}"
  | _ => "unknown step"

private def stepsText (steps : List Step) : String :=
  String.intercalate ";" (steps.map stepText)

private def outcomeText (result : Outcome) : String :=
  let project := dispatch Outcome.ctorIdx (@Outcome.ctorElim (fun _ => String)) "unknown outcome"
  match result.ctorIdx with
  | 0 => project 0 result (PULift.up "guarded")
  | 1 => project 1 result (PULift.up "raced")
  | 2 => project 2 result <| PULift.up fun steps => "stale|" ++ stepsText steps
  | 3 => project 3 result <| PULift.up fun steps => "applied|" ++ stepsText steps
  | _ => "unknown outcome"

private def callsText (calls : Array Call) : String :=
  String.intercalate ";" (calls.toList.map callText)

private def fillOf (mode : String) : Option Outcome :=
  let read : FillRead :=
    ⟨false, false, true, ⟨0, 2147483646⟩, false, false, [], [], false, [8, 17, 8], 26,
      ⟨0, 0, 0⟩, [8, 8], [], 5, []⟩
  match mode with
  | "guarded" => some (Host.writesFillCommit read 9 25)
  | "raced" => some (Host.writesFillCommit { read with gapMoved := true } 8 25)
  | "stale" => some (Host.writesFillCommit { read with gapMoved := true, invalidated := true } 8 25)
  | "applied" => some (Host.writesFillCommit read 8 25)
  | "empty" => some (Host.writesFillCommit { read with page := [], answer := [], gapMoved := true, invalidated := true } 0 25)
  | "chat" =>
    let chat := { read with
      reconciles := true, candsRead := true, cands := [0, 9, 26], batch := [9], confirmed := true,
      page := [17, 8], gone := [9, 9], reopened := [8, 26, 8], filled := ⟨0, 26⟩ }
    some (Host.writesFillCommit chat 8 25)
  | _ => none

private def resetOf (mode : String) : Option ResetCalls :=
  let view : ResetView := ⟨some 26, some 17, [21, 22, 21]⟩
  match mode with
  | "chat" => some (Host.writesResetChat view (.chat 18 [17, 18, 17] false))
  | "past" => some (Host.writesResetChat view (.chat 18 [17, 18, 17] true))
  | "at" => some (Host.writesResetChat view (.channelAt 18 [17, 18, 17]))
  | "at-other" => some (Host.writesResetChat view (.channelAt 19 [17, 18, 17]))
  | "at-reordered" => some (Host.writesResetChat view (.channelAt 18 [18, 17, 17]))
  | "move" => some (Host.writesResetChat view (.channelMoved 18 [17, 18, 17] false false))
  | "new" => some (Host.writesResetChat view (.channelMoved 18 [17, 18, 17] true false))
  | "no-top" => some (Host.writesResetChat view .channelNoTop)
  | _ => none

private def renderReset (reset : ResetCalls) : String :=
  String.intercalate "|" ([reset.holes, reset.tops, reset.tail, reset.anchor, reset.close].map callsText)

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["call", spec] =>
    let raw ← callOf spec
    let host := Call.ofCall (recover raw)
    return s!"{raw.ctorIdx}/{host.ctorIdx}/{same raw (recover raw)}|{callText host}"
  | ["identity", a, b] =>
    let left ← callOf a
    let right ← callOf b
    return s!"{same left right}/{same (Call.ofCall left) (Call.ofCall right)}"
  | ["step", spec] =>
    let raw ← stepOf spec
    let host := recoverStep raw
    return s!"{raw.ctorIdx}/{host.ctorIdx}/{same host (Step.ofStep raw)}|{stepText host}"
  | ["step-identity", a, b] =>
    let left ← stepOf a
    let right ← stepOf b
    return s!"{same left right}/{same (recoverStep left) (recoverStep right)}"
  | ["outcome", spec] => return outcomeText (← fillOf spec)
  | ["outcome-identity", a, b] => return same (← fillOf a) (← fillOf b)
  | ["reset", spec] => return renderReset (← resetOf spec)
  | ["reset-identity", a, b] => return same (← resetOf a) (← resetOf b)
  | ["thread", sp, parts, answer, channel] =>
    return callsText (Host.writesThreadClose (← spaceOf sp) (← rangesOf parts).toArray (← numbers answer).toArray (← bitOf channel))
  | ["close", sp, parts, proven, answer, range, newest, channel] =>
    let closed ← rangeOf range
    return callsText (Host.writesCloseSteps ⟨← proven.toNat?, ← rangesOf parts⟩ (← spaceOf sp) (← numbers answer).toArray
      closed.lo closed.hi (← newest.toNat?) (← bitOf channel))
  | ["top", anchor, above, top, confirms, newState] =>
    return callsText (Host.writesDialogTop ⟨← optionOf anchor, ← optionOf above⟩ ⟨← top.toNat?, ← bitOf confirms, ← bitOf newState⟩)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
