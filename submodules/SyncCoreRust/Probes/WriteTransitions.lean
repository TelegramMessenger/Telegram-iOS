import SyncCore.Writes.Host

open SyncCore.Writes
open SyncCore.Index (Space IdRange)

private def setup : FillRead := {
  gapMoved := false, invalidated := false, shapeOk := true, filled := ⟨6, 2147483646⟩,
  reconciles := false, candsRead := false, cands := [], batch := [], confirmed := false,
  answer := [11, 8, 14], next := 21, sp := ⟨0, 0, 0⟩, page := [11, 8], gone := [],
  newestAtSend := 12, reopened := []
}

private def change (r : FillRead) (action : String) : Option FillRead :=
  match action with
  | "gap" => some { r with gapMoved := true }
  | "invalidate" => some { r with invalidated := true }
  | "foreign" => some { r with shapeOk := false }
  | "short" => some { r with filled := ⟨6, 20⟩ }
  | "chat" => some { r with reconciles := true }
  | "read" => some { r with candsRead := true }
  | "stored" => some { r with cands := [5, 9, 12, 21] }
  | "ask" => some { r with batch := [12, 9] }
  | "partial" => some { r with batch := [9] }
  | "confirmed" => some { r with confirmed := true }
  | "empty" => some { r with answer := [] }
  | "boundary" => some { r with next := 20 }
  | "thread" => some { r with sp := ⟨7, 0, 0⟩ }
  | "tag" => some { r with sp := ⟨7, 8, 0⟩ }
  | "custom" => some { r with sp := ⟨7, 0, 9⟩ }
  | "deleted" => some { r with page := [] }
  | "gone" => some { r with gone := [12, 9] }
  | "newer" => some { r with newestAtSend := 23 }
  | "rewrite" => some { r with reopened := [5, 12, 9, 21] }
  | _ => none

private def readOf (s : String) : Option FillRead :=
  if s == "-" then some setup else (s.splitOn ",").foldlM change setup

private def closeOf (s : String) : Option CloseRead :=
  match s with
  | "new" => some ⟨23, [⟨15,16⟩,⟨19,19⟩]⟩
  | "same" => some ⟨12, []⟩
  | "full" => some ⟨23, [⟨6,20⟩]⟩
  | _ => none

private def raiseOf (s : String) : Option RaiseRead :=
  match s with
  | "missing" => some ⟨none, [⟨1,4⟩,⟨7,7⟩]⟩
  | "older" => some ⟨some 6, [⟨7,7⟩,⟨9,10⟩]⟩
  | "ahead" => some ⟨some 17, []⟩
  | _ => none

private def stepCalls (c : CloseRead) (r : RaiseRead) : Step → Array Call
  | .call x => #[x]
  | .closeFill sp ids p n ch => Host.writesCloseSteps c sp ids.toArray p.lo p.hi n ch
  | .raiseOverMainHoles n => Host.writesRaiseSteps r n

private def spaceText (sp : Space) := s!"{sp.thread}.{sp.tag}.{sp.custom}"
private def rangeText (r : IdRange) := s!"{r.lo}-{r.hi}"

private def showCall : Call → String
  | .storeUpper ids => s!"upper{ids}"
  | .addHole sp l h => s!"hole({spaceText sp},{l}-{h})"
  | .addHoleEverywhere l h => s!"all({l}-{h})"
  | .setAnchor n => s!"anchor({n})"
  | .storeFill sp ids p => s!"store({spaceText sp},{rangeText p}){ids}"
  | .deleteIds ids => s!"delete{ids}"
  | .markUnverified ids => s!"unverified{ids}"
  | .closeRange sp l h => s!"close({spaceText sp},{l}-{h})"
  | .raiseMark th parts n => s!"mark({th},{n},{String.intercalate "," (parts.map rangeText)})"
  | .storeRandom ids => s!"random{ids}"
  | .deleteAsReceived ids => s!"received{ids}"
  | .dropAnchor => "drop"
  | .markUnverifiedAll => "invalidate"

private def showCalls (calls : Array Call) := String.intercalate ";" (calls.toList.map showCall)

private def expand (c : CloseRead) (r : RaiseRead) : Outcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .applied steps => "applied/" ++ showCalls (steps.toArray.flatMap (stepCalls c r))
  | .stale steps => "stale/" ++ showCalls (steps.toArray.flatMap (stepCalls c r))

private def resetOf (s : String) : Option ResetCalls := do
  let view : ResetView := if s == "chat" || s == "past" then
    ⟨some 24, some 24, [22, 24]⟩ else ⟨some 24, some 19, []⟩
  let args : ResetArgs ← match s with
    | "past" => some (.chat 20 [19,20] true)
    | "chat" => some (.chat 20 [19,20] false)
    | "at" => some (.channelAt 20 [19,20])
    | "moved" => some (.channelMoved 20 [19,20] false false)
    | "fresh" => some (.channelMoved 20 [19,20] true false)
    | "unlisted" => some (.unlisted false)
    | "deleted" => some (.unlisted true)
    | _ => none
  return Host.writesResetChat view args

private def outcomeOf (s : String) : Option Outcome := do
  return Host.writesFillCommit (← readOf s) 6 20

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | [mode, actions, low, high, close, raise] =>
    let r ← readOf actions
    let commit ← match mode with
      | "commit" => some Host.writesFillCommit
      | "legacy" => some Host.writesFillUnguarded
      | _ => none
    return expand (← closeOf close) (← raiseOf raise) (commit r (← low.toNat?) (← high.toNat?))
  | ["reset", mode] =>
    let parts ← resetOf mode
    return String.intercalate "|" ([parts.holes, parts.tops, parts.tail, parts.anchor, parts.close].map showCalls)
  | ["read", a, b] => return toString (decide ((← readOf a) = (← readOf b)))
  | ["outcome", a, b] => return toString (decide ((← outcomeOf a) = (← outcomeOf b)))
  | ["passes", a, b] => return toString (decide ((← resetOf a) = (← resetOf b)))
  | ["close", a, b] => return toString (decide ((← closeOf a) = (← closeOf b)))
  | ["raise", a, b] => return toString (decide ((← raiseOf a) = (← raiseOf b)))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
