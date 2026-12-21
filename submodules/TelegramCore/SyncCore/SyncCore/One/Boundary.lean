import SyncCore.Sync
import SyncCore.History.Host

/-!
The one machine's boundary (the one machine's phase B, spec §5.2–§5.3): today's eleven machines (`Sync.State`) behind
one step, with the host's glue as Lean state (`Glue`) and the clocks as an input of every step. Inputs and effects
are today's, routed (`Sync.Input`, `Sync.Effect`); the glue's own come in by group (phase B, Tasks 4–8).

The inbox is Lean state (R4): the host posts an input with a tag of its own (an object it reads back through
`Head` when the input is next, as today's host reads its queue's head: the recorder, the chain's cause, the outbox's
step input); an input the step makes itself has no tag and `Head` names it.
-/

-- History's host effect, compared in the one machine's guards and proofs (its own file derives no equality).
deriving instance DecidableEq for SyncCore.History.HostPlan
deriving instance DecidableEq for SyncCore.History.HostEffect

namespace SyncCore.One

/-- The clocks a step reads, in milliseconds (R1): the wall clock, the uptime, and the time connected. -/
structure Clock where
  wall : Nat
  up : Nat
  connected : Nat
  deriving DecidableEq, Repr, Inhabited

/-- What the host's `init` fixes: the machines' policies, the cap (the tests shorten it) and the refresh timers'
scale (per mille). -/
structure Config where
  kind : Account.PolicyKind
  gapWaitMillis : Nat
  channelLimit : Nat
  capMillis : Nat := 10000
  refreshScalePerMille : Nat := 1000
  deriving DecidableEq, Repr, Inhabited

/-- The eleven machines, by name: what tags a token, and what `Head` names of an input the step made. -/
inductive Domain where
  | account
  | channels
  | chatList
  | history
  | topicList
  | readState
  | outbox
  | priority
  | refs
  | counters
  | refresh
  deriving DecidableEq, Repr, Inhabited

/-- The clock a timer counts (Task 8): uptime, or the time connected (the priority machine's cap, a refresh lease). -/
inductive ClockKind where
  | up
  | connected
  deriving DecidableEq, Repr, Inhabited

/-- A machine's timer, kept by the step (Task 8): `domain`'s `token`, due at `due` on `kind`'s clock; a refresh period's
or retry's wall-clock deadline (`wallAt`), which the foreground re-arms by; `seq`, the order it was started in. -/
structure Timer where
  domain : Domain
  token : Token
  kind : ClockKind
  due : Nat
  wallAt : Option Nat
  seq : Nat
  deriving DecidableEq, Repr, Inhabited

/-- An entry of the root list's top page as the store holds it: its channel, if it is one, and its rank, numbers that
compare lexicographically as its `ChatListIndex` does (the host builds them: pinned first, then the message index). -/
structure PageEntry where
  channel : Option ChannelId
  rank : List Nat
  deriving DecidableEq, Repr, Inhabited

/-- The top a catch-up's `updateChannelTooLong` carried for a channel, as a rank (`PageEntry.rank`'s, built by the
host from the top's message index). -/
structure ChannelTop where
  channel : ChannelId
  rank : List Nat
  /-- The commit stored the message the update carried (layer 238's `last_message`): the store shows the channel at its
  top, so it is none of the page's channels (`rankedFirstPage`) and its reset waits for the release. -/
  stored : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- The first page as the core knows it: the store's page as last read, the channels the current catch-up named too
long with their tops, the page's channels ranked from both, the pending ones the priority machine was last told, and
the chain that runs and how many have started. -/
structure Page where
  known : Bool := false
  store : List PageEntry := []
  named : List ChannelId := []
  tops : List ChannelTop := []
  channels : List ChannelId := []
  lastPending : List ChannelId := []
  inChain : Bool := false
  generation : Nat := 0
  /-- The read's hole above the page (`HostInput.firstPage`), which the priority machine is given with the page. -/
  holeAbove : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A channel's position as a page answered it: its pts there, what the store held, whether it can be asked. -/
structure Position (H : Type) where
  channel : ChannelId
  stored : Option Channels.ChannelState
  reachable : Bool
  pts : Option Nat
  /-- The update source the push carries (an empty one, as the executors gave it). -/
  source : H
  deriving DecidableEq, Repr, Inhabited

/-- The host's own inputs: the launch, the store's reads for the start and the first page, the resets named, a page's
commit, the refresh machine's environment and the foreground. -/
inductive HostInput (H : Type) where
  /-- `reset()`: the account's launch input; the first one holds background work until a release (main app) and may
  launch the refresh machine. -/
  | launched
  /-- The store was read for the start (`Effect.readStoredStateForStart`, or a launch's or a reset's read): with a
  state, the other machines start (M8a), the kept inputs given in order, a kept chat-list want only if `chatListHoles`
  (the holes a reset's write left) is `none` or holds its hole. -/
  | storedStateRead (hasState : Bool) (chatListHoles : Option (Array ChatList.Hole))
  /-- Channels named for a reset: by a getDifference commit (`fromAccount`, into the chain's context, each once) or the
  extension's difference commit (outside any context, as given). -/
  | namedResets (channels : List ChannelId) (tops : List ChannelTop) (fromAccount : Bool)
  /-- Channels the store owes a reset that another process recorded: each asked once, outside any context. -/
  | owedResets (channels : List ChannelId)
  /-- A chat-list or topic-list page committed (`commit`, the host's tag), with the positions of the channels it
  carried: each observed (`observe`), then the commit, one at a time. -/
  | pageCommitted (commit : Sync.Input H) (tag : H) (positions : List (Position H))
  /-- The store's first page as read (`Effect.readFirstPage`): it is ranked with the named channels and the priority
  machine gets it with its channels' work now (main app only). -/
  | firstPage (entries : List PageEntry) (holeAbove : Bool)
  /-- After the first page's read of a chain's end: the chain's commit is fed if no newer chain started (main app). -/
  | firstPageChainEnd (chain : Nat)
  /-- The account handed over the refresh machine's environment: it launches with the core (once). -/
  | refreshEnabled
  /-- The app came to the foreground: the refresh machine is held until the resume's catch-up releases, or the cap of
  connected time passes; the refresh timers re-armed by their wall-clock deadlines. -/
  | foreground
  /-- The host's one timer fired (`Effect.wake`): the step fires what is due. -/
  | wake
  /-- The network connected (`on`) or not. -/
  | connected (on : Bool)
  /-- The outbox's flush of `slots`: their pre-send delays fire now. -/
  | outboxFlush (slots : List Outbox.Slot)
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- `x` joins the inbox, with the host's tag of it. -/
  | post (x : Sync.Input H) (tag : H)
  | host (x : HostInput H)
  /-- The inbox's head is stepped by its machine. -/
  | run
  deriving DecidableEq, Repr, Inhabited

/-- A machine's effect as the host reads it: `Sync.Effect`, history's with its ranges read out (`History.HostEffect`,
as `historyStep` gives them today). -/
inductive MachineEffect (H : Type) where
  | account (effect : Account.Effect H)
  | channels (effect : Channels.Effect H)
  | chatList (effect : ChatList.Effect H)
  | history (effect : History.HostEffect H)
  | topicList (effect : TopicList.Effect H)
  | readState (effect : ReadState.Effect H)
  | outbox (effect : Outbox.Effect H)
  | priority (effect : Priority.Effect)
  | refs (effect : Refs.Effect H)
  | counters (effect : Counters.Effect H)
  | refresh (effect : Refresh.Effect)
  deriving DecidableEq, Inhabited

def MachineEffect.of : Sync.Effect H → MachineEffect H
  | .account e => .account e
  | .channels e => .channels e
  | .chatList e => .chatList e
  | .history e => .history e.toHost
  | .topicList e => .topicList e
  | .readState e => .readState e
  | .outbox e => .outbox e
  | .priority e => .priority e
  | .refs e => .refs e
  | .counters e => .counters e
  | .refresh e => .refresh e

/-- A kept want offered again at the release (or the account's idle): a history want as kept; a read-state slot, a
refs key and an outbox entry as the host's store holds them now (one gone meanwhile is not given). -/
inductive Reoffer (H : Type) where
  | history (source : History.Source) (entry : History.Entry)
  | readState (key : ReadState.Key)
  | refs (key : Refs.Key)
  | outbox (entry : Outbox.Entry) (pull : Bool)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  /-- A machine's effect, tagged by its domain. -/
  | machine (e : MachineEffect H)
  /-- The inbox is not empty: the host runs it (`Input.run`) until a step returns no `more`. -/
  | more
  /-- Before the first stored state, the first input kept: the host reads whether the store holds a state, and answers
  `HostInput.storedStateRead`. -/
  | readStoredStateForStart
  /-- After a chain's `endChain`: the host feeds the account `chainEnded token taken` (`taken`: the channel machine's
  context still waits for a reset the chain's slices started). -/
  | chainEnded (token : Token) (taken : Bool)
  /-- In place of the channel machine's `resetsSettled`: the host feeds the account `channelResetsEnded` (no events:
  each reset delivered its own when it committed). -/
  | channelResetsEnded
  /-- A catch-up chain started (the launch timeline's cause, the host's). -/
  | chainStarted
  /-- The host reads the store's first page (`HostInput.firstPage`), and after a chain's end (`some` its generation)
  then gives `HostInput.firstPageChainEnd`. -/
  | readFirstPage (chain : Option Nat)
  /-- At a release or the account's idle: the host offers a kept want again as its store holds it now. -/
  | reoffer (x : Reoffer H)
  /-- The host feeds the refresh machine its launch (`held`: a hold or the resume's). -/
  | refreshLaunched (held : Bool)
  /-- The host feeds the refresh machine its hold. -/
  | refreshHeld (on : Bool)
  /-- The priority machine released background work (`capped`: its cap did). -/
  | released (capped : Bool)
  /-- The earliest deadline on each clock changed: the host wakes the step (`HostInput.wake`) at the earlier of them,
  the connected one counted only while connected. Last of a step's effects. -/
  | wake (up : Option Nat) (connected : Option Nat)
  deriving DecidableEq, Inhabited

/-- An input in the inbox, with the host's tag of it (`none`: one the step made). -/
structure Posted (H : Type) where
  input : Sync.Input H
  tag : Option H
  deriving DecidableEq, Repr, Inhabited

/-- What the host reads of the inbox's head before it runs it. -/
inductive Head (H : Type) where
  /-- An input the host posted, by its tag. -/
  | posted (tag : H)
  /-- The launch the step posted for `HostInput.launched`. -/
  | launched
  /-- Another input the step made, by its machine. -/
  | made (domain : Domain)
  /-- A timer the step fired: `domain`'s machine's `timerFired token`. -/
  | fired (domain : Domain) (token : Token)
  deriving DecidableEq, Repr, Inhabited

/-- What the hold keeps (Task 7): history wants by source and entry, read-state validations' slots, refs keys not
visible, outbox entries held (and those waiting for the account's idle), reset reads of channels off the first page. -/
structure Kept (H : Type) where
  history : List (History.Source × History.Entry) := []
  readStates : List ReadState.Key := []
  refs : List Refs.Key := []
  outbox : List (Outbox.Entry × Bool) := []
  waitingForIdle : List (Outbox.Entry × Bool) := []
  channelEffects : List (Channels.Effect H) := []
  deriving DecidableEq, Repr, Inhabited

/-- The host's glue as Lean state. -/
structure Glue (H : Type) where
  pending : List (Posted H) := []
  /-- The core was launched; the first launch's hold (main app) until the first release. -/
  launched : Bool := false
  launchHold : Bool := false
  /-- The account machine's status (`catchingUp` until its `idle`). -/
  accountCatchingUp : Bool := true
  /-- The resume's hold of the refresh machine. -/
  resumeHold : Bool := false
  refreshEnabled : Bool := false
  refreshLaunched : Bool := false
  kept : Kept H := {}
  /-- The other machines run (M8a): a state is stored, or the core is the extension's. -/
  started : Bool := false
  /-- The inputs kept before the start, in order; given one at a time once it is (`State.next`). -/
  beforeStart : List (Posted H) := []
  /-- `Effect.readStoredStateForStart` was asked. -/
  startReadAsked : Bool := false
  /-- The owed channels asked for a reset (`HostInput.owedResets`), each once. -/
  askedOwed : List ChannelId := []
  /-- Inputs given one at a time, each when the inbox is empty (a page's positions and its commit). -/
  paced : List (Posted H) := []
  page : Page := {}
  /-- The machines' timers (Task 8), and the order the next one is started in. -/
  timers : List Timer := []
  timerSeq : Nat := 0
  /-- The network is connected (`HostInput.connected`). -/
  connectedNow : Bool := false
  /-- The resume's hold ends at this connected time (the cap past the foreground). -/
  resumeUntil : Option Nat := none
  /-- The connected time the last cap started at. -/
  holdStart : Nat := 0
  /-- Each outbox slot's pre-send delay: the timer an `added` of it started. -/
  delayOf : List (Outbox.Slot × Token) := []
  /-- The earliest deadlines the host was last told (`Effect.wake`). -/
  lastWake : Option Nat × Option Nat := (none, none)
  deriving DecidableEq, Repr, Inhabited

structure State (H : Type) where
  config : Config
  clock : Clock
  sync : Sync.State H
  glue : Glue H
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State H
  effects : Array (Effect H)
  deriving Inhabited

/-- What the host's tests and its settle check read of the machine. -/
structure Probe where
  held : Bool
  phase : Priority.Status
  pendingEmpty : Bool
  keptChannelEffects : Nat
  /-- The timers the settle check waits for (`whenChannelWorkSettled(includingTimers:)`): the channels', the chat
  list's, the topic lists', the read state's, the follow-ups' and the counters'. -/
  settleTimers : Nat
  /-- The other machines run (Task 4). -/
  started : Bool
  /-- The first page's channels (the host's hold of reset reads reads them until Task 7). -/
  pageChannels : Array ChannelId
  deriving DecidableEq, Repr, Inhabited

def channelKind : Account.PolicyKind → Channels.PolicyKind
  | .mainApp => .mainApp
  | .notificationExtension => .notificationExtension

def priorityKind : Account.PolicyKind → Priority.PolicyKind
  | .mainApp => .mainApp
  | .notificationExtension => .notificationExtension

/-- The machines as today's host builds them (`SyncCoreHost.init`). -/
def initial (config : Config) : State H :=
  { config, clock := { wall := 0, up := 0, connected := 0 },
    sync := { account := Account.initial { gapWaitMillis := config.gapWaitMillis, kind := config.kind },
              channels := Channels.initial { limit := config.channelLimit, kind := channelKind config.kind },
              chatList := ChatList.initial, history := History.initial, topicList := TopicList.initial,
              readState := ReadState.initial, outbox := Outbox.initial,
              priority := Priority.initial { kind := priorityKind config.kind, capMillis := config.capMillis },
              refs := Refs.initial, counters := Counters.initial, refresh := Refresh.initial },
    glue := { started := config.kind != .mainApp } }

/-- The domain of an input. -/
def inputDomain : Sync.Input H → Domain
  | .account _ => .account
  | .channels _ => .channels
  | .chatList _ => .chatList
  | .history _ => .history
  | .topicList _ => .topicList
  | .readState _ => .readState
  | .outbox _ => .outbox
  | .priority _ => .priority
  | .refs _ => .refs
  | .counters _ => .counters
  | .refresh _ => .refresh

end SyncCore.One
