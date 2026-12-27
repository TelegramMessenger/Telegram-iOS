import SyncCore.History.Host

open SyncCore.History

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  (repr value).pretty 100000

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : String :=
  toString (decide (a = b))

private def entry : Entry := ⟨⟨19, some 7, 2⟩, .around 50, 11, { reconciles := true }⟩

private def eventOf (s : String) : Option (Input Nat) := do
  match s.splitOn "/" with
  | ["want"] => return .wanted .view entry
  | ["drop"] => return .unwanted .view entry
  | ["open"] => return .wanted .opener { entry with direction := .range 30 60 }
  | ["sparse"] => return .wanted .sparse entry
  | ["thread"] => return .wanted .thread entry
  | ["preload"] => return .wanted .preload entry
  | ["validate"] => return .wanted .validation { entry with shape := { validates := true } }
  | ["reset", peer] => return .resetPeer (← peer.toNat?)
  | [op, n] =>
    let t : SyncCore.Token := ⟨← n.toNat?⟩
    match op with
    | "page" => return .answered t (.page 71 [58, 50, 42] (some 18) (some 2) true)
    | "other" => return .answered t (.page 72 [58, 50, 42] (some 18) (some 2) true)
    | "narrow" => return .answered t (.page 71 [52, 50, 42] none none false)
    | "same" => return .answered t .notModified
    | "missing" => return .answered t .unavailable
    | "fail" => return .answered t (.failed .transient)
    | "read" => return .candidates t [54, 46, 44]
    | "inside" => return .candidates t [46, 44]
    | "gone" => return .confirmed t [46, 54]
    | "saved" => return .confirmed t []
    | "retry" => return .confirmFailed t (.floodWait 13)
    | "denied" => return .confirmFailed t (.definite 403 "FORBIDDEN")
    | "apply" => return .committed t .applied
    | "stale" => return .committed t .stale
    | "guard" => return .committed t .guarded
    | "race" => return .committed t .raced
    | "timer" => return .timerFired t
    | _ => none
  | _ => none

private def runOf (s : String) : Option (Stepped Nat) := do
  let events ← (s.splitOn ",").mapM eventOf
  return events.foldl (fun result event => result.state.step event) (Stepped.none initial)

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["input", command] => return render (← eventOf command)
  | ["effects", flow] => return render (← runOf flow).effects
  | ["result", flow] => return render (← runOf flow)
  | ["state", flow] => return render (← runOf flow).state
  | ["range", flow] =>
    let effect ← (← runOf flow).effects[0]?
    match effect.toHost with
    | .readCandidates _ _ closed _ _ => return render closed
    | .commit _ plan => return render plan.closed
    | _ => none
  | ["eq", a, b] => return equal (← runOf a) (← runOf b)
  | ["stateEq", a, b] => return equal (← runOf a).state (← runOf b).state
  | ["waitingEq", a, b] =>
    let x ← (← runOf a).state.waiting.head?
    let y ← (← runOf b).state.waiting.head?
    return equal x y
  | ["fillEq", a, b] =>
    let x ← (← runOf a).state.running.head?
    let y ← (← runOf b).state.running.head?
    return equal x y
  | ["stageEq", a, b] =>
    let x ← (← runOf a).state.running.head?
    let y ← (← runOf b).state.running.head?
    return equal x.stage y.stage
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := observe arg | throw (IO.userError arg)
    IO.println output
