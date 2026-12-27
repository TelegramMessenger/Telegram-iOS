import SyncCore.Writes.Host

open SyncCore.Writes
open SyncCore.Index (Space)

@[noinline, nospecialize]
private def brief {α : Type} [Repr α] (value : α) : String :=
  (repr value).pretty 100000

@[noinline, nospecialize]
private def equal {α : Type} [DecidableEq α] (a b : α) : String :=
  toString (decide (a = b))

private def sp : Space := ⟨3, 7, 12⟩

private def callOf (s : String) : Option L1Call :=
  match s with
  | "upper" => some (.storeUpper [17, 9])
  | "hole" => some (.addHole sp 3 8)
  | "all" => some (.addHoleEverywhere 3 8)
  | "anchor" => some (.setAnchor 17)
  | "fill" => some (.storeFill sp [17, 9] (8, 21))
  | "reverse" => some (.storeFill sp [9, 17] (8, 21))
  | "other" => some (.storeFill ⟨3, 7, 13⟩ [17, 9] (8, 21))
  | "cut" => some (.storeFill sp [17, 9] (8, 20))
  | "delete" => some (.deleteIds [17, 9])
  | "unverified" => some (.markUnverified [17, 9])
  | "close" => some (.closeRange sp 3 8)
  | "mark" => some (.raiseMark 3 [(3, 8), (12, 17)] 17)
  | "swapped" => some (.raiseMark 3 [(12, 17), (3, 8)] 17)
  | "random" => some (.storeRandom [17, 9])
  | "received" => some (.deleteAsReceived [17, 9])
  | "drop" => some .dropAnchor
  | "invalidate" => some .markUnverifiedAll
  | _ => none

private def fillOf (s : String) : Option FillRead :=
  let v : FillRead := ⟨false, false, true, ⟨8, 21⟩, true, true, [11], [11], true, [17, 9], 22,
    sp, [17, 9], [11], 10, []⟩
  match s with
  | "base" => some v
  | "race" => some { v with gapMoved := true }
  | "invalid" => some { v with invalidated := true }
  | "bad" => some { v with shapeOk := false }
  | "wide" => some { v with filled := ⟨8, 22⟩ }
  | "channel" => some { v with reconciles := false }
  | "unread" => some { v with candsRead := false }
  | "hidden" => some { v with candsRead := false, cands := [13] }
  | "empty" => some { v with cands := [] }
  | "batch" => some { v with batch := [] }
  | "unconfirmed" => some { v with confirmed := false }
  | "answer" => some { v with answer := [9, 17] }
  | "next" => some { v with next := 21 }
  | "thread" => some { v with sp := ⟨4, 7, 12⟩ }
  | "page" => some { v with page := [9] }
  | "gone" => some { v with gone := [] }
  | "newest" => some { v with newestAtSend := 9 }
  | "reopen" => some { v with reopened := [11] }
  | "stale" | "staleShort" => some { v with
      gapMoved := true, invalidated := true,
      reconciles := false, sp := ⟨0, 0, 0⟩, filled := ⟨8, 2147483646⟩,
      page := if s == "stale" then [17, 9] else [9] }
  | _ => none

private def resetArgs (s : String) : Option ResetArgs :=
  match s with
  | "unlisted" => some (.unlisted false)
  | "unlistedChat" => some (.unlisted true)
  | "chat" => some (.chat 17 [17, 9] false)
  | "past" => some (.chat 17 [17, 9] true)
  | "behind" => some (.channelPast 17 [17, 9])
  | "at" => some (.channelAt 17 [17, 9])
  | "moved" => some (.channelMoved 17 [17, 9] false false)
  | "fresh" => some (.channelMoved 17 [17, 9] true false)
  | "stored" => some (.channelMoved 17 [17, 9] true true)
  | "none" => some .channelNoTop
  | _ => none

private def resetView : ResetView := ⟨some 21, some 21, [21]⟩

private def resultOf (name : String) : Option FillOutcome := do
  return writeFill (← fillOf name).view (8, 21)

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["call", name] =>
    let call ← callOf name
    return brief call ++ "|" ++ brief (Call.ofCall call)
  | ["read", name] =>
    let v ← fillOf name
    return brief v ++ "|" ++ brief v.view
  | ["write", name] =>
    let v ← fillOf name
    return brief (← resultOf name) ++ "|" ++ brief (Host.writesFillCommit v 8 21)
  | ["reset", name] =>
    let args ← resetArgs name
    return brief args ++ "|" ++ brief (writeResetChat resetView args) ++ "|" ++ brief (Host.writesResetChat resetView args)
  | ["views", n] =>
    let n ← n.toNat?
    let c : CloseRead := ⟨n, [⟨3, 8⟩]⟩
    let r : RaiseRead := ⟨some n, [⟨12, 17⟩]⟩
    return String.intercalate "|" [brief c, brief (CloseView.mk c.proven (c.keptHoles.map (·.pair))),
      brief r, brief (RaiseView.mk r.anchor (r.passed.map (·.pair))), brief (PrevView.mk n (some 11)),
      brief (TopView.mk (some n) none), brief (TopArgs.mk n true false), brief resetView]
  | ["viewEq", a, b] => return equal (← fillOf a).view (← fillOf b).view
  | ["outcomeEq", a, b] => return equal (← resultOf a) (← resultOf b)
  | ["callEq", a, b] => return equal (← callOf a) (← callOf b)
  | ["argsEq", a, b] => return equal (← resetArgs a) (← resetArgs b)
  | ["resetEq", a, b] => return equal (writeResetChat resetView (← resetArgs a)) (writeResetChat resetView (← resetArgs b))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some line := observe arg | throw (IO.userError arg)
    IO.println line
