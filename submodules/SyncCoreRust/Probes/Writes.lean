import SyncCore.Writes.Host

open SyncCore.Writes
open SyncCore.Index (Space)

private def number (s : String) : Nat := s.toNat?.getD 0

private def idsOf (s : String) : List Nat :=
  (s.splitOn ",").filterMap String.toNat?

private def spanOf (lo hi : String) : Nat × Nat := (number lo, number hi)

private def spansOf (s : String) : List (Nat × Nat) :=
  (s.splitOn ",").filterMap fun part =>
    match part.splitOn ":" with
    | [lo, hi] => some (spanOf lo hi)
    | _ => none

private def showIds (ids : List Nat) : String := String.intercalate "," (ids.map toString)

private def showSpan (r : Nat × Nat) : String := s!"{r.1}..{r.2}"

private def showSpace (sp : Space) : String := s!"{sp.thread}/{sp.tag}/{sp.custom}"

private def showCall : L1Call → String
  | .storeUpper ids => s!"upper:{showIds ids}"
  | .addHole sp lo hi => s!"hole:{showSpace sp}:{showSpan (lo, hi)}"
  | .addHoleEverywhere lo hi => s!"all:{showSpan (lo, hi)}"
  | .setAnchor id => s!"anchor:{id}"
  | .storeFill sp page closed => s!"store:{showSpace sp}:{showIds page}:{showSpan closed}"
  | .deleteIds ids => s!"delete:{showIds ids}"
  | .markUnverified ids => s!"unverified:{showIds ids}"
  | .closeRange sp lo hi => s!"close:{showSpace sp}:{showSpan (lo, hi)}"
  | .raiseMark thread closed top =>
      s!"mark:{thread}:{String.intercalate "," (closed.map showSpan)}:{top}"
  | .storeRandom ids => s!"random:{showIds ids}"
  | .deleteAsReceived ids => s!"received:{showIds ids}"
  | .dropAnchor => "drop"
  | .markUnverifiedAll => "unverified-all"

private def showCalls (calls : List L1Call) : String :=
  if calls.isEmpty then "-" else String.intercalate "+" (calls.map showCall)

private def showStep : WriteStep → String
  | .call call => showCall call
  | .closeFill sp answer closed newestAtSend channel =>
      let channelBit := if channel then "1" else "0"
      s!"closeFill:{showSpace sp}:{showIds answer}:{showSpan closed}:{newestAtSend}:{channelBit}"
  | .raiseOverMainHoles n => s!"raise:{n}"

private def showFill : FillOutcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .stale steps => "stale|" ++ String.intercalate "+" (steps.map showStep)
  | .applied steps => "applied|" ++ String.intercalate "+" (steps.map showStep)

private def showReset (write : ResetWrite) : String :=
  String.intercalate "|" ([write.holes, write.tops, write.tail, write.anchor, write.close].map showCalls)

private def resetArgs (mode : String) (top : Nat) (tops : List Nat) : Option ResetArgs :=
  match mode with
  | "chat" => some (.chat top tops false)
  | "chat-past" => some (.chat top tops true)
  | "channel-at" => some (.channelAt top tops)
  | "channel-past" => some (.channelPast top tops)
  | "channel-moved" => some (.channelMoved top tops false false)
  | "channel-fresh-stored" => some (.channelMoved top tops true true)
  | "channel-fresh-empty" => some (.channelMoved top tops true false)
  | "channel-no-top" => some .channelNoTop
  | "missing-chat" => some (.unlisted true)
  | "missing-channel" => some (.unlisted false)
  | _ => none

private def observeWrites (arg : String) : String :=
  match arg.splitOn " " with
  | ["top", anchor, above, top, confirms, newState] =>
    showCalls (writeDialogTop { anchor := anchor.toNat?, lowestAbove := above.toNat? }
      { top := number top, confirms := confirms == "1", newState := newState == "1" })
  | ["prev", start, anchor, top] =>
    showCalls (writePreviousState { start := number start, anchor := anchor.toNat? } (number top))
  | ["topic", thread, lower, tags] => showCalls (topicReset (idsOf tags) (number thread) (number lower))
  | ["thread", thread, parts, answer, channel] =>
    showCalls (writeThreadClose ⟨number thread, 0, 0⟩ (spansOf parts) (idsOf answer) (channel == "1"))
  | ["raise", anchor, target, passed] =>
    showCalls (expandRaise { anchor := anchor.toNat?, passed := spansOf passed } (number target))
  | ["close", thread, tag, custom, lo, hi, newestAtSend, proven, channel, answer, kept] =>
    let space : Space := ⟨number thread, number tag, number custom⟩
    showCalls (expandClose { proven := number proven, keptHoles := spansOf kept } space
      (idsOf answer) (spanOf lo hi) (number newestAtSend) (channel == "1"))
  | [op, mode, anchor, newest, above, top, tops] =>
    match resetArgs mode (number top) (idsOf tops) with
    | some args =>
      let write := writeResetChat { anchor := anchor.toNat?, newest := newest.toNat?, above := idsOf above } args
      match op with
      | "reset" => showReset write
      | "flat-reset" => showCalls write.all
      | _ => "invalid"
    | none => "invalid"
  | ["fill", kind, lo, hi, maxFilled, state, next, candidates, batch, confirmed, reopened, page] =>
    let view : FillCommitView := {
      gapMoved := state == "gap" || state == "gap-kept", invalidated := state == "gap",
      shapeOk := state != "shape", filled := (5, number maxFilled), reconciles := kind == "confirm",
      cands := if candidates == "~" then none else some (idsOf candidates), batch := idsOf batch,
      confirmed := confirmed == "1", answer := [6, 10], next := number next,
      sp := if kind == "thread" then ⟨7, 0, 0⟩ else ⟨0, 0, 0⟩,
      page := idsOf page, gone := [7], newestAtSend := 4, reopened := idsOf reopened }
    showFill (writeFill view (spanOf lo hi))
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observeWrites arg)
