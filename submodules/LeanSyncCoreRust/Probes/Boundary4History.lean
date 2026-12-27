import SyncCore.History.Host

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

private def numbers (text : String) : List Nat := (text.splitOn "+").filter (fun part => part != "" && part != "-") |>.map number

private def bound (n : Nat) : String :=
  if n == 2147483646 then "T" else if n == 2147483647 then "M" else toString n

private def ids (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

private def entry (n : Nat) (name : String) : History.Entry :=
  match name with
  | "A" => ⟨⟨1, none, 0⟩, .range (n + 5) 1, 100, { reconciles := true }⟩
  | "B" => ⟨⟨1, none, 0⟩, .around (n + 45), 100, {}⟩
  | "C" => ⟨⟨2, none, 0⟩, .range n 20, 100, {}⟩
  | "D" => ⟨⟨3, none, 0⟩, .around (n + 2), 100, {}⟩
  | "E" => ⟨⟨4, none, 0⟩, .range (n + 25) 1, 60, {}⟩
  | _ => ⟨⟨5, none, 0⟩, .range (n + 25) 1, 60, {}⟩

private def entryName (e : History.Entry) : String :=
  match e.key.peer, e.direction with
  | 1, .range _ _ => "A"
  | 1, .around _ => "B"
  | 2, _ => "C"
  | 3, _ => "D"
  | 4, _ => "E"
  | 5, _ => "F"
  | _, _ => "?"

private def source : String → History.Source
  | "o" => .opener
  | "v" => .view
  | "s" => .sparse
  | "t" => .thread
  | "p" => .preload
  | _ => .validation

private def sourceName : History.Source → String
  | .opener => "o"
  | .view => "v"
  | .sparse => "s"
  | .thread => "t"
  | .preload => "p"
  | .validation => "x"

private def error (parts : List String) : RequestError :=
  match parts with
  | "t" :: _ => .transient
  | "w" :: seconds :: _ => .floodWait (number seconds)
  | "d" :: code :: _ => .definite (number code) "X"
  | _ => .transient

private def result : String → History.CommitResult
  | "s" => .stale
  | "g" => .guarded
  | "r" => .raced
  | _ => .applied

private def input (n : Nat) (op : String) : History.Input Nat :=
  match op.splitOn "." with
  | ["w", src, name] => .wanted (source src) (entry n name)
  | ["u", src, name] => .unwanted (source src) (entry n name)
  | ["pg", t, content, list, total, off, inexact] =>
    .answered ⟨number t⟩ (.page (number content) (numbers list) (total.toNat?) (off.toNat?) (inexact == "1"))
  | ["nm", t] => .answered ⟨number t⟩ .notModified
  | "af" :: t :: parts => .answered ⟨number t⟩ (.failed (error parts))
  | ["un", t] => .answered ⟨number t⟩ .unavailable
  | ["cd", t, list] => .candidates ⟨number t⟩ (numbers list)
  | ["cf", t, list] => .confirmed ⟨number t⟩ (numbers list)
  | "cx" :: t :: parts => .confirmFailed ⟨number t⟩ (error parts)
  | ["k", t, how] => .committed ⟨number t⟩ (result how)
  | ["t", t] => .timerFired ⟨number t⟩
  | ["rp", peer] => .resetPeer (number peer)
  | _ => .timerFired ⟨999⟩

private def content : Option Nat → String
  | some c => toString c
  | none => "-"

private def range (r : History.IdRange) : String := s!"{r.lo}-{r.hi}"

private def bounds (b : History.Bounds) : String :=
  s!"{b.offsetId}/{b.addOffset}/{b.limit}/{bound b.maxId}/{b.minId}/{b.lo}-{bound b.hi}"

private def effect : History.HostEffect Nat → String
  | .send t e b => s!"send({t.n},{entryName e},{bounds b})"
  | .readCandidates t e closed list c => s!"read({t.n},{entryName e},{range closed},{ids list},{content c})"
  | .confirm t e batch c => s!"confirm({t.n},{entryName e},{ids batch},{content c})"
  | .commit t plan =>
    s!"commit({t.n},{entryName plan.entry},{range plan.closed},{ids plan.gone},{content plan.content})"
  | .startTimer t millis => s!"timer({t.n},{millis})"
  | .cancel t => s!"cancel({t.n})"

private def stage : History.Stage Nat → String
  | .request f => s!"q{f}"
  | .reading c closed f => s!"g({content c},{closed.1}-{closed.2},{f})"
  | .confirming c closed f => s!"k({content c},{closed.1}-{closed.2},{f})"
  | .committing => "c"

private def view (s : History.State Nat) : String :=
  let wanted := ",".intercalate (s.wanted.map fun w => s!"{sourceName w.1}:{entryName w.2}")
  let running := ",".intercalate (s.running.map fun f =>
    s!"{f.token.n}:{sourceName f.source}:{entryName f.entry}:{stage f.stage}")
  let waiting := ",".intercalate (s.waiting.map fun w =>
    let timer := match w.timer with | some t => toString t.n | none => "-"
    s!"{entryName w.entry}:{timer}f{w.failures}")
  let paused := ",".intercalate (s.paused.map fun p => s!"{entryName p.1}:{p.2.n}")
  s!"w[{wanted}] r[{running}] b[{waiting}] p[{paused}] n{s.nextToken}"

private def step (s : History.State Nat) (i : History.Input Nat) : History.State Nat × Array (History.HostEffect Nat) :=
  let r := s.step i
  (r.state, r.effects.map History.Effect.toHost)

private def wantedPair (w : History.Source × History.Entry) : String :=
  sourceName w.1 ++ ":" ++ now History.instReprEntry.repr w.2

private def pausedPair (p : History.Entry × Token) : String :=
  now History.instReprEntry.repr p.1 ++ ":" ++ toString p.2.n

private def pairs {α : Type} (show_ : α → String) (xs : List α) : String := String.intercalate " " (xs.map show_)

private def start (n : Nat) : String → History.State Nat
  | "stale" =>
    let fill : History.Fill Nat := ⟨⟨0⟩, .view, entry n "A", .committing⟩
    ⟨[(.view, entry n "A")], [fill], [⟨entry n "A", none, 2⟩], [(entry n "A", ⟨n⟩), (entry n "C", ⟨6⟩)], 7⟩
  | _ => History.initial

private def run (mode : String) (first : History.State Nat) (inputs : List (History.Input Nat)) : String :=
  let full := (inferInstance : Repr (History.State Nat)).reprPrec
  let shown := (inferInstance : Repr (History.Input Nat)).reprPrec
  let fill := (inferInstance : Repr (History.Fill Nat)).reprPrec
  match mode with
  | "kept" => kept step effect full shown view first inputs
  | "once" => once step effect full view first inputs
  | "wanted" => watched step effect (fun s => s.wanted) (pairs wantedPair) view first inputs
  | "running" => watched step effect (fun s => s.running) (seen fill) view first inputs
  | "waiting" => watched step effect (fun s => s.waiting) (seen History.instReprWaiting.repr) view first inputs
  | "paused" => watched step effect (fun s => s.paused) (pairs pausedPair) view first inputs
  | "wants" => watched step effect (fun s => loose s.wanted) (pairs wantedPair) view first inputs
  | "ops" => watched step effect (fun s => loose s.running) (seen fill) view first inputs
  | "waits" => watched step effect (fun s => loose s.waiting) (seen History.instReprWaiting.repr) view first inputs
  | "pauses" => watched step effect (fun s => loose s.paused) (pairs pausedPair) view first inputs
  | _ => "unknown"

def observe (arg : String) : String :=
  match arg.splitOn "|" with
  | [mode, origin, trace] =>
    match origin.splitOn ":" with
    | [name, raw] =>
      let n := number raw
      run mode (start n name) (((trace.splitOn " ").filter (· != "")).map (input n))
    | _ => "unknown"
  | _ => "unknown"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
