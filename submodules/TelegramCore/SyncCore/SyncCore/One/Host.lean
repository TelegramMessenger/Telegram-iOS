import SyncCore.One.Step
import SyncCore.Core
import SyncCore.Channels.Host
import SyncCore.Priority.Host

/-!
The one machine at the host's content type (`H := Handle`), for the bindings (phase B, Task 1): a fresh machine, one
step (the state first, so that the generated Swift replaces the machine's object in place), the probe, the inbox's head,
and the three reads of the channel machine the host's copied glue makes until its task moves it.
-/

namespace SyncCore.One.Host

open SyncCore.One

/-- The one machine as today's host builds its eleven. -/
def oneInitial (config : Config) : State Handle := initial config

/-- One step at `clock`; the state first, so that the generated Swift replaces the machine's object in place. -/
def oneStep (s : State Handle) (clock : Clock) (input : Input Handle) : State Handle × Array (Effect Handle) :=
  let stepped := s.step clock input
  (stepped.state, stepped.effects)

def oneProbe (s : State Handle) : Probe :=
  { held := s.held, phase := s.sync.priority.phase, pendingEmpty := !s.hasNext,
    keptChannelEffects := s.glue.kept.channelEffects.length, settleTimers := s.settleTimers, started := s.glue.started,
    pageChannels := s.glue.page.channels.toArray }

/-- The input the next `run` steps, as the host reads it. -/
def oneHead (s : State Handle) : Option (Head Handle) := s.head

/-- The copied glue's three reads of the channel machine (`channelContextPending`, `channelsPending`, `resetRead`),
each removed by the task that deletes its last use (5, 6, 7). -/
def oneChannelContextPending (s : State Handle) : Bool := Channels.Host.channelContextPending s.sync.channels

def oneResetRead (s : State Handle) (token : Token) (channel : ChannelId) : Bool :=
  Priority.Host.resetRead s.sync.channels token channel

end SyncCore.One.Host
