import Bindings.Generator

/-!
Writes the bindings of the spec named by `--spec`, a `Bindings.BindingSpec` constant of the module `--spec-module`
(`Bindings/Generator.lean`); without them, the core's (`Bindings.spec` of `Bindings.Spec`, as `generate-swiftpm.sh`
runs it).

usage: lean --run Bindings/Main.lean --sysroot DIR [--spec-module M --spec N] --out-lean FILE --out-c FILE --out-h FILE
         --out-swift FILE
(`LEAN_PATH` holds the compiled spec module and everything it imports.)
-/

open Lean Meta Bindings

def option (args : List String) (name : String) : Option String :=
  match args.dropWhile (· ≠ name) with
  | _ :: v :: _ => some v
  | _ => none

unsafe def main (argv : List String) : IO UInt32 := do
  let some sysroot := option argv "--sysroot" | throw <| IO.userError "--sysroot is required"
  let specModule := (option argv "--spec-module").getD "Bindings.Spec"
  let specName := (option argv "--spec").getD "Bindings.spec"
  let some outLean := option argv "--out-lean" | throw <| IO.userError "--out-lean is required"
  let some outC := option argv "--out-c" | throw <| IO.userError "--out-c is required"
  let some outH := option argv "--out-h" | throw <| IO.userError "--out-h is required"
  let some outSwift := option argv "--out-swift" | throw <| IO.userError "--out-swift is required"
  initSearchPath sysroot
  enableInitializersExecution
  let env ← importModules #[{ module := specModule.toName }] {} (loadExts := true)
  let spec ← match env.evalConstCheck BindingSpec {} ``BindingSpec specName.toName with
    | .ok spec => pure spec
    | .error e => throw <| IO.userError s!"--spec {specName}: {e}"
  let headerName := (System.FilePath.mk outH).fileName.getD "SyncCoreBindings.h"
  let ((leanText, header, cText, swiftText), _) ← (do
      let m ← model spec
      let (leanText, exports) := renderLean m
      let (header, cText) := renderC m exports headerName
      return (leanText, header, cText, renderSwift m) : MetaM _).run' {} {} |>.toIO
    { fileName := "<Bindings>", fileMap := default } { env := env }
  IO.FS.writeFile outLean leanText
  IO.FS.writeFile outH header
  IO.FS.writeFile outC cText
  IO.FS.writeFile outSwift swiftText
  IO.println s!"Bindings: {spec.toLean.size + spec.toSwift.size} types, {spec.functions.size} functions"
  return 0
