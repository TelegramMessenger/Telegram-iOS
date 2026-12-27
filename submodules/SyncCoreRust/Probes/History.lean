import SyncCore.History.Host

open SyncCore.History

private def number (s : String) : Nat := s.toNat?.getD 0

private def idsOf (s : String) : List Nat :=
  (s.splitOn ",").filterMap String.toNat?

private def printIds (ids : List Nat) : String :=
  String.intercalate "," (ids.map toString)

private def directionOf (a b : String) : Direction :=
  if b == "*" then .around (number a) else .range (number a) (number b)

private def showBounds (b : Bounds) : String :=
  s!"{b.offsetId},{b.addOffset},{b.limit},{b.maxId},{b.minId},{b.lo},{b.hi}"

private def spanText (r : Nat × Nat) : String := s!"{r.1}..{r.2}"

private def makeEntry (d : Direction) (count : Nat) (shape : Shape) : Entry :=
  { key := { peer := 17, thread := none, space := 0 }, direction := d, count, shape }

private def showEffect : Effect Nat → String
  | .send t _ b => s!"send{t.n}:{b.offsetId}"
  | .readCandidates t _ r ids _ => s!"read{t.n}:{spanText r}:{printIds ids}"
  | .confirm t _ ids _ => s!"confirm{t.n}:{printIds ids}"
  | .commit t plan =>
    let payload := (plan.content.map toString).getD "-"
    s!"commit{t.n}:{payload}:{spanText plan.closed}:{printIds plan.gone}"
  | .startTimer t ms => s!"timer{t.n}:{ms}"
  | .cancel t => s!"cancel{t.n}"

private def sourceOf : String → Source
  | "opener" => .opener
  | "view" => .view
  | "sparse" => .sparse
  | "thread" => .thread
  | "preload" => .preload
  | "validation" => .validation
  | _ => panic! "Unknown history source"

private def eventOf (e : Entry) (command : String) : Input Nat :=
  match command.splitOn ":" with
  | ["want"] => .wanted .view e
  | ["drop"] => .unwanted .view e
  | [op, src, peer, thread, space, anchor] =>
    let key : Key := ⟨number peer, thread.toNat?, number space⟩
    let entry := { e with key, direction := .around (number anchor) }
    match op with
    | "want" => .wanted (sourceOf src) entry
    | "drop" => .unwanted (sourceOf src) entry
    | _ => panic! "Unknown history request"
  | ["page", t, ids] => .answered ⟨number t⟩ (.page 73 (idsOf ids) none none false)
  | ["unchanged", t] => .answered ⟨number t⟩ .notModified
  | ["unavailable", t] => .answered ⟨number t⟩ .unavailable
  | ["fail", t] => .answered ⟨number t⟩ (.failed .transient)
  | ["denied", t] => .answered ⟨number t⟩ (.failed (.definite 403 "FORBIDDEN"))
  | ["flood", t, seconds] => .answered ⟨number t⟩ (.failed (.floodWait (number seconds)))
  | ["confirmFail", t] => .confirmFailed ⟨number t⟩ .transient
  | ["confirmDenied", t] => .confirmFailed ⟨number t⟩ (.definite 403 "FORBIDDEN")
  | ["stored", t, ids] => .candidates ⟨number t⟩ (idsOf ids)
  | ["gone", t, ids] => .confirmed ⟨number t⟩ (idsOf ids)
  | ["race", t] => .committed ⟨number t⟩ .raced
  | ["apply", t] => .committed ⟨number t⟩ .applied
  | ["guarded", t] => .committed ⟨number t⟩ .guarded
  | ["stale", t] => .committed ⟨number t⟩ .stale
  | ["fire", t] => .timerFired ⟨number t⟩
  | ["reset"] => .resetPeer 17
  | _ => panic! "Unknown history event"

private def runSteps (reconcile : Bool) (commands : List String) : String := Id.run do
  let entry := makeEntry (.around 30) 9 { reconciles := reconcile }
  let mut state : State Nat := initial
  let mut outputs : List String := []
  for command in commands do
    let result := state.step (eventOf entry command)
    state := result.state
    let effects := result.effects.toList.map showEffect
    outputs := (if effects.isEmpty then "-" else String.intercalate "+" effects) :: outputs
  return String.intercalate "|" outputs.reverse

private def renderHost {H : Type} (payload : Option H → String) : HostEffect H → String
  | .send t entry b => s!"send{t.n}:{entry.key.peer}:{showBounds b}"
  | .readCandidates t entry r ids content =>
    s!"read{t.n}:{entry.key.peer}:{r.lo}..{r.hi}:{printIds ids}:{payload content}"
  | .confirm t entry ids content => s!"confirm{t.n}:{entry.key.peer}:{printIds ids}:{payload content}"
  | .commit t plan =>
    s!"commit{t.n}:{plan.entry.key.peer}:{plan.closed.lo}..{plan.closed.hi}:{printIds plan.gone}:{payload plan.content}"
  | .startTimer t ms => s!"timer{t.n}:{ms}"
  | .cancel t => s!"cancel{t.n}"

private def runHost (commands : List String) : String := Id.run do
  let entry := makeEntry (.around 30) 9 { reconciles := true }
  let mut state := Host.historyInitial
  let mut outputs : Array String := #[]
  for command in commands do
    let input : Input SyncCore.Handle := match command.splitOn ":" with
      | ["want"] => .wanted .view entry
      | ["drop"] => .unwanted .view entry
      | ["fail", t] => .answered ⟨number t⟩ (.failed .transient)
      | ["fire", t] => .timerFired ⟨number t⟩
      | ["unchanged", t] => .answered ⟨number t⟩ .notModified
      | ["stored", t, ids] => .candidates ⟨number t⟩ (idsOf ids)
      | ["gone", t, ids] => .confirmed ⟨number t⟩ (idsOf ids)
      | ["apply", t] => .committed ⟨number t⟩ .applied
      | _ => panic! "Unknown host event"
    let result := Host.historyStep state input
    state := result.1
    let effects := result.2.toList.map (renderHost (fun value => if value.isSome then "present" else "-"))
    outputs := outputs.push (if effects.isEmpty then "-" else String.intercalate "+" effects)
  return String.intercalate "|" outputs.toList

private def observeHistory (arg : String) : String :=
  match arg.splitOn " " with
  | ["bounds", a, b, count] => showBounds (bounds (directionOf a b) (number count))
  | ["close", a, b, count, kind, ids, total, pos, accuracy] =>
    let shape : Shape := { aroundInfers := kind == "infer", occupied := kind == "occupied",
                           sparseAround := kind == "sparse", implicit := kind == "implicit" }
    let e := makeEntry (directionOf a b) (number count) shape
    spanText (closedBy e (bounds e.direction e.count) (idsOf ids) total.toNat? pos.toNat? (accuracy == "inexact"))
  | ["plan", a, b, lo, hi, limit, ids] =>
    let result := confirmPlan (directionOf a b) (number lo, number hi) (idsOf ids) (number limit)
    s!"{printIds result.1}:{spanText result.2}"
  | "host" :: commands => runHost commands
  | "flow" :: mode :: commands => runSteps (mode == "check") commands
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observeHistory arg)
