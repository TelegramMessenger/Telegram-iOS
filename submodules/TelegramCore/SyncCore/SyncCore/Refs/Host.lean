import SyncCore.Refs.Step
import SyncCore.Core

/-!
The reference follow-ups' machine at the host's content type (`H := Handle`), for the bindings (M7b Task 5): a fresh
machine, and one step (held or not), which returns the state first so that the generated Swift replaces the machine's
object in place. The host holds it beside the others, on the same queue; its tokens are its own.
-/

namespace SyncCore.Refs.Host

def refsInitial : State := SyncCore.Refs.initial

def refsStep (s : State) (held : Bool) (input : Input Handle) : State × Array (Effect Handle) :=
  let stepped := s.stepHeld held input
  (stepped.state, stepped.effects)

end SyncCore.Refs.Host
