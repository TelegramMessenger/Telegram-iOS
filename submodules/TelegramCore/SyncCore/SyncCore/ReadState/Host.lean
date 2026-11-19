import SyncCore.ReadState.Step
import SyncCore.Core

/-!
The read state's machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`, M6a
Task 5): a fresh machine, and one step, which returns the state first so that the generated Swift replaces the
machine's object in place. The host holds it beside the topic lists', on the same queue; its tokens are its own.
-/

namespace SyncCore.ReadState.Host

def readStateInitial : State := SyncCore.ReadState.initial

def readStateStep (s : State) (input : Input Handle) : State × Array (Effect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

end SyncCore.ReadState.Host
