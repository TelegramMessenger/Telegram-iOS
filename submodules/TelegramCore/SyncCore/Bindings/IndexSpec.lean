import Bindings.Generator
import SyncCore.Index.Host

/-! What crosses between Postbox and the Lean index (phase C4a of the proved store): the views the rules read
(`StoreView`, `Item`, `ThreadMark`; `FillRead`, `AnchorView`, `MarkRead`, `StartView`, `ClearView`, `IdRange`; a `Space`
a move names) and the writes each decision asks of the index (`Prim`, `Space`). Postbox's own prefix (`SyncIndex`) and
start-up (`PostboxLeanIndex`); its C joins the core's in `SyncCoreC` (one runtime, one shaker pass, one budget). Module
`IndexSpec` (root Bindings/), as `ModelSpec`: Lean finds a top-level module name in the first LEAN_PATH root that has its
directory, so a second library cannot add modules under `Bindings`. -/

namespace Bindings

def indexSpec : BindingSpec := {
  imports := #[`SyncCore.Index.Host]
  toLean := #[``SyncCore.Index.StoreView, ``SyncCore.Index.Item, ``SyncCore.Index.ThreadMark, ``SyncCore.Index.Space,
    ``SyncCore.Index.IdRange, ``SyncCore.Index.FillRead, ``SyncCore.Index.AnchorView, ``SyncCore.Index.MarkRead,
    ``SyncCore.Index.StartView, ``SyncCore.Index.ClearView]
  toSwift := #[``SyncCore.Index.Prim, ``SyncCore.Index.Space]
  opaqueRefs := #[]
  handle := .anonymous
  functions := #[
    { name := ``SyncCore.Index.random },
    { name := ``SyncCore.Index.inOrder },
    { name := ``SyncCore.Index.upper },
    { name := ``SyncCore.Index.fill },
    { name := ``SyncCore.Index.raiseAnchor },
    { name := ``SyncCore.Index.writeAnchor },
    { name := ``SyncCore.Index.raiseMark },
    { name := ``SyncCore.Index.addHole },
    { name := ``SyncCore.Index.addHoleEverywhere },
    { name := ``SyncCore.Index.closeRange },
    { name := ``SyncCore.Index.historyStart },
    { name := ``SyncCore.Index.retag },
    { name := ``SyncCore.Index.sentInPlace },
    { name := ``SyncCore.Index.clearTo },
    { name := ``SyncCore.Index.clear }
  ]
  exportModule := `SyncIndexExport
  swiftPrefix := "SyncIndex"
  cPrefix := "sync_index"
  swiftImport := "internal import LeanSyncCoreC"
  swiftInitializer := "PostboxLeanIndex.ensureInitialized()"
}

end Bindings
