import SyncCore.ChatList.Boundary
import SyncCore.Counters.Boundary
import SyncCore.History.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.ChatList.instDecidableEqAnswer.decEq
  SyncCore.ChatList.instReprAnswer.repr
  SyncCore.ChatList.instInhabitedAnswer.default
  SyncCore.ChatList.instDecidableEqPlan.decEq
  SyncCore.ChatList.instDecidableEqInput.decEq
  SyncCore.ChatList.instReprInput.repr
  SyncCore.ChatList.instDecidableEqEffect.decEq
  SyncCore.ChatList.instReprEffect.repr
  SyncCore.Counters.instDecidableEqAnswer.decEq
  SyncCore.Counters.instReprAnswer.repr
  SyncCore.Counters.instDecidableEqPlan.decEq
  SyncCore.Counters.instReprPlan.repr
  SyncCore.Counters.instDecidableEqInput.decEq
  SyncCore.Counters.instReprInput.repr
  SyncCore.Counters.instDecidableEqEffect.decEq
  SyncCore.Counters.instReprEffect.repr
  SyncCore.History.instReprShape.repr
  SyncCore.History.instDecidableEqAnswer.decEq
  SyncCore.History.instReprAnswer.repr
  SyncCore.History.instInhabitedAnswer.default
  SyncCore.History.instDecidableEqPlan.decEq
  SyncCore.History.instDecidableEqInput.decEq
  SyncCore.History.instReprInput.repr
  SyncCore.History.instDecidableEqEffect.decEq
  SyncCore.History.instReprEffect.repr

@[noinline, nospecialize]
private def useDec3 {α : Type} (f : DecidableEq Nat → (a b : α) → Decidable (a = b))
    (i : DecidableEq Nat) (a b : α) : Bool :=
  @decide _ (f i a b)

@[noinline, nospecialize]
private def useRepr3 {α : Type} (f : Repr Nat → α → Nat → Std.Format)
    (i : Repr Nat) (a : α) (p : Nat) : String :=
  String.intercalate " " (((f i a p).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def useRepr1 {α : Type} (f : α → Std.Format) (a : α) : String :=
  String.intercalate " " (((f a).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def usePoly {F : Type → Type} (d : {H : Type} → F H) : F Nat :=
  @d Nat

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
private def holding {α β : Type} (pick : α → β) (show_ : β → String) (act : α → String) (x : α) : String :=
  let field := pick x
  let before := now show_ field
  let result := act x
  result ++ " # " ++ (if later show_ field == before then "unchanged" else "changed")

private def cleanFmt (f : Std.Format) : String :=
  String.intercalate " " (((f.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def pairBool (eq1 eq2 : Bool) : String :=
  s!"{eq1},{eq2}"

private def chatHole (n : Nat) : ChatList.Hole :=
  ⟨0, ⟨n, n + 1, n + 2⟩⟩

private def counterKey (n : Nat) : Counters.Key :=
  ⟨n, some (n + 1), .mention⟩

private def histEntry (n : Nat) : History.Entry :=
  ⟨⟨n, some (n + 1), 0⟩, .range (n + 10) (n + 30), 20, {}⟩

@[instance_reducible]
private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["chatList", "Answer", raw] =>
    let n ← raw.toNat?
    let a : ChatList.Answer Nat := .page n
    let b : ChatList.Answer Nat := .stale
    let fe := fun inst x y => @SyncCore.ChatList.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ChatList.instReprAnswer.repr Nat inst x p
    let d := usePoly (F := ChatList.Answer) @SyncCore.ChatList.instInhabitedAnswer.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["chatList", "Plan", raw] =>
    let n ← raw.toNat?
    let a : ChatList.Plan Nat := ⟨chatHole n, some n⟩
    let b : ChatList.Plan Nat := ⟨chatHole n, none⟩
    let f := fun inst x y => @SyncCore.ChatList.instDecidableEqPlan.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["chatList", "Input", raw] =>
    let n ← raw.toNat?
    let a : ChatList.Input Nat := .wanted (chatHole n)
    let b : ChatList.Input Nat := .timerFired ⟨n⟩
    let fe := fun inst x y => @SyncCore.ChatList.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ChatList.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["chatList", "Effect", raw] =>
    let n ← raw.toNat?
    let a : ChatList.Effect Nat := .commit ⟨n⟩ ⟨chatHole n, some (n + 1)⟩
    let b : ChatList.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.ChatList.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ChatList.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["counters", "Answer", raw] =>
    let n ← raw.toNat?
    let a : Counters.Answer Nat := .answered n
    let b : Counters.Answer Nat := .failed .transient
    let fe := fun inst x y => @SyncCore.Counters.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Counters.instReprAnswer.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["counters", "Plan", raw] =>
    let n ← raw.toNat?
    let a : Counters.Plan Nat := .filled (counterKey n) n (n + 5) (n + 9)
    let b : Counters.Plan Nat := .read (counterKey n) n (n + 9)
    let fe := fun inst x y => @SyncCore.Counters.instDecidableEqPlan.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Counters.instReprPlan.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["counters", "Input", raw] =>
    let n ← raw.toNat?
    let a : Counters.Input Nat := .jump (counterKey n) n (n + 4)
    let b : Counters.Input Nat := .timerFired ⟨n⟩
    let fe := fun inst x y => @SyncCore.Counters.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Counters.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["counters", "Effect", raw] =>
    let n ← raw.toNat?
    let a : Counters.Effect Nat := .commit ⟨n⟩ (.confirmed [counterKey n] (n + 2))
    let b : Counters.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.Counters.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Counters.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["history", "Shape", raw] =>
    let n ← raw.toNat?
    let s : History.Shape := ⟨n % 2 == 0, n % 3 == 0, n % 5 == 0, true, false, n % 7 == 0⟩
    let f := fun x => SyncCore.History.instReprShape.repr x 0
    return useRepr1 f s
  | ["history", "Answer", raw] =>
    let n ← raw.toNat?
    let a : History.Answer Nat := .page n [n, n + 1] (some 2) (some 1) false
    let b : History.Answer Nat := .notModified
    let fe := fun inst x y => @SyncCore.History.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.History.instReprAnswer.repr Nat inst x p
    let d := usePoly (F := History.Answer) @SyncCore.History.instInhabitedAnswer.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["history", "Plan", raw] =>
    let n ← raw.toNat?
    let a : History.Plan Nat := ⟨histEntry n, some n, (n, n + 5), [n + 1]⟩
    let b : History.Plan Nat := { a with gone := [] }
    let f := fun inst x y => @SyncCore.History.instDecidableEqPlan.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["history", "Input", raw] =>
    let n ← raw.toNat?
    let a : History.Input Nat := .wanted .thread (histEntry n)
    let b : History.Input Nat := .timerFired ⟨n⟩
    let fe := fun inst x y => @SyncCore.History.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.History.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["history", "Effect", raw] =>
    let n ← raw.toNat?
    let a : History.Effect Nat := .commit ⟨n⟩ ⟨histEntry n, some n, (n, n + 10), [n + 2]⟩
    let b : History.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.History.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.History.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["history", "aroundShared", mode, raw] =>
    let n ← raw.toNat?
    let off : Option Nat :=
      if mode == "match" then some (n - n + 2)
      else if mode == "zero" then some (n - n)
      else if mode == "absent" then some (n - n + 2)
      else some (n - n + 5)
    let anchor := if mode == "absent" then n + 25 else n + 20
    let ids := [n + 10, n + 20, n + 30]
    return kept (fun o => s!"{o}") (fun o => s!"{History.aroundRange anchor ids (some 99) o false}") off
  | ["history", "closedShared", mode, raw] =>
    let n ← raw.toNat?
    let dir : History.Direction :=
      if mode == "up" then .range (n + 10) (n + 50)
      else if mode == "upBelow" then .range (n + 40) (n + 60)
      else .range (n + 50) (n + 10)
    let entry : History.Entry := ⟨⟨n, none, 0⟩, dir, 20, {}⟩
    let b := History.bounds dir 20
    let ids := [n + 15, n + 25, n + 35]
    return holding (fun e => e.direction) (fun d => cleanFmt (repr d))
      (fun e => s!"{History.closedBy e b ids (some 99) none false}") entry
  | ["history", "confirmShared", mode, raw] =>
    let n ← raw.toNat?
    let dir : History.Direction :=
      if mode == "up" || mode == "firstAbove" then .range (n + 10) (n + 50) else .range (n + 50) (n + 10)
    let closed : Nat × Nat := (n + 10, n + 50)
    let cands :=
      if mode == "below" then [n + 2, n + 5, n + 12, n + 20, n + 48]
      else if mode == "firstBelow" then [n + 5, n + 2]
      else if mode == "firstAbove" then [n + 55, n + 60]
      else [n + 12, n + 20, n + 30, n + 40, n + 48]
    return kept (fun c => s!"{c.1},{c.2}") (fun c =>
      let res := History.confirmPlan dir c cands 1
      s!"{res.1} | {res.2.1},{res.2.2}") closed
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
