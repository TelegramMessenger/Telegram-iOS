import SyncCore.ChatList.Step
import SyncCore.Core

/-!
The chat-list machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`): a fresh
machine, and one step, which returns the state first so that the generated Swift replaces the machine's object in place.
The host holds it beside the account's and the channels', on the same queue (M3's shape); its tokens are its own.
-/

namespace SyncCore.ChatList.Host

def chatListInitial : State := SyncCore.ChatList.initial

def chatListStep (s : State) (input : Input Handle) : State × Array (Effect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

end SyncCore.ChatList.Host
