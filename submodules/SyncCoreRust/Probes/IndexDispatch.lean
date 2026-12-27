import SyncCore.Index.Host
import SyncCore.Types
open SyncCore SyncCore.Index
@[noinline, nospecialize]
private def dispatch {α : Type} {Args : Nat → Type} {tag : α → Nat}
    (elim : (i : Nat) → (v : α) → i = tag v → Args i → String)
    (i : Nat) (v : α) (h : tag v = i) (k : Args i) : String :=
  elim i v h.symm k

private def interval (lo hi : Nat) := s!"{lo}..{hi}"
private def space (s : Space) := s!"{s.thread}/{s.tag}/{s.custom}"

private def project (p : Prim) : String :=
  let run := dispatch (Args := Prim.ctorElimType (motive := fun _ => String))
    (tag := Prim.ctorIdx) (Prim.ctorElim (motive := fun _ => String))
  match h : p.ctorIdx with
  | 0 => run 0 p h (PULift.up fun s l r => s!"add {space s} {interval l r}")
  | 1 => run 1 p h (PULift.up fun l r => s!"addAll {interval l r}")
  | 2 => run 2 p h (PULift.up fun s l r => s!"seed {space s} {interval l r}")
  | 3 => run 3 p h (PULift.up fun t c l r => s!"addThread {t}/{c} {interval l r}")
  | 4 => run 4 p h (PULift.up fun t c l r => s!"addTags {t}/{c} {interval l r}")
  | 5 => run 5 p h (PULift.up fun l r => s!"closeAll {interval l r}")
  | 6 => run 6 p h (PULift.up fun t c l r => s!"closeThread {t}/{c} {interval l r}")
  | 7 => run 7 p h (PULift.up fun s l r => s!"close {space s} {interval l r}")
  | 8 => run 8 p h (PULift.up fun l r => s!"closeWritten {interval l r}")
  | 9 => run 9 p h (PULift.up fun a => s!"anchor {a}")
  | 10 => run 10 p h (PULift.up fun t m => s!"mark {t} {m}")
  | 11 => run 11 p h (PULift.up fun i => s!"insert {i}")
  | 12 => run 12 p h (PULift.up fun i => s!"delete {i}")
  | 13 => run 13 p h (PULift.up "clear")
  | 14 => run 14 p h (PULift.up fun t => s!"drop {t}")
  | _ => "unknown"

private def updates (rows : Array (UpdateRecord Nat)) : String :=
  String.intercalate "," (rows.toList.map fun u => toString u.content)

private def describe (g : UpdateGroup Nat) : String :=
  let run := dispatch (Args := UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String))
    (tag := UpdateGroup.ctorIdx) (UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String))
  match h : g.ctorIdx with
  | 0 => run 0 g h (PULift.up fun us peers => s!"pts [{updates us}] peers={peers}")
  | 1 => run 1 g h (PULift.up fun us peers => s!"qts [{updates us}] peers={peers}")
  | 2 => run 2 g h (PULift.up fun us span date peers =>
    s!"seq [{updates us}] last={span.last} count={span.count} date={date} peers={peers}")
  | 3 => run 3 g h (PULift.up fun us date peers => s!"date [{updates us}] date={date} peers={peers}")
  | 4 => run 4 g h (PULift.up "reset")
  | 5 => run 5 g h (PULift.up "covered")
  | 6 => run 6 g h (PULift.up fun span peers =>
    s!"advance last={span.last} count={span.count} peers={peers}")
  | _ => "unknown"

private def writes (ops : Array Prim) := String.intercalate "|" (ops.toList.map project)

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let xs : Array (UpdateRecord Nat) := #[⟨none, .webPage, n⟩, ⟨some ⟨11, 2⟩, .delete #[5, 6], 9⟩]
  let group := fun g => s!"{describe g} reset={UpdateGroup.isReset g}"
  let row : Item := ⟨n, false, 4, [], []⟩
  let cv : ClearView := ⟨some 15, some 19, [], [row]⟩
  match name with
  | "pts" => return group (.withPts xs 29)
  | "qts" => return group (.withQts xs.reverse 31)
  | "seq" => return group (.withSeq xs ⟨17, 2⟩ 101 37)
  | "date" => return group (.withDate #[] n 41)
  | "advance" => return group (.updatePts ⟨n, 3⟩ 43)
  | "resets" => return String.intercalate "|" [group .reset, group .coveredReset]
  | "holes" => return writes (addHoleEverywhere #[⟨4, 8, 0⟩, ⟨0, 0, 7⟩] 3 n)
  | "thread" => return writes (addHole ⟨4, 0, 0⟩ 3 n ++ closeRange ⟨4, 0, 0⟩ 5 n)
  | "named" => return writes (addHole ⟨4, 3, 7⟩ 3 n ++ closeRange ⟨4, 3, 7⟩ 5 n)
  | "clear" => return writes (clearTo cv n)
  | "delete" => return writes (clear cv 4)
  | "sent" => return writes (sentInPlace ⟨some 6, none, none, none, [], [row]⟩ false)
  | "mark" => return writes (raiseMark ⟨some 3, 6, [⟨9, 14⟩], [⟨7, 8⟩]⟩ 4 n)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
