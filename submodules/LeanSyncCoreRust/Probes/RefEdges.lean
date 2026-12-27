import SyncCore.Refs.Step

open SyncCore SyncCore.Refs

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : Bool := decide (a = b)

@[noinline, nospecialize]
private def check (f : α → β → Bool) (a : α) (b : β) : String := toString (f a b)

private def a : Key := ⟨7, .reply⟩
private def b : Key := ⟨7, .story⟩
private def c : Key := ⟨7, .topic⟩
private def d : Key := ⟨8, .reply⟩
private def e : Key := ⟨9, .emoji⟩
private def f : Key := ⟨10, .message⟩

private def saturated (generation : Nat) : State :=
  let sequence : List (Input Nat) :=
    [.wanted a 1 true, .wanted b 2 false, .wanted c 3 true, .wanted d 4 false, .wanted e 5 false,
     .answered ⟨0⟩ (.failed .transient), .answered ⟨1⟩ (.failed .transient),
     .answered ⟨2⟩ (.resolved 34), .wanted a generation false, .wanted f 6 false, .timerFired ⟨3⟩]
  sequence.foldl (fun s x => (s.step x).state) initial

private def classify (s : State) (w : Want) : String :=
  String.intercalate "," [check State.busy s w.key, check State.backingOff s w.key,
    check State.ready s w, check State.covers s w, toString (s.failuresOf w.key)]

private def identity [DecidableEq α] (base : α) (others : List α) : String :=
  String.intercalate "/" ((base :: others).map fun x =>
    s!"{equal base x},{equal x base},{equal x x}")

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let s := saturated n
  let result : Stepped Nat := s.step (.dropped d)
  let w : Want := ⟨a, n, true⟩
  match name with
  | "snapshot" => return render result
  | "availability" =>
    return String.intercalate "/" ([w, ⟨b, 2, true⟩, ⟨c, 3, false⟩, ⟨d, 5, false⟩,
      ⟨e, 5, true⟩, ⟨f, 6, false⟩].map (classify s))
  | "coverage" =>
    let targets : List Want := [⟨a, n, false⟩, w, ⟨a, n+1, true⟩, ⟨b, n, true⟩, ⟨d, n, true⟩]
    return String.intercalate "/" (targets.map fun x => s!"{check Want.within w x},{check Want.within x w}")
  | "want" => return identity w [{w with key := b}, {w with gen := n+1}, {w with visible := false}]
  | "op" =>
    let some op := result.state.running.getLast? | none
    return identity op [{op with token := ⟨9⟩}, {op with want := {w with visible := false}},
      {op with failures := 0}, {op with stage := .committing}]
  | "waiting" =>
    let wait :: _ := s.waiting | none
    return identity wait [{wait with key := a}, {wait with timer := none}, {wait with timer := some ⟨6⟩},
      {wait with failures := 2}]
  | "state" => return identity s [{s with running := s.running.reverse}, {s with wanted := s.wanted.reverse},
      {s with waiting := s.waiting.reverse}, {s with nextToken := s.nextToken + 1}]
  | "result" => return identity result [{result with state := s}, {result with effects := result.effects.reverse},
      {result with effects := #[.cancel ⟨4⟩, .send ⟨8⟩ a ⟨n+1⟩]}]
  | "stale" =>
    let noChange : Stepped Nat := Stepped.none s
    let inputs : List (Input Nat) := [.committed ⟨4⟩ .tooOld, .answered ⟨7⟩ (.failed .transient),
      .timerFired ⟨3⟩, .wanted a n false, .dropped c, .timerFired ⟨5⟩, .committed ⟨7⟩ .tooOld]
    return String.intercalate "," (inputs.map fun x => toString (equal noChange (s.step x)))
  | "fuel" =>
    let queue : State := {initial with wanted := [⟨d, 4, false⟩, ⟨b, 2, true⟩, ⟨c, 3, true⟩, ⟨a, 1, false⟩]}
    let step : Stepped Nat := queue.startAll n
    return render step.effects
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
