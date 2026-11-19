/-!
The host's content as Lean holds it (design section 4): an opaque handle to a Swift object, which Lean hands back but
never looks inside. The account machine (`SyncCore/Account/`) is generic in its content and crosses the bindings at
`H := Handle` (`SyncCore/Account/Host.lean`).
-/

namespace SyncCore

/-- A Swift object Lean holds and hands back but never looks inside: a Lean external object whose finalizer releases
the Swift object (`Host/lean_sync_core_host.c`). -/
opaque HandlePointed : NonemptyType
def Handle : Type := HandlePointed.type
instance : Nonempty Handle := HandlePointed.property

/-- A handle to no Swift object, so that `Handle` has a default (generated accessors are total). -/
@[extern "lean_sync_core_handle_null"]
opaque Handle.null : Unit → Handle

instance : Inhabited Handle := ⟨Handle.null ()⟩

end SyncCore
