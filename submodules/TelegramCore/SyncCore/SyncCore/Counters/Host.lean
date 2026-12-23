import SyncCore.Counters.Step
import SyncCore.Core

/-!
The unread counters' machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`, unread
counters plan 3, Task 7): a fresh machine, and one step, which returns the state first so that the generated Swift
replaces the machine's object in place. The host holds it beside the read state's, on the same queue; its tokens are
its own.
-/

namespace SyncCore.Counters.Host

def countersInitial : State := SyncCore.Counters.initial

def countersStep (s : State) (input : Input Handle) : State × Array (Effect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

end SyncCore.Counters.Host
