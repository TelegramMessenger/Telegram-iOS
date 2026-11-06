import SyncCore.TopicList.Step
import SyncCore.Core

/-!
The topic lists' machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`): a fresh
machine, and one step, which returns the state first so that the generated Swift replaces the machine's object in place.
The host holds it beside the chat list's, on the same queue (M4's shape); its tokens are its own.
-/

namespace SyncCore.TopicList.Host

def topicListInitial : State Handle := SyncCore.TopicList.initial

def topicListStep (s : State Handle) (input : Input Handle) : State Handle × Array (Effect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects)

end SyncCore.TopicList.Host
