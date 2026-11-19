import SyncCore.Outbox.Step
import SyncCore.Core

/-!
The outbox's machine at the host's content type (`H := Handle`), for the bindings (M6b's later tasks): a fresh machine,
and one step, which returns the state first so that the generated Swift replaces the machine's object in place. The
host holds it beside the read state's, on the same queue; its tokens are its own.
-/

namespace SyncCore.Outbox.Host

def outboxInitial : State := SyncCore.Outbox.initial

def outboxStep (s : State) (input : Input Handle) : State × Array (Effect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

end SyncCore.Outbox.Host
