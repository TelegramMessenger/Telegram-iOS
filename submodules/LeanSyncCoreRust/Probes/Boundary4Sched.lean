import SyncCore.Sched.Step

open SyncCore

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def now {α : Type} (print : α → Nat → Std.Format) (x : α) : String := clean (print x 0)

@[noinline, nospecialize]
private def later {α : Type} (print : α → Nat → Std.Format) (x : α) : String := clean (print x (0 + 0))

@[noinline, nospecialize]
private def line {ε : Type} (say : ε → String) (effects : Array ε) : String :=
  if effects.isEmpty then "-" else String.intercalate " " (effects.toList.map say)

@[noinline, nospecialize]
private def consume {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) : σ → List ι → List String → σ × List String
  | s, [], out => (s, out.reverse)
  | s, i :: rest, out =>
    let (t, effects) := step s i
    consume step say t rest (line say effects :: out)

@[noinline, nospecialize]
private def retain {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (full : σ → Nat → Std.Format)
    (shown : ι → Nat → Std.Format) : σ → List ι → List (σ × ι × Array ε × String × String × String) →
    σ × List (σ × ι × Array ε × String × String × String)
  | s, [], log => (s, log.reverse)
  | s, i :: rest, log =>
    let stepped := step s i
    let seen := (s, i, stepped.2, now full s, now shown i, line say stepped.2)
    retain step say full shown stepped.1 rest (seen :: log)

@[noinline, nospecialize]
private def audit {σ ι ε : Type} (say : ε → String) (full : σ → Nat → Std.Format) (shown : ι → Nat → Std.Format)
    (log : List (σ × ι × Array ε × String × String × String)) : Bool :=
  log.all fun (s, i, effects, state, input, printed) =>
    later full s == state && later shown i == input && line say effects == printed

@[noinline, nospecialize]
private def kept {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (full : σ → Nat → Std.Format)
    (shown : ι → Nat → Std.Format) (view : σ → String) (start : σ) (inputs : List ι) : String :=
  let (final, log) := retain step say full shown start inputs []
  let printed := String.intercalate ";" (log.map fun row => row.2.2.2.2.2)
  let held := now full final
  let shownView := view final
  let same := audit say full shown log && later full final == held
  printed ++ " # " ++ shownView ++ " # " ++ (if same then "unchanged" else "changed")

@[noinline, nospecialize]
private def once {σ ι ε : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (full : σ → Nat → Std.Format)
    (view : σ → String) (start : σ) (inputs : List ι) : String :=
  let (final, out) := consume step say start inputs []
  let shownView := view final
  let length := (now full final).length
  String.intercalate ";" out ++ " # " ++ shownView ++ " # " ++ (if length > 0 then "unchanged" else "changed")

@[noinline, nospecialize]
private def holding {σ ι ε β : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (pick : σ → β) (see : β → String) :
    σ → List ι → List (β × String) → List String → σ × List (β × String) × List String
  | s, [], log, out => (s, log, out.reverse)
  | s, i :: rest, log, out =>
    let field := pick s
    let seen := see field
    let stepped := step s i
    holding step say pick see stepped.1 rest ((field, seen) :: log) (line say stepped.2 :: out)

@[noinline, nospecialize]
private def watched {σ ι ε β : Type} (step : σ → ι → σ × Array ε) (say : ε → String) (pick : σ → β) (see : β → String)
    (view : σ → String) (start : σ) (inputs : List ι) : String :=
  let (final, log, out) := holding step say pick see start inputs [] []
  let shownView := view final
  let same := log.all fun (field, seen) => see field == seen
  String.intercalate ";" out ++ " # " ++ shownView ++ " # " ++ (if same then "unchanged" else "changed")

@[noinline, nospecialize]
private def loose {α : Type} (xs : List α) : List α := xs.foldl (fun acc x => x :: acc) []

@[noinline, nospecialize]
private def seen {α : Type} (print : α → Nat → Std.Format) (xs : List α) : String :=
  String.intercalate " " (xs.map fun x => now print x)

private def number (s : String) : Nat := s.toNat?.getD 0

private def base : Sched.Policy :=
  ⟨.catchUp, 0, 2, true, .oldestFirst, .back, .reject, .never, 0, none, none, none, none, false, none⟩

private def policy (k : Nat) : Sched.Policy :=
  match k % 10 with
  | 1 => { base with order := .newestFirst, requeue := .front, cancel := .onSupersede, delay := 50, lease := some 70,
                     cooldown := some 90, onDefinite := .pause 30 }
  | 2 => { base with cls := .visible, group := 1, limit := 1, order := .ranked, cancel := .preemptBelow,
                     onDefinite := .retry, requeue := .keep }
  | 3 => { base with group := 1, idleOnly := true, order := .table, requeue := .backIfShown, onDefinite := .rejectAndEnd,
                     cancel := .onUnwant 5 }
  | _ => base

private def spec (keep persist slot : Bool) : Sched.Spec Nat Nat :=
  { policy := fun k _ => policy k, merge := fun a b => a * 100 + b, rank := fun _ w => w,
    covers := fun k w j v => k == j && w == v, keepWants := keep, sameSlot := fun a b => a / 10 == b / 10,
    wantsPersist := persist, sameWait := fun a b => slot && a / 10 == b / 10,
    batch := fun k _ ready => if k == 40 then ready.map (·.key) else [] }

private def outcome (parts : List String) : Sched.Outcome Nat :=
  match parts with
  | ["next", n] => .next (number n)
  | ["commit"] => .commit
  | ["done"] => .done
  | ["again", want, keep] => .again want.toNat? (keep == "1")
  | ["definite"] => .definite
  | _ => .transient

private def stageOf (s : String) : Sched.Stage := if s == "c" then .committing else .at (number s)

private def class_ (s : String) : Sched.Class := if s == "1" then .visible else .catchUp

private def input (op : String) : Sched.Input Nat Nat :=
  match op.splitOn "." with
  | ["w", k, w] => .want (number k) (number w)
  | ["u", k] => .unwant (number k)
  | "an" :: t :: stage :: rest => .answered ⟨number t⟩ (stageOf stage) (outcome rest)
  | ["tf", t] => .timerFired ⟨number t⟩
  | ["h", c, on] => .hold (class_ c) (on == "1")
  | ["tm", k, millis] => .timer (number k) (number millis)
  | ["wd", k] => .withdraw (number k)
  | ["ds", k] => .dropSlot (number k)
  | ["cc", k] => .clearCooldown (number k)
  | _ => .timerFired ⟨999⟩

private def queued (q : Sched.Queued Nat Nat) : String := s!"{q.key}:{q.want}"

private def listed (l : List String) : String := "[" ++ ",".intercalate l ++ "]"

private def stage : Sched.Stage → String
  | .at n => s!"a{n}"
  | .committing => "c"

private def running (r : Sched.Running Nat Nat) : String :=
  s!"{r.token.n}:{r.key}:{r.want}+{listed (r.others.map queued)}f{r.failures}{stage r.stage}{if r.expired then "x" else ""}"

private def waiting (w : Sched.Waiting Nat) : String :=
  let timer := match w.timer with | some t => toString t.n | none => "-"
  s!"{w.key}:{timer}f{w.failures}{if w.cooldown then "c" else ""}"

private def outcomeName : Sched.Outcome Nat → String
  | .next n => s!"next{n}"
  | .commit => "commit"
  | .done => "done"
  | .again w keep => s!"again {w} {keep}"
  | .transient => "transient"
  | .definite => "definite"

private def effect : Sched.Effect Nat Nat → String
  | .send t k w others => s!"send({t.n},{k},{w},{listed (others.map queued)})"
  | .advanced a b k => s!"advanced({a.n},{b.n},{k})"
  | .cancel t => s!"cancel({t.n})"
  | .startTimer t millis => s!"timer({t.n},{millis})"
  | .ended k w o => s!"ended({k},{w},{outcomeName o})"
  | .fired t k => s!"fired({t.n},{k})"

private def view (s : Sched.State Nat Nat) : String :=
  let timers := ",".intercalate (s.timers.map fun e => s!"{e.1.n}:{e.2}")
  let held := ",".intercalate (s.held.map fun c => toString c.ctorIdx)
  s!"q{listed (s.queue.map queued)} r{listed (s.running.map running)} w{listed (s.waiting.map waiting)} t[{timers}] h[{held}] n{s.nextToken}"

private def step (sp : Sched.Spec Nat Nat) (s : Sched.State Nat Nat) (i : Sched.Input Nat Nat) :
    Sched.State Nat Nat × Array (Sched.Effect Nat Nat) :=
  let r := s.step sp i
  (r.state, r.effects)

private def timerPair (p : Token × Nat) : String := toString p.1.n ++ ":" ++ toString p.2

private def pairs {α : Type} (show_ : α → String) (xs : List α) : String := String.intercalate " " (xs.map show_)

private def run (mode : String) (sp : Sched.Spec Nat Nat) (inputs : List (Sched.Input Nat Nat)) : String :=
  let full := (inferInstance : Repr (Sched.State Nat Nat)).reprPrec
  let shown := (inferInstance : Repr (Sched.Input Nat Nat)).reprPrec
  let one := (inferInstance : Repr (Sched.Queued Nat Nat)).reprPrec
  let job := (inferInstance : Repr (Sched.Running Nat Nat)).reprPrec
  let wait := (inferInstance : Repr (Sched.Waiting Nat)).reprPrec
  let first : Sched.State Nat Nat := Sched.initial
  match mode with
  | "kept" => kept (step sp) effect full shown view first inputs
  | "once" => once (step sp) effect full view first inputs
  | "queue" => watched (step sp) effect (fun s => s.queue) (seen one) view first inputs
  | "running" => watched (step sp) effect (fun s => s.running) (seen job) view first inputs
  | "waiting" => watched (step sp) effect (fun s => s.waiting) (seen wait) view first inputs
  | "timers" => watched (step sp) effect (fun s => s.timers) (pairs timerPair) view first inputs
  | "held" => watched (step sp) effect (fun s => s.held) (pairs fun c => toString c.ctorIdx) view first inputs
  | "wants" => watched (step sp) effect (fun s => loose s.queue) (seen one) view first inputs
  | "jobs" => watched (step sp) effect (fun s => loose s.running) (seen job) view first inputs
  | "waits" => watched (step sp) effect (fun s => loose s.waiting) (seen wait) view first inputs
  | "others" => watched (step sp) effect (fun s => s.running.map (·.others)) (pairs (seen one)) view first inputs
  | _ => "unknown"

def observe (arg : String) : String :=
  match arg.splitOn "|" with
  | [mode, flags, trace] =>
    let bits := flags.toList
    let sp := spec (bits.getD 1 '0' == '1') (bits.getD 2 '0' == '1') (bits.getD 3 '0' == '1')
    run mode sp (((trace.splitOn " ").filter (· != "")).map input)
  | _ => "unknown"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
