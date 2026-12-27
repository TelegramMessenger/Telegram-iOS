import SyncCore.Writes.Host

open SyncCore

private def number (s : String) : Nat := s.toNat?.getD 0

private def numbers (text : String) : List Nat := (text.splitOn "+").filter (fun part => part != "" && part != "-") |>.map number

private def pairOf (text : String) : Nat × Nat :=
  match text.splitOn "-" with
  | [lo, hi] => (number lo, number hi)
  | _ => (number text, number text)

private def pairsOf (text : String) : List (Nat × Nat) := (text.splitOn "+").filter (fun part => part != "" && part != ".") |>.map pairOf

private def space (text : String) : Index.Space :=
  match text.splitOn "." with
  | [thread, tag, custom] => ⟨number thread, number tag, number custom⟩
  | _ => ⟨0, 0, 0⟩

private def bound (n : Nat) : String := if n == 2147483646 then "T" else toString n

private def spaceName (s : Index.Space) : String := s!"{s.thread}.{s.tag}.{s.custom}"

private def ids (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

private def ranges (l : List (Nat × Nat)) : String := "[" ++ ",".intercalate (l.map fun r => s!"{r.1}-{r.2}") ++ "]"

private def call : Writes.Call → String
  | .storeUpper list => "U" ++ ids list
  | .addHole sp lo hi => s!"H({spaceName sp},{bound lo},{bound hi})"
  | .addHoleEverywhere lo hi => s!"V({bound lo},{bound hi})"
  | .setAnchor a => s!"a={bound a}"
  | .storeFill sp page closed => s!"F({spaceName sp},{ids page},{closed.lo}-{closed.hi})"
  | .deleteIds list => "D" ++ ids list
  | .markUnverified list => "M" ++ ids list
  | .closeRange sp lo hi => s!"C({spaceName sp},{bound lo},{bound hi})"
  | .raiseMark th closed top => s!"R({th},{ranges (closed.map fun r => (r.lo, r.hi))},{top})"
  | .storeRandom list => "N" ++ ids list
  | .deleteAsReceived list => "G" ++ ids list
  | .dropAnchor => "drop"
  | .markUnverifiedAll => "unv"

private def calls (l : List Writes.L1Call) : String := "[" ++ ", ".intercalate (l.map fun c => call (.ofCall c)) ++ "]"

private def stepName : Writes.Step → String
  | .call c => call c
  | .closeFill sp answer closed n channel => s!"close({spaceName sp},{ids answer},{closed.lo}-{closed.hi},{n},{channel})"
  | .raiseOverMainHoles n => s!"raise({n})"

private def steps (l : List Writes.WriteStep) : String := "[" ++ ", ".intercalate (l.map fun s => stepName (.ofStep s)) ++ "]"

private def outcome : Writes.FillOutcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .stale l => "stale" ++ steps l
  | .applied l => "applied" ++ steps l

private structure Job where
  view : Writes.FillCommitView
  closed : Nat × Nat

private def job (text : String) : Job :=
  match text.splitOn ";" with
  | [flags, filled, cands, batch, answer, next, sp, page, gone, newest, reopened, closed] =>
    let bit (i : Nat) := flags.toList.getD i '0' == '1'
    { view := { gapMoved := bit 0, invalidated := bit 1, shapeOk := bit 2, filled := pairOf filled, reconciles := bit 3,
                cands := if cands == "-" then none else some (numbers cands), batch := numbers batch, confirmed := bit 4,
                answer := numbers answer, next := number next, sp := space sp, page := numbers page, gone := numbers gone,
                newestAtSend := number newest, reopened := numbers reopened }
      closed := pairOf closed }
  | _ => { view := default, closed := default }

private structure Closing where
  view : Writes.CloseView
  sp : Index.Space
  answer : List Nat
  closed : Nat × Nat
  newest : Nat
  channel : Bool

private def closing (text : String) : Closing :=
  match text.splitOn ";" with
  | [proven, holes, sp, answer, closed, newest, channel] =>
    ⟨⟨number proven, pairsOf holes⟩, space sp, numbers answer, pairOf closed, number newest, channel == "1"⟩
  | _ => ⟨⟨0, []⟩, ⟨0, 0, 0⟩, [], (0, 0), 0, false⟩

private def raising (text : String) : Writes.RaiseView × Nat :=
  match text.splitOn ";" with
  | [anchor, passed, n] => (⟨anchor.toNat?, pairsOf passed⟩, number n)
  | _ => (⟨none, []⟩, 0)

@[noinline, nospecialize]
private def now {α : Type} (show_ : α → String) (x : α) : String := show_ x

@[noinline, nospecialize]
private def later {α : Type} (show_ : α → String) (x : α) : String := show_ x ++ ""

@[noinline, nospecialize]
private def kept {α : Type} (show_ : α → String) (act : α → String) (x : α) : String :=
  let before := now show_ x
  let result := act x
  result ++ " # " ++ (if later show_ x == before then "unchanged" else "changed")

@[noinline, nospecialize]
private def once {α : Type} (act : α → String) (x : α) : String := act x ++ " # unchanged"

@[noinline, nospecialize]
private def holding {α β : Type} (pick : α → β) (show_ : β → String) (act : α → String) (x : α) : String :=
  let field := pick x
  let before := now show_ field
  let result := act x
  result ++ " # " ++ (if later show_ field == before then "unchanged" else "changed")

private def jobShown (j : Job) : String :=
  toString (repr j.view) ++ toString (repr j.closed)

private def closingShown (c : Closing) : String :=
  toString (repr c.view) ++ toString (repr c.sp) ++ toString (repr c.answer) ++ toString (repr c.closed)

private def raisingShown (r : Writes.RaiseView × Nat) : String := toString (repr r.1) ++ toString r.2

@[noinline, nospecialize]
private def fillAct (write : Writes.FillCommitView → Nat × Nat → Writes.FillOutcome)
    (stale applied : Writes.FillCommitView → Nat × Nat → List Writes.WriteStep)
    (rehole : Writes.FillCommitView → Nat × Nat → List Writes.WriteStep)
    (top : Writes.FillCommitView → List Writes.WriteStep)
    (closeOk staleOk fromAnswer : Writes.FillCommitView → Nat × Nat → Bool) (name : String) (j : Job) : String :=
  match name with
  | "write" => outcome (write j.view j.closed)
  | "stale" => steps (stale j.view j.closed)
  | "applied" => steps (applied j.view j.closed)
  | "rehole" => steps (rehole j.view j.closed)
  | "top" => steps (top j.view)
  | "close" => toString (closeOk j.view j.closed)
  | "late" => toString (staleOk j.view j.closed)
  | _ => toString (fromAnswer j.view j.closed)

@[noinline, nospecialize]
private def closeAct (window : Nat → List Nat → Nat × Nat → Nat → Option (Nat × Nat))
    (parts : Writes.CloseView → List Nat → Nat × Nat → Nat → List (Nat × Nat))
    (expand : Writes.CloseView → Index.Space → List Nat → Nat × Nat → Nat → Bool → List Writes.L1Call)
    (thread : Index.Space → List (Nat × Nat) → List Nat → Bool → List Writes.L1Call)
    (hostClose : Writes.CloseRead → Index.Space → Array Nat → Nat → Nat → Nat → Bool → Array Writes.Call)
    (hostThread : Index.Space → Array Index.IdRange → Array Nat → Bool → Array Writes.Call)
    (name : String) (c : Closing) : String :=
  match name with
  | "expand" => calls (expand c.view c.sp c.answer c.closed c.newest c.channel)
  | "thread" => calls (thread c.sp c.view.keptHoles c.answer c.channel)
  | "parts" => ranges (parts c.view c.answer c.closed c.newest)
  | "window" =>
    match window c.view.proven c.answer c.closed c.newest with
    | some r => ranges [r]
    | none => "none"
  | "host" =>
    let read : Writes.CloseRead := ⟨c.view.proven, c.view.keptHoles.map fun r => ⟨r.1, r.2⟩⟩
    " ".intercalate ((hostClose read c.sp c.answer.toArray c.closed.1 c.closed.2 c.newest c.channel).toList.map call)
  | _ =>
    " ".intercalate ((hostThread c.sp (c.view.keptHoles.map fun r => (⟨r.1, r.2⟩ : Index.IdRange)).toArray
      c.answer.toArray c.channel).toList.map call)

private def raiseAct (name : String) (r : Writes.RaiseView × Nat) : String :=
  if name == "expand" then calls (Writes.expandRaise r.1 r.2) else "unknown"

@[noinline, nospecialize]
private def dialogAct (takes : Writes.TopView → Writes.TopArgs → Bool)
    (write : Writes.TopView → Writes.TopArgs → List Writes.L1Call)
    (host : Writes.TopView → Writes.TopArgs → Array Writes.Call) (text : String) : String :=
  match text.splitOn ";" with
  | [anchor, mark, top, channel, private_] =>
    let v : Writes.TopView := ⟨anchor.toNat?, mark.toNat?⟩
    let a : Writes.TopArgs := ⟨number top, channel == "1", private_ == "1"⟩
    s!"{takes v a} {calls (write v a)} {" ".intercalate ((host v a).toList.map call)}"
  | _ => "unknown"

@[noinline, nospecialize]
private def prevAct (holeTop : Nat → Nat)
    (channel : Writes.ResetView → List Nat → Bool → List Writes.L1Call) (text : String) : String :=
  match text.splitOn ";" with
  | [top, anchor, newest, lower] =>
    let v : Writes.ResetView := ⟨anchor.toNat?, newest.toNat?, []⟩
    s!"{bound (holeTop (number top))} {calls (channel v [number top] (lower == "1"))}"
  | _ => "unknown"

private def observe (arg : String) : String :=
  match arg.splitOn "|" with
  | ["fill", mode, name, text] =>
    let act := fillAct @Writes.writeFill @Writes.staleSteps @Writes.appliedSteps @Writes.reholeSteps @Writes.topSteps
      @Writes.closeOk @Writes.staleOk @Writes.fromAnswer name
    match mode with
    | "kept" => kept jobShown act (job text)
    | "once" => once act (job text)
    | "page" => holding (fun j => j.view.page) (fun l => ids l) act (job text)
    | "answer" => holding (fun j => j.view.answer) (fun l => ids l) act (job text)
    | "reopened" => holding (fun j => j.view.reopened) (fun l => ids l) act (job text)
    | "gone" => holding (fun j => j.view.gone) (fun l => ids l) act (job text)
    | _ => holding (fun j => j.view) (fun v => toString (repr v)) act (job text)
  | ["close", mode, name, text] =>
    let act := closeAct @Writes.keptWindow @Writes.closeParts @Writes.expandClose @Writes.writeThreadClose
      @Writes.Host.writesCloseSteps @Writes.Host.writesThreadClose name
    match mode with
    | "kept" => kept closingShown act (closing text)
    | "once" => once act (closing text)
    | "holes" => holding (fun c => c.view.keptHoles) (fun l => ranges l) act (closing text)
    | "answer" => holding (fun c => c.answer) (fun l => ids l) act (closing text)
    | _ => holding (fun c => c.view) (fun v => toString (repr v)) act (closing text)
  | ["raise", mode, name, text] =>
    match mode with
    | "kept" => kept raisingShown (raiseAct name) (raising text)
    | "once" => once (raiseAct name) (raising text)
    | "passed" => holding (fun r => r.1.passed) (fun l => ranges l) (raiseAct name) (raising text)
    | _ => holding (fun r => r.1) (fun v => toString (repr v)) (raiseAct name) (raising text)
  | ["dialog", text] => dialogAct @Writes.takesAnchor @Writes.writeDialogTop @Writes.Host.writesDialogTop text
  | ["previous", text] => prevAct @Writes.prevHoleTop @Writes.channelClose text
  | _ => "unknown"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
