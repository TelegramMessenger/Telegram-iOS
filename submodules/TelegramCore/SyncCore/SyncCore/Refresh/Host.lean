import SyncCore.Refresh.Step

/-!
The refresh machine for the bindings (launch sync time, Part 4): a fresh machine, and one step, which returns the state
first so that the generated Swift replaces the machine's object in place. The host holds it beside the others, on the
same queue; its tokens are its own.
-/

namespace SyncCore.Refresh.Host

def refreshInitial : State := SyncCore.Refresh.initial

def refreshStep (s : State) (input : Input) : State × Array Effect :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

end SyncCore.Refresh.Host
