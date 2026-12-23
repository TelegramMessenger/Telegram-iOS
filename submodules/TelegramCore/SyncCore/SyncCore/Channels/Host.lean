import SyncCore.Channels.Step
import SyncCore.Core

/-!
The channel machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`): a fresh
machine, and one step, which returns the state first so that the generated Swift replaces the machine's object in place.
The host holds this machine beside the account's, on the same queue, and gives each the inputs `SyncCore.step` routes
to it (`Sync.lean`); each machine numbers its own tokens, so the host answers an effect through the machine that made
it. The functions' names are distinct from the account's because the bindings name exports by their last component.
-/

namespace SyncCore.Channels.Host

def channelInitial (policy : Policy) : State Handle := SyncCore.Channels.initial policy

def channelStep (s : State Handle) (input : Input Handle) : State Handle × Array (Effect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

/-- Whether a chain that ends now is taken: the account's context still waits for a reset its slices started. -/
def channelContextPending (channels : State Handle) : Bool := channels.contextPending

end SyncCore.Channels.Host
