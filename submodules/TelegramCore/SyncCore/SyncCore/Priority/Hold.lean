import SyncCore.Priority.Step
import SyncCore.History.Step
import SyncCore.ReadState.Step
import SyncCore.Outbox.Step

/-!
The hold input of the domain machines (M7 plan decisions 2 and 6): each machine whose wants the priority machine holds
steps with `held`, the host's word of whether `background` is held. A held machine does not take a `background` want
(a history preload or revalidation, a read-state validation, an outbox pull or an entry of a tag held whole): it changes
nothing and asks nothing, and the host keeps the want and gives it again at the release, as it stands then (a want withdrawn
meanwhile is not given). Every other input, the requests and commits already running included, steps as before, so a
held step's sends are a subset of the unheld step's and a request already running runs on. The channel machine's hold
is the host's keeping of a reset's start off the first page (`holdsChannelEffect`): its context (`resetsSettled`, and
with it `idle`) still waits for every reset.

The machines' own steps are unchanged; `stepHeld false` is `step`.
-/

namespace SyncCore.Priority

variable {H : Type}

/-- A history want of a background source (preload). -/
def historyInputHeld : History.Input H → Bool
  | .wanted source _ => historyClass source == .background
  | _ => false

/-- A read-state validation. -/
def readStateInputHeld : ReadState.Input H → Bool
  | .validate .. => true
  | _ => false

/-- An outbox entry the hold keeps (`outboxEntryHeld`): a pull, or an entry of a tag held whole. -/
def outboxInputHeld : Outbox.Input H → Bool
  | .added e pull => outboxEntryHeld e.slot.tag pull
  | _ => false

end SyncCore.Priority

namespace SyncCore.History

def State.stepHeld {H : Type} (s : State H) (held : Bool) (input : Input H) : Stepped H :=
  if held && Priority.historyInputHeld input then Stepped.none s else s.step input

end SyncCore.History

namespace SyncCore.ReadState

def State.stepHeld {H : Type} (s : State) (held : Bool) (input : Input H) : Stepped H :=
  if held && Priority.readStateInputHeld input then Stepped.none s else s.step input

end SyncCore.ReadState

namespace SyncCore.Outbox

def State.stepHeld {H : Type} (s : State) (held : Bool) (input : Input H) : Stepped H :=
  if held && Priority.outboxInputHeld input then Stepped.none s else s.step input

end SyncCore.Outbox
