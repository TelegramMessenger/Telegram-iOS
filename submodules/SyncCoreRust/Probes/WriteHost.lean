import SyncCore.Writes.Host

open SyncCore.Writes
open SyncCore.Index (Space IdRange)

private def ids (text : String) : List Nat :=
  (text.splitOn ",").filterMap String.toNat?

private def range (text : String) : IdRange :=
  match text.splitOn ":" with
  | [lo, hi] => ⟨lo.toNat!, hi.toNat!⟩
  | _ => panic! "Invalid range"

private def parts (text : String) : List IdRange :=
  if text == "-" then [] else (text.splitOn ",").map range

private def space (text : String) : Space :=
  match text.splitOn "/" with
  | [thread, tag, custom] => ⟨thread.toNat!, tag.toNat!, custom.toNat!⟩
  | _ => panic! "Invalid space"

private def idsText (xs : List Nat) : String := String.intercalate "," (xs.map toString)

private def rangeText (r : IdRange) : String := s!"{r.lo}..{r.hi}"

private def spaceText (sp : Space) : String := s!"{sp.thread}/{sp.tag}/{sp.custom}"

private def callText : Call → String
  | .storeUpper xs => s!"upper:{idsText xs}"
  | .addHole sp lo hi => s!"hole:{spaceText sp}:{lo}..{hi}"
  | .addHoleEverywhere lo hi => s!"all:{lo}..{hi}"
  | .setAnchor n => s!"anchor:{n}"
  | .storeFill sp page closed => s!"store:{spaceText sp}:{idsText page}:{rangeText closed}"
  | .deleteIds xs => s!"delete:{idsText xs}"
  | .markUnverified xs => s!"unverified:{idsText xs}"
  | .closeRange sp lo hi => s!"close:{spaceText sp}:{lo}..{hi}"
  | .raiseMark thread closed top =>
    s!"mark:{thread}:{String.intercalate "," (closed.map rangeText)}:{top}"
  | .storeRandom xs => s!"random:{idsText xs}"
  | .deleteAsReceived xs => s!"received:{idsText xs}"
  | .dropAnchor => "drop"
  | .markUnverifiedAll => "unverified-all"

private def callsText (calls : Array Call) : String :=
  if calls.isEmpty then "-" else String.intercalate "+" (calls.toList.map callText)

private def stepText : Step → String
  | .call call => callText call
  | .closeFill sp answer closed newestAtSend channel =>
    s!"closeFill:{spaceText sp}:{idsText answer}:{rangeText closed}:{newestAtSend}:{channel}"
  | .raiseOverMainHoles n => s!"raise:{n}"

private def outcomeText : Outcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .stale steps => "stale|" ++ String.intercalate "+" (steps.map stepText)
  | .applied steps => "applied|" ++ String.intercalate "+" (steps.map stepText)

private def resetText (calls : ResetCalls) : String :=
  String.intercalate "|" ([calls.holes, calls.tops, calls.tail, calls.anchor, calls.close].map callsText)

private def resetFor (mode : String) (top : Nat) (tops : List Nat) : ResetArgs :=
  match mode with
  | "chat" => .chat top tops false
  | "chat-past" => .chat top tops true
  | "at" => .channelAt top tops
  | "past" => .channelPast top tops
  | "moved" => .channelMoved top tops false false
  | "fresh" => .channelMoved top tops true false
  | "fresh-stored" => .channelMoved top tops true true
  | "none" => .channelNoTop
  | "unlisted-chat" => .unlisted true
  | "unlisted-channel" => .unlisted false
  | _ => panic! "Invalid reset mode"

private def observe (input : String) : String :=
  match input.splitOn " " with
  | ["fill", wrapper, state, kind, sp, closed, filled, next, read, cands, batch, confirmed, answer, page, gone, newest, reopened] =>
    let read : FillRead := {
      gapMoved := state == "gap" || state == "hole", invalidated := state == "gap", shapeOk := state != "shape",
      filled := range filled, reconciles := kind == "confirm", candsRead := read == "read", cands := ids cands,
      batch := ids batch, confirmed := confirmed == "1", answer := ids answer, next := next.toNat!,
      sp := space sp, page := ids page, gone := ids gone, newestAtSend := newest.toNat!, reopened := ids reopened
    }
    let closed := range closed
    let result := if wrapper == "unguarded" then Host.writesFillUnguarded read closed.lo closed.hi
      else Host.writesFillCommit read closed.lo closed.hi
    outcomeText result
  | ["thread", sp, ranges, answer, channel] =>
    callsText (Host.writesThreadClose (space sp) (parts ranges).toArray (ids answer).toArray (channel == "1"))
  | ["close", sp, closed, newest, proven, channel, answer, kept] =>
    let closed := range closed
    callsText (Host.writesCloseSteps { proven := proven.toNat!, keptHoles := parts kept } (space sp)
      (ids answer).toArray closed.lo closed.hi newest.toNat! (channel == "1"))
  | ["raise", anchor, target, passed] =>
    callsText (Host.writesRaiseSteps { anchor := anchor.toNat?, passed := parts passed } target.toNat!)
  | ["top", anchor, above, top, confirms, newState] =>
    callsText (Host.writesDialogTop { anchor := anchor.toNat?, lowestAbove := above.toNat? }
      { top := top.toNat!, confirms := confirms == "1", newState := newState == "1" })
  | ["reset", mode, anchor, newest, above, top, tops] =>
    resetText (Host.writesResetChat { anchor := anchor.toNat?, newest := newest.toNat?, above := ids above }
      (resetFor mode top.toNat! (ids tops)))
  | ["prev", start, anchor, top] =>
    callsText (Host.writesPreviousState { start := start.toNat!, anchor := anchor.toNat? } top.toNat!)
  | ["topic", thread, lower, tags] =>
    callsText (Host.writesTopicReset (ids tags).toArray thread.toNat! lower.toNat!)
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
