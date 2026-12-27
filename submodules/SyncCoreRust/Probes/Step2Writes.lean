import SyncCore.Writes.Host

open SyncCore
open SyncCore.Index (Space IdRange)
open SyncCore.Writes

namespace Step2WritesProbe

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def num (s : String) : Option Nat := s.toNat?

private def opt (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def ids (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn ",").mapM String.toNat?

private def pair (s : String) : Option (Nat × Nat) := do
  let [a, b] := s.splitOn ":" | none
  return (← num a, ← num b)

private def pairs (s : String) : Option (List (Nat × Nat)) :=
  if s == "-" then some [] else (s.splitOn ",").mapM pair

private def range (s : String) : Option IdRange := (pair s).map fun p => ⟨p.1, p.2⟩

private def ranges (s : String) : Option (List IdRange) :=
  if s == "-" then some [] else (s.splitOn ",").mapM range

private def space (s : String) : Option Space := do
  let [a, b, c] := s.splitOn "." | none
  return ⟨← num a, ← num b, ← num c⟩

private def l1 : List String → Option L1Call
  | ["upper", a] => do return .storeUpper (← ids a)
  | ["hole", s, a, b] => do return .addHole (← space s) (← num a) (← num b)
  | ["all", a, b] => do return .addHoleEverywhere (← num a) (← num b)
  | ["anchor", a] => do return .setAnchor (← num a)
  | ["store", s, a, r] => do return .storeFill (← space s) (← ids a) (← pair r)
  | ["delete", a] => do return .deleteIds (← ids a)
  | ["unverified", a] => do return .markUnverified (← ids a)
  | ["close", s, a, b] => do return .closeRange (← space s) (← num a) (← num b)
  | ["mark", t, r, top] => do return .raiseMark (← num t) (← pairs r) (← num top)
  | ["random", a] => do return .storeRandom (← ids a)
  | ["received", a] => do return .deleteAsReceived (← ids a)
  | ["drop"] => some .dropAnchor
  | ["invalidate"] => some .markUnverifiedAll
  | _ => none

private def call : List String → Option Call
  | ["upper", a] => do return .storeUpper (← ids a)
  | ["hole", s, a, b] => do return .addHole (← space s) (← num a) (← num b)
  | ["all", a, b] => do return .addHoleEverywhere (← num a) (← num b)
  | ["anchor", a] => do return .setAnchor (← num a)
  | ["store", s, a, r] => do return .storeFill (← space s) (← ids a) (← range r)
  | ["delete", a] => do return .deleteIds (← ids a)
  | ["unverified", a] => do return .markUnverified (← ids a)
  | ["close", s, a, b] => do return .closeRange (← space s) (← num a) (← num b)
  | ["mark", t, r, top] => do return .raiseMark (← num t) (← ranges r) (← num top)
  | ["random", a] => do return .storeRandom (← ids a)
  | ["received", a] => do return .deleteAsReceived (← ids a)
  | ["drop"] => some .dropAnchor
  | ["invalidate"] => some .markUnverifiedAll
  | _ => none

private def writeStep : List String → Option WriteStep
  | "call" :: rest => do return .call (← l1 rest)
  | ["fill", s, a, r, n, c] => do return .closeFill (← space s) (← ids a) (← pair r) (← num n) (← flag c)
  | ["raise", n] => do return .raiseOverMainHoles (← num n)
  | _ => none

private def hostStep : List String → Option Step
  | "call" :: rest => do return .call (← call rest)
  | ["fill", s, a, r, n, c] => do return .closeFill (← space s) (← ids a) (← range r) (← num n) (← flag c)
  | ["raise", n] => do return .raiseOverMainHoles (← num n)
  | _ => none

private def fillOutcome (s : String) : Option FillOutcome :=
  match s.splitOn ";" with
  | ["guarded"] => some .guarded
  | ["raced"] => some .raced
  | "stale" :: rest => do return .stale (← rest.mapM fun x => writeStep (x.splitOn " "))
  | "applied" :: rest => do return .applied (← rest.mapM fun x => writeStep (x.splitOn " "))
  | _ => none

private def outcome (s : String) : Option Outcome :=
  match s.splitOn ";" with
  | ["guarded"] => some .guarded
  | ["raced"] => some .raced
  | "stale" :: rest => do return .stale (← rest.mapM fun x => hostStep (x.splitOn " "))
  | "applied" :: rest => do return .applied (← rest.mapM fun x => hostStep (x.splitOn " "))
  | _ => none

private def resetArgs : List String → Option ResetArgs
  | ["unlisted", c] => do return .unlisted (← flag c)
  | ["chat", t, a, p] => do return .chat (← num t) (← ids a) (← flag p)
  | ["past", t, a] => do return .channelPast (← num t) (← ids a)
  | ["at", t, a] => do return .channelAt (← num t) (← ids a)
  | ["moved", t, a, f, s] => do return .channelMoved (← num t) (← ids a) (← flag f) (← flag s)
  | ["noTop"] => some .channelNoTop
  | _ => none

private def fillView : List String → Option FillCommitView
  | [gap, inv, shape, filled, rec, cands, batch, conf, answer, next, sp, page, gone, newest, reopened] => do
    return ⟨← flag gap, ← flag inv, ← flag shape, ← pair filled, ← flag rec,
      ← (if cands == "~" then some none else (ids cands).map some), ← ids batch, ← flag conf, ← ids answer,
      ← num next, ← space sp, ← ids page, ← ids gone, ← num newest, ← ids reopened⟩
  | _ => none

private def fillRead : List String → Option FillRead
  | [gap, inv, shape, filled, rec, candsRead, cands, batch, conf, answer, next, sp, page, gone, newest, reopened] => do
    return ⟨← flag gap, ← flag inv, ← flag shape, ← range filled, ← flag rec, ← flag candsRead,
      ← ids cands, ← ids batch, ← flag conf, ← ids answer, ← num next, ← space sp, ← ids page, ← ids gone,
      ← num newest, ← ids reopened⟩
  | _ => none

private def closeView : List String → Option CloseView
  | [p, h] => do return ⟨← num p, ← pairs h⟩
  | _ => none

private def closeRead : List String → Option CloseRead
  | [p, h] => do return ⟨← num p, ← ranges h⟩
  | _ => none

private def raiseView : List String → Option RaiseView
  | [a, h] => do return ⟨← opt a, ← pairs h⟩
  | _ => none

private def raiseRead : List String → Option RaiseRead
  | [a, h] => do return ⟨← opt a, ← ranges h⟩
  | _ => none

private def resetView : List String → Option ResetView
  | [a, n, ab] => do return ⟨← opt a, ← opt n, ← ids ab⟩
  | _ => none

private def topView : List String → Option TopView
  | [a, l] => do return ⟨← opt a, ← opt l⟩
  | _ => none

private def topArgs : List String → Option TopArgs
  | [t, c, n] => do return ⟨← num t, ← flag c, ← flag n⟩
  | _ => none

private def prevView : List String → Option PrevView
  | [s, a] => do return ⟨← num s, ← opt a⟩
  | _ => none

private def listed (f : List String → Option α) (s : String) : Option (List α) :=
  if s == "-" then some [] else (s.splitOn ";").mapM fun x => f (x.splitOn " ")

private def resetWrite (s : String) : Option ResetWrite := do
  let [a, b, c, d, e] := s.splitOn "/" | none
  return ⟨← listed l1 a, ← listed l1 b, ← listed l1 c, ← listed l1 d, ← listed l1 e⟩

private def resetCalls (s : String) : Option ResetCalls := do
  let [a, b, c, d, e] := s.splitOn "/" | none
  let f := fun x => (listed call x).map List.toArray
  return ⟨← f a, ← f b, ← f c, ← f d, ← f e⟩

@[noinline, nospecialize] private def use1 {α β : Type} (f : α → β) (a : α) : β := f a

@[noinline, nospecialize] private def use2 {α β γ : Type} (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize] private def useEq {α : Type} (f : (a b : α) → Decidable (a = b)) (a b : α) : Bool :=
  @decide _ (f a b)

@[noinline, nospecialize] private def useElim {α K : Type} {idx : α → Nat} {n : Nat}
    (f : (t : α) → idx t = n → K → String) (t : α) (h : idx t = n) (k : K) : String := f t h k

private def bit (b : Bool) : String := if b then "1" else "0"

private def fmt (f : Std.Format) : String := f.pretty 1000000

private def both {α : Type} (parse : String → Option α) (same other : α → α → Bool) (show_ : α → Nat → Std.Format)
    (extra : Bool → α → String) (zero : α) : List String → Option String
  | ["eq", a, b] => do
    let x ← parse a
    let y ← parse b
    return bit (same x y) ++ bit (same y x) ++ bit (same x x) ++ bit (other x y) ++ bit (other y x)
  | ["repr", a, p] => do
    let x ← parse a
    return fmt (use2 show_ x (← num p))
  | ["tag", variant, a] => do
    let x ← parse a
    return extra (variant == "l") x
  | ["zero"] => some (fmt (use2 show_ zero 0))
  | _ => none

private def words (f : List String → Option α) (s : String) : Option α := f (s.splitOn " ")

private def l1CallTag (lam : Bool) (x : L1Call) : String :=
  let index := toString (use1 @L1Call.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"storeUpper {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.storeUpper.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.storeUpper.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 => s!"addHole {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.addHole.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.addHole.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 => s!"addHoleEverywhere {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.addHoleEverywhere.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.addHoleEverywhere.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 => s!"setAnchor {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.setAnchor.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.setAnchor.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 4 then
    let k := (fun a0 a1 a2 => s!"storeFill {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.storeFill.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.storeFill.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 5 then
    let k := (fun a0 => s!"deleteIds {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.deleteIds.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.deleteIds.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 6 then
    let k := (fun a0 => s!"markUnverified {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.markUnverified.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.markUnverified.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 7 then
    let k := (fun a0 a1 a2 => s!"closeRange {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.closeRange.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.closeRange.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 8 then
    let k := (fun a0 a1 a2 => s!"raiseMark {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.raiseMark.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.raiseMark.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 9 then
    let k := (fun a0 => s!"storeRandom {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.storeRandom.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.storeRandom.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 10 then
    let k := (fun a0 => s!"deleteAsReceived {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.deleteAsReceived.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.deleteAsReceived.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 11 then
    let k := "dropAnchor"
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.dropAnchor.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.dropAnchor.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 12 then
    let k := "markUnverifiedAll"
    index ++ " " ++ (if lam then useElim (fun t p k => @L1Call.markUnverifiedAll.elim (fun _ => String) t p k) x h k
      else useElim (@L1Call.markUnverifiedAll.elim (fun _ => String)) x h k)
  else index

private def writeStepTag (lam : Bool) (x : WriteStep) : String :=
  let index := toString (use1 @WriteStep.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"call {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @WriteStep.call.elim (fun _ => String) t p k) x h k
      else useElim (@WriteStep.call.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 a3 a4 => s!"closeFill {reprStr a0} {reprStr a1} {reprStr a2} {reprStr a3} {reprStr a4}")
    index ++ " " ++ (if lam then useElim (fun t p k => @WriteStep.closeFill.elim (fun _ => String) t p k) x h k
      else useElim (@WriteStep.closeFill.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 => s!"raiseOverMainHoles {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @WriteStep.raiseOverMainHoles.elim (fun _ => String) t p k) x h k
      else useElim (@WriteStep.raiseOverMainHoles.elim (fun _ => String)) x h k)
  else index

private def fillOutcomeTag (lam : Bool) (x : FillOutcome) : String :=
  let index := toString (use1 @FillOutcome.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := "guarded"
    index ++ " " ++ (if lam then useElim (fun t p k => @FillOutcome.guarded.elim (fun _ => String) t p k) x h k
      else useElim (@FillOutcome.guarded.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := "raced"
    index ++ " " ++ (if lam then useElim (fun t p k => @FillOutcome.raced.elim (fun _ => String) t p k) x h k
      else useElim (@FillOutcome.raced.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 => s!"stale {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @FillOutcome.stale.elim (fun _ => String) t p k) x h k
      else useElim (@FillOutcome.stale.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 => s!"applied {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @FillOutcome.applied.elim (fun _ => String) t p k) x h k
      else useElim (@FillOutcome.applied.elim (fun _ => String)) x h k)
  else index

private def resetArgsTag (lam : Bool) (x : ResetArgs) : String :=
  let index := toString (use1 @ResetArgs.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"unlisted {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @ResetArgs.unlisted.elim (fun _ => String) t p k) x h k
      else useElim (@ResetArgs.unlisted.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 => s!"chat {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @ResetArgs.chat.elim (fun _ => String) t p k) x h k
      else useElim (@ResetArgs.chat.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 => s!"channelPast {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @ResetArgs.channelPast.elim (fun _ => String) t p k) x h k
      else useElim (@ResetArgs.channelPast.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 a1 => s!"channelAt {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @ResetArgs.channelAt.elim (fun _ => String) t p k) x h k
      else useElim (@ResetArgs.channelAt.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 4 then
    let k := (fun a0 a1 a2 a3 => s!"channelMoved {reprStr a0} {reprStr a1} {reprStr a2} {reprStr a3}")
    index ++ " " ++ (if lam then useElim (fun t p k => @ResetArgs.channelMoved.elim (fun _ => String) t p k) x h k
      else useElim (@ResetArgs.channelMoved.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 5 then
    let k := "channelNoTop"
    index ++ " " ++ (if lam then useElim (fun t p k => @ResetArgs.channelNoTop.elim (fun _ => String) t p k) x h k
      else useElim (@ResetArgs.channelNoTop.elim (fun _ => String)) x h k)
  else index

private def callTag (lam : Bool) (x : Call) : String :=
  let index := toString (use1 @Call.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"storeUpper {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.storeUpper.elim (fun _ => String) t p k) x h k
      else useElim (@Call.storeUpper.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 => s!"addHole {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.addHole.elim (fun _ => String) t p k) x h k
      else useElim (@Call.addHole.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 => s!"addHoleEverywhere {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.addHoleEverywhere.elim (fun _ => String) t p k) x h k
      else useElim (@Call.addHoleEverywhere.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 => s!"setAnchor {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.setAnchor.elim (fun _ => String) t p k) x h k
      else useElim (@Call.setAnchor.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 4 then
    let k := (fun a0 a1 a2 => s!"storeFill {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.storeFill.elim (fun _ => String) t p k) x h k
      else useElim (@Call.storeFill.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 5 then
    let k := (fun a0 => s!"deleteIds {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.deleteIds.elim (fun _ => String) t p k) x h k
      else useElim (@Call.deleteIds.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 6 then
    let k := (fun a0 => s!"markUnverified {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.markUnverified.elim (fun _ => String) t p k) x h k
      else useElim (@Call.markUnverified.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 7 then
    let k := (fun a0 a1 a2 => s!"closeRange {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.closeRange.elim (fun _ => String) t p k) x h k
      else useElim (@Call.closeRange.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 8 then
    let k := (fun a0 a1 a2 => s!"raiseMark {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.raiseMark.elim (fun _ => String) t p k) x h k
      else useElim (@Call.raiseMark.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 9 then
    let k := (fun a0 => s!"storeRandom {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.storeRandom.elim (fun _ => String) t p k) x h k
      else useElim (@Call.storeRandom.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 10 then
    let k := (fun a0 => s!"deleteAsReceived {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.deleteAsReceived.elim (fun _ => String) t p k) x h k
      else useElim (@Call.deleteAsReceived.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 11 then
    let k := "dropAnchor"
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.dropAnchor.elim (fun _ => String) t p k) x h k
      else useElim (@Call.dropAnchor.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 12 then
    let k := "markUnverifiedAll"
    index ++ " " ++ (if lam then useElim (fun t p k => @Call.markUnverifiedAll.elim (fun _ => String) t p k) x h k
      else useElim (@Call.markUnverifiedAll.elim (fun _ => String)) x h k)
  else index

private def stepTag (lam : Bool) (x : Step) : String :=
  let index := toString (use1 @Step.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"call {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Step.call.elim (fun _ => String) t p k) x h k
      else useElim (@Step.call.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 a3 a4 => s!"closeFill {reprStr a0} {reprStr a1} {reprStr a2} {reprStr a3} {reprStr a4}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Step.closeFill.elim (fun _ => String) t p k) x h k
      else useElim (@Step.closeFill.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 => s!"raiseOverMainHoles {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Step.raiseOverMainHoles.elim (fun _ => String) t p k) x h k
      else useElim (@Step.raiseOverMainHoles.elim (fun _ => String)) x h k)
  else index

private def outcomeTag (lam : Bool) (x : Outcome) : String :=
  let index := toString (use1 @Outcome.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := "guarded"
    index ++ " " ++ (if lam then useElim (fun t p k => @Outcome.guarded.elim (fun _ => String) t p k) x h k
      else useElim (@Outcome.guarded.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := "raced"
    index ++ " " ++ (if lam then useElim (fun t p k => @Outcome.raced.elim (fun _ => String) t p k) x h k
      else useElim (@Outcome.raced.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 => s!"stale {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Outcome.stale.elim (fun _ => String) t p k) x h k
      else useElim (@Outcome.stale.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 => s!"applied {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Outcome.applied.elim (fun _ => String) t p k) x h k
      else useElim (@Outcome.applied.elim (fun _ => String)) x h k)
  else index

private def observe : List String → Option String
  | kind :: op :: rest =>
    match kind with
    | "L1Call" => both (words l1) (useEq instDecidableEqL1Call) (useEq instDecidableEqL1Call.decEq) (use2 @instReprL1Call.repr) l1CallTag (use1 (fun _ : Unit => (default : L1Call)) ()) (op :: rest)
    | "Call" => both (words call) (useEq instDecidableEqCall) (useEq instDecidableEqCall.decEq) (use2 @instReprCall.repr) callTag (use1 (fun _ : Unit => (default : Call)) ()) (op :: rest)
    | "WriteStep" => both (words writeStep) (useEq instDecidableEqWriteStep) (useEq instDecidableEqWriteStep.decEq) (use2 @instReprWriteStep.repr) writeStepTag (use1 (fun _ : Unit => (default : WriteStep)) ()) (op :: rest)
    | "Step" => both (words hostStep) (useEq instDecidableEqStep) (useEq instDecidableEqStep.decEq) (use2 @instReprStep.repr) stepTag (use1 (fun _ : Unit => (default : Step)) ()) (op :: rest)
    | "FillOutcome" => both (fillOutcome) (useEq instDecidableEqFillOutcome) (useEq instDecidableEqFillOutcome.decEq) (use2 @instReprFillOutcome.repr) fillOutcomeTag (use1 (fun _ : Unit => (default : FillOutcome)) ()) (op :: rest)
    | "Outcome" => both (outcome) (useEq instDecidableEqOutcome) (useEq instDecidableEqOutcome.decEq) (use2 @instReprOutcome.repr) outcomeTag (use1 (fun _ : Unit => (default : Outcome)) ()) (op :: rest)
    | "ResetArgs" => both (words resetArgs) (useEq instDecidableEqResetArgs) (useEq instDecidableEqResetArgs.decEq) (use2 @instReprResetArgs.repr) resetArgsTag (use1 (fun _ : Unit => (default : ResetArgs)) ()) (op :: rest)
    | "FillCommitView" => both (words fillView) (useEq instDecidableEqFillCommitView) (useEq instDecidableEqFillCommitView.decEq) (use2 @instReprFillCommitView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : FillCommitView)) ()) (op :: rest)
    | "FillRead" => both (words fillRead) (useEq instDecidableEqFillRead) (useEq instDecidableEqFillRead.decEq) (use2 @instReprFillRead.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : FillRead)) ()) (op :: rest)
    | "CloseView" => both (words closeView) (useEq instDecidableEqCloseView) (useEq instDecidableEqCloseView.decEq) (use2 @instReprCloseView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : CloseView)) ()) (op :: rest)
    | "CloseRead" => both (words closeRead) (useEq instDecidableEqCloseRead) (useEq instDecidableEqCloseRead.decEq) (use2 @instReprCloseRead.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : CloseRead)) ()) (op :: rest)
    | "RaiseView" => both (words raiseView) (useEq instDecidableEqRaiseView) (useEq instDecidableEqRaiseView.decEq) (use2 @instReprRaiseView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : RaiseView)) ()) (op :: rest)
    | "RaiseRead" => both (words raiseRead) (useEq instDecidableEqRaiseRead) (useEq instDecidableEqRaiseRead.decEq) (use2 @instReprRaiseRead.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : RaiseRead)) ()) (op :: rest)
    | "ResetView" => both (words resetView) (useEq instDecidableEqResetView) (useEq instDecidableEqResetView.decEq) (use2 @instReprResetView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : ResetView)) ()) (op :: rest)
    | "ResetWrite" => both (resetWrite) (useEq instDecidableEqResetWrite) (useEq instDecidableEqResetWrite.decEq) (use2 @instReprResetWrite.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : ResetWrite)) ()) (op :: rest)
    | "ResetCalls" => both (resetCalls) (useEq instDecidableEqResetCalls) (useEq instDecidableEqResetCalls.decEq) (use2 @instReprResetCalls.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : ResetCalls)) ()) (op :: rest)
    | "TopView" => both (words topView) (useEq instDecidableEqTopView) (useEq instDecidableEqTopView.decEq) (use2 @instReprTopView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : TopView)) ()) (op :: rest)
    | "TopArgs" => both (words topArgs) (useEq instDecidableEqTopArgs) (useEq instDecidableEqTopArgs.decEq) (use2 @instReprTopArgs.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : TopArgs)) ()) (op :: rest)
    | "PrevView" => both (words prevView) (useEq instDecidableEqPrevView) (useEq instDecidableEqPrevView.decEq) (use2 @instReprPrevView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : PrevView)) ()) (op :: rest)
    | _ => none
  | _ => none

end Step2WritesProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    match Step2WritesProbe.observe (arg.splitOn "|") with
    | some out => IO.println out
    | none => throw (IO.userError s!"invalid {arg}")
