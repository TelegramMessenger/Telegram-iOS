import Lake
open Lake DSL

-- For editing with elan and `lake build` only: Bazel builds the package (BUILD, build-system/lean/lean.bzl).
package SyncCore

@[default_target]
lean_lib SyncCore where
  roots := #[`SyncCore.Sequence, `SyncCore.Core, `SyncCore.Smoke, `SyncCore.Types, `SyncCore.Account.Boundary,
    `SyncCore.Account.Sequencing, `SyncCore.Account.Step, `SyncCore.Account.Host,
    `SyncCore.Channels.Boundary, `SyncCore.Channels.Step, `SyncCore.Channels.Host, `SyncCore.ChatList.Boundary, `SyncCore.ChatList.Step, `SyncCore.ChatList.Host, `SyncCore.History.Boundary, `SyncCore.History.Step, `SyncCore.History.Host, `SyncCore.TopicList.Boundary, `SyncCore.TopicList.Step, `SyncCore.TopicList.Host, `SyncCore.ReadState.Boundary, `SyncCore.ReadState.Step, `SyncCore.ReadState.Host, `SyncCore.Outbox.Boundary, `SyncCore.Outbox.Step, `SyncCore.Outbox.Host, `SyncCore.Priority.Boundary, `SyncCore.Priority.Step, `SyncCore.Priority.Hold, `SyncCore.Priority.Host, `SyncCore.Refs.Boundary, `SyncCore.Refs.Step, `SyncCore.Refs.Host, `SyncCore.Refresh.Boundary, `SyncCore.Refresh.Step, `SyncCore.Refresh.Host, `SyncCore.Counters.Boundary, `SyncCore.Counters.Step, `SyncCore.Counters.Host, `SyncCore.Sync]

@[default_target]
lean_lib Proofs where
  roots := #[`Proofs.Sequence, `Proofs.Account.Step, `Proofs.Account.Extension, `Proofs.Account.ReplyBound, `Proofs.Account.ReplyQ, `Proofs.Account.ExtensionWF, `Proofs.World.ServerLaws, `Proofs.World.Chats, `Proofs.World.Commit, `Proofs.World.Holes, `Proofs.World.Reset, `Proofs.World.ChannelLaws, `Proofs.World.ChannelCommit, `Proofs.World.ChannelInvariant,
    `Proofs.World.Invariant, `Proofs.World.Safety, `Proofs.World.ChannelSafety, `Proofs.World.FirstLaunch,
    `Proofs.World.LivenessInvariant, `Proofs.World.LivenessCover, `Proofs.World.LivenessCore, `Proofs.World.LivenessRows, `Proofs.World.LivenessStep, `Proofs.World.LivenessExt, `Proofs.World.ChannelLiveness, `Proofs.World.ChannelMeasure, `Proofs.World.ChannelBound, `Proofs.World.ChannelCost, `Proofs.World.ChannelServer, `Proofs.World.ChannelDecrease, `Proofs.World.ChannelLatent, `Proofs.World.AccountLatent, `Proofs.World.ChannelDelta, `Proofs.World.LivenessMeasure, `Proofs.World.OneRoundTrip, `Proofs.World.Liveness, `Proofs.Channels.Step, `Proofs.Channels.Fresh, `Proofs.Channels.Plans, `Proofs.Channels.Live, `Proofs.Channels.Emit, `Proofs.Channels.Watch, `Proofs.Channels.Keeps, `Proofs.Channels.Sorted, `Proofs.ChatList.Order, `Proofs.ChatList.Safety, `Proofs.ChatList.Machine, `Proofs.ChatList.Live, `Proofs.ChatList.Link, `Proofs.ChatList.Measure, `Proofs.ChatList.Liveness, `Proofs.TopicList.Machine, `Proofs.TopicList.Order, `Proofs.TopicList.Safety, `Proofs.TopicList.Coverage, `Proofs.TopicList.Live, `Proofs.TopicList.Liveness, `Proofs.History.Window, `Proofs.History.Confirm, `Proofs.History.Safety, `Proofs.History.Spaces, `Proofs.History.Machine, `Proofs.History.Live, `Proofs.History.Liveness, `Proofs.History.Revalidation, `Proofs.History.Views, `Proofs.ReadState.Machine, `Proofs.ReadState.Safety, `Proofs.ReadState.Live, `Proofs.ReadState.Liveness, `Proofs.Outbox.Machine, `Proofs.Outbox.Safety, `Proofs.Outbox.Live, `Proofs.Outbox.Liveness, `Proofs.Priority.Machine, `Proofs.Priority.Safety, `Proofs.Priority.Liveness, `Proofs.Refs.Machine, `Proofs.Refs.Safety, `Proofs.Refs.Live, `Proofs.Refs.Liveness, `Proofs.Refresh.Machine, `Proofs.Refresh.Safety, `Proofs.Refresh.Live, `Proofs.Refresh.Liveness, `Proofs.Refresh.Stall, `Proofs.LaunchGate.Safety, `Proofs.Counters.Machine, `Proofs.Counters.Index, `Proofs.Counters.Safety, `Proofs.Counters.Base, `Proofs.Counters.Live, `Proofs.Counters.LiveWorld, `Proofs.Counters.Liveness, `Proofs.Counters.ReadAlls, `Proofs.Counters.Rows, `Proofs.Counters.Agree, `Proofs.Counters.Exact, `Proofs.Counters.Theorems]

@[default_target]
lean_lib Bindings where
  roots := #[`Bindings.Generator, `Bindings.Spec]

@[default_target]
lean_lib Model where
  roots := #[`Model.Wire, `Model.Server, `Model.Answers, `Model.Translate, `Model.Store, `Model.World, `Model.ChannelCost, `Model.Bound, `Model.Run, `Model.ChatListWorld, `Model.TopicListWorld, `Model.HistoryWorld, `Model.ReadStateWorld, `Model.OutboxWorld, `Model.PriorityWorld, `Model.RefsWorld, `Model.RefreshWorld, `Model.LaunchGate, `Model.ResetWrite, `Model.CounterIndex, `Model.CounterWorld]

@[default_target]
lean_lib ModelTests where
  roots := #[`Model.Tests.ServerTests, `Model.Tests.AnswerTests, `Model.Tests.StoreTests, `Model.Tests.WorldTests, `Model.Tests.ChatListWorldTests, `Model.Tests.TopicListWorldTests, `Model.Tests.HistoryWorldTests, `Model.Tests.ReadStateWorldTests, `Model.Tests.OutboxWorldTests, `Model.Tests.PriorityWorldTests, `Model.Tests.RefsWorldTests, `Model.Tests.RefreshWorldTests, `Model.Tests.LaunchGateTests, `Model.Tests.CounterIndexTests, `Model.Tests.CounterWorldTests]

lean_lib ModelBindings where
  srcDir := "Bindings"
  roots := #[`ModelSpec]

lean_lib BindingsFixture where
  srcDir := "Bindings/tests"
  roots := #[`Fixture, `FixtureSpec, `GeneratorTests]

lean_lib SyncCoreTests where
  roots := #[`SyncCore.Tests.SequencingTests, `SyncCore.Tests.AccountTests, `SyncCore.Tests.ChannelTests, `SyncCore.Tests.ChatListTests, `SyncCore.Tests.HistoryTests, `SyncCore.Tests.TopicListTests, `SyncCore.Tests.ReadStateTests, `SyncCore.Tests.OutboxTests, `SyncCore.Tests.PriorityTests, `SyncCore.Tests.RefsTests, `SyncCore.Tests.CountersTests, `SyncCore.Tests.RefreshTests]

/-- The world runs, natively on the Mac (`Tools/run-world-native.sh`): no simulator needed for the Lean world. -/
lean_exe «world-main» where
  root := `Tools.WorldMain
