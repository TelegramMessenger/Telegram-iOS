import SyncCore.Account.Step
import SyncCore.Channels.Step
import SyncCore.ChatList.Step
import SyncCore.History.Step
import SyncCore.TopicList.Step
import SyncCore.ReadState.Step
import SyncCore.Outbox.Step
import SyncCore.Priority.Step
import SyncCore.Refs.Step
import SyncCore.Counters.Step
import SyncCore.Refresh.Step

/-!
The core as one machine (M3 plan decision 2, M4's, M5's, M5c's, M6a's, M6b's, M7's, M7b's): the account machine, the channel machine, the
chat-list machine, the history machine, the topic lists' machine, the read state's, the outbox's, the priority
machine, the reference follow-ups' (M7b), the unread counters' (unread counters plan 3) and the refresh machine (launch sync time, Part 4: the pull syncs, held in its own state) side by side, each input routed to its domain and each effect tagged with it. The priority machine (M7) hears
of the others only through the host too: a chain's start and commit, `idle`, the first page's channels with work; its
hold of `background` is the host's to keep (it keeps those wants and gives them at the release). No machine reads another's state; they
meet only through the host: its coordinator, which the channel machine answers (`resetAsked … true` in,
`resetsSettled` out, then `channelResetsEnded` into the account machine), and a page's channel pts, which the host gives
the channel machine. Tokens are per domain: an effect's tag names the table its result goes back to.
-/

namespace SyncCore.Sync

structure State (H : Type) where
  account : Account.State H
  channels : Channels.State H
  chatList : ChatList.State
  history : History.State H
  topicList : TopicList.State H
  readState : ReadState.State
  outbox : Outbox.State
  priority : Priority.State
  refs : Refs.State
  counters : Counters.State
  refresh : Refresh.State
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  | account (input : Account.Input H)
  | channels (input : Channels.Input H)
  | chatList (input : ChatList.Input H)
  | history (input : History.Input H)
  | topicList (input : TopicList.Input H)
  | readState (input : ReadState.Input H)
  | outbox (input : Outbox.Input H)
  | priority (input : Priority.Input)
  | refs (input : Refs.Input H)
  | counters (input : Counters.Input H)
  | refresh (input : Refresh.Input)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  | account (effect : Account.Effect H)
  | channels (effect : Channels.Effect H)
  | chatList (effect : ChatList.Effect H)
  | history (effect : History.Effect H)
  | topicList (effect : TopicList.Effect H)
  | readState (effect : ReadState.Effect H)
  | outbox (effect : Outbox.Effect H)
  | priority (effect : Priority.Effect)
  | refs (effect : Refs.Effect H)
  | counters (effect : Counters.Effect H)
  | refresh (effect : Refresh.Effect)
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State H
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

def initial (account : Account.Policy) (channels : Channels.Policy) : State H :=
  { account := Account.initial account, channels := Channels.initial channels, chatList := ChatList.initial,
    history := History.initial, topicList := TopicList.initial, readState := ReadState.initial,
    outbox := Outbox.initial, priority := Priority.initial {}, refs := Refs.initial, counters := Counters.initial,
    refresh := Refresh.initial }

def State.step (s : State H) : Input H → Stepped H
  | .account input =>
    let stepped := s.account.stepByPolicy input
    { state := { s with account := stepped.state }, effects := stepped.effects.map .account }
  | .channels input =>
    let stepped := s.channels.step input
    { state := { s with channels := stepped.state }, effects := stepped.effects.map .channels }
  | .chatList input =>
    let stepped := s.chatList.step input
    { state := { s with chatList := stepped.state }, effects := stepped.effects.map .chatList }
  | .history input =>
    let stepped := s.history.step input
    { state := { s with history := stepped.state }, effects := stepped.effects.map .history }
  | .topicList input =>
    let stepped := s.topicList.step input
    { state := { s with topicList := stepped.state }, effects := stepped.effects.map .topicList }
  | .readState input =>
    let stepped := s.readState.step input
    { state := { s with readState := stepped.state }, effects := stepped.effects.map .readState }
  | .outbox input =>
    let stepped := s.outbox.step input
    { state := { s with outbox := stepped.state }, effects := stepped.effects.map .outbox }
  | .priority input =>
    let stepped := s.priority.step input
    { state := { s with priority := stepped.state }, effects := stepped.effects.map .priority }
  | .refs input =>
    let stepped := s.refs.step input
    { state := { s with refs := stepped.state }, effects := stepped.effects.map .refs }
  | .counters input =>
    let stepped := s.counters.step input
    { state := { s with counters := stepped.state }, effects := stepped.effects.map .counters }
  | .refresh input =>
    let stepped := s.refresh.step input
    { state := { s with refresh := stepped.state }, effects := stepped.effects.map .refresh }

end SyncCore.Sync
