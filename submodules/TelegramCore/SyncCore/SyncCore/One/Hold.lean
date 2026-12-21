import SyncCore.One.Coordinator

/-!
The hold's buffers and the release (phase B, Task 7): while background work is held (a catch-up's hold, or the first
launch's until the first release) the one step keeps a preload's history want, a read-state validation, an outbox pull
or an entry of a tag held whole (both from before the launch too), and a reset's read of a channel off the first page;
an invisible refs want is recorded (the machine's held step drops it). While the account catches up, an installed-sets
entry waits for its idle. The release offers everything kept again, in order (the reads first, then history, the
validations by slot, refs by kind and peer, the outbox as kept), each as the host's store holds it then. Checked when an
input is posted, as the host checked it when fed (R5).
-/

namespace SyncCore.One

def State.held (s : State H) : Bool := s.sync.priority.held || s.glue.launchHold

/-- Background as the outbox and validations know it: held, or the main app not launched yet. -/
def State.backgroundHeld (s : State H) : Bool := s.held || (s.config.kind == .mainApp && !s.glue.launched)

def State.withKept (s : State H) (kept : Kept H) : State H := { s with glue := { s.glue with kept } }

/-- What the hold does with a posted input: keeps it (or withdraws a kept one) and posts nothing, or lets it pass. -/
inductive HoldRule (H : Type) where
  | consumed (s : State H)
  | pass (s : State H)

def tagWaitsForIdle : Outbox.Tag → Bool
  | .installedStickers | .installedMasks | .installedEmoji => true
  | _ => false

def State.holdPost (s : State H) : Sync.Input H → HoldRule H
  | .history (.wanted source entry) =>
    if s.held && Priority.historyClass source == .background then
      let k := s.glue.kept
      .consumed (s.withKept { k with history := if k.history.contains (source, entry) then k.history else k.history ++ [(source, entry)] })
    else .pass s
  | .history (.unwanted source entry) =>
    if s.glue.kept.history.contains (source, entry) then
      .consumed (s.withKept { s.glue.kept with history := s.glue.kept.history.erase (source, entry) })
    else .pass s
  | .readState (.validate key _) =>
    if s.backgroundHeld then
      let k := s.glue.kept
      .consumed (s.withKept { k with readStates := if k.readStates.contains key then k.readStates else k.readStates ++ [key] })
    else .pass s
  | .refs (.wanted key _ visible) =>
    if s.held && !visible then
      let k := s.glue.kept
      .pass (s.withKept { k with refs := if k.refs.contains key then k.refs else k.refs ++ [key] })
    else .pass s
  | .refs (.dropped key) => .pass (s.withKept { s.glue.kept with refs := s.glue.kept.refs.erase key })
  | .outbox (.added entry pull) =>
    let k := s.glue.kept
    if s.backgroundHeld && Priority.outboxEntryHeld entry.slot.tag pull then
      .consumed (s.withKept { k with outbox := k.outbox ++ [(entry, pull)] })
    else if s.glue.accountCatchingUp && tagWaitsForIdle entry.slot.tag then
      .consumed (s.withKept { k with waitingForIdle := k.waitingForIdle ++ [(entry, pull)] })
    else .pass s
  | .outbox (.removed slot) =>
    let k := s.glue.kept
    .pass (s.withKept { k with outbox := k.outbox.filter (·.1.slot != slot),
                                waitingForIdle := k.waitingForIdle.filter (·.1.slot != slot) })
  | _ => .pass s

/-- A channel effect the hold keeps: the start of a reset of a channel off the first page, while held. -/
def State.holdsChannelEffect (s : State H) (e : Channels.Effect H) : Bool :=
  match e with
  | .readState _ c => s.held && !s.glue.page.channels.contains c && (Priority.startsReset s.sync.channels e).isSome
  | _ => false

/-- The kept channel effects the hold no longer keeps, given in order; the rest stay. -/
def State.handBack (s : State H) : Stepped H :=
  let k := s.glue.kept
  let given := k.channelEffects.filter (!s.holdsChannelEffect ·)
  let still := k.channelEffects.filter (s.holdsChannelEffect ·)
  { state := s.withKept { k with channelEffects := still }, effects := (given.map fun e => .machine (.channels e)).toArray }

def readStateKeyLt (a b : ReadState.Key) : Bool :=
  a.peer < b.peer || (a.peer == b.peer && match a.thread, b.thread with
    | none, some _ => true
    | some x, some y => x < y
    | _, _ => false)

def refsKindIndex : Refs.Kind → Nat
  | .reply => 0
  | .message => 1
  | .story => 2
  | .topic => 3
  | .emoji => 4

def refsKeyLt (a b : Refs.Key) : Bool :=
  refsKindIndex a.kind < refsKindIndex b.kind || (refsKindIndex a.kind == refsKindIndex b.kind && a.peer < b.peer)

def State.refreshHeldEffect (s : State H) : Array (Effect H) :=
  if s.glue.refreshLaunched then #[.refreshHeld (s.held || s.glue.resumeHold)] else #[]

/-- The release (the priority machine's `release`): the first launch's hold ends; the kept reads given, then every kept
want offered again in its order; the resume's hold ends; the refresh machine hears of it; `released`. -/
def State.release (s : State H) (capped : Bool) : Stepped H :=
  let s := { s with glue := { s.glue with launchHold := false } }
  let back := s.handBack
  let s := back.state
  let k := s.glue.kept
  let offers : Array (Effect H) :=
    (k.history.map fun (x : History.Source × History.Entry) => Effect.reoffer (.history x.1 x.2)).toArray ++
    ((k.readStates.mergeSort readStateKeyLt).map fun key => Effect.reoffer (.readState key)).toArray ++
    ((k.refs.mergeSort refsKeyLt).map fun key => Effect.reoffer (.refs key)).toArray ++
    (k.outbox.map fun (x : Outbox.Entry × Bool) => Effect.reoffer (.outbox x.1 x.2)).toArray
  let s := s.withKept { k with history := [], readStates := [], refs := [], outbox := [] }
  let s := { s with glue := { s.glue with resumeHold := false, resumeUntil := none } }
  { state := s, effects := back.effects ++ offers ++ s.refreshHeldEffect ++ #[.released capped] }

/-- A priority machine's effect as the step gives it: its hold reaches the refresh machine, its release is the
release's sequence. -/
def State.priorityGlue (s : State H) (e : Priority.Effect) : Stepped H :=
  match e with
  | .hold c => { state := s, effects := #[.machine (.priority (.hold c))] ++ s.refreshHeldEffect }
  | .release c capped =>
    let r := s.release capped
    { state := r.state, effects := #[.machine (.priority (.release c capped))] ++ r.effects }
  | e => { state := s, effects := #[.machine (.priority e)] }

/-- The account's status: catching up, or idle, when what waited for it is offered. -/
def State.statusGlue (s : State H) (st : SyncStatus) : Stepped H :=
  match st with
  | .catchingUp =>
    { state := { s with glue := { s.glue with accountCatchingUp := true } }, effects := #[.machine (.account (.status st))] }
  | .idle =>
    let k := s.glue.kept
    let s := { (s.withKept { k with waitingForIdle := [] }) with glue := { (s.withKept { k with waitingForIdle := [] }).glue with accountCatchingUp := false } }
    { state := s, effects := #[.machine (.account (.status st))] ++
        (k.waitingForIdle.map fun (x : Outbox.Entry × Bool) => Effect.reoffer (.outbox x.1 x.2)).toArray }

/-- A machine's effect as the step gives it, `s` the state as the effects before it left it. -/
def State.glueOne (s : State H) (e : Sync.Effect H) : Stepped H :=
  match e with
  | .channels ce =>
    if s.holdsChannelEffect ce then
      { state := s.withKept { s.glue.kept with channelEffects := s.glue.kept.channelEffects ++ [ce] }, effects := #[] }
    else { state := s, effects := glueEffects s e }
  | .priority pe => s.priorityGlue pe
  | .account (.status st) => s.statusGlue st
  | e => { state := s, effects := glueEffects s e }

end SyncCore.One
