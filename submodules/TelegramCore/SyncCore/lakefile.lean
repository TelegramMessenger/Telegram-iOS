import Lake
open Lake DSL

-- For editing with elan and `lake build` only: Bazel builds the package (BUILD, build-system/lean/lean.bzl).
package SyncCore

@[default_target]
lean_lib SyncCore where
  roots := #[`SyncCore.Sequence, `SyncCore.Core, `SyncCore.Smoke, `SyncCore.Types, `SyncCore.Account.Boundary,
    `SyncCore.Account.Sequencing, `SyncCore.Account.Step, `SyncCore.Account.Host,
    `SyncCore.Channels.Boundary, `SyncCore.Channels.Step, `SyncCore.Channels.Host, `SyncCore.ChatList.Boundary, `SyncCore.ChatList.Step, `SyncCore.ChatList.Host, `SyncCore.History.Boundary, `SyncCore.History.Step, `SyncCore.History.Host, `SyncCore.TopicList.Boundary, `SyncCore.TopicList.Step, `SyncCore.TopicList.Host, `SyncCore.ReadState.Boundary, `SyncCore.ReadState.Step, `SyncCore.ReadState.Host, `SyncCore.Outbox.Boundary, `SyncCore.Outbox.Step, `SyncCore.Outbox.Host, `SyncCore.Priority.Boundary, `SyncCore.Priority.Step, `SyncCore.Priority.Hold, `SyncCore.Priority.Host, `SyncCore.Refs.Boundary, `SyncCore.Refs.Step, `SyncCore.Refs.Host, `SyncCore.Refresh.Boundary, `SyncCore.Refresh.Step, `SyncCore.Refresh.Host, `SyncCore.Counters.Boundary, `SyncCore.Counters.Step, `SyncCore.Counters.Host, `SyncCore.Sched.Policy, `SyncCore.Sched.Step, `SyncCore.Index.Types, `SyncCore.Index.Store, `SyncCore.Index.Anchor, `SyncCore.Index.Holes, `SyncCore.Index.Clear, `SyncCore.Index.Host, `SyncCore.Writes.Types, `SyncCore.Writes.Top, `SyncCore.Writes.Fill, `SyncCore.Writes.Reset, `SyncCore.Writes.Prev, `SyncCore.Writes.Host, `SyncCore.One.Boundary, `SyncCore.One.Start, `SyncCore.One.Coordinator, `SyncCore.One.Hold, `SyncCore.One.Launch, `SyncCore.One.Timers, `SyncCore.One.Step, `SyncCore.One.Host, `SyncCore.Sync]

@[default_target]
lean_lib Proofs where
  roots := #[`Proofs.Sequence, `Proofs.One.Machine, `Proofs.One.Hold, `Proofs.One.Silent, `Proofs.One.Status, `Proofs.One.Released, `Proofs.One.Observe, `Proofs.One.World, `Proofs.One.Kept, `Proofs.One.Domains, `Proofs.One.RStore, `Proofs.One.Stored, `Proofs.One.Chat, `Proofs.One.ChatLog, `Proofs.One.ChatServer, `Proofs.One.ChatAccount, `Proofs.One.PageRecord, `Proofs.One.RecordAccount, `Proofs.One.ChatReset, `Proofs.One.ChatChannel, `Proofs.One.RecordChannel, `Proofs.One.ChatFloor, `Proofs.One.GKept, `Proofs.One.Records, `Proofs.One.ChatCommit, `Proofs.One.HistEntries, `Proofs.One.HistTokens, `Proofs.One.HistProject, `Proofs.One.HistCommit, `Proofs.One.CoreAlive, `Proofs.One.HistInv, `Proofs.One.HistAdopt, `Proofs.One.HistStep, `Proofs.One.HistCtx, `Proofs.One.HistMach, `Proofs.One.HistRecords, `Proofs.One.HistTop, `Proofs.One.HistWrite, `Proofs.One.HistMarks, `Proofs.One.HistRetag, `Proofs.One.HistM3, `Proofs.One.Agrees, `Proofs.One.SwPri, `Proofs.One.SwHold, `Proofs.One.SwRelease, `Proofs.One.SwDomains, `Proofs.One.HistWell, `Proofs.One.HistWellStore, `Proofs.One.HistWellStep, `Proofs.One.HistGaps, `Proofs.One.HistGood, `Proofs.One.HistSame, `Proofs.One.HistChats, `Proofs.One.HistAlive, `Proofs.One.HistTrip, `Proofs.One.HistReval, `Proofs.One.SpStore, `Proofs.One.SpChat, `Proofs.One.SpAccount, `Proofs.One.SpChan, `Proofs.One.SpKept, `Proofs.One.SpCommit, `Proofs.One.SpHist, `Proofs.One.SpAgrees, `Proofs.One.SpGhost, `Proofs.One.SpGhostM3, `Proofs.One.SpGhostStore, `Proofs.One.SpGhostHist, `Proofs.One.SpExact, `Proofs.Account.Step, `Proofs.Account.Extension, `Proofs.Account.ReplyBound, `Proofs.Account.ReplyQ, `Proofs.Account.ExtensionWF, `Proofs.World.ServerLaws, `Proofs.World.Chats, `Proofs.World.Commit, `Proofs.World.Holes, `Proofs.World.Reset, `Proofs.World.ChannelLaws, `Proofs.World.ChannelCommit, `Proofs.World.ChannelInvariant,
    `Proofs.World.Invariant, `Proofs.World.Safety, `Proofs.World.ChannelSafety, `Proofs.World.FirstLaunch,
    `Proofs.World.LivenessInvariant, `Proofs.World.LivenessCover, `Proofs.World.LivenessCore, `Proofs.World.LivenessRows, `Proofs.World.LivenessStep, `Proofs.World.LivenessExt, `Proofs.World.ChannelLiveness, `Proofs.World.ChannelMeasure, `Proofs.World.ChannelBound, `Proofs.World.ChannelCost, `Proofs.World.ChannelServer, `Proofs.World.ChannelDecrease, `Proofs.World.ChannelLatent, `Proofs.World.AccountLatent, `Proofs.World.ChannelDelta, `Proofs.World.LivenessMeasure, `Proofs.World.OneRoundTrip, `Proofs.World.Liveness, `Proofs.Channels.Step, `Proofs.Channels.Fresh, `Proofs.Channels.Plans, `Proofs.Channels.Live, `Proofs.Channels.Emit, `Proofs.Channels.Watch, `Proofs.Channels.Keeps, `Proofs.Channels.Sorted, `Proofs.ChatList.Order, `Proofs.ChatList.Safety, `Proofs.ChatList.Machine, `Proofs.ChatList.Live, `Proofs.ChatList.Link, `Proofs.ChatList.Measure, `Proofs.ChatList.Liveness, `Proofs.TopicList.Machine, `Proofs.TopicList.Order, `Proofs.TopicList.Safety, `Proofs.TopicList.Coverage, `Proofs.TopicList.Live, `Proofs.TopicList.Liveness, `Proofs.History.Window, `Proofs.History.Confirm, `Proofs.History.Safety, `Proofs.History.Spaces, `Proofs.History.Machine, `Proofs.History.Live, `Proofs.History.Liveness, `Proofs.History.Revalidation, `Proofs.History.Views, `Proofs.History.Ghosts, `Proofs.History.GhostsKept, `Proofs.History.Exact, `Proofs.ReadState.Machine, `Proofs.ReadState.Safety, `Proofs.ReadState.Live, `Proofs.ReadState.Liveness, `Proofs.Outbox.Machine, `Proofs.Outbox.Safety, `Proofs.Outbox.Live, `Proofs.Outbox.Liveness, `Proofs.Priority.Machine, `Proofs.Priority.Safety, `Proofs.Priority.Liveness, `Proofs.Refs.Machine, `Proofs.Refs.Safety, `Proofs.Refs.Live, `Proofs.Refs.Liveness, `Proofs.Refresh.Machine, `Proofs.Refresh.Safety, `Proofs.Refresh.Live, `Proofs.Refresh.Liveness, `Proofs.Refresh.Stall, `Proofs.LaunchGate.Safety, `Proofs.Counters.Machine, `Proofs.Counters.Index, `Proofs.Counters.Safety, `Proofs.Counters.Base, `Proofs.Counters.Live, `Proofs.Counters.LiveWorld, `Proofs.Counters.Liveness, `Proofs.Counters.ReadAlls, `Proofs.Counters.Rows, `Proofs.Counters.Agree, `Proofs.Counters.Exact, `Proofs.Counters.Theorems, `Proofs.Sched.Safety, `Proofs.Sched.Queue, `Proofs.Sched.Ready, `Proofs.Sched.Tokens, `Proofs.Sched.Fresh, `Proofs.Sched.Slots, `Proofs.Sched.Keeps, `Proofs.Sched.Hold, `Proofs.Sched.Lease, `Proofs.Sched.Progress, `Proofs.Sched.Bounded, `Proofs.Index.Random, `Proofs.Index.InOrder, `Proofs.Index.Same, `Proofs.Index.Upper, `Proofs.Index.Fill, `Proofs.Index.Anchor, `Proofs.Index.Holes, `Proofs.Index.Clear, `Proofs.Writes.Top, `Proofs.Writes.Fill, `Proofs.Writes.Expand, `Proofs.Writes.Runs, `Proofs.Writes.Reset, `Proofs.Writes.Prev]

@[default_target]
lean_lib Bindings where
  roots := #[`Bindings.Generator, `Bindings.Spec]

@[default_target]
lean_lib Model where
  roots := #[`Model.Wire, `Model.Server, `Model.Answers, `Model.Translate, `Model.Store, `Model.World, `Model.ChannelCost, `Model.Bound, `Model.Run, `Model.ChatListWorld, `Model.TopicListWorld, `Model.HistoryWorld, `Model.RStore, `Model.OneHistory, `Model.HoleStoreRun, `Model.ReadStateWorld, `Model.OutboxWorld, `Model.PriorityWorld, `Model.RefsWorld, `Model.RefreshWorld, `Model.LaunchGate, `Model.ResetWrite, `Model.CounterIndex, `Model.CounterWorld, `Model.SyncWorld, `Model.IndexModel, `Model.IndexAbs, `Model.WriteModel]

@[default_target]
lean_lib ModelTests where
  roots := #[`Model.Tests.ServerTests, `Model.Tests.AnswerTests, `Model.Tests.StoreTests, `Model.Tests.WorldTests, `Model.Tests.ChatListWorldTests, `Model.Tests.TopicListWorldTests, `Model.Tests.HistoryWorldTests, `Model.Tests.HoleStoreRunTests, `Model.Tests.ReadStateWorldTests, `Model.Tests.OutboxWorldTests, `Model.Tests.PriorityWorldTests, `Model.Tests.RefsWorldTests, `Model.Tests.RefreshWorldTests, `Model.Tests.LaunchGateTests, `Model.Tests.CounterIndexTests, `Model.Tests.CounterWorldTests, `Model.Tests.SyncWorldTests, `Model.Tests.RStoreTests]

lean_lib ModelBindings where
  srcDir := "Bindings"
  roots := #[`ModelSpec]

lean_lib IndexBindings where
  srcDir := "Bindings"
  roots := #[`IndexSpec]

lean_lib BindingsFixture where
  srcDir := "Bindings/tests"
  roots := #[`Fixture, `FixtureSpec, `GeneratorTests]

lean_lib SyncCoreTests where
  roots := #[`SyncCore.Tests.SequencingTests, `SyncCore.Tests.AccountTests, `SyncCore.Tests.ChannelTests, `SyncCore.Tests.ChatListTests, `SyncCore.Tests.HistoryTests, `SyncCore.Tests.TopicListTests, `SyncCore.Tests.ReadStateTests, `SyncCore.Tests.OutboxTests, `SyncCore.Tests.PriorityTests, `SyncCore.Tests.RefsTests, `SyncCore.Tests.CountersTests, `SyncCore.Tests.RefreshTests, `SyncCore.Tests.SchedTests, `SyncCore.Tests.OneTests, `SyncCore.Tests.IndexTests, `SyncCore.Tests.WritesTests]

lean_lib SchedEquiv where
  srcDir := "SyncCore/Tests"
  roots := #[`SchedEquiv.Harness, `SchedEquiv.Refs, `SchedEquiv.ReadState, `SchedEquiv.ChatList, `SchedEquiv.TopicList, `SchedEquiv.Outbox, `SchedEquiv.Refresh, `SchedEquiv.History, `SchedEquiv.Counters]

/-- The native runner's own modules (`Tools/run-world-native.sh`): phase C4i's exactness per space. -/
lean_lib WorldRuns where
  roots := #[`Tools.HistorySessions, `Tools.HistorySpacesRun]

/-- The world runs, natively on the Mac (`Tools/run-world-native.sh`): no simulator needed for the Lean world. -/
lean_exe «world-main» where
  root := `Tools.WorldMain
