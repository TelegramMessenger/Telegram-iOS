import Lean

/-!
The bindings generator: from the spec (`Bindings/Spec.lean`), the four files through which Swift calls the core.

- A Lean module of `@[export sync_core_lean_…]` wrappers, compiled with the package: constructors of the types Swift
  builds, tag and field readers of the types Swift reads, array helpers, and the functions.
- A C file of `sync_core_…` wrappers around them (it alone includes `lean.h`): a nullary function gets its `Unit`
  argument there, and a pair result is split into a return value and an out-parameter.
- The C header Swift imports: those wrappers, with `void *` for every Lean object.
- The Swift wrappers: a Swift type per spec'd type, and a function per spec'd function.

Ownership: every function takes owned Lean objects and returns owned ones (Lean's default for exports); a Swift
wrapper increments an object it keeps before passing it. `Nat` crosses as `uint64_t` (a `Nat` ≥ 2^64 is truncated).
-/

open Lean Meta

namespace Bindings

structure FunctionSpec where
  name : Name
  /-- Swift argument labels from the Lean binder names; otherwise unlabeled (`_`). -/
  labeled : Bool := true
  deriving Inhabited

structure BindingSpec where
  /-- Modules the generated Lean module imports. -/
  imports : Array Name
  /-- Types Swift builds (constructors). -/
  toLean : Array Name
  /-- Types Swift reads (tags and fields). -/
  toSwift : Array Name
  /-- Types Swift holds without reading: a Swift class owns the object. -/
  opaqueRefs : Array Name
  /-- The type of opaque Swift objects (an external object): `AnyObject` in Swift. -/
  handle : Name
  /-- The type every parameter of a spec'd type is instantiated at (the core's: `SyncCore.Handle`); a type with
  parameters crosses only applied to it. -/
  typeArgument : Name := .anonymous
  functions : Array FunctionSpec
  exportModule : Name := `SyncCoreExport
  swiftPrefix : String := "SyncCore"
  cPrefix : String := "sync_core"
  /-- The generated Swift's imports: the C module of the header, and of the host functions it calls. -/
  swiftImport : String := "internal import LeanSyncCoreC"
  /-- What each generated Swift function runs first. -/
  swiftInitializer : String := "LeanSyncCore.ensureInitialized()"

inductive Ty where
  | nat
  /-- Crosses as `int64_t` (`Int64` in Lean's exports, whose C type is `uint64_t`); a value outside it wraps. -/
  | int
  | bool
  | uint (bits : Nat)
  | string
  | handle
  | unit
  | array (elem : Ty)
  /-- An inductive whose constructors have no fields: crosses as its constructor index (`uint8_t`). -/
  | enum (n : Name)
  /-- A structure or inductive Swift builds or reads: an object. `args` are the spec's `typeArgument`, once per
  parameter of `n` (none for a type without parameters). -/
  | value (n : Name) (args : Array Name)
  /-- An object Swift holds and never reads. -/
  | opaqueRef (n : Name) (args : Array Name)
  /-- Only as a function's result: two objects. -/
  | pair (a b : Ty)
  /-- An object (`none` or `some`), built and read through `option_<T>_…` helpers; `T?` in Swift. -/
  | option (elem : Ty)
  deriving Inhabited, BEq, Repr

/-- Namespaces whose types take a prefix in Swift and in the export symbols: the channel domain's `Input` is
`ChannelInput` beside the account's `Input`. A type whose name already starts with the prefix keeps it
(`ChannelGroup`). -/
def namespacePrefixes : List (Name × String) :=
  [(`SyncCore.Channels, "Channel"), (`SyncCore.ChatList, "ChatList"), (`SyncCore.History, "History"),
    (`SyncCore.TopicList, "TopicList"), (`SyncCore.ReadState, "ReadState"), (`SyncCore.Counters, "Counters"), (`SyncCore.Outbox, "Outbox"),
    (`SyncCore.Priority, "Priority"), (`SyncCore.Refs, "Refs"), (`SyncCore.Refresh, "Refresh"), (`SyncCore.One, "One"),
    (`SyncCore.Sync, "Sync"), (`SyncCore.Writes, "Writes")]

/-- Types named outright, where the prefix would make a clash: the channel machine's `State` beside `ChannelState`. -/
def renamedTypes : List (Name × String) :=
  [(`SyncCore.Channels.State, "ChannelMachine"), (`SyncCore.ChatList.State, "ChatListMachine"),
    (`SyncCore.History.State, "HistoryMachine"),
    (`SyncCore.TopicList.State, "TopicListMachine"), (`SyncCore.ReadState.State, "ReadStateMachine"), (`SyncCore.Counters.State, "CountersMachine"),
    (`SyncCore.Outbox.State, "OutboxMachine"), (`SyncCore.Priority.State, "PriorityMachine"),
    (`SyncCore.Refs.State, "RefsMachine"), (`SyncCore.Refresh.State, "RefreshMachine"),
    (`SyncCore.One.State, "OneMachine")]

def shortName (n : Name) : String :=
  match renamedTypes.lookup n with
  | some s => s
  | none =>
    let s := n.getString!
    match namespacePrefixes.lookup n.getPrefix with
    | some p => if s.startsWith p then s else p ++ s
    | none => s

def isEnum (n : Name) : MetaM Bool := do
  let ind ← getConstInfoInduct n
  ind.ctors.allM fun c => do return (← getConstInfoCtor c).numFields == 0

partial def classify (spec : BindingSpec) (e : Expr) : MetaM Ty := do
  let e ← instantiateMVars e
  let fn := e.getAppFn
  let args := e.getAppArgs
  match fn.constName?, args.size with
  | some ``Nat, 0 => return .nat
  | some ``Int, 0 => return .int
  | some ``Bool, 0 => return .bool
  | some ``UInt8, 0 => return .uint 8
  | some ``UInt16, 0 => return .uint 16
  | some ``UInt32, 0 => return .uint 32
  | some ``UInt64, 0 => return .uint 64
  | some ``String, 0 => return .string
  | some ``Unit, 0 => return .unit
  | some ``PUnit, 1 => return .unit
  | some ``Array, 1 => return .array (← classify spec args[0]!)
  | some ``Option, 1 => return .option (← classify spec args[0]!)
  | some ``Prod, 2 => return .pair (← classify spec args[0]!) (← classify spec args[1]!)
  | some n, 0 =>
    if n == spec.handle then return .handle
    if spec.opaqueRefs.contains n then return .opaqueRef n #[]
    if spec.toLean.contains n || spec.toSwift.contains n then
      return if ← isEnum n then .enum n else .value n #[]
    throwError "Bindings: {n} is not in the binding spec"
  -- A type with parameters crosses only applied to the spec's `typeArgument`, every parameter alike.
  | some n, k =>
    unless spec.typeArgument != .anonymous && args.all (·.isConstOf spec.typeArgument) do
      throwError "Bindings: unsupported type {e}"
    let applied := Array.replicate k spec.typeArgument
    if spec.opaqueRefs.contains n then return .opaqueRef n applied
    if spec.toLean.contains n || spec.toSwift.contains n then return .value n applied
    throwError "Bindings: {n} is not in the binding spec"
  | _, _ => throwError "Bindings: unsupported type {e}"

structure Field where
  name : String
  ty : Ty
  /-- A `List` field: it crosses as an array (`ty` is `.array`), converted at the constructor and the reader. -/
  list : Bool := false
  deriving Inhabited

structure Ctor where
  name : Name
  fields : Array Field
  deriving Inhabited

/-- A spec'd type's constructors and their fields, its parameters instantiated at the spec's `typeArgument`. -/
def constructors (spec : BindingSpec) (n : Name) : MetaM (Array Ctor) := do
  let ind ← getConstInfoInduct n
  if ind.numParams > 0 && spec.typeArgument == .anonymous then
    throwError "Bindings: {n} has parameters and the spec has no typeArgument"
  ind.ctors.toArray.mapM fun c => do
    let info ← getConstInfoCtor c
    let type ← instantiateForall info.type (Array.replicate info.numParams (mkConst spec.typeArgument))
    forallTelescopeReducing type fun xs _ => do
      let fields ← xs.mapM fun x => do
        let decl ← x.fvarId!.getDecl
        let type ← instantiateMVars decl.type
        if type.isAppOfArity ``List 1 then
          return { name := decl.userName.toString, ty := .array (← classify spec type.appArg!), list := true : Field }
        return { name := decl.userName.toString, ty := ← classify spec type : Field }
      return { name := c, fields }

structure Param where
  name : String
  ty : Ty
  deriving Inhabited

structure Function where
  spec : FunctionSpec
  params : Array Param
  result : Ty
  deriving Inhabited

def function (spec : BindingSpec) (f : FunctionSpec) : MetaM Function := do
  let info ← getConstInfo f.name
  forallTelescopeReducing info.type fun xs ret => do
    let params ← xs.mapM fun x => do
      let decl ← x.fvarId!.getDecl
      return { name := decl.userName.toString, ty := ← classify spec decl.type : Param }
    return { spec := f, params, result := ← classify spec ret }

/-! ## Rendering -/

/-- A type's Lean name, applied to `args` (`(Account.Input SyncCore.Handle)`). -/
def applied (n : Name) (args : Array Name) : String :=
  if args.isEmpty then n.toString else "(" ++ " ".intercalate (n.toString :: args.toList.map Name.toString) ++ ")"

def leanType : Ty → String
  | .nat => "Nat" | .int => "Int" | .bool => "Bool" | .uint b => s!"UInt{b}" | .string => "String" | .unit => "Unit"
  | .handle => "SyncCore.Handle"
  | .array t => s!"(Array {leanType t})"
  | .option t => s!"(Option {leanType t})"
  | .enum n => n.toString
  | .value n args | .opaqueRef n args => applied n args
  | .pair a b => s!"({leanType a} × {leanType b})"

/-- The type of an export's parameter or result: scalars cross unboxed. -/
def abiLeanType : Ty → String
  | .nat => "UInt64" | .int => "Int64" | .bool => "UInt8" | .enum _ => "UInt8"
  | t => leanType t

/-- The C type of a Lean export's parameter or result (Lean's own: `Int64` is a `uint64_t` there). -/
def cType : Ty → String
  | .nat => "uint64_t" | .int => "uint64_t" | .bool => "uint8_t" | .enum _ => "uint8_t" | .uint b => s!"uint{b}_t"
  | _ => "lean_object*"

/-- The C type the header shows Swift: `void *` for objects, `int64_t` for an `Int`. -/
def headerType (t : Ty) : String :=
  match t with
  | .int => "int64_t"
  | _ =>
    let c := cType t
    if c == "lean_object*" then "void *" else c

/-- From an export's parameter to the Lean value. -/
def fromAbi (t : Ty) (x : String) : String :=
  match t with
  | .nat => s!"{x}.toNat"
  | .int => s!"{x}.toInt"
  | .bool => s!"({x} != 0)"
  | .enum n => s!"(enumOfIndex_{n.toString.replace "." "_"} {x})"
  | _ => x

/-- From the Lean value to an export's result. -/
def toAbi (t : Ty) (x : String) : String :=
  match t with
  | .nat => s!"({x}).toUInt64"
  | .int => s!"({x}).toInt64"
  | .bool => s!"(if {x} then (1 : UInt8) else 0)"
  | .enum n => s!"(indexOfEnum_{n.toString.replace "." "_"} ({x}))"
  | _ => x

def swiftTypeName (spec : BindingSpec) (n : Name) : String := spec.swiftPrefix ++ shortName n

partial def swiftType (spec : BindingSpec) : Ty → String
  | .nat => "UInt64" | .int => "Int64" | .bool => "Bool" | .uint b => s!"UInt{b}" | .string => "String"
  | .unit => "Void"
  | .handle => "AnyObject"
  | .array t => s!"[{swiftType spec t}]"
  | .option t => s!"{swiftType spec t}?"
  | .enum n | .value n _ => swiftTypeName spec n
  | .opaqueRef n _ => swiftTypeName spec n ++ "Ref"
  | .pair a b => s!"({swiftType spec a}, {swiftType spec b})"

/-- The name an element type gives its array and option helpers (`array_<name>_…`, `option_<name>_…`). -/
def arrayElemName : Ty → String
  | .nat => "Nat" | .int => "Int" | .bool => "Bool" | .uint b => s!"UInt{b}" | .string => "String"
  | .handle => "Handle"
  | .enum n | .value n _ | .opaqueRef n _ => shortName n
  | .option t => s!"Option{arrayElemName t}"
  | .array t => s!"Array{arrayElemName t}"
  | _ => "Unsupported"

def lowerFirst (s : String) : String :=
  match s.toList with
  | c :: rest => String.ofList (c.toLower :: rest)
  | [] => s

def upperFirst (s : String) : String :=
  match s.toList with
  | c :: rest => String.ofList (c.toUpper :: rest)
  | [] => s

/-- The arrays a spec needs helpers for: built by Swift (`empty`/`push`) or read by Swift (`size`/`get`). -/
structure ArrayUse where
  elem : Ty
  build : Bool
  read : Bool
  deriving Inhabited

def noteArray (uses : Array ArrayUse) (elem : Ty) (build read : Bool) : Array ArrayUse :=
  match uses.findIdx? (·.elem == elem) with
  | some i => uses.modify i fun u => { u with build := u.build || build, read := u.read || read }
  | none => uses.push { elem, build, read }

partial def collectArrays (uses : Array ArrayUse) (t : Ty) (build : Bool) : Array ArrayUse :=
  match t with
  | .array e => collectArrays (noteArray uses e build (!build)) e build
  | .option e => collectArrays uses e build
  | .pair a b => collectArrays (collectArrays uses a build) b build
  | _ => uses

/-- The options a spec needs helpers for, as `collectArrays` finds arrays (`ArrayUse.elem` is the wrapped type). -/
partial def collectOptions (uses : Array ArrayUse) (t : Ty) (build : Bool) : Array ArrayUse :=
  match t with
  | .option e => collectOptions (noteArray uses e build (!build)) e build
  | .array e => collectOptions uses e build
  | .pair a b => collectOptions (collectOptions uses a build) b build
  | _ => uses

structure Model where
  spec : BindingSpec
  toLean : Array (Name × Bool × Array Ctor)   -- type, isEnum, constructors
  toSwift : Array (Name × Bool × Array Ctor)
  functions : Array Function
  arrays : Array ArrayUse
  options : Array ArrayUse
  /-- Each spec'd type with its arguments (`typeArgument` once per parameter). -/
  typeArgs : Array (Name × Array Name)

def Model.argsOf (m : Model) (n : Name) : Array Name :=
  ((m.typeArgs.find? (·.1 == n)).map (·.2)).getD #[]

/-- A spec'd type's name as the generated Lean module writes it, applied to its arguments. -/
def Model.appliedName (m : Model) (n : Name) : String := applied n (m.argsOf n)

/-- The spec's types, each once, in spec order: a type listed both ways gets one Swift type and one index conversion. -/
def Model.types (m : Model) : Array (Name × Bool × Array Ctor) :=
  (m.toLean ++ m.toSwift).foldl (init := #[]) fun acc t =>
    if acc.any (·.1 == t.1) then acc else acc.push t

/-- Two spec'd types with one short name would get one Swift name: the spec is refused, naming both. -/
def checkSwiftNames (spec : BindingSpec) : MetaM Unit := do
  let names := (spec.toLean ++ spec.toSwift ++ spec.opaqueRefs).foldl (init := #[]) fun acc n =>
    if acc.contains n then acc else acc.push n
  for a in names do
    for b in names do
      if a != b && shortName a == shortName b then
        throwError "Bindings: {a} and {b} would both be {spec.swiftPrefix}{shortName a} in Swift"

def model (spec : BindingSpec) : MetaM Model := do
  checkSwiftNames spec
  let describeType (n : Name) : MetaM (Name × Bool × Array Ctor) := do
    return (n, ← isEnum n, ← constructors spec n)
  let toLean ← spec.toLean.mapM describeType
  let toSwift ← spec.toSwift.mapM describeType
  let functions ← spec.functions.mapM (function spec)
  let mut arrays : Array ArrayUse := #[]
  let mut options : Array ArrayUse := #[]
  for (_, _, ctors) in toLean do
    for c in ctors do for f in c.fields do
      arrays := collectArrays arrays f.ty true
      options := collectOptions options f.ty true
  for (_, _, ctors) in toSwift do
    for c in ctors do for f in c.fields do
      arrays := collectArrays arrays f.ty false
      options := collectOptions options f.ty false
  for f in functions do
    for p in f.params do
      arrays := collectArrays arrays p.ty true
      options := collectOptions options p.ty true
    arrays := collectArrays arrays f.result false
    options := collectOptions options f.result false
  let typeArgs ← (spec.toLean ++ spec.toSwift ++ spec.opaqueRefs).mapM fun n => do
    return (n, Array.replicate (← getConstInfoInduct n).numParams spec.typeArgument)
  return { spec, toLean, toSwift, functions, arrays, options, typeArgs }

/-- A Lean export: its C name, parameters and result. `nullary`: the export takes a `Unit` its C wrapper supplies. -/
structure Export where
  cName : String
  params : Array (String × Ty)
  result : Ty
  nullary : Bool := false
  deriving Inhabited

def leanExportName (m : Model) (s : String) : String := s!"{m.spec.cPrefix}_lean_{s}"
def wrapperName (m : Model) (s : String) : String := s!"{m.spec.cPrefix}_{s}"

def enumCtorIndex (ctors : Array Ctor) (c : Ctor) : Nat := (ctors.findIdx? (·.name == c.name)).getD 0

/-- The Lean module and the list of its exports (for the C wrappers). -/
def renderLean (m : Model) : String × Array (String × Export) := Id.run do
  let mut out := "-- Generated by Bindings/Main.lean from Bindings/Spec.lean. Do not edit.\n"
  for i in m.spec.imports do out := out ++ s!"import {i}\n"
  out := out ++ s!"\nnamespace {m.spec.exportModule}\n\n"
  let mut exports : Array (String × Export) := #[]
  -- Enum index conversions, both ways.
  for (n, isEnumType, ctors) in m.types do
    if isEnumType then
      let id := n.toString.replace "." "_"
      out := out ++ s!"def indexOfEnum_{id} : {n} → UInt8\n"
      for c in ctors do out := out ++ s!"  | {c.name} => {enumCtorIndex ctors c}\n"
      out := out ++ s!"\ndef enumOfIndex_{id} (i : UInt8) : {n} :=\n  match i.toNat with\n"
      for c in ctors do
        if enumCtorIndex ctors c + 1 < ctors.size then
          out := out ++ s!"  | {enumCtorIndex ctors c} => {c.name}\n"
        else
          out := out ++ s!"  | _ => {c.name}\n"
      out := out ++ "\n"
  -- Constructors of the types Swift builds.
  for (n, isEnumType, ctors) in m.toLean do
    if isEnumType then continue
    for c in ctors do
      let s := s!"mk_{shortName n}_{shortName c.name}"
      -- A constructor without fields takes a `Unit` (its C wrapper supplies it): a parameterless `@[export]` would be
      -- a global constant, not a function.
      let params := if c.fields.isEmpty then #["(_ : Unit)"] else c.fields.map fun f => s!"({f.name} : {abiLeanType f.ty})"
      let args := c.fields.map fun f => if f.list then s!"{f.name}.toList" else fromAbi f.ty f.name
      out := out ++ s!"@[export {leanExportName m s}]\ndef {s} {" ".intercalate params.toList} : {m.appliedName n} :=\n  {c.name} {" ".intercalate args.toList}\n\n"
      exports := exports.push (s, if c.fields.isEmpty then
          { cName := leanExportName m s, params := #[("unit", .unit)], result := .value n (m.argsOf n), nullary := true }
        else { cName := leanExportName m s, params := c.fields.map (fun f => (f.name, f.ty)), result := .value n (m.argsOf n) })
  -- Tags and fields of the types Swift reads.
  for (n, isEnumType, ctors) in m.toSwift do
    if isEnumType then continue
    let tag := s!"tag_{shortName n}"
    out := out ++ s!"@[export {leanExportName m tag}]\ndef {tag} (x : {m.appliedName n}) : UInt32 :=\n  match x with\n"
    for c in ctors do out := out ++ s!"  | {c.name} .. => {enumCtorIndex ctors c}\n"
    out := out ++ "\n"
    exports := exports.push (tag, { cName := leanExportName m tag, params := #[("x", .value n (m.argsOf n))], result := .uint 32 })
    for c in ctors do
      for i in [0:c.fields.size] do
        let f := c.fields[i]!
        let s := s!"get_{shortName n}_{shortName c.name}_{f.name}"
        let pattern := " ".intercalate ((List.range c.fields.size).map fun j => s!"f{j}")
        out := out ++ s!"@[export {leanExportName m s}]\ndef {s} (x : {m.appliedName n}) : {abiLeanType f.ty} :=\n  match x with\n"
        out := out ++ s!"  | {c.name} {pattern} => {if f.list then s!"f{i}.toArray" else toAbi f.ty s!"f{i}"}\n"
        if ctors.size > 1 then out := out ++ "  | _ => default\n"
        out := out ++ "\n"
        exports := exports.push (s, { cName := leanExportName m s, params := #[("x", .value n (m.argsOf n))], result := f.ty })
  -- Arrays.
  for a in m.arrays do
    let e := arrayElemName a.elem
    let lt := leanType a.elem
    if a.build then
      out := out ++ s!"@[export {leanExportName m s!"array_{e}_empty"}]\ndef array_{e}_empty (capacity : UInt64) : Array {lt} :=\n  Array.mkEmpty capacity.toNat\n\n"
      out := out ++ s!"@[export {leanExportName m s!"array_{e}_push"}]\ndef array_{e}_push (a : Array {lt}) (x : {abiLeanType a.elem}) : Array {lt} :=\n  a.push {fromAbi a.elem "x"}\n\n"
      exports := exports.push (s!"array_{e}_empty", { cName := leanExportName m s!"array_{e}_empty", params := #[("capacity", .nat)], result := .array a.elem })
      exports := exports.push (s!"array_{e}_push", { cName := leanExportName m s!"array_{e}_push", params := #[("a", .array a.elem), ("x", a.elem)], result := .array a.elem })
    if a.read then
      out := out ++ s!"@[export {leanExportName m s!"array_{e}_size"}]\ndef array_{e}_size (a : Array {lt}) : UInt64 :=\n  a.size.toUInt64\n\n"
      out := out ++ s!"@[export {leanExportName m s!"array_{e}_get"}]\ndef array_{e}_get (a : Array {lt}) (i : UInt64) : {abiLeanType a.elem} :=\n  {toAbi a.elem s!"a[i.toNat]!"}\n\n"
      exports := exports.push (s!"array_{e}_size", { cName := leanExportName m s!"array_{e}_size", params := #[("a", .array a.elem)], result := .nat })
      exports := exports.push (s!"array_{e}_get", { cName := leanExportName m s!"array_{e}_get", params := #[("a", .array a.elem), ("i", .nat)], result := a.elem })
  -- Options.
  for o in m.options do
    let e := arrayElemName o.elem
    let lt := leanType o.elem
    if o.build then
      out := out ++ s!"@[export {leanExportName m s!"option_{e}_none"}]\ndef option_{e}_none (_ : Unit) : Option {lt} :=\n  none\n\n"
      out := out ++ s!"@[export {leanExportName m s!"option_{e}_some"}]\ndef option_{e}_some (x : {abiLeanType o.elem}) : Option {lt} :=\n  some {fromAbi o.elem "x"}\n\n"
      exports := exports.push (s!"option_{e}_none", { cName := leanExportName m s!"option_{e}_none", params := #[("unit", .unit)], result := .option o.elem, nullary := true })
      exports := exports.push (s!"option_{e}_some", { cName := leanExportName m s!"option_{e}_some", params := #[("x", o.elem)], result := .option o.elem })
    if o.read then
      out := out ++ s!"@[export {leanExportName m s!"option_{e}_is_some"}]\ndef option_{e}_is_some (o : Option {lt}) : UInt8 :=\n  if o.isSome then 1 else 0\n\n"
      out := out ++ s!"@[export {leanExportName m s!"option_{e}_get"}]\ndef option_{e}_get (o : Option {lt}) : {abiLeanType o.elem} :=\n  match o with\n  | some v => {toAbi o.elem "v"}\n  | none => default\n\n"
      exports := exports.push (s!"option_{e}_is_some", { cName := leanExportName m s!"option_{e}_is_some", params := #[("o", .option o.elem)], result := .bool })
      exports := exports.push (s!"option_{e}_get", { cName := leanExportName m s!"option_{e}_get", params := #[("o", .option o.elem)], result := o.elem })
  -- Functions.
  for f in m.functions do
    let s := s!"fn_{shortName f.spec.name}"
    let params := if f.params.isEmpty then #["(_ : Unit)"] else f.params.map fun p => s!"({p.name} : {abiLeanType p.ty})"
    let args := f.params.map fun p => fromAbi p.ty p.name
    let call := s!"{f.spec.name} {" ".intercalate args.toList}"
    out := out ++ s!"@[export {leanExportName m s}]\ndef {s} {" ".intercalate params.toList} : {abiLeanType f.result} :=\n  {toAbi f.result call}\n\n"
    let cParams := if f.params.isEmpty then #[("unit", Ty.unit)] else f.params.map fun p => (p.name, p.ty)
    exports := exports.push (s, { cName := leanExportName m s, params := cParams, result := f.result })
  out := out ++ s!"end {m.spec.exportModule}\n"
  return (out, exports)

def cParamList (params : Array (String × String)) : String :=
  if params.isEmpty then "void" else ", ".intercalate (params.toList.map fun (n, t) => s!"{t} {n}")

/-- The header's (Swift-facing) signature of an export's wrapper. -/
def wrapperSignature (m : Model) (s : String) (e : Export) (f? : Option Function) : String :=
  match f? with
  | some f =>
    let params := f.params.map fun p => (p.name, headerType p.ty)
    match f.result with
    | .pair a b =>
      s!"{headerType a} {wrapperName m s}({cParamList (params.push ("second", s!"{headerType b}*"))})"
    | r => s!"{headerType r} {wrapperName m s}({cParamList params})"
  | none =>
    let params := if e.nullary then #[] else e.params.map fun (n, t) => (n, headerType t)
    s!"{headerType e.result} {wrapperName m s}({cParamList params})"

/-- A wrapper's argument as its Lean export takes it. -/
def castArg (name : String) (t : Ty) : String :=
  match t with
  | .int => s!"(uint64_t){name}"
  | _ => if cType t == "lean_object*" then s!"(lean_object*){name}" else name

/-- A Lean export's result as its wrapper returns it. -/
def castResult (t : Ty) (call : String) : String :=
  match t with
  | .int => s!"(int64_t){call}"
  | _ => call

def renderC (m : Model) (exports : Array (String × Export)) (headerName : String) : String × String := Id.run do
  let mut header := "// Generated by Bindings/Main.lean from Bindings/Spec.lean. Do not edit.\n"
  header := header ++ "// The core's C API for Swift: every Lean object is a `void *`, passed owned and returned owned.\n"
  header := header ++ "#pragma once\n#include <stdint.h>\n\n"
  let mut c := "// Generated by Bindings/Main.lean from Bindings/Spec.lean. Do not edit.\n"
  c := c ++ s!"#include <lean/lean.h>\n#include \"{headerName}\"\n\n"
  for (_, e) in exports do
    c := c ++ s!"{cType e.result} {e.cName}({cParamList (e.params.map fun (n, t) => (n, cType t))});\n"
  c := c ++ "\n"
  for (s, e) in exports do
    let f? := m.functions.find? fun f => s == s!"fn_{shortName f.spec.name}"
    let sig := wrapperSignature m s e f?
    header := header ++ sig ++ ";\n"
    match f? with
    | some f =>
      let args := if f.params.isEmpty then "lean_box(0)" else ", ".intercalate (f.params.toList.map fun p => castArg p.name p.ty)
      match f.result with
      | .pair _ _ =>
        c := c ++ s!"{sig} \{\n    lean_object *pair = {e.cName}({args});\n"
        c := c ++ "    lean_object *first = lean_ctor_get(pair, 0);\n    lean_object *rest = lean_ctor_get(pair, 1);\n"
        c := c ++ "    if (lean_is_exclusive(pair)) {\n        lean_free_object(pair);\n    } else {\n"
        c := c ++ "        lean_inc(first);\n        lean_inc(rest);\n        lean_dec(pair);\n    }\n"
        c := c ++ "    *second = rest;\n    return first;\n}\n\n"
      | r =>
        c := c ++ s!"{sig} \{\n    return {castResult r s!"{e.cName}({args})"};\n}\n\n"
    | none =>
      let args := if e.nullary then "lean_box(0)" else ", ".intercalate (e.params.toList.map fun (n, t) => castArg n t)
      c := c ++ s!"{sig} \{\n    return {castResult e.result s!"{e.cName}({args})"};\n}\n\n"
  -- Every wrapper, as an X-macro list: the budget probe expands it to keep them all (`Budget/probe.c`); the app never
  -- does, so its link keeps only what it calls.
  header := header ++ s!"\n#define {m.spec.cPrefix.toUpper}_FUNCTIONS(X) \\\n"
  for (s, _) in exports do header := header ++ s!"    X({wrapperName m s}) \\\n"
  header := header ++ "\n"
  return (header, c)

/-! ### Swift -/

/-- Swift code building an owned Lean object (or scalar) from the Swift value `x`. -/
partial def swiftToLean (m : Model) (t : Ty) (x : String) : String :=
  match t with
  | .nat | .int | .uint _ => x
  | .bool => s!"({x} ? 1 : 0)"
  | .string => s!"lean_sync_core_string_make({x})!"
  | .handle => s!"lean_sync_core_handle_make(Unmanaged.passRetained({x}).toOpaque())!"
  | .enum _ => s!"{x}.leanIndex"
  | .value _ _ => s!"{x}.makeLean()"
  | .opaqueRef _ _ => s!"\{ lean_sync_core_inc({x}.object); return {x}.object }()"
  | .array e =>
    let name := arrayElemName e
    s!"\{ () -> UnsafeMutableRawPointer in var a = {wrapperName m s!"array_{name}_empty"}(UInt64({x}.count))!; " ++
      s!"for element in {x} \{ a = {wrapperName m s!"array_{name}_push"}(a, {swiftToLean m e "element"})! }; return a }()"
  | .option e =>
    let name := arrayElemName e
    s!"\{ () -> UnsafeMutableRawPointer in if let wrapped = {x} \{ return {wrapperName m s!"option_{name}_some"}({swiftToLean m e "wrapped"})! } " ++
      s!"else \{ return {wrapperName m s!"option_{name}_none"}()! } }()"
  | _ => "fatalError(\"unsupported\")"

/-- Swift code reading the owned Lean result `x` (consuming it) into a Swift value. Temporaries are numbered by
nesting `depth`, so an inner one never shadows a name the outer expression still reads. -/
partial def swiftFromLean (m : Model) (t : Ty) (x : String) (depth : Nat := 0) : String :=
  let v := s!"value{depth}"
  match t with
  | .nat | .int | .uint _ => x
  | .bool => s!"({x} != 0)"
  | .string => s!"\{ let {v} = {x}!; defer \{ lean_sync_core_dec({v}) }; return String(cString: lean_sync_core_string_utf8({v})) }()"
  | .handle =>
    s!"\{ let {v} = {x}!; defer \{ lean_sync_core_dec({v}) }; " ++
      s!"return Unmanaged<AnyObject>.fromOpaque(lean_sync_core_handle_get({v})!).takeUnretainedValue() }()"
  | .enum n => s!"{swiftTypeName m.spec n}(leanIndex: {x})"
  | .value n _ => s!"\{ let {v} = {x}!; defer \{ lean_sync_core_dec({v}) }; return {swiftTypeName m.spec n}(leanBorrowing: {v}) }()"
  | .opaqueRef n _ => s!"{swiftTypeName m.spec n}Ref(owning: {x}!)"
  | .array e =>
    let name := arrayElemName e
    let index := s!"index{depth}"
    s!"\{ let {v} = {x}!; defer \{ lean_sync_core_dec({v}) }; lean_sync_core_inc({v}); " ++
      s!"let count = {wrapperName m s!"array_{name}_size"}({v}); " ++
      s!"return (0 ..< count).map \{ {index} in lean_sync_core_inc({v}); return {swiftFromLean m e s!"{wrapperName m s!"array_{name}_get"}({v}, {index})" (depth + 1)} } }()"
  | .option e =>
    let name := arrayElemName e
    s!"\{ () -> {swiftType m.spec e}? in let {v} = {x}!; defer \{ lean_sync_core_dec({v}) }; lean_sync_core_inc({v}); " ++
      s!"if {wrapperName m s!"option_{name}_is_some"}({v}) == 0 \{ return nil }; lean_sync_core_inc({v}); " ++
      s!"return {swiftFromLean m e s!"{wrapperName m s!"option_{name}_get"}({v})" (depth + 1)} }()"
  | _ => "fatalError(\"unsupported\")"

def swiftCase (c : Ctor) : String := lowerFirst (shortName c.name)

/-- Swift's keywords, which a declaration or a binding may use only backticked (an argument label may use them bare). -/
def swiftKeywords : List String :=
  ["associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init", "inout",
   "internal", "let", "open", "operator", "private", "precedencegroup", "protocol", "public", "rethrows", "static",
   "struct", "subscript", "typealias", "var", "break", "case", "catch", "continue", "default", "defer", "do", "else",
   "fallthrough", "for", "guard", "if", "in", "repeat", "return", "throw", "switch", "where", "while", "Any", "as",
   "await", "false", "is", "nil", "self", "Self", "super", "throws", "true", "try"]

/-- A field name as a Swift identifier. -/
def swiftIdent (name : String) : String := if swiftKeywords.contains name then "`" ++ name ++ "`" else name

def renderSwift (m : Model) : String := Id.run do
  let mut out := "// Generated by Bindings/Main.lean from Bindings/Spec.lean. Do not edit.\n"
  out := out ++ "// Swift's side of the Lean sync core: each spec'd type as a Swift type, each function as a Swift function.\n"
  out := out ++ s!"import Foundation\n{m.spec.swiftImport}\n\n"
  for (n, isEnumType, ctors) in m.types do
    let name := swiftTypeName m.spec n
    if isEnumType then
      out := out ++ s!"enum {name}: Equatable \{\n"
      for c in ctors do out := out ++ s!"    case {swiftCase c}\n"
      out := out ++ "\n    init(leanIndex: UInt8) {\n        switch leanIndex {\n"
      for c in ctors do
        if enumCtorIndex ctors c + 1 < ctors.size then
          out := out ++ s!"        case {enumCtorIndex ctors c}: self = .{swiftCase c}\n"
        else
          out := out ++ s!"        default: self = .{swiftCase c}\n"
      out := out ++ "        }\n    }\n\n    var leanIndex: UInt8 {\n        switch self {\n"
      for c in ctors do out := out ++ s!"        case .{swiftCase c}: return {enumCtorIndex ctors c}\n"
      out := out ++ "        }\n    }\n}\n\n"
    else if ctors.size == 1 then
      let c := ctors[0]!
      out := out ++ s!"struct {name} \{\n"
      for f in c.fields do out := out ++ s!"    var {swiftIdent f.name}: {swiftType m.spec f.ty}\n"
      out := out ++ "}\n\n"
    else
      out := out ++ s!"enum {name} \{\n"
      for c in ctors do
        let assoc := ", ".intercalate (c.fields.toList.map fun f => s!"{f.name}: {swiftType m.spec f.ty}")
        out := out ++ (if c.fields.isEmpty then s!"    case {swiftCase c}\n" else s!"    case {swiftCase c}({assoc})\n")
      out := out ++ "}\n\n"
  -- Building (types Swift builds).
  for (n, isEnumType, ctors) in m.toLean do
    if isEnumType then continue
    let name := swiftTypeName m.spec n
    out := out ++ s!"extension {name} \{\n    /// An owned Lean object.\n    func makeLean() -> UnsafeMutableRawPointer \{\n"
    if ctors.size == 1 then
      let c := ctors[0]!
      let args := ", ".intercalate (c.fields.toList.map fun f => swiftToLean m f.ty s!"self.{swiftIdent f.name}")
      out := out ++ s!"        return {wrapperName m s!"mk_{shortName n}_{shortName c.name}"}({args})!\n"
    else
      out := out ++ "        switch self {\n"
      for c in ctors do
        let binds := ", ".intercalate (c.fields.toList.map fun f => s!"let {swiftIdent f.name}")
        let args := ", ".intercalate (c.fields.toList.map fun f => swiftToLean m f.ty (swiftIdent f.name))
        let pattern := if c.fields.isEmpty then s!".{swiftCase c}" else s!".{swiftCase c}({binds})"
        out := out ++ s!"        case {pattern}:\n            return {wrapperName m s!"mk_{shortName n}_{shortName c.name}"}({args})!\n"
      out := out ++ "        }\n"
    out := out ++ "    }\n}\n\n"
  -- Reading (types Swift reads).
  for (n, isEnumType, ctors) in m.toSwift do
    if isEnumType then continue
    let name := swiftTypeName m.spec n
    out := out ++ s!"extension {name} \{\n    /// Reads a Lean object without consuming it.\n    init(leanBorrowing o: UnsafeMutableRawPointer) \{\n"
    let field := fun (c : Ctor) (f : Field) =>
      swiftFromLean m f.ty s!"\{ lean_sync_core_inc(o); return {wrapperName m s!"get_{shortName n}_{shortName c.name}_{f.name}"}(o) }()"
    if ctors.size == 1 then
      let c := ctors[0]!
      let args := ", ".intercalate (c.fields.toList.map fun f => s!"{f.name}: {field c f}")
      out := out ++ s!"        self.init({args})\n"
    else
      out := out ++ s!"        lean_sync_core_inc(o)\n        switch {wrapperName m s!"tag_{shortName n}"}(o) \{\n"
      for c in ctors do
        let args := ", ".intercalate (c.fields.toList.map fun f => s!"{f.name}: {field c f}")
        let value := if c.fields.isEmpty then s!".{swiftCase c}" else s!".{swiftCase c}({args})"
        if enumCtorIndex ctors c + 1 < ctors.size then
          out := out ++ s!"        case {enumCtorIndex ctors c}: self = {value}\n"
        else
          out := out ++ s!"        default: self = {value}\n"
      out := out ++ "        }\n"
    out := out ++ "    }\n}\n\n"
  -- Opaque references.
  for n in m.spec.opaqueRefs do
    let name := swiftTypeName m.spec n ++ "Ref"
    out := out ++ s!"/// Owns a Lean `{n}`; not thread-safe (callers serialize).\nfinal class {name} \{\n"
    out := out ++ "    fileprivate(set) var object: UnsafeMutableRawPointer\n\n"
    out := out ++ "    init(owning object: UnsafeMutableRawPointer) {\n        self.object = object\n    }\n\n"
    out := out ++ "    deinit {\n        lean_sync_core_dec(self.object)\n    }\n}\n\n"
  -- Functions.
  for f in m.functions do
    let s := s!"fn_{shortName f.spec.name}"
    let swiftName := lowerFirst m.spec.swiftPrefix ++ upperFirst (shortName f.spec.name)
    let params := ", ".intercalate (f.params.toList.map fun p =>
      if f.spec.labeled then s!"{p.name}: {swiftType m.spec p.ty}" else s!"_ {p.name}: {swiftType m.spec p.ty}")
    -- An opaque ref passed in and returned (alone or first of a pair) is consumed and replaced in place.
    let replaced? : Option Param := f.params.find? fun p =>
      match p.ty, f.result with
      | .opaqueRef a _, .opaqueRef b _ => a == b
      | .opaqueRef a _, .pair (.opaqueRef b _) _ => a == b
      | _, _ => false
    let args := f.params.map fun p =>
      if replaced?.any (·.name == p.name) then s!"{p.name}.object" else swiftToLean m p.ty p.name
    let resultType : String :=
      match f.result, replaced? with
      | .opaqueRef _ _, some _ => "Void"
      | .pair _ b, some _ => swiftType m.spec b
      | r, _ => swiftType m.spec r
    out := out ++ s!"func {swiftName}({params}) -> {resultType} \{\n    {m.spec.swiftInitializer}\n"
    match f.result, replaced? with
    | .pair _ b, some p =>
      out := out ++ s!"    var second: UnsafeMutableRawPointer?\n"
      out := out ++ s!"    {p.name}.object = {wrapperName m s}({", ".intercalate args.toList}, &second)!\n"
      out := out ++ s!"    return {swiftFromLean m b "second"}\n"
    | .opaqueRef _ _, some p =>
      out := out ++ s!"    {p.name}.object = {wrapperName m s}({", ".intercalate args.toList})!\n"
    | .pair a b, none =>
      out := out ++ s!"    var second: UnsafeMutableRawPointer?\n"
      out := out ++ s!"    let first = {wrapperName m s}({", ".intercalate args.toList}, &second)\n"
      out := out ++ s!"    return ({swiftFromLean m a "first"}, {swiftFromLean m b "second"})\n"
    | r, _ =>
      out := out ++ s!"    return {swiftFromLean m r s!"{wrapperName m s}({", ".intercalate args.toList})"}\n"
    out := out ++ "}\n\n"
  return out

end Bindings
