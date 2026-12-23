import SyncCore.Priority.Hold
import SyncCore.Core

/-!
The priority machine for the bindings (`Bindings/Spec.lean`, M7 Task 5): a fresh machine, one step (the state first,
so that the generated Swift replaces the machine's object in place), and the host's reads of the channel machine at
`H := Handle`. The host holds it beside the others, on the same queue; its tokens are its own.
-/

namespace SyncCore.Priority.Host

/-- `capMillis`: the cap (decision 7, 10000 in the app; the tests shorten it). -/
def priorityInitial (isExtension : Bool) (capMillis : Nat) : State :=
  SyncCore.Priority.initial { kind := if isExtension then .notificationExtension else .mainApp, capMillis }

def priorityStep (s : State) (input : Input) : State × Array Effect :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

/-- The first page's channels that have work in the channel machine. -/
def channelsPending (channels : Channels.State Handle) (ids : Array ChannelId) : Array ChannelId :=
  (pendingAmong channels ids.toList).toArray

/-- The channel whose reset a `readState` with this token starts (none: a poll's read, or no such read). -/
def resetRead (channels : Channels.State Handle) (token : Token) (channel : ChannelId) : Bool :=
  (startsReset channels (.readState token channel)).isSome

/-- The hold input's classes as the host asks them when it feeds a machine (`Hold.lean`): a history want of this
source is `background` (a read-state validation always is); an outbox entry of this tag and kind is held
(`Priority.outboxEntryHeld`). -/
def historySourceHeld (source : History.Source) : Bool := historyClass source == .background
def outboxEntryHeld (tag : Outbox.Tag) (pull : Bool) : Bool := Priority.outboxEntryHeld tag pull

end SyncCore.Priority.Host
