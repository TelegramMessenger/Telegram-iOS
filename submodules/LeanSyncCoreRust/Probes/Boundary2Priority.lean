import SyncCore.Priority.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Priority.instReprClass.repr
  SyncCore.Priority.instInhabitedClass.default
  SyncCore.Priority.instReprStatus.repr
  SyncCore.Priority.instInhabitedStatus.default
  SyncCore.Priority.instReprPolicyKind.repr
  SyncCore.Priority.instInhabitedPolicyKind.default
  SyncCore.Priority.instDecidableEqPolicy.decEq
  SyncCore.Priority.instReprPolicy.repr
  SyncCore.Priority.instInhabitedPolicy.default
  SyncCore.Priority.instDecidableEqInput.decEq
  SyncCore.Priority.instReprInput.repr
  SyncCore.Priority.instInhabitedInput.default
  SyncCore.Priority.instDecidableEqEffect.decEq
  SyncCore.Priority.instReprEffect.repr
  SyncCore.Priority.instInhabitedEffect.default

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def table {α : Type} (same : (a b : α) → Decidable (a = b)) (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x => String.intercalate "," (ys.zipIdx.filterMap fun (y, index) =>
    if @decide _ (same x y) then some (toString index) else none))

@[noinline, nospecialize]
private def tableAgain {α : Type} (same : (a b : α) → Decidable (a = b)) (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x => String.intercalate "," (ys.zipIdx.filterMap fun (y, index) =>
    if @decide _ (same x y) then some (toString index) else none))

@[noinline, nospecialize]
private def shows {α : Type} (print : α → Nat → Std.Format) (xs : List α) : String :=
  String.intercalate " | " (xs.map fun x => clean (print x 0))

@[noinline, nospecialize]
private def showsAt {α : Type} (print : α → Nat → Std.Format) (level : Nat) (xs : List α) : String :=
  String.intercalate " | " (xs.map fun x => clean (print x level))

@[noinline, nospecialize]
private def agree (first : String) (rest : List String) : String :=
  if rest.all (· == first) then first else "differ " ++ String.intercalate " ~ " (first :: rest)

@[noinline, nospecialize]
private def numbers {α : Type} (index : α → Nat) (xs : List α) : String :=
  String.intercalate "," (xs.map fun x => toString (index x))

@[noinline, nospecialize]
private def dispatch {α : Type} {Args : Nat → Type} {tag : α → Nat}
    (elim : (i : Nat) → (v : α) → i = tag v → Args i → String)
    (i : Nat) (v : α) (h : tag v = i) (k : Args i) : String :=
  elim i v h.symm k

private def allPriorityClass (_ : Nat) : List (SyncCore.Priority.Class) :=
  [(SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.visible : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.outbox : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.refs : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.background : SyncCore.Priority.Class)]

private def printedPriorityClass (_ : Nat) : List (SyncCore.Priority.Class) :=
  [(SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.visible : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.outbox : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.refs : SyncCore.Priority.Class),
   (SyncCore.Priority.Class.background : SyncCore.Priority.Class)]

private def allPriorityStatus (_ : Nat) : List (SyncCore.Priority.Status) :=
  [(SyncCore.Priority.Status.catchingUp : SyncCore.Priority.Status),
   (SyncCore.Priority.Status.chatListCurrent : SyncCore.Priority.Status),
   (SyncCore.Priority.Status.idle : SyncCore.Priority.Status)]

private def printedPriorityStatus (_ : Nat) : List (SyncCore.Priority.Status) :=
  [(SyncCore.Priority.Status.catchingUp : SyncCore.Priority.Status),
   (SyncCore.Priority.Status.chatListCurrent : SyncCore.Priority.Status),
   (SyncCore.Priority.Status.idle : SyncCore.Priority.Status)]

private def allPriorityPolicyKind (_ : Nat) : List (SyncCore.Priority.PolicyKind) :=
  [(SyncCore.Priority.PolicyKind.mainApp : SyncCore.Priority.PolicyKind),
   (SyncCore.Priority.PolicyKind.notificationExtension : SyncCore.Priority.PolicyKind)]

private def printedPriorityPolicyKind (_ : Nat) : List (SyncCore.Priority.PolicyKind) :=
  [(SyncCore.Priority.PolicyKind.mainApp : SyncCore.Priority.PolicyKind),
   (SyncCore.Priority.PolicyKind.notificationExtension : SyncCore.Priority.PolicyKind)]

private def allPriorityPolicy (n : Nat) : List (SyncCore.Priority.Policy) :=
  [(SyncCore.Priority.Policy.mk (SyncCore.Priority.PolicyKind.mainApp : SyncCore.Priority.PolicyKind) (n+1)),
   (SyncCore.Priority.Policy.mk (SyncCore.Priority.PolicyKind.notificationExtension : SyncCore.Priority.PolicyKind) (n+1)),
   (SyncCore.Priority.Policy.mk (SyncCore.Priority.PolicyKind.mainApp : SyncCore.Priority.PolicyKind) (n+2))]

private def printedPriorityPolicy (n : Nat) : List (SyncCore.Priority.Policy) :=
  [(SyncCore.Priority.Policy.mk (SyncCore.Priority.PolicyKind.mainApp : SyncCore.Priority.PolicyKind) (n+1))]

private def allPriorityInput (n : Nat) : List (SyncCore.Priority.Input) :=
  [(SyncCore.Priority.Input.chainStarted : SyncCore.Priority.Input),
   (SyncCore.Priority.Input.chainEnded : SyncCore.Priority.Input),
   (SyncCore.Priority.Input.idle : SyncCore.Priority.Input),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] true [(SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.firstPage [] true [(SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk (n+1))] true [(SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n), (SyncCore.ChannelId.mk n)] true [(SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] false [(SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] true []),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] true [(SyncCore.ChannelId.mk (n+3))]),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] true [(SyncCore.ChannelId.mk (n+2)), (SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.pending [(SyncCore.ChannelId.mk n)]),
   (SyncCore.Priority.Input.pending []),
   (SyncCore.Priority.Input.pending [(SyncCore.ChannelId.mk (n+1))]),
   (SyncCore.Priority.Input.pending [(SyncCore.ChannelId.mk n), (SyncCore.ChannelId.mk n)]),
   (SyncCore.Priority.Input.timerFired (SyncCore.Token.mk n)),
   (SyncCore.Priority.Input.timerFired (SyncCore.Token.mk (n+1)))]

private def printedPriorityInput (n : Nat) : List (SyncCore.Priority.Input) :=
  [(SyncCore.Priority.Input.chainStarted : SyncCore.Priority.Input),
   (SyncCore.Priority.Input.chainEnded : SyncCore.Priority.Input),
   (SyncCore.Priority.Input.idle : SyncCore.Priority.Input),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] true [(SyncCore.ChannelId.mk (n+2))]),
   (SyncCore.Priority.Input.firstPage [] false []),
   (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n), (SyncCore.ChannelId.mk (n+1))] true [(SyncCore.ChannelId.mk (n+2)), (SyncCore.ChannelId.mk (n+3))]),
   (SyncCore.Priority.Input.pending [(SyncCore.ChannelId.mk n)]),
   (SyncCore.Priority.Input.pending []),
   (SyncCore.Priority.Input.pending [(SyncCore.ChannelId.mk n), (SyncCore.ChannelId.mk (n+1))]),
   (SyncCore.Priority.Input.timerFired (SyncCore.Token.mk n))]

private def allPriorityEffect (n : Nat) : List (SyncCore.Priority.Effect) :=
  [(SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class)),
   (SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.visible : SyncCore.Priority.Class)),
   (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class) true),
   (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.visible : SyncCore.Priority.Class) true),
   (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class) false),
   (SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp : SyncCore.Priority.Status)),
   (SyncCore.Priority.Effect.status (SyncCore.Priority.Status.chatListCurrent : SyncCore.Priority.Status)),
   (SyncCore.Priority.Effect.startTimer (SyncCore.Token.mk n) (n+1)),
   (SyncCore.Priority.Effect.startTimer (SyncCore.Token.mk (n+1)) (n+1)),
   (SyncCore.Priority.Effect.startTimer (SyncCore.Token.mk n) (n+2))]

private def printedPriorityEffect (n : Nat) : List (SyncCore.Priority.Effect) :=
  [(SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class)),
   (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class) true),
   (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class) false),
   (SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp : SyncCore.Priority.Status)),
   (SyncCore.Priority.Effect.startTimer (SyncCore.Token.mk n) (n+1))]

@[noinline, nospecialize]
private def classes (history : History.Source → Priority.Class) (read : Bool → Priority.Class)
    (outbox : Outbox.Tag → Priority.Class) (whole : Outbox.Tag → Bool) (held : Outbox.Tag → Bool → Bool)
    (reset : List ChannelId → ChannelId → Priority.Class) (n : Nat) : String :=
  let tags : List Outbox.Tag := [.pinnedChats, .pinnedSavedChats, .groupedPeers, .installedStickers, .installedMasks,
    .installedEmoji, .featuredSeen, .savedStickers, .savedGifs, .recentStickers, .consumeContents, .drafts, .cloudRemove,
    .viewedStories, .chatListFilters, .appLog, .peerStories, .localization, .emojiKeywords]
  let sources : List History.Source := [.opener, .view, .sparse, .thread, .preload, .validation]
  let classOf (c : Priority.Class) := toString c.ctorIdx
  let row (values : List String) := "".intercalate values
  let bit (b : Bool) := if b then "1" else "0"
  " ".intercalate [row (sources.map fun s => classOf (history s)), row ([true, false].map fun p => classOf (read p)),
    row (tags.map fun t => classOf (outbox t)), row (tags.map fun t => bit (whole t)),
    row (tags.map fun t => bit (held t false)), row (tags.map fun t => bit (held t true)),
    row ([([⟨n⟩, ⟨n+1⟩], n+1), ([⟨n⟩], n+1), ([], n)].map fun (page, id) => classOf (reset page ⟨id⟩))]

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "classes" =>
    return classes Priority.historyClass Priority.readStateClass Priority.outboxClass Priority.outboxTagHeldWhole
      Priority.outboxEntryHeld Priority.channelResetClass n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Priority.Class"] => return agree (table @SyncCore.Priority.instDecidableEqClass (allPriorityClass n) (allPriorityClass m)) []
  | ["repr", "Priority.Class"] => let xs := printedPriorityClass n; return agree (shows @SyncCore.Priority.instReprClass.repr xs) [showsAt (@SyncCore.Priority.instReprClass).reprPrec 0 xs]
  | ["argument", "Priority.Class"] => return showsAt @SyncCore.Priority.instReprClass.repr 1024 (printedPriorityClass n)
  | ["match", "Priority.Class"] => return String.intercalate "," [dispatch (Args := SyncCore.Priority.Class.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Class.ctorIdx)
        (@SyncCore.Priority.Class.ctorElim (motive := fun _ => String)) 0 (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class) rfl (PULift.up "catchUp"),
      dispatch (Args := SyncCore.Priority.Class.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Class.ctorIdx)
        (@SyncCore.Priority.Class.ctorElim (motive := fun _ => String)) 1 (SyncCore.Priority.Class.visible : SyncCore.Priority.Class) rfl (PULift.up "visible"),
      dispatch (Args := SyncCore.Priority.Class.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Class.ctorIdx)
        (@SyncCore.Priority.Class.ctorElim (motive := fun _ => String)) 2 (SyncCore.Priority.Class.outbox : SyncCore.Priority.Class) rfl (PULift.up "outbox"),
      dispatch (Args := SyncCore.Priority.Class.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Class.ctorIdx)
        (@SyncCore.Priority.Class.ctorElim (motive := fun _ => String)) 3 (SyncCore.Priority.Class.refs : SyncCore.Priority.Class) rfl (PULift.up "refs"),
      dispatch (Args := SyncCore.Priority.Class.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Class.ctorIdx)
        (@SyncCore.Priority.Class.ctorElim (motive := fun _ => String)) 4 (SyncCore.Priority.Class.background : SyncCore.Priority.Class) rfl (PULift.up "background")]
  | ["default", "Priority.Class"] => return shows (@SyncCore.Priority.instReprClass).reprPrec [(@SyncCore.Priority.instInhabitedClass).default, @SyncCore.Priority.instInhabitedClass.default]
  | ["eq", "Priority.Status"] => return agree (table @SyncCore.Priority.instDecidableEqStatus (allPriorityStatus n) (allPriorityStatus m)) []
  | ["repr", "Priority.Status"] => let xs := printedPriorityStatus n; return agree (shows @SyncCore.Priority.instReprStatus.repr xs) [showsAt (@SyncCore.Priority.instReprStatus).reprPrec 0 xs]
  | ["argument", "Priority.Status"] => return showsAt @SyncCore.Priority.instReprStatus.repr 1024 (printedPriorityStatus n)
  | ["match", "Priority.Status"] => return String.intercalate "," [dispatch (Args := SyncCore.Priority.Status.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Status.ctorIdx)
        (@SyncCore.Priority.Status.ctorElim (motive := fun _ => String)) 0 (SyncCore.Priority.Status.catchingUp : SyncCore.Priority.Status) rfl (PULift.up "catchingUp"),
      dispatch (Args := SyncCore.Priority.Status.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Status.ctorIdx)
        (@SyncCore.Priority.Status.ctorElim (motive := fun _ => String)) 1 (SyncCore.Priority.Status.chatListCurrent : SyncCore.Priority.Status) rfl (PULift.up "chatListCurrent"),
      dispatch (Args := SyncCore.Priority.Status.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Status.ctorIdx)
        (@SyncCore.Priority.Status.ctorElim (motive := fun _ => String)) 2 (SyncCore.Priority.Status.idle : SyncCore.Priority.Status) rfl (PULift.up "idle")]
  | ["default", "Priority.Status"] => return shows (@SyncCore.Priority.instReprStatus).reprPrec [(@SyncCore.Priority.instInhabitedStatus).default, @SyncCore.Priority.instInhabitedStatus.default]
  | ["eq", "Priority.PolicyKind"] => return agree (table @SyncCore.Priority.instDecidableEqPolicyKind (allPriorityPolicyKind n) (allPriorityPolicyKind m)) []
  | ["repr", "Priority.PolicyKind"] => let xs := printedPriorityPolicyKind n; return agree (shows @SyncCore.Priority.instReprPolicyKind.repr xs) [showsAt (@SyncCore.Priority.instReprPolicyKind).reprPrec 0 xs]
  | ["argument", "Priority.PolicyKind"] => return showsAt @SyncCore.Priority.instReprPolicyKind.repr 1024 (printedPriorityPolicyKind n)
  | ["match", "Priority.PolicyKind"] => return String.intercalate "," [dispatch (Args := SyncCore.Priority.PolicyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.PolicyKind.ctorIdx)
        (@SyncCore.Priority.PolicyKind.ctorElim (motive := fun _ => String)) 0 (SyncCore.Priority.PolicyKind.mainApp : SyncCore.Priority.PolicyKind) rfl (PULift.up "mainApp"),
      dispatch (Args := SyncCore.Priority.PolicyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.PolicyKind.ctorIdx)
        (@SyncCore.Priority.PolicyKind.ctorElim (motive := fun _ => String)) 1 (SyncCore.Priority.PolicyKind.notificationExtension : SyncCore.Priority.PolicyKind) rfl (PULift.up "notificationExtension")]
  | ["default", "Priority.PolicyKind"] => return shows (@SyncCore.Priority.instReprPolicyKind).reprPrec [(@SyncCore.Priority.instInhabitedPolicyKind).default, @SyncCore.Priority.instInhabitedPolicyKind.default]
  | ["eq", "Priority.Policy"] => return agree (table @SyncCore.Priority.instDecidableEqPolicy (allPriorityPolicy n) (allPriorityPolicy m)) [tableAgain @SyncCore.Priority.instDecidableEqPolicy.decEq (allPriorityPolicy n) (allPriorityPolicy m)]
  | ["repr", "Priority.Policy"] => let xs := printedPriorityPolicy n; return agree (shows @SyncCore.Priority.instReprPolicy.repr xs) [showsAt (@SyncCore.Priority.instReprPolicy).reprPrec 0 xs]
  | ["argument", "Priority.Policy"] => return showsAt @SyncCore.Priority.instReprPolicy.repr 1024 (printedPriorityPolicy n)
  | ["default", "Priority.Policy"] => return shows (@SyncCore.Priority.instReprPolicy).reprPrec [(@SyncCore.Priority.instInhabitedPolicy).default, @SyncCore.Priority.instInhabitedPolicy.default]
  | ["eq", "Priority.Input"] => return agree (table @SyncCore.Priority.instDecidableEqInput (allPriorityInput n) (allPriorityInput m)) [tableAgain @SyncCore.Priority.instDecidableEqInput.decEq (allPriorityInput n) (allPriorityInput m)]
  | ["repr", "Priority.Input"] => let xs := printedPriorityInput n; return agree (shows @SyncCore.Priority.instReprInput.repr xs) [showsAt (@SyncCore.Priority.instReprInput).reprPrec 0 xs]
  | ["argument", "Priority.Input"] => return showsAt @SyncCore.Priority.instReprInput.repr 1024 (printedPriorityInput n)
  | ["match", "Priority.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Priority.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Input.ctorIdx)
        (@SyncCore.Priority.Input.ctorElim (motive := fun _ => String)) 0 (SyncCore.Priority.Input.chainStarted : SyncCore.Priority.Input) rfl (PULift.up "chainStarted"),
      dispatch (Args := SyncCore.Priority.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Input.ctorIdx)
        (@SyncCore.Priority.Input.ctorElim (motive := fun _ => String)) 1 (SyncCore.Priority.Input.chainEnded : SyncCore.Priority.Input) rfl (PULift.up "chainEnded"),
      dispatch (Args := SyncCore.Priority.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Input.ctorIdx)
        (@SyncCore.Priority.Input.ctorElim (motive := fun _ => String)) 2 (SyncCore.Priority.Input.idle : SyncCore.Priority.Input) rfl (PULift.up "idle"),
      dispatch (Args := SyncCore.Priority.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Input.ctorIdx)
        (@SyncCore.Priority.Input.ctorElim (motive := fun _ => String)) 3 (SyncCore.Priority.Input.firstPage [(SyncCore.ChannelId.mk n)] true [(SyncCore.ChannelId.mk (n+2))]) rfl (PULift.up fun _ _ _ => "firstPage"),
      dispatch (Args := SyncCore.Priority.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Input.ctorIdx)
        (@SyncCore.Priority.Input.ctorElim (motive := fun _ => String)) 4 (SyncCore.Priority.Input.pending [(SyncCore.ChannelId.mk n)]) rfl (PULift.up fun _ => "pending"),
      dispatch (Args := SyncCore.Priority.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Input.ctorIdx)
        (@SyncCore.Priority.Input.ctorElim (motive := fun _ => String)) 5 (SyncCore.Priority.Input.timerFired (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "Priority.Input"] => return shows (@SyncCore.Priority.instReprInput).reprPrec [(@SyncCore.Priority.instInhabitedInput).default, @SyncCore.Priority.instInhabitedInput.default]
  | ["eq", "Priority.Effect"] => return agree (table @SyncCore.Priority.instDecidableEqEffect (allPriorityEffect n) (allPriorityEffect m)) [tableAgain @SyncCore.Priority.instDecidableEqEffect.decEq (allPriorityEffect n) (allPriorityEffect m)]
  | ["repr", "Priority.Effect"] => let xs := printedPriorityEffect n; return agree (shows @SyncCore.Priority.instReprEffect.repr xs) [showsAt (@SyncCore.Priority.instReprEffect).reprPrec 0 xs]
  | ["argument", "Priority.Effect"] => return showsAt @SyncCore.Priority.instReprEffect.repr 1024 (printedPriorityEffect n)
  | ["match", "Priority.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Priority.Effect.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Effect.ctorIdx)
        (@SyncCore.Priority.Effect.ctorElim (motive := fun _ => String)) 0 (SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class)) rfl (PULift.up fun _ => "hold"),
      dispatch (Args := SyncCore.Priority.Effect.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Effect.ctorIdx)
        (@SyncCore.Priority.Effect.ctorElim (motive := fun _ => String)) 1 (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp : SyncCore.Priority.Class) true) rfl (PULift.up fun _ _ => "release"),
      dispatch (Args := SyncCore.Priority.Effect.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Effect.ctorIdx)
        (@SyncCore.Priority.Effect.ctorElim (motive := fun _ => String)) 2 (SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp : SyncCore.Priority.Status)) rfl (PULift.up fun _ => "status"),
      dispatch (Args := SyncCore.Priority.Effect.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Priority.Effect.ctorIdx)
        (@SyncCore.Priority.Effect.ctorElim (motive := fun _ => String)) 3 (SyncCore.Priority.Effect.startTimer (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer")]
  | ["default", "Priority.Effect"] => return shows (@SyncCore.Priority.instReprEffect).reprPrec [(@SyncCore.Priority.instInhabitedEffect).default, @SyncCore.Priority.instInhabitedEffect.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
