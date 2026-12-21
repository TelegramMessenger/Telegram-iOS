import Bindings.Generator
import SyncCore.Sequence
import SyncCore.Smoke
import SyncCore.Account.Host
import SyncCore.Channels.Host
import SyncCore.ChatList.Host
import SyncCore.History.Host
import SyncCore.TopicList.Host
import SyncCore.ReadState.Host
import SyncCore.Outbox.Host
import SyncCore.Priority.Host
import SyncCore.Refs.Host
import SyncCore.Counters.Host
import SyncCore.Refresh.Host
import SyncCore.One.Host
import SyncCore.Writes.Host

/-! What crosses between Swift and the core: the account, channel, chat-list, history, topic-list, read-state and outbox
machines at `H := Handle`, the priority machine (M7), the reference follow-ups' (M7b, `Refs`), the unread counters'
(`Counters`) and the refresh machine (`Refresh`, launch sync time Part 4). The channel domain's types take a `Channel` prefix in Swift, the
chat list's `ChatList`, history's `History`, the topic lists' `TopicList`, the read state's `ReadState`, the outbox's
`Outbox`, the priority machine's `Priority`, the counters' `Counters`, the refresh machine's `Refresh`
(`namespacePrefixes` in the generator). A new type or function goes here;
`Bindings/Main.lean` regenerates the Lean exports, the C wrappers and header, and the Swift wrappers on every build. -/

namespace Bindings

def spec : BindingSpec := {
  imports := #[`SyncCore.Sequence, `SyncCore.Smoke, `SyncCore.Account.Host, `SyncCore.Channels.Host, `SyncCore.ChatList.Host,
    `SyncCore.History.Host, `SyncCore.TopicList.Host, `SyncCore.ReadState.Host, `SyncCore.Outbox.Host, `SyncCore.Priority.Host, `SyncCore.Refs.Host,
    `SyncCore.Counters.Host, `SyncCore.Refresh.Host, `SyncCore.One.Host, `SyncCore.Writes.Host]
  toLean := #[``SyncCore.Span, ``SyncCore.Account.Policy, ``SyncCore.Account.PolicyKind, ``SyncCore.AccountState, ``SyncCore.Token, ``SyncCore.UserId,
    ``SyncCore.ChatId, ``SyncCore.ChannelId, ``SyncCore.PeerId, ``SyncCore.MessageId, ``SyncCore.MessageRecord,
    ``SyncCore.UpdateKind, ``SyncCore.UpdateRecord, ``SyncCore.UpdateGroup, ``SyncCore.RequestError,
    ``SyncCore.Account.Answer, ``SyncCore.Account.CommitResult, ``SyncCore.Account.PollInputs, ``SyncCore.Account.Input,
    ``SyncCore.Channels.ChannelState, ``SyncCore.Channels.Request, ``SyncCore.Channels.Answer,
    ``SyncCore.Channels.CommitResult, ``SyncCore.Channels.ChannelGroup, ``SyncCore.Channels.Input,
    ``SyncCore.Channels.Policy, ``SyncCore.Channels.PolicyKind, ``SyncCore.ChatList.HoleIndex, ``SyncCore.ChatList.Hole,
    ``SyncCore.ChatList.Answer, ``SyncCore.ChatList.CommitResult, ``SyncCore.ChatList.Input, ``SyncCore.History.Key,
    ``SyncCore.History.Direction, ``SyncCore.History.Shape, ``SyncCore.History.Entry, ``SyncCore.History.Source,
    ``SyncCore.History.Answer, ``SyncCore.History.CommitResult, ``SyncCore.History.Input, ``SyncCore.TopicList.TopicIndex,
    ``SyncCore.TopicList.Hole, ``SyncCore.TopicList.Answer, ``SyncCore.TopicList.CommitResult, ``SyncCore.TopicList.Input,
    ``SyncCore.ReadState.Key, ``SyncCore.ReadState.Answer, ``SyncCore.ReadState.CommitResult, ``SyncCore.ReadState.Input,
    ``SyncCore.Outbox.Tag, ``SyncCore.Outbox.EntryKey, ``SyncCore.Outbox.Slot, ``SyncCore.Outbox.Entry,
    ``SyncCore.Outbox.Answer, ``SyncCore.Outbox.Input, ``SyncCore.Priority.Input, ``SyncCore.Refs.Kind,
    ``SyncCore.Refs.Key, ``SyncCore.Refs.Answer, ``SyncCore.Refs.CommitResult, ``SyncCore.Refs.Input,
    ``SyncCore.Counters.Kind, ``SyncCore.Counters.Key, ``SyncCore.Counters.Answer, ``SyncCore.Counters.CommitResult,
    ``SyncCore.Counters.Input, ``SyncCore.Refresh.Entry, ``SyncCore.Refresh.Input, ``SyncCore.Sync.Input,
    ``SyncCore.One.Clock, ``SyncCore.One.Config, ``SyncCore.One.HostInput, ``SyncCore.One.Input, ``SyncCore.One.Position, ``SyncCore.One.PageEntry,
    ``SyncCore.One.ChannelTop,
    ``SyncCore.Index.Space, ``SyncCore.Index.IdRange, ``SyncCore.Writes.FillRead, ``SyncCore.Writes.CloseRead,
    ``SyncCore.Writes.RaiseRead, ``SyncCore.Writes.TopView, ``SyncCore.Writes.TopArgs,
    ``SyncCore.Writes.ResetView, ``SyncCore.Writes.ResetArgs, ``SyncCore.Writes.PrevView]
  toSwift := #[``SyncCore.SpanClass, ``SyncCore.Account.Effect, ``SyncCore.Account.Request, ``SyncCore.Account.WritePlan,
    ``SyncCore.Account.PlanOrigin, ``SyncCore.StateGuard, ``SyncCore.SyncStatus, ``SyncCore.AccountState, ``SyncCore.Token,
    ``SyncCore.MessageRecord, ``SyncCore.UpdateRecord, ``SyncCore.UpdateKind, ``SyncCore.MessageId, ``SyncCore.PeerId,
    ``SyncCore.UserId, ``SyncCore.ChatId, ``SyncCore.ChannelId, ``SyncCore.Span, ``SyncCore.Channels.Effect,
    ``SyncCore.Channels.Request, ``SyncCore.Channels.WritePlan, ``SyncCore.Channels.PlanOrigin,
    ``SyncCore.Channels.ChannelState, ``SyncCore.ChatList.Effect, ``SyncCore.ChatList.Plan, ``SyncCore.ChatList.Hole,
    ``SyncCore.ChatList.HoleIndex, ``SyncCore.History.HostEffect, ``SyncCore.History.HostPlan,
    ``SyncCore.History.IdRange, ``SyncCore.History.Bounds, ``SyncCore.History.Entry, ``SyncCore.History.Key,
    ``SyncCore.History.Direction, ``SyncCore.History.Shape, ``SyncCore.TopicList.Effect, ``SyncCore.TopicList.Plan,
    ``SyncCore.TopicList.Hole, ``SyncCore.TopicList.TopicIndex, ``SyncCore.ReadState.Effect,
    ``SyncCore.ReadState.Request, ``SyncCore.ReadState.Plan, ``SyncCore.ReadState.Key, ``SyncCore.RequestError,
    ``SyncCore.Outbox.Effect, ``SyncCore.Outbox.Plan, ``SyncCore.Outbox.Entry, ``SyncCore.Outbox.Slot,
    ``SyncCore.Outbox.EntryKey, ``SyncCore.Outbox.Tag, ``SyncCore.Priority.Effect, ``SyncCore.Priority.Class,
    ``SyncCore.Priority.Status, ``SyncCore.Refs.Effect, ``SyncCore.Refs.Request, ``SyncCore.Refs.Plan,
    ``SyncCore.Refs.Key, ``SyncCore.Refs.Kind, ``SyncCore.Counters.Effect, ``SyncCore.Counters.Request,
    ``SyncCore.Counters.Plan, ``SyncCore.Counters.Key, ``SyncCore.Counters.Kind, ``SyncCore.Refresh.Effect,
    ``SyncCore.Refresh.Entry, ``SyncCore.One.Effect, ``SyncCore.One.MachineEffect, ``SyncCore.One.Head,
    ``SyncCore.One.Domain, ``SyncCore.One.Probe, ``SyncCore.One.Reoffer,
    ``SyncCore.History.Source,
    ``SyncCore.Index.Space, ``SyncCore.Index.IdRange, ``SyncCore.Writes.Call, ``SyncCore.Writes.Step,
    ``SyncCore.Writes.Outcome, ``SyncCore.Writes.ResetCalls]
  opaqueRefs := #[``SyncCore.Account.State, ``SyncCore.Channels.State, ``SyncCore.ChatList.State,
    ``SyncCore.History.State, ``SyncCore.TopicList.State, ``SyncCore.ReadState.State, ``SyncCore.Outbox.State,
    ``SyncCore.Priority.State, ``SyncCore.Refs.State, ``SyncCore.Counters.State,
    ``SyncCore.Refresh.State, ``SyncCore.One.State]
  handle := ``SyncCore.Handle
  typeArgument := ``SyncCore.Handle
  functions := #[
    { name := ``SyncCore.Account.Host.initial },
    { name := ``SyncCore.Account.Host.step, labeled := false },
    { name := ``SyncCore.Channels.Host.channelInitial },
    { name := ``SyncCore.Channels.Host.channelStep, labeled := false },
    { name := ``SyncCore.Channels.Host.channelContextPending },
    { name := ``SyncCore.ChatList.Host.chatListInitial },
    { name := ``SyncCore.ChatList.Host.chatListStep, labeled := false },
    { name := ``SyncCore.History.Host.historyInitial },
    { name := ``SyncCore.History.Host.historyStep, labeled := false },
    { name := ``SyncCore.TopicList.Host.topicListInitial },
    { name := ``SyncCore.TopicList.Host.topicListStep, labeled := false },
    { name := ``SyncCore.ReadState.Host.readStateInitial },
    { name := ``SyncCore.ReadState.Host.readStateStep, labeled := false },
    { name := ``SyncCore.Outbox.Host.outboxInitial },
    { name := ``SyncCore.Outbox.Host.outboxStep, labeled := false },
    { name := ``SyncCore.Priority.Host.priorityInitial },
    { name := ``SyncCore.Priority.Host.priorityStep, labeled := false },
    { name := ``SyncCore.Priority.Host.channelsPending },
    { name := ``SyncCore.Priority.Host.resetRead },
    { name := ``SyncCore.Priority.Host.historySourceHeld },
    { name := ``SyncCore.Priority.Host.outboxEntryHeld },
    { name := ``SyncCore.Refs.Host.refsInitial },
    { name := ``SyncCore.Refs.Host.refsStep, labeled := false },
    { name := ``SyncCore.Counters.Host.countersInitial },
    { name := ``SyncCore.Counters.Host.countersStep, labeled := false },
    { name := ``SyncCore.Refresh.Host.refreshInitial },
    { name := ``SyncCore.Refresh.Host.refreshStep, labeled := false },
    { name := ``SyncCore.One.Host.oneInitial },
    { name := ``SyncCore.One.Host.oneStep, labeled := false },
    { name := ``SyncCore.One.Host.oneProbe },
    { name := ``SyncCore.One.Host.oneHead },
    { name := ``SyncCore.One.Host.oneChannelContextPending },
    { name := ``SyncCore.One.Host.oneResetRead },
    { name := ``SyncCore.Writes.Host.writesFillCommit },
    { name := ``SyncCore.Writes.Host.writesCloseSteps },
    { name := ``SyncCore.Writes.Host.writesRaiseSteps },
    { name := ``SyncCore.Writes.Host.writesDialogTop },
    { name := ``SyncCore.Writes.Host.writesResetChat },
    { name := ``SyncCore.Writes.Host.writesPreviousState },
    { name := ``SyncCore.Writes.Host.writesTopicReset },
    { name := ``SyncCore.Writes.Host.writesFillUnguarded },
    { name := ``SyncCore.Writes.Host.writesThreadClose },
    { name := ``SyncCore.classify },
    { name := ``SyncCore.describe, labeled := false },
    { name := ``SyncCore.describeAll, labeled := false }
  ]
}

end Bindings
