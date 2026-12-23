import Lean

/-!
The shaker: the one initializer of the standard library the app runs.

Lean's module initializers would set every constant of every imported module (the whole of `Init` stays alive,
1.74 MB in the app). Instead, the package's own C calls `lean_sync_core_stdlib_init`, which sets only the
standard-library constants that code reachable from the roots can read.

- Roots: every IR declaration of the package's modules, and every declaration whose export name the runtime calls
  (`third-party/lean-runtime/runtime_lean_exports.txt`).
- Reachability: over the compiled IR (`.ir`), following every constant a function body calls or partially applies.
- What a module's initializer sets, and in which order, is read from that module's generated C (its
  `l_X = _init_l_X();` lines): that is the emitter's own decision, not a copy of its rules. The IR and the C are
  joined by the emitter's own naming (`getExportNameFor?`, else `getSymbolStem`).
- A reachable constant that the initializer sets by running IO (`l_X = lean_io_result_get_value(res);`) is not
  supported: the shaker fails naming it.

usage: lean --run Tools/Shaker.lean --sysroot DIR --modules M1,M2 --runtime-exports FILE --stdlib-c DIR
         [--extra-imports A,B] (--out-c FILE --out-list FILE | --check-names FILE)

(`--extra-imports`: modules imported besides the package's, for `--check-names` over the whole closure.)

`--check-names` writes, for every standard-library module, each constant its initializer sets that no IR
declaration of that module names, and fails if there is any (the join the shaker relies on).
-/

open Lean Lean.IR

structure Arguments where
  sysroot : System.FilePath := "."
  modules : Array Name := #[]
  runtimeExports : System.FilePath := ""
  stdlibC : System.FilePath := ""
  outC : Option System.FilePath := none
  outList : Option System.FilePath := none
  checkNames : Option System.FilePath := none
  extraImports : Array Name := #[]

partial def parseArguments (args : List String) (acc : Arguments := {}) : Except String Arguments :=
  match args with
  | [] => .ok acc
  | "--sysroot" :: v :: rest => parseArguments rest { acc with sysroot := v }
  | "--modules" :: v :: rest =>
    parseArguments rest { acc with modules := (v.splitOn ",").filter (· ≠ "") |>.map String.toName |>.toArray }
  | "--runtime-exports" :: v :: rest => parseArguments rest { acc with runtimeExports := v }
  | "--stdlib-c" :: v :: rest => parseArguments rest { acc with stdlibC := v }
  | "--out-c" :: v :: rest => parseArguments rest { acc with outC := some v }
  | "--out-list" :: v :: rest => parseArguments rest { acc with outList := some v }
  | "--check-names" :: v :: rest => parseArguments rest { acc with checkNames := some v }
  | "--extra-imports" :: v :: rest =>
    parseArguments rest { acc with extraImports := (v.splitOn ",").filter (· ≠ "") |>.map String.toName |>.toArray }
  | a :: _ => .error s!"unknown argument {a}"

/-- The IR declarations of a module: the `.ir` file's (full bodies) and the `.olean`'s (meta closure, externs). -/
def moduleDecls (env : Environment) (idx : ModuleIdx) : Array Decl :=
  declMapExt.getModuleIREntries env idx ++ declMapExt.getModuleEntries env idx

def findDecl (env : Environment) (name : Name) : Option Decl :=
  match env.getModuleIdxFor? name with
  | some idx => (declMapExt.getModuleIREntries env idx).find? (·.name == name)
      <|> (declMapExt.getModuleEntries env idx).find? (·.name == name)
  | none => findEnvDecl env name

/-- The C name the emitter gives a declaration (`Lean.Compiler.LCNF.toCName`). -/
def cName (env : Environment) (name : Name) : String :=
  match getExportNameFor? env name with
  | some (.str .anonymous s) => s
  | _ => getSymbolStem env name

partial def bodyConstants (b : FnBody) (acc : Array Name := #[]) : Array Name :=
  match b with
  | .vdecl _ _ e k =>
    let acc := match e with
      | .fap c _ => acc.push c
      | .pap c _ => acc.push c
      | _ => acc
    bodyConstants k acc
  | .jdecl _ _ v k => bodyConstants k (bodyConstants v acc)
  | .case _ _ _ alts => alts.foldl (fun acc alt => bodyConstants alt.body acc) acc
  | .ret _ | .jmp _ _ | .unreachable => acc
  | b => bodyConstants b.body acc

/-- Every declaration reachable from `roots` through function bodies. -/
partial def reachable (env : Environment) (roots : Array Name) : NameSet := Id.run do
  let mut seen : NameSet := {}
  let mut stack := roots.toList
  while true do
    match stack with
    | [] => break
    | n :: rest =>
      stack := rest
      if seen.contains n then continue
      seen := seen.insert n
      if let some (.fdecl _ _ _ body _) := findDecl env n then
        stack := (bodyConstants body).toList ++ stack
  return seen

/-- One constant a module's initializer sets: its C name and type, and whether it is set by running IO. -/
structure Assignment where
  symbol : String
  cType : String
  byIO : Bool

/-- The C declaration line of `symbol` (`LEAN_EXPORT <type> <symbol>;`): its type. -/
def declaredType (lines : Array String) (symbol : String) : Option String :=
  lines.findSome? fun line =>
    let line := (line.dropPrefix? "LEAN_EXPORT ").map (·.toString) |>.getD line
    if line.endsWith s!" {symbol};" then
      some (line.dropEnd (symbol.length + 2)).toString
    else none

/-- The constants a module's initializers set, in order, read from its generated C. -/
def initializerAssignments (text : String) : Array Assignment := Id.run do
  let lines := (text.splitOn "\n").toArray
  let mut result := #[]
  for line in lines do
    if let [lhs, rhs] := line.splitOn " = " then
      let rhs := rhs.trimAscii.toString
      let isIdent := lhs.all (fun c => c.isAlphanum || c == '_') && !lhs.isEmpty
      if isIdent && rhs == s!"_init_{lhs}();" then
        result := result.push { symbol := lhs, cType := (declaredType lines lhs).getD "lean_object*", byIO := false }
      else if isIdent && (rhs.startsWith "lean_io_result_get_value(res)" ||
          (rhs.startsWith "lean_unbox" && (rhs.splitOn "lean_io_result_get_value(res)").length > 1)) then
        result := result.push { symbol := lhs, cType := (declaredType lines lhs).getD "lean_object*", byIO := true }
  return result

def stdlibCFile (args : Arguments) (module : Name) : System.FilePath :=
  args.stdlibC / s!"{module}.c"

def initializerC (selected : Array Assignment) : String := Id.run do
  let mut out := "// Generated by submodules/TelegramCore/SyncCore/Tools/Shaker.lean: the standard-library constants that\n"
  out := out ++ "// code reachable from the sync core can read, set in the order their module initializers would set them.\n"
  out := out ++ "#include <lean/lean.h>\n\n"
  for a in selected do
    out := out ++ s!"extern {a.cType} {a.symbol};\n{a.cType} _init_{a.symbol}(void);\n"
  out := out ++ "\nstatic bool g_lean_sync_core_stdlib_initialized = false;\n\n"
  out := out ++ "lean_object* lean_sync_core_stdlib_init(uint8_t builtin) {\n"
  out := out ++ "    (void)builtin;\n"
  out := out ++ "    if (g_lean_sync_core_stdlib_initialized) return lean_io_result_mk_ok(lean_box(0));\n"
  out := out ++ "    g_lean_sync_core_stdlib_initialized = true;\n"
  for a in selected do
    out := out ++ s!"    {a.symbol} = _init_{a.symbol}();\n"
    if a.cType == "lean_object*" then
      out := out ++ s!"    lean_mark_persistent({a.symbol});\n"
  out := out ++ "    return lean_io_result_mk_ok(lean_box(0));\n}\n"
  return out

unsafe def main (argv : List String) : IO UInt32 := do
  let args ← match parseArguments argv with
    | .ok a => pure a
    | .error e => throw <| IO.userError e
  initSearchPath args.sysroot
  enableInitializersExecution
  let imports := (args.modules ++ args.extraImports).map fun m => { module := m }
  let env ← importModules imports {} (loadExts := true)
  let packageModules := args.modules
  let stdlibModules := env.header.moduleNames.filter (!packageModules.contains ·)

  if let some checkPath := args.checkNames then
    let mut problems : Array String := #[]
    let mut checked := 0
    for module in stdlibModules do
      let some idx := env.getModuleIdx? module | continue
      let path := stdlibCFile args module
      unless ← path.pathExists do continue
      let names : Std.HashSet String := (moduleDecls env idx).foldl (init := {}) fun s d => s.insert (cName env d.name)
      for a in initializerAssignments (← IO.FS.readFile path) do
        checked := checked + 1
        unless names.contains a.symbol do
          problems := problems.push s!"{module}: {a.symbol} has no IR declaration"
    IO.FS.writeFile checkPath (String.intercalate "\n" (problems.toList ++ [s!"checked {checked}"]) ++ "\n")
    if checked == 0 then
      IO.eprintln "Shaker: no initializer assignments found in the standard library's C"
      return 1
    if !problems.isEmpty then
      for p in problems do IO.eprintln s!"Shaker: {p}"
      return 1
    IO.println s!"Shaker: {checked} initializer constants all name an IR declaration"
    return 0

  let runtimeExports : Std.HashSet String :=
    (← IO.FS.lines args.runtimeExports).foldl (init := {}) fun s l => if l.isEmpty then s else s.insert l
  let mut roots : Array Name := #[]
  for module in env.header.moduleNames do
    let some idx := env.getModuleIdx? module | continue
    for d in moduleDecls env idx do
      if packageModules.contains module then
        roots := roots.push d.name
      else if let some (.str .anonymous s) := getExportNameFor? env d.name then
        if runtimeExports.contains s then roots := roots.push d.name
  let live := reachable env roots
  let liveC : Std.HashSet String := live.foldl (init := {}) fun s n => s.insert (cName env n)

  let mut selected : Array Assignment := #[]
  let mut unsupported : Array String := #[]
  for module in stdlibModules do
    let path := stdlibCFile args module
    unless ← path.pathExists do continue
    for a in initializerAssignments (← IO.FS.readFile path) do
      if liveC.contains a.symbol then
        if a.byIO then unsupported := unsupported.push s!"{module}: {a.symbol}"
        else selected := selected.push a
  if !unsupported.isEmpty then
    for u in unsupported do IO.eprintln s!"Shaker: reachable constant initialized by IO (unsupported): {u}"
    return 1
  let some outC := args.outC | throw <| IO.userError "--out-c is required"
  let some outList := args.outList | throw <| IO.userError "--out-list is required"
  IO.FS.writeFile outC (initializerC selected)
  IO.FS.writeFile outList (String.join (selected.toList.map (·.symbol ++ "\n")))
  IO.println s!"Shaker: {roots.size} roots, {live.size} reachable declarations, {selected.size} constants to initialize, 0 initialized by IO"
  return 0
