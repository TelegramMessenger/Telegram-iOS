import SyncCore.Priority.Boundary
import SyncCore.Channels.Step

/-!
The priority machine (M7 plan decision 2, with the owner's rulings of 2026-11-02): a catch-up's phase and the hold of
the `background` class.

- A chain's start (launch, `updatesTooLong`, a gap, a new session) holds `background` and starts the cap's timer,
  unless a hold is on (its timer is kept: the cap counts from the chain that started the hold), and reports
  `catchingUp` unless it already is.
- `chatListCurrent` (decision 5) once the chain has committed, the first page is known, no chat-list hole lies above
  it and none of its channels has work; then `background` is released.
- The cap's timer releases `background` while the phase stays (decision 7), logged by the host (`capped`).
- `idle` (the account machine's: every reset committed) reports `idle` and releases.

Nothing is dropped: a hold only tells the host to keep a class's new wants until the release, and a request already
running runs on. The extension's machine is inert (decision 10).

Below are the two reads of the channel machine the host makes for it (and the world's hold of channel resets):
which of the first page's channels have work (`pendingAmong`), and whether a `readState` effect starts a reset
(`startsReset`).
-/

namespace SyncCore.Priority

structure State where
  policy : Policy
  phase : Status := .catchingUp
  /-- The chain that began last has committed. -/
  committed : Bool := false
  /-- The host has read the first page. -/
  known : Bool := false
  firstPage : List ChannelId := []
  holeAbove : Bool := false
  pending : List ChannelId := []
  held : Bool := false
  /-- The cap's timer while a hold is on. -/
  timer : Option Token := none
  nextToken : Nat := 0
  deriving DecidableEq, Repr, Inhabited

structure Stepped where
  state : State
  effects : Array Effect
  deriving DecidableEq, Repr, Inhabited

/-- The account machine starts `catchingUp` (its launch poll), and so does this one. -/
def initial (policy : Policy) : State := { policy }

def Stepped.none (s : State) : Stepped := { state := s, effects := #[] }

/-- The first page is current, as far as the host has told: the chain committed, the page read, no hole above it, and
none of its channels with work. -/
def State.current (s : State) : Bool :=
  s.committed && s.known && !s.holeAbove && s.firstPage.all fun c => !s.pending.contains c

/-- The hold ends (at `chatListCurrent`, the cap, `idle`). -/
def State.release (s : State) (capped : Bool) : State × Array Effect :=
  if s.held then ({ s with held := false, timer := none }, #[.release .background capped]) else (s, #[])

/-- After any input: a catch-up whose first page became current reports `chatListCurrent` and releases. -/
def State.settle (s : State) : Stepped :=
  if s.phase == .catchingUp && s.current then
    let released := ({ s with phase := .chatListCurrent } : State).release false
    { state := released.1, effects := #[.status .chatListCurrent] ++ released.2 }
  else Stepped.none s

def State.onChainStarted (s : State) : Stepped :=
  let s1 : State := { s with committed := false }
  let held : State × Array Effect :=
    if s1.held then (s1, #[])
    else ({ s1 with held := true, timer := some ⟨s1.nextToken⟩, nextToken := s1.nextToken + 1 },
          #[.hold .background, .startTimer ⟨s1.nextToken⟩ s1.policy.capMillis])
  let reported : State × Array Effect :=
    if held.1.phase == .catchingUp then (held.1, #[]) else ({ held.1 with phase := .catchingUp }, #[.status .catchingUp])
  { state := reported.1, effects := reported.2 ++ held.2 }

def State.onIdle (s : State) : Stepped :=
  let reported : State × Array Effect :=
    if s.phase == .idle then ({ s with committed := true }, #[])
    else ({ s with phase := .idle, committed := true }, #[.status .idle])
  let released := reported.1.release false
  { state := released.1, effects := reported.2 ++ released.2 }

def State.onTimerFired (s : State) (t : Token) : Stepped :=
  if s.held && s.timer == some t then
    let released := s.release true
    { state := released.1, effects := released.2 }
  else Stepped.none s

def State.stepMain (s : State) : Input → Stepped
  | .chainStarted => s.onChainStarted
  | .chainEnded => ({ s with committed := true } : State).settle
  | .idle => s.onIdle
  | .firstPage channels holeAbove pending =>
    ({ s with known := true, firstPage := channels, holeAbove, pending } : State).settle
  | .pending channels => ({ s with pending := channels } : State).settle
  | .timerFired t => s.onTimerFired t

def State.step (s : State) (input : Input) : Stepped :=
  match s.policy.kind with
  | .mainApp => s.stepMain input
  | .notificationExtension => Stepped.none s

/-! ### The host's reads of the channel machine -/

/-- A channel has work: a request, read, retry or commit running, a reset or a poll wanted, or pushes held (an
excluded channel has none: it asks nothing until sighted). A view's timer is not work. -/
def channelHasWork {H : Type} (c : Channels.Channel H) : Bool :=
  !c.excluded && (c.running.isSome || c.wantReset || c.wantPoll || !c.held.isEmpty)

/-- The channels of `ids` that have work, in `ids`' order. -/
def pendingAmong {H : Type} (s : Channels.State H) (ids : List ChannelId) : List ChannelId :=
  ids.filter fun id => channelHasWork (s.get id)

/-- The channel whose reset the effect starts: a `readState` whose channel runs the read of a reset under its token. -/
def startsReset {H : Type} (s : Channels.State H) : Channels.Effect H → Option ChannelId
  | .readState t id => if (s.get id).running == some (.read t true) then some id else none
  | _ => none

/-- The host keeps a channel effect while `background` is held: the start of a reset of a channel off the first page.
-/
def holdsChannelEffect {H : Type} (p : State) (s : Channels.State H) (e : Channels.Effect H) : Bool :=
  p.held && match startsReset s e with
    | some id => !p.firstPage.contains id
    | none => false

end SyncCore.Priority
