import Bindings.Generator
import Model.Run
import Model.ResetWrite
import Model.CounterIndex
import Model.HoleStoreRun
import Model.IndexAbs

/-! What crosses between Swift and the model server (`Model/`): `TelegramCoreTests` builds worlds, changes them and
asks them requests (`ServerModelDifferentialTests`), runs the account core's world (`WorldRunTests`), and prints the
model's reset writes (`ResetWriteDifferentialTests`); PostboxTests compare Postbox's index with the model's store
(`ProvedIndexTrustedRowsTests`, `Model/IndexAbs.lean`). Its own prefix, C module and start-up; no handles. -/

namespace Bindings

def modelSpec : BindingSpec := {
  imports := #[`Model.Run, `Model.ResetWrite, `Model.CounterIndex, `Model.HoleStoreRun, `Model.IndexAbs]
  toLean := #[``Model.Peer, ``Model.Shape, ``Model.Limits, ``Model.FolderPeer, ``Model.WireRequest, ``Model.IndexOp,
    ``Model.HoleMsg, ``Model.HoleRunConfig, ``Model.HoleOp, ``Model.StoreItem, ``SyncCore.Index.IdRange,
    ``SyncCore.Index.Space, ``SyncCore.Index.Item, ``SyncCore.Index.ThreadMark, ``SyncCore.Index.Prim,
    ``SyncCore.Index.StoreView, ``SyncCore.Index.FillRead, ``SyncCore.Index.AnchorView, ``SyncCore.Index.MarkRead,
    ``SyncCore.Index.StartView, ``SyncCore.Index.ClearView, ``Model.AbsSpace, ``Model.AbsMark, ``Model.AbsStore]
  toSwift := #[``Model.Peer, ``Model.Message, ``Model.LogEvent, ``Model.LogEntry, ``Model.WireMessage,
    ``Model.MessageEntry, ``Model.TopMessage, ``Model.Dialog, ``Model.WireUpdate, ``Model.WireState,
    ``Model.WireAnswer, ``Model.ChannelSummary, ``Model.Summary, ``Model.WorldRunSummary, ``Model.Topic,
    ``Model.WireTopic, ``Model.ForumTopicEntry, ``Model.SavedDialog, ``Model.ReadEntry, ``Model.ReadMarks, ``Model.FolderPeer,
    ``Model.FolderEntry, ``Model.Draft, ``Model.OutboxCopies]
  opaqueRefs := #[``Model.Server]
  handle := .anonymous
  functions := #[
    { name := ``Model.Server.make },
    { name := ``Model.Server.receive },
    { name := ``Model.Server.sendFromOtherDevice },
    { name := ``Model.Server.edit },
    { name := ``Model.Server.delete },
    { name := ``Model.Server.clearHistory },
    { name := ``Model.Server.setHoldsClock },
    { name := ``Model.Server.noteDelivered },
    { name := ``Model.Server.answer },
    { name := ``Model.Server.existing },
    { name := ``Model.Server.summary },
    { name := ``Model.Server.makeWith },
    { name := ``Model.Server.createTopic },
    { name := ``Model.Server.receiveInTopic },
    { name := ``Model.Server.deleteTopic },
    { name := ``Model.Server.saveMessage },
    { name := ``Model.Server.answerExt },
    { name := ``Model.Server.topics },
    { name := ``Model.Server.markAllRead },
    { name := ``Model.Server.readElsewhere },
    { name := ``Model.Server.readTopicElsewhere },
    { name := ``Model.Server.readMarks },
    { name := ``Model.Server.editFolders },
    { name := ``Model.Server.pinnedElsewhere },
    { name := ``Model.Server.draftElsewhere },
    { name := ``Model.Server.outboxCopies },
    { name := ``Model.WireRequest.describe },
    { name := ``Model.worldRun },
    { name := ``Model.firstLaunchWrite },
    { name := ``Model.accountResetWrite },
    { name := ``Model.accountResetWriteOver },
    { name := ``Model.Server.arrange },
    { name := ``Model.counterIndexRun },
    { name := ``Model.holeStoreRun },
    { name := ``Model.absStoreText },
    { name := ``Model.absApplyText },
    { name := ``Model.storeViewText },
    { name := ``Model.absStoreViewText },
    { name := ``Model.fillReadText },
    { name := ``Model.absFillViewText },
    { name := ``Model.anchorViewText },
    { name := ``Model.absRaiseViewText },
    { name := ``Model.absAnchorViewText },
    { name := ``Model.markReadText },
    { name := ``Model.absMarkViewText },
    { name := ``Model.startViewText },
    { name := ``Model.absStartViewText },
    { name := ``Model.clearViewText },
    { name := ``Model.absClearViewText },
    { name := ``Model.threadMarksText },
    { name := ``Model.absThreadsText }
  ]
  exportModule := `SyncModelExport
  swiftPrefix := "SyncModel"
  cPrefix := "sync_model"
  swiftImport := "internal import LeanSyncCoreC\ninternal import LeanSyncModelC"
  swiftInitializer := "LeanSyncModel.ensureInitialized()"
}

end Bindings
