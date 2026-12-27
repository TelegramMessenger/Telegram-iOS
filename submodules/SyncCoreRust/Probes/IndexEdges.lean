import SyncCore.Index.Host

open SyncCore.Index

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def call2 (f : α → β → γ) (a : α) (b : β) := f a b

@[noinline, nospecialize]
private def call3 (f : α → β → γ → δ) (a : α) (b : β) (c : γ) := f a b c

private def space (sp : Space) := s!"{sp.thread}.{sp.tag}.{sp.custom}"

@[noinline, nospecialize]
private def ordinal (index : Prim → Nat) (p : Prim) := index p

private def project (p : Prim) : String :=
  let payload := match h : p.ctorIdx with
    | 0 => Prim.add.elim (motive := fun _ => String) p h fun s l r => s!"{space s}:{l}-{r}"
    | 1 => Prim.addEverywhere.elim (motive := fun _ => String) p h fun l r => s!"{l}-{r}"
    | 2 => Prim.addIn.elim (motive := fun _ => String) p h fun s l r => s!"{space s}:{l}-{r}"
    | 3 => Prim.addThreadEverywhere.elim (motive := fun _ => String) p h fun t c l r => s!"{t}.{c}:{l}-{r}"
    | 4 => Prim.addThreadTags.elim (motive := fun _ => String) p h fun t c l r => s!"{t}.{c}:{l}-{r}"
    | 5 => Prim.removeEverywhere.elim (motive := fun _ => String) p h fun l r => s!"{l}-{r}"
    | 6 => Prim.removeThreadEverywhere.elim (motive := fun _ => String) p h fun t c l r => s!"{t}.{c}:{l}-{r}"
    | 7 => Prim.removeIn.elim (motive := fun _ => String) p h fun s l r => s!"{space s}:{l}-{r}"
    | 8 => Prim.removeWritten.elim (motive := fun _ => String) p h fun l r => s!"{l}-{r}"
    | 9 => Prim.setAnchor.elim (motive := fun _ => String) p h toString
    | 10 => Prim.setMark.elim (motive := fun _ => String) p h fun t m => s!"{t}.{m}"
    | 11 => Prim.noteStored.elim (motive := fun _ => String) p h toString
    | 12 => Prim.noteDeleted.elim (motive := fun _ => String) p h toString
    | 13 => Prim.noteCleared.elim (motive := fun _ => String) p h "all"
    | 14 => Prim.dropMarks.elim (motive := fun _ => String) p h toString
    | _ => "unknown"
  s!"{ordinal Prim.ctorIdx p}:{payload}"

private def writes (ps : List Prim) := String.intercalate "|" (ps.map project)

private def store (n : Nat) : StoreView :=
  ⟨none, some 8, none, some 28, [⟨7, 11, 0⟩, ⟨9, 0, 4⟩], [⟨n, false, 7, [], []⟩, ⟨8, true, 9, [3], [1]⟩]⟩

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let v := store n
  let item : Item := ⟨n, false, 7, [], []⟩
  let clearView : ClearView := ⟨some 13, some 17, v.threads, [item]⟩
  let ranges := [(10, 12), (3, 5), (4, 6), (17, 18)]
  match name with
  | "store" => return render v
  | "every" => return writes (call3 decideAddHoleEverywhere v.threads 6 n)
  | "spaces" =>
    let spaces : List Space := [default, ⟨7, 0, 0⟩, ⟨7, 3, 4⟩]
    return writes (spaces.flatMap fun s => decideAddHole s 6 n ++ decideCloseRange s 6 n)
  | "clear" => return writes (decideClearTo clearView n)
  | "delete" => return writes (decideClear clearView 7)
  | "sent" => return writes (call2 decideSentInPlace {v with items := [item]} true)
  | "mark" => return writes (decideMark ⟨some 5, 7, [(10, 15)], [(8, 9)]⟩ 7 n)
  | "cuts" => return render (call3 withoutRange ranges 5 n)
  | "gaps" => return render (call3 notCovered ranges 1 n)
  | "bounds" =>
    let ids := v.items.map (·.id)
    let pf := call3 pageProvenFrom ids (11, 19) (max 8 n)
    let gap := call2 holesAbove 8 v.items
    let clears := call3 inOrderClears (some 8) (some 10) n
    let newest := call2 optMax v.newest (some n)
    let raised := call3 raise (some 8) newest (some 12)
    return s!"{pf}/{gap}/{clears}/{render newest}/{render raised}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
