import SyncCore.Account.Step

open SyncCore SyncCore.Account

@[noinline, nospecialize]
private def extract {α : Type} {P : Nat → Type} (idx : α → Nat)
    (f : (n : Nat) → (v : α) → n = idx v → P n → String)
    (n : Nat) (v : α) (g : P n) : String :=
  if h : n = idx v then f n v h g else "?"

@[noinline, nospecialize]
private def pair (f : α → β → γ) (x : α) (y : β) := f x y

private def values (xs : Array Nat) := String.intercalate "," (xs.toList.map toString)

private def snapshot (v : AccountState) := s!"{v.pts}.{v.qts}.{v.date}.{v.seq}"

private def requestText (r : Request) : String :=
  extract Request.ctorIdx (@Request.ctorElim (fun _ => String)) 1 r <|
    PULift.up fun basis limit => s!"{snapshot basis}/{limit.getD 0}"

private def inputText (x : Input Nat) : String :=
  extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 4 x <|
    PULift.up fun t a =>
      let body := if a.ctorIdx == 3 then
        extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String)) 3 a <|
          PULift.up fun _ _ v src => s!"slice/{snapshot v}/{src}"
        else
          extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String)) 1 a <|
            PULift.up fun date seq src => s!"empty/{date}/{seq}/{src}"
      s!"answer/{t.n}/{body}"

private def resultText (x : Input Nat) : String :=
  extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 5 x <|
    PULift.up fun t r =>
      extract CommitResult.ctorIdx (@CommitResult.ctorElim Nat (fun _ => String)) 0 r <|
        PULift.up fun e force => s!"applied/{t.n}/{e.getD 0}/{force}"

private def effectText (e : Effect Nat) : String :=
  let takeEffect := extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String))
  match e.ctorIdx with
  | 0 => takeEffect 0 e <| PULift.up fun t => s!"read/{t.n}"
  | 1 => takeEffect 1 e <| PULift.up fun t r => s!"send/{t.n}/{requestText r}"
  | 2 => takeEffect 2 e <| PULift.up fun t plan =>
    let origin := extract PlanOrigin.ctorIdx (@PlanOrigin.ctorElim (fun _ => String)) 1 plan.origin (PULift.up "difference")
    s!"{origin}/{t.n}/{values plan.sources}/{(plan.state.map snapshot).getD "-"}"
  | 8 => takeEffect 8 e <| PULift.up fun t xs => s!"dispatch/{t.n}/{values xs}"
  | 9 => takeEffect 9 e <| PULift.up fun t xs => s!"end/{t.n}/{values xs}"
  | 11 => takeEffect 11 e <| PULift.up fun t => s!"probe/{t.n}"
  | 12 => takeEffect 12 e <| PULift.up fun subs xs => s!"passed/{values subs}/{values xs}"
  | 13 => takeEffect 13 e <| PULift.up fun status => if status == .idle then "idle" else "catching"
  | _ => "?"

private def headText (s : State Nat) : String := Id.run do
  let some ⟨op, some r⟩ := s.queue.head? | return "-"
  let takeOp := extract Op.ctorIdx (@Op.ctorElim Nat (fun _ => String))
  let activity := match op.ctorIdx with
    | 0 => takeOp 0 op <| PULift.up fun xs => s!"fetch/{values xs}"
    | 4 => takeOp 4 op <| PULift.up fun xs => s!"deliver/{values xs}"
    | 6 => takeOp 6 op <| PULift.up fun subs xs => s!"barrier/{values subs.toArray}/{values xs}"
    | _ => "?"
  let takeRun := extract Running.ctorIdx (@Running.ctorElim Nat (fun _ => String))
  let task := match r.ctorIdx with
    | 4 => takeRun 4 r <| PULift.up fun t after =>
      extract AfterCommit.ctorIdx (@AfterCommit.ctorElim Nat (fun _ => String)) 1 after <|
        PULift.up fun slice xs v => s!"write/{t.n}/{slice}/{values xs}/{snapshot v}"
    | 8 => takeRun 8 r <| PULift.up fun t xs => s!"chain/{t.n}/{values xs}"
    | 9 => takeRun 9 r <| PULift.up fun t => s!"dispatch/{t.n}"
    | 11 => takeRun 11 r <| PULift.up fun t => s!"probe/{t.n}"
    | _ => "?"
  return s!"{activity}:{task}:{pair State.awaits s r.token}"

private def trace (mode : String) : String := Id.run do
  let basis : AccountState := ⟨20, 2, 100, 5⟩
  let updated : AccountState := ⟨30, 4, 109, 7⟩
  let slice : Input Nat := .answered ⟨1⟩ (.differenceSlice #[] #[] updated 80)
  let written : Input Nat := .committed ⟨2⟩ (.applied (some 71) true)
  let last : Input Nat := .answered ⟨4⟩ (.differenceEmpty 119 9 81)
  let finish : Input Nat := .committed ⟨5⟩ (.applied (some 72) false)
  let mut state : State Nat := initial {}
  let mut log := #[]
  for input in [Input.launched, .barrierAdded 91, .pollInputs ⟨0⟩ ⟨some basis, some 44⟩,
                slice, written, .pollInputs ⟨3⟩ ⟨some updated, none⟩, last, finish] do
    if input.ctorIdx == 4 then log := log.push (inputText input)
    if input.ctorIdx == 5 then log := log.push (resultText input)
    let next := pair State.step state input
    log := log ++ next.effects.map effectText
    state := next.state
    if input.ctorIdx == 4 then log := log.push (headText state)
  log := log.push (headText state)
  let endReset : Input Nat := .channelResetsEnded (some 73)
  let endChain : Input Nat := .chainEnded ⟨6⟩ (mode != "free")
  let tailInputs : List (Input Nat) := match mode with
    | "early" => [endReset, endChain]
    | "late" => [endChain, endReset]
    | _ => [endChain]
  let responses : List (Input Nat) := if mode == "late" then [.dispatched ⟨8⟩ (some 502), .probed ⟨9⟩] else [.probed ⟨8⟩]
  for input in tailInputs ++ [.barrierAdded 92, .dispatched ⟨6⟩ (some 500), .dispatched ⟨7⟩ (some 501)] ++ responses do
    let next := pair State.step state input
    state := next.state
    log := log ++ next.effects.map effectText
    if state.channelResets.ctorIdx == 2 then
      log := log.push (extract ChannelResets.ctorIdx (@ChannelResets.ctorElim Nat (fun _ => String)) 2 state.channelResets <|
        PULift.up fun e => s!"early/{e.getD 0}")
    if !next.effects.isEmpty then log := log.push (headText state)
  return String.intercalate "|" log.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (trace arg)
