import Lean

/-!
The proof check (owner decision 4 of the design): every theorem of the given proof modules uses only Lean's standard
axioms (`propext`, `Classical.choice`, `Quot.sound`). A theorem listed in `Proofs/Trailing.txt` (a liveness theorem
allowed to trail) may use more, `sorryAx` included.

usage: lean --run Tools/AxiomCheck.lean --sysroot DIR --trailing FILE --out STAMP Module ...
(`LEAN_PATH` holds the proof modules' and their dependencies' `.olean` directories.)
-/

open Lean

structure Arguments where
  sysroot : System.FilePath := "."
  trailing : System.FilePath := "Proofs/Trailing.txt"
  out : System.FilePath := "axioms.stamp"
  modules : Array Name := #[]

partial def parseArguments (args : List String) (acc : Arguments := {}) : Except String Arguments :=
  match args with
  | [] => .ok acc
  | "--sysroot" :: v :: rest => parseArguments rest { acc with sysroot := v }
  | "--trailing" :: v :: rest => parseArguments rest { acc with trailing := v }
  | "--out" :: v :: rest => parseArguments rest { acc with out := v }
  | m :: rest =>
    if m.startsWith "--" then .error s!"unknown option {m}"
    else parseArguments rest { acc with modules := acc.modules.push m.toName }

def standardAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

unsafe def main (argv : List String) : IO UInt32 := do
  let args ← match parseArguments argv with
    | .ok a => pure a
    | .error e => throw <| IO.userError e
  if args.modules.isEmpty then
    IO.eprintln "AxiomCheck: no proof modules given"
    return 1
  initSearchPath args.sysroot
  let env ← importModules (args.modules.map fun m => { module := m }) {}
  let trailing := (← IO.FS.lines args.trailing).filter (· ≠ "") |>.map String.toName
  let mut checked : Array Name := #[]
  let mut failures : Array String := #[]
  for (name, info) in env.constants.toList do
    let some idx := env.getModuleIdxFor? name | continue
    unless args.modules.contains env.header.moduleNames[idx.toNat]! do continue
    let .thmInfo _ := info | continue
    let (axioms, _) ← (collectAxioms name : CoreM (Array Name)).toIO
      { fileName := "<AxiomCheck>", fileMap := default } { env := env }
    checked := checked.push name
    let extra := axioms.toList.filter (fun a => !standardAxioms.contains a)
    if !extra.isEmpty && !trailing.contains name then
      failures := failures.push s!"{name}: uses {extra}"
  if checked.isEmpty then
    IO.eprintln s!"AxiomCheck: no theorems in {args.modules}"
    return 1
  if !failures.isEmpty then
    for f in failures do IO.eprintln s!"AxiomCheck: {f}"
    return 1
  let lines := checked.qsort (fun a b => a.toString < b.toString) |>.map (·.toString)
  IO.FS.writeFile args.out (String.intercalate "\n" lines.toList ++ "\n")
  IO.println s!"AxiomCheck: {checked.size} theorems use only the standard axioms"
  return 0
