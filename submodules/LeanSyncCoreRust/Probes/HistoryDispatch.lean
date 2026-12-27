import SyncCore.History.Step

open SyncCore SyncCore.History

@[noinline, nospecialize]
private def extract {α : Type} {P : Nat → Type} (idx : α → Nat)
    (f : (n : Nat) → (v : α) → n = idx v → P n → String)
    (n : Nat) (v : α) (g : P n) : String :=
  if h : n = idx v then f n v h g else "?"

@[noinline, nospecialize]
private def via (f : α → β) (x : α) := f x

@[noinline, nospecialize]
private def pair (f : α → β → γ) (x : α) (y : β) := f x y

@[noinline, nospecialize]
private def triple (f : α → β → γ → δ) (x : α) (y : β) (z : γ) := f x y z

@[noinline, nospecialize]
private def same [DecidableEq α] (x y : α) := decide (x = y)

private def ids (xs : List Nat) := String.intercalate "," (xs.map toString)

private def optionalNat (x : Option Nat) := (x.map toString).getD "none"

private def sourceText (s : Source) : String :=
  let project := extract Source.ctorIdx (@Source.ctorElim (fun _ => String))
  let name := match s.ctorIdx with
    | 0 => project 0 s (PULift.up "opener")
    | 1 => project 1 s (PULift.up "view")
    | 2 => project 2 s (PULift.up "sparse")
    | 3 => project 3 s (PULift.up "thread")
    | 4 => project 4 s (PULift.up "preload")
    | _ => project 5 s (PULift.up "validation")
  s!"{name}{via Source.rank s}"

private def directionText (d : Direction) : String :=
  let project := extract Direction.ctorIdx (@Direction.ctorElim (fun _ => String))
  match d.ctorIdx with
  | 0 => project 0 d (PULift.up fun start stop => s!"{start}-{stop}")
  | _ => project 1 d (PULift.up fun anchor => s!"@{anchor}")

private def outcomeText (r : CommitResult) : String :=
  let project := extract CommitResult.ctorIdx (@CommitResult.ctorElim (fun _ => String))
  match r.ctorIdx with
  | 0 => project 0 r (PULift.up "applied")
  | 1 => project 1 r (PULift.up "stale")
  | 2 => project 2 r (PULift.up "guarded")
  | _ => project 3 r (PULift.up "raced")

private def pageText (a : Answer Nat) : String :=
  let project := extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String))
  match a.ctorIdx with
  | 0 => project 0 a <| PULift.up fun h xs total offset inexact =>
    s!"{h}/{ids xs}/{optionalNat total}/{optionalNat offset}/{inexact}"
  | 1 => project 1 a (PULift.up "unchanged")
  | 2 => project 2 a (PULift.up fun err => s!"failed/{via RequestError.isTransient err}")
  | _ => project 3 a (PULift.up "unavailable")

private def inputText (i : Input Nat) : String :=
  let project := extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String))
  match i.ctorIdx with
  | 0 => project 0 i (PULift.up fun src e => s!"+{sourceText src}/{directionText e.direction}")
  | 1 => project 1 i (PULift.up fun src e => s!"-{sourceText src}/{directionText e.direction}")
  | 2 => project 2 i (PULift.up fun t a => s!"answer{t.n}/{pageText a}")
  | 3 => project 3 i (PULift.up fun t xs => s!"stored{t.n}/{ids xs}")
  | 4 => project 4 i (PULift.up fun t xs => s!"gone{t.n}/{ids xs}")
  | 5 => project 5 i (PULift.up fun t err => s!"fail{t.n}/{via RequestError.isTransient err}")
  | 6 => project 6 i (PULift.up fun t r => s!"{outcomeText r}{t.n}")
  | 7 => project 7 i (PULift.up fun t => s!"tick{t.n}")
  | _ => project 8 i (PULift.up fun peer => s!"reset{peer}")

private def effectText (e : Effect Nat) : String :=
  let project := extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String))
  match e.ctorIdx with
  | 0 => project 0 e <| PULift.up fun t row b =>
    s!"send{t.n}/{directionText row.direction}/{b.offsetId}/{b.addOffset}/{b.limit}/{b.maxId}/{b.minId}"
  | 1 => project 1 e <| PULift.up fun t row span xs h =>
    s!"read{t.n}/{optionalNat h}/{span.1}-{span.2}/{ids xs}/{pair edge row.direction span}"
  | 2 => project 2 e <| PULift.up fun t _ xs h => s!"confirm{t.n}/{optionalNat h}/{ids xs}"
  | 3 => project 3 e <| PULift.up fun t p =>
    s!"write{t.n}/{optionalNat p.content}/{p.closed.1}-{p.closed.2}/{ids p.gone}"
  | 4 => project 4 e (PULift.up fun t ms => s!"timer{t.n}/{ms}")
  | _ => project 5 e (PULift.up fun t => s!"cancel{t.n}")

private def stageText (stage : Stage Nat) : String :=
  let project := extract Stage.ctorIdx (@Stage.ctorElim Nat (fun _ => String))
  match stage.ctorIdx with
  | 0 => project 0 stage (PULift.up fun n => s!"request{n}")
  | 1 => project 1 stage (PULift.up fun h span n => s!"reading{n}/{optionalNat h}/{span.1}-{span.2}")
  | 2 => project 2 stage (PULift.up fun h span n => s!"checking{n}/{optionalNat h}/{span.1}-{span.2}")
  | _ => project 3 stage (PULift.up "committing")

private def centered : Entry := ⟨⟨7, none, 0⟩, .around 50, 9, {aroundInfers := true, reconciles := true}⟩
private def ascending : Entry := ⟨centered.key, .range 40 61, 105, {}⟩

private def trace (src : Source) (actions : List (Input Nat)) : String := Id.run do
  let mut state : State Nat := initial
  let mut log := #[]
  let mut lastSent : Option Entry := none
  for input in actions do
    let result := pair State.step state input
    state := result.state
    for effect in result.effects do
      if let .send _ entry _ := effect then lastSent := some entry
    let effects := String.intercalate "+" (result.effects.toList.map effectText)
    let stage := match state.running.head? with
      | some running =>
        match pair State.fill? state running.token with
        | some f => s!"{f.token.n}:{stageText f.stage}:{triple Fill.yieldsTo f src ascending}"
        | none => "missing"
      | none => "-"
    log := log.push s!"{inputText input}>{effects}>{stage}"
  let ready := triple State.ready state src ascending
  let some lastEntry := lastSent | return "no request"
  let sameDirection := same lastEntry.direction ascending.direction
  let sameKey := same lastEntry.key ascending.key
  let sameShape := same lastEntry.shape ascending.shape
  let sameBounds := same (bounds lastEntry.direction lastEntry.count) (bounds ascending.direction ascending.count)
  return String.intercalate "|" log.toList ++ s!"|{state.nextToken}/{state.wanted.length}/{state.waiting.length}/{state.paused.length}/{ready}/{sameKey}/{sameDirection}/{sameShape}/{sameBounds}"

private def scenario (name : String) : Option String := do
  let start : List (Input Nat) := [.wanted .preload centered, .answered ⟨0⟩ (.page 81 [55,50,44] (some 14) (some 2) false),
    .candidates ⟨1⟩ [54,46,51,49]]
  match name with
  | "failure" =>
    return trace .view (start ++ [.confirmFailed ⟨2⟩ (.floodWait 17), .timerFired ⟨3⟩, .answered ⟨4⟩ .notModified,
      .candidates ⟨5⟩ [51], .confirmed ⟨6⟩ [51], .committed ⟨7⟩ .raced, .resetPeer 7, .timerFired ⟨8⟩,
      .answered ⟨9⟩ (.failed .transient), .unwanted .preload centered, .timerFired ⟨10⟩])
  | "interrupt" =>
    return trace .opener (start ++ [.wanted .opener ascending, .confirmed ⟨2⟩ [51], .answered ⟨3⟩ .unavailable,
      .unwanted .preload centered, .unwanted .opener ascending])
  | "blocked" =>
    return trace .validation (start ++ [.wanted .validation ascending, .confirmed ⟨2⟩ [46,51],
      .committed ⟨3⟩ .stale, .timerFired ⟨4⟩])
  | "guarded" | "applied" =>
    let src := if name == "guarded" then Source.sparse else Source.thread
    let outcome := if name == "guarded" then CommitResult.guarded else CommitResult.applied
    return trace src (start ++ [.confirmed ⟨2⟩ [46,51], .wanted src ascending, .committed ⟨3⟩ outcome,
      .answered ⟨5⟩ (.page 0 [58,44] none none true)])
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := scenario arg | throw (IO.userError arg)
    IO.println result
