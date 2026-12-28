import SyncCore.Sync
import SyncCore.One.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Sync.instDecidableEqState.decEq
  SyncCore.Sync.instDecidableEqInput.decEq
  SyncCore.Sync.instReprInput.repr
  SyncCore.Sync.instDecidableEqEffect.decEq
  SyncCore.Sync.instReprEffect.repr
  SyncCore.Sync.instDecidableEqStepped.decEq
  instDecidableEqHostPlan.decEq
  instDecidableEqHostEffect.decEq
  SyncCore.One.instDecidableEqPosition.decEq
  SyncCore.One.instDecidableEqHostInput.decEq
  SyncCore.One.instReprHostInput.repr
  SyncCore.One.instInhabitedHostInput.default
  SyncCore.One.instDecidableEqInput.decEq
  SyncCore.One.instReprInput.repr
  SyncCore.One.instDecidableEqMachineEffect.decEq
  SyncCore.One.instDecidableEqReoffer.decEq
  SyncCore.One.instReprReoffer.repr
  SyncCore.One.instDecidableEqEffect.decEq
  SyncCore.One.instDecidableEqPosted.decEq
  SyncCore.One.instDecidableEqHead.decEq
  SyncCore.One.instReprHead.repr
  SyncCore.One.instInhabitedHead.default
  SyncCore.One.instDecidableEqKept.decEq
  SyncCore.One.instDecidableEqGlue.decEq
  SyncCore.One.instDecidableEqState.decEq
  SyncCore.One.instInhabitedStepped.default
  SyncCore.One.instReprPageEntry.repr
  SyncCore.One.instReprPage.repr

@[noinline, nospecialize]
private def useDec3 {α : Type} (f : DecidableEq Nat → (a b : α) → Decidable (a = b))
    (i : DecidableEq Nat) (a b : α) : Bool :=
  @decide _ (f i a b)

@[noinline, nospecialize]
private def useDec2 {α : Type} (f : (a b : α) → Decidable (a = b)) (a b : α) : Bool :=
  @decide _ (f a b)

@[noinline, nospecialize]
private def useRepr3 {α : Type} (f : Repr Nat → α → Nat → Std.Format)
    (i : Repr Nat) (a : α) (p : Nat) : String :=
  String.intercalate " " (((f i a p).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def useRepr2 {α : Type} (f : α → Nat → Std.Format) (a : α) (p : Nat) : String :=
  String.intercalate " " (((f a p).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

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

private def cleanFmt (f : Std.Format) : String :=
  String.intercalate " " (((f.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def pairBool (eq1 eq2 : Bool) : String :=
  s!"{eq1},{eq2}"

private def histEntry (n : Nat) : History.Entry :=
  ⟨⟨n, none, 0⟩, .range (n + 1) (n + 10), 10, {}⟩

private def syncEffByTag (tag n : Nat) : Sync.Effect Nat :=
  match tag with
  | 0 => .account (.probe ⟨n⟩)
  | 1 => .channels (.readState ⟨n⟩ ⟨n + 1⟩)
  | 2 => .chatList (.cancel ⟨n⟩)
  | 3 => .history (.cancel ⟨n⟩)
  | 4 => .topicList (.cancel ⟨n⟩)
  | 5 => .readState (.cancel ⟨n⟩)
  | 6 => .outbox (.cancel ⟨n⟩)
  | 7 => .priority (.startTimer ⟨n⟩ 100)
  | 8 => .refs (.cancel ⟨n⟩)
  | 9 => .counters (.cancel ⟨n⟩)
  | _ => .refresh (.startTimer ⟨n⟩ 1000)

@[instance_reducible]
private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["sync", "State", raw] =>
    let n ← raw.toNat?
    let a : Sync.State Nat := Sync.initial {} {}
    let b : Sync.State Nat := (a.step (.account .launched)).state
    let f := fun inst x y => @SyncCore.Sync.instDecidableEqState.decEq Nat inst x y
    return s!"{n}:{pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)}"
  | ["sync", "Input", raw] =>
    let n ← raw.toNat?
    let a : Sync.Input Nat := .account (.prebuiltAdded n)
    let b : Sync.Input Nat := .priority .idle
    let fe := fun inst x y => @SyncCore.Sync.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Sync.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 1024}"
  | ["sync", "Effect", raw] =>
    let n ← raw.toNat?
    let a : Sync.Effect Nat := .account (.replayPrebuilt ⟨n⟩ (n + 1))
    let b : Sync.Effect Nat := .channels .resetsSettled
    let fe := fun inst x y => @SyncCore.Sync.instDecidableEqEffect.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.Sync.instReprEffect.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["sync", "Stepped", raw] =>
    let n ← raw.toNat?
    let a : Sync.Stepped Nat := ⟨Sync.initial {} {}, #[.account (.probe ⟨n⟩)]⟩
    let b : Sync.Stepped Nat := ⟨Sync.initial {} {}, #[]⟩
    let f := fun inst x y => @SyncCore.Sync.instDecidableEqStepped.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "HostPlan", raw] =>
    let n ← raw.toNat?
    let a : History.HostPlan Nat := ⟨histEntry n, some n, ⟨n, n + 5⟩, [n + 1]⟩
    let b : History.HostPlan Nat := { a with content := none }
    let f := fun inst x y => @instDecidableEqHostPlan.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "HostEffect", raw] =>
    let n ← raw.toNat?
    let a : History.HostEffect Nat := .cancel ⟨n⟩
    let b : History.HostEffect Nat := .startTimer ⟨n⟩ 100
    let f := fun inst x y => @instDecidableEqHostEffect.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "Position", raw] =>
    let n ← raw.toNat?
    let a : One.Position Nat := ⟨⟨n⟩, none, true, some (n + 1), n + 2⟩
    let b : One.Position Nat := { a with reachable := false }
    let f := fun inst x y => @SyncCore.One.instDecidableEqPosition.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "HostInput", raw] =>
    let n ← raw.toNat?
    let a : One.HostInput Nat := .firstPageChainEnd n
    let b : One.HostInput Nat := .launched
    let fe := fun inst x y => @SyncCore.One.instDecidableEqHostInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.One.instReprHostInput.repr Nat inst x p
    let d := usePoly (F := One.HostInput) @SyncCore.One.instInhabitedHostInput.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["one", "Input", raw] =>
    let n ← raw.toNat?
    let a : One.Input Nat := .post (.account .launched) n
    let b : One.Input Nat := .run
    let fe := fun inst x y => @SyncCore.One.instDecidableEqInput.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.One.instReprInput.repr Nat inst x p
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {useRepr3 fr inferInstance b 0}"
  | ["one", "MachineEffect", raw] =>
    let n ← raw.toNat?
    let a : One.MachineEffect Nat := .account (.probe ⟨n⟩)
    let b : One.MachineEffect Nat := .channels .resetsSettled
    let f := fun inst x y => @SyncCore.One.instDecidableEqMachineEffect.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "Reoffer", raw] =>
    let n ← raw.toNat?
    let a : One.Reoffer Nat := .readState ⟨n, none⟩
    let b : One.Reoffer Nat := .refs ⟨n, .story⟩
    let fe := fun x y => @SyncCore.One.instDecidableEqReoffer.decEq Nat inferInstance x y
    let fr := fun x p => @SyncCore.One.instReprReoffer.repr Nat inferInstance x p
    return s!"{pairBool (useDec2 fe a a) (useDec2 fe a b)} | {useRepr2 fr a 0} | {useRepr2 fr b 1024}"
  | ["one", "Effect", raw] =>
    let n ← raw.toNat?
    let a : One.Effect Nat := .chainEnded ⟨n⟩ true
    let b : One.Effect Nat := .more
    let f := fun inst x y => @SyncCore.One.instDecidableEqEffect.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "Posted", raw] =>
    let n ← raw.toNat?
    let a : One.Posted Nat := ⟨.account .launched, some n⟩
    let b : One.Posted Nat := ⟨.account .launched, none⟩
    let f := fun inst x y => @SyncCore.One.instDecidableEqPosted.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "Head", raw] =>
    let n ← raw.toNat?
    let a : One.Head Nat := .posted n
    let b : One.Head Nat := .launched
    let fe := fun inst x y => @SyncCore.One.instDecidableEqHead.decEq Nat inst x y
    let fr := fun inst x p => @SyncCore.One.instReprHead.repr Nat inst x p
    let d := usePoly (F := One.Head) @SyncCore.One.instInhabitedHead.default
    return s!"{pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)} | {useRepr3 fr inferInstance a 0} | {cleanFmt (repr d)}"
  | ["one", "Kept", raw] =>
    let n ← raw.toNat?
    let a : One.Kept Nat := { readStates := [⟨n, none⟩] }
    let b : One.Kept Nat := {}
    let f := fun inst x y => @SyncCore.One.instDecidableEqKept.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "Glue", raw] =>
    let n ← raw.toNat?
    let a : One.Glue Nat := { timerSeq := n }
    let b : One.Glue Nat := { timerSeq := n + 1 }
    let f := fun inst x y => @SyncCore.One.instDecidableEqGlue.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "State", raw] =>
    let n ← raw.toNat?
    let cfg : One.Config := ⟨.mainApp, 2000, 100, 10000, 1000⟩
    let a : One.State Nat := One.initial cfg
    let b : One.State Nat := { a with clock := ⟨n + 1, 0, 0⟩ }
    let f := fun inst x y => @SyncCore.One.instDecidableEqState.decEq Nat inst x y
    return pairBool (useDec3 f inferInstance a a) (useDec3 f inferInstance a b)
  | ["one", "SteppedDefault", raw] =>
    let n ← raw.toNat?
    let d := usePoly (F := One.Stepped) @SyncCore.One.instInhabitedStepped.default
    return s!"{n}:{d.effects.size},{d.state.clock.wall},{d.state.glue.timerSeq}"
  | ["one", "PageRepr", raw] =>
    let n ← raw.toNat?
    let e0 : One.PageEntry := ⟨some ⟨n⟩, [n + 1, n + 2, n + 3]⟩
    let e1 : One.PageEntry := ⟨some ⟨n⟩, [n + 1, n + 2, n + 3]⟩
    let e2 : One.PageEntry := ⟨some ⟨n + 1⟩, [n + 4, n + 5, n + 6]⟩
    let e3 : One.PageEntry := ⟨none, [n + 7, n + 8, n + 9]⟩
    let t1 : One.ChannelTop := ⟨⟨n⟩, [n + 1, n + 2, n + 3], false⟩
    let t2 : One.ChannelTop := ⟨⟨n + 1⟩, [n + 4, n + 5, n + 6], true⟩
    let t3 : One.ChannelTop := ⟨⟨n + 2⟩, [n + 7, n + 8, n + 9], false⟩
    let page : One.Page :=
      { known := true, store := [e1, e2, e3], named := [⟨n⟩, ⟨n + 1⟩, ⟨n + 2⟩],
        tops := [t1, t2, t3], channels := [⟨n + 3⟩, ⟨n + 4⟩, ⟨n + 5⟩],
        lastPending := [⟨n + 6⟩, ⟨n + 7⟩, ⟨n + 8⟩], inChain := true, generation := n, holeAbove := false }
    let s1 := cleanFmt (One.instReprPageEntry.repr e0 0)
    let s2 := cleanFmt (One.instReprPage.repr page 0)
    return s!"{s1} || {s2}"
  | ["one", "MachineEffectShared", tagRaw, raw] =>
    let tag ← tagRaw.toNat?
    let n ← raw.toNat?
    let eff := syncEffByTag tag n
    let excl := toString (One.MachineEffect.of (syncEffByTag tag (n + 1))).ctorIdx
    return excl ++ "/" ++ kept (fun e => toString e.ctorIdx) (fun e => toString (One.MachineEffect.of e).ctorIdx) eff
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
