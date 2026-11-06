import SyncCore.Account.Step
import SyncCore.Core

/-!
The account machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`): a fresh core,
and one step, which returns the state first so that the generated Swift replaces the core's object in place.
-/

namespace SyncCore.Account.Host

def initial (policy : Policy) : State Handle := SyncCore.Account.initial policy

def step (s : State Handle) (input : Input Handle) : State Handle × Array (Effect Handle) :=
  let stepped := s.stepByPolicy input
  (stepped.state, stepped.effects)

end SyncCore.Account.Host
