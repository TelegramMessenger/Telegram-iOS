import SyncCore.Outbox.Boundary
import SyncCore.ReadState.Boundary
import SyncCore.Refs.Boundary
import SyncCore.TopicList.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Outbox.instDecidableEqAnswer.decEq
  SyncCore.Outbox.instReprAnswer.repr
  SyncCore.Outbox.instDecidableEqPlan.decEq
  SyncCore.Outbox.instReprPlan.repr
  SyncCore.Outbox.instDecidableEqInput.decEq
  SyncCore.Outbox.instReprInput.repr
  SyncCore.Outbox.instDecidableEqEffect.decEq
  SyncCore.Outbox.instReprEffect.repr
  SyncCore.ReadState.instDecidableEqAnswer.decEq
  SyncCore.ReadState.instReprAnswer.repr
  SyncCore.ReadState.instDecidableEqPlan.decEq
  SyncCore.ReadState.instReprPlan.repr
  SyncCore.ReadState.instDecidableEqInput.decEq
  SyncCore.ReadState.instReprInput.repr
  SyncCore.ReadState.instDecidableEqEffect.decEq
  SyncCore.ReadState.instReprEffect.repr
  SyncCore.Refs.instDecidableEqAnswer.decEq
  SyncCore.Refs.instReprAnswer.repr
  SyncCore.Refs.instDecidableEqPlan.decEq
  SyncCore.Refs.instReprPlan.repr
  SyncCore.Refs.instDecidableEqInput.decEq
  SyncCore.Refs.instReprInput.repr
  SyncCore.Refs.instDecidableEqEffect.decEq
  SyncCore.Refs.instReprEffect.repr
  SyncCore.TopicList.instDecidableEqAnswer.decEq
  SyncCore.TopicList.instReprAnswer.repr
  SyncCore.TopicList.instInhabitedAnswer.default
  SyncCore.TopicList.instDecidableEqPlan.decEq
  SyncCore.TopicList.instDecidableEqInput.decEq
  SyncCore.TopicList.instReprInput.repr
  SyncCore.TopicList.instDecidableEqEffect.decEq
  SyncCore.TopicList.instReprEffect.repr

@[noinline, nospecialize]
private def useDec3 {α : Type} (f : DecidableEq Nat → (a b : α) → Decidable (a = b))
    (i : DecidableEq Nat) (a b : α) : Bool :=
  @decide _ (f i a b)

@[noinline, nospecialize]
private def useRepr3 {α : Type} (f : Repr Nat → α → Nat → Std.Format)
    (i : Repr Nat) (a : α) (p : Nat) : String :=
  String.intercalate " " (((f i a p).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def usePoly {F : Type → Type} (d : {H : Type} → F H) : F Nat :=
  @d Nat

private def cleanFmt (f : Std.Format) : String :=
  String.intercalate " " (((f.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def pairBool (eq1 eq2 : Bool) : String :=
  s!"{eq1},{eq2}"

private def outboxEntry (n : Nat) : Outbox.Entry :=
  ⟨⟨.viewedStories, .peer n⟩, n + 1, n + 2⟩

private def readKey (n : Nat) : ReadState.Key :=
  ⟨n, some (n + 1)⟩

private def refsKey (n : Nat) : Refs.Key :=
  ⟨n, .story⟩

private def topicHole (n : Nat) : TopicList.Hole :=
  ⟨n, some ⟨n + 1, n + 2, n + 3⟩⟩

@[instance_reducible]
private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["outbox", "Answer", raw] =>
    let n ← raw.toNat?
    let a : Outbox.Answer Nat := .ok n
    let b : Outbox.Answer Nat := .failed .transient
    let fe := fun inst x y => @SyncCore.Outbox.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Outbox.instReprAnswer.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["outbox", "Plan", raw] =>
    let n ← raw.toNat?
    let a : Outbox.Plan Nat := .applied (outboxEntry n) (n + 5)
    let b : Outbox.Plan Nat := .rejected (outboxEntry n) (.floodWait n)
    let fe := fun inst x y => @SyncCore.Outbox.instDecidableEqPlan.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Outbox.instReprPlan.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["outbox", "Input", raw] =>
    let n ← raw.toNat?
    let a : Outbox.Input Nat := .added (outboxEntry n) false
    let b : Outbox.Input Nat := .committed ⟨n⟩
    let fe := fun inst x y => @SyncCore.Outbox.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Outbox.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["outbox", "Effect", raw] =>
    let n ← raw.toNat?
    let a : Outbox.Effect Nat := .commit ⟨n⟩ ⟨n + 1⟩ (.applied (outboxEntry n) (n + 7))
    let b : Outbox.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.Outbox.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Outbox.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["readState", "Answer", raw] =>
    let n ← raw.toNat?
    let a : ReadState.Answer Nat := .state n (n + 1)
    let b : ReadState.Answer Nat := .pushed n
    let fe := fun inst x y => @SyncCore.ReadState.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ReadState.instReprAnswer.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["readState", "Plan", raw] =>
    let n ← raw.toNat?
    let a : ReadState.Plan Nat := .validated (readKey n) n (n + 3)
    let b : ReadState.Plan Nat := .pushed (readKey n) n (n + 3)
    let fe := fun inst x y => @SyncCore.ReadState.instDecidableEqPlan.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ReadState.instReprPlan.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["readState", "Input", raw] =>
    let n ← raw.toNat?
    let a : ReadState.Input Nat := .changed (readKey n) (n + 2)
    let b : ReadState.Input Nat := .dropped (readKey n)
    let fe := fun inst x y => @SyncCore.ReadState.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ReadState.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["readState", "Effect", raw] =>
    let n ← raw.toNat?
    let a : ReadState.Effect Nat := .commit ⟨n⟩ (.pushed (readKey n) (n + 2) (n + 4))
    let b : ReadState.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.ReadState.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.ReadState.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["refs", "Answer", raw] =>
    let n ← raw.toNat?
    let a : Refs.Answer Nat := .resolved n
    let b : Refs.Answer Nat := .failed .transient
    let fe := fun inst x y => @SyncCore.Refs.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Refs.instReprAnswer.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["refs", "Plan", raw] =>
    let n ← raw.toNat?
    let a : Refs.Plan Nat := .resolved (refsKey n) n (n + 1)
    let b : Refs.Plan Nat := .rejected (refsKey n) n .transient
    let fe := fun inst x y => @SyncCore.Refs.instDecidableEqPlan.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Refs.instReprPlan.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["refs", "Input", raw] =>
    let n ← raw.toNat?
    let a : Refs.Input Nat := .wanted (refsKey n) n true
    let b : Refs.Input Nat := .dropped (refsKey n)
    let fe := fun inst x y => @SyncCore.Refs.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Refs.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["refs", "Effect", raw] =>
    let n ← raw.toNat?
    let a : Refs.Effect Nat := .commit ⟨n⟩ (.resolved (refsKey n) n (n + 2))
    let b : Refs.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.Refs.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Refs.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["topicList", "Answer", raw] =>
    let n ← raw.toNat?
    let a : TopicList.Answer Nat := .page n [n + 1, n + 2]
    let b : TopicList.Answer Nat := .stale
    let fe := fun inst x y => @SyncCore.TopicList.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.TopicList.instReprAnswer.repr Nat inst x p
    let d := usePoly (F := TopicList.Answer) @SyncCore.TopicList.instInhabitedAnswer.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["topicList", "Plan", raw] =>
    let n ← raw.toNat?
    let a : TopicList.Plan Nat := ⟨topicHole n, n, [n + 1]⟩
    let b : TopicList.Plan Nat := ⟨topicHole n, n + 1, [n + 1]⟩
    let f := fun inst x y => @SyncCore.TopicList.instDecidableEqPlan.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["topicList", "Input", raw] =>
    let n ← raw.toNat?
    let a : TopicList.Input Nat := .wanted (topicHole n)
    let b : TopicList.Input Nat := .timerFired ⟨n⟩
    let fe := fun inst x y => @SyncCore.TopicList.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.TopicList.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["topicList", "Effect", raw] =>
    let n ← raw.toNat?
    let a : TopicList.Effect Nat := .commit ⟨n⟩ ⟨topicHole n, n, [n + 1]⟩
    let b : TopicList.Effect Nat := .cancel ⟨n⟩
    let fe := fun inst x y => @SyncCore.TopicList.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.TopicList.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
