import SyncCore.Types
import SyncCore.Account.Boundary
import SyncCore.Channels.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.instDecidableEqMessageRecord.decEq
  SyncCore.instDecidableEqUpdateKind.decEq
  SyncCore.instReprUpdateKind.repr
  SyncCore.instDecidableEqUpdateRecord.decEq
  SyncCore.instDecidableEqUpdateGroup.decEq
  SyncCore.instReprUpdateGroup.repr
  SyncCore.instInhabitedUpdateGroup.default
  SyncCore.Account.instDecidableEqAnswer.decEq
  SyncCore.Account.instReprAnswer.repr
  SyncCore.Account.instDecidableEqWritePlan.decEq
  SyncCore.Account.instDecidableEqCommitResult.decEq
  SyncCore.Account.instReprCommitResult.repr
  SyncCore.Account.instDecidableEqInput.decEq
  SyncCore.Account.instReprInput.repr
  SyncCore.Account.instInhabitedInput.default
  SyncCore.Account.instDecidableEqEffect.decEq
  SyncCore.Account.instReprEffect.repr
  SyncCore.Channels.instDecidableEqAnswer.decEq
  SyncCore.Channels.instReprAnswer.repr
  SyncCore.Channels.instInhabitedAnswer.default
  SyncCore.Channels.instDecidableEqWritePlan.decEq
  SyncCore.Channels.instDecidableEqChannelGroup.decEq
  SyncCore.Channels.instReprChannelGroup.repr
  SyncCore.Channels.instDecidableEqInput.decEq
  SyncCore.Channels.instReprInput.repr
  SyncCore.Channels.instDecidableEqEffect.decEq
  SyncCore.Channels.instReprEffect.repr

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

private def msgRec (n : Nat) : MessageRecord Nat :=
  ⟨⟨.user ⟨n⟩, n + 1⟩, n + 2, some (n + 3), n + 4⟩

private def updRec (n : Nat) : UpdateRecord Nat :=
  ⟨some ⟨n, n + 1⟩, .webPage, n + 2⟩

private def acctState (n : Nat) : AccountState :=
  ⟨n, n + 1, n + 2, n + 3⟩

private def chanState (n : Nat) : Channels.ChannelState :=
  ⟨n, some (n + 1)⟩

@[instance_reducible]
private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["types", "MessageRecord", raw] =>
    let n ← raw.toNat?
    let a := msgRec n
    let b := msgRec (n + 1)
    let f := fun inst x y => @SyncCore.instDecidableEqMessageRecord.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["types", "UpdateKind", raw] =>
    let n ← raw.toNat?
    let a : UpdateKind Nat := .delete #[n]
    let b : UpdateKind Nat := .other
    let fe := fun inst x y => @SyncCore.instDecidableEqUpdateKind.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.instReprUpdateKind.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance a 1024}"
  | ["types", "UpdateRecord", raw] =>
    let n ← raw.toNat?
    let a := updRec n
    let b := updRec (n + 1)
    let f := fun inst x y => @SyncCore.instDecidableEqUpdateRecord.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["types", "UpdateGroup", raw] =>
    let n ← raw.toNat?
    let a : UpdateGroup Nat := .withPts #[updRec n] (n + 5)
    let b : UpdateGroup Nat := .reset
    let fe := fun inst x y => @SyncCore.instDecidableEqUpdateGroup.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.instReprUpdateGroup.repr Nat inst x p
    let d := usePoly (F := UpdateGroup) @SyncCore.instInhabitedUpdateGroup.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["account", "Answer", raw] =>
    let n ← raw.toNat?
    let a : Account.Answer Nat := .differenceTooLong n
    let b : Account.Answer Nat := .failed .transient
    let fe := fun inst x y => @SyncCore.Account.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Account.instReprAnswer.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["account", "WritePlan", raw] =>
    let n ← raw.toNat?
    let a : Account.WritePlan Nat := ⟨.batch, .unguarded, #[n], #[n + 1], #[msgRec n], #[updRec n], some n, some (acctState n)⟩
    let b : Account.WritePlan Nat := { a with origin := .difference }
    let f := fun inst x y => @SyncCore.Account.instDecidableEqWritePlan.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["account", "CommitResult", raw] =>
    let n ← raw.toNat?
    let a : Account.CommitResult Nat := .applied (some n) true
    let b : Account.CommitResult Nat := .discarded
    let fe := fun inst x y => @SyncCore.Account.instDecidableEqCommitResult.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Account.instReprCommitResult.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["account", "Input", raw] =>
    let n ← raw.toNat?
    let a : Account.Input Nat := .prebuiltAdded n
    let b : Account.Input Nat := .launched
    let fe := fun inst x y => @SyncCore.Account.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Account.instReprInput.repr Nat inst x p
    let d := usePoly (F := Account.Input) @SyncCore.Account.instInhabitedInput.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["account", "Effect", raw] =>
    let n ← raw.toNat?
    let a : Account.Effect Nat := .replayPrebuilt ⟨n⟩ (n + 1)
    let b : Account.Effect Nat := .status .idle
    let fe := fun inst x y => @SyncCore.Account.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Account.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["channels", "Answer", raw] =>
    let n ← raw.toNat?
    let a : Channels.Answer Nat := .dialog (some n) (some (n + 1)) #[msgRec n] (n + 2)
    let b : Channels.Answer Nat := .unavailable
    let fe := fun inst x y => @SyncCore.Channels.instDecidableEqAnswer.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Channels.instReprAnswer.repr Nat inst x p
    let d := usePoly (F := Channels.Answer) @SyncCore.Channels.instInhabitedAnswer.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["channels", "WritePlan", raw] =>
    let n ← raw.toNat?
    let a : Channels.WritePlan Nat := ⟨.push, ⟨n⟩, some (chanState n), #[n], #[msgRec n], #[updRec n], some (some n), chanState (n + 1)⟩
    let b : Channels.WritePlan Nat := { a with origin := .reset }
    let f := fun inst x y => @SyncCore.Channels.instDecidableEqWritePlan.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["channels", "ChannelGroup", raw] =>
    let n ← raw.toNat?
    let a : Channels.ChannelGroup Nat := .updates ⟨n⟩ (some (chanState n)) true #[updRec n]
    let b : Channels.ChannelGroup Nat := .tooLong ⟨n⟩ none false (some n)
    let fe := fun inst x y => @SyncCore.Channels.instDecidableEqChannelGroup.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Channels.instReprChannelGroup.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["channels", "Input", raw] =>
    let n ← raw.toNat?
    let a : Channels.Input Nat := .opened ⟨n⟩
    let b : Channels.Input Nat := .timerFired ⟨n⟩
    let fe := fun inst x y => @SyncCore.Channels.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Channels.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["channels", "Effect", raw] =>
    let n ← raw.toNat?
    let a : Channels.Effect Nat := .readState ⟨n⟩ ⟨n + 1⟩
    let b : Channels.Effect Nat := .resetsSettled
    let fe := fun inst x y => @SyncCore.Channels.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Channels.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
