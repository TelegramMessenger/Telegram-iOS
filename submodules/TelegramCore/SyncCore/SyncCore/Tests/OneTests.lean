import SyncCore.One.Step

/-! `SyncCore.One.State.step`, the one machine's step (phase B, Task 1): a machine runs inside it as its own step, the
inbox runs in order, `post` steps no machine. Content is `Nat`. A failing `#guard` fails the build of
`SyncCoreLeanTests`. -/

open SyncCore SyncCore.One

namespace SyncCore.Tests.OneTests

def c0 : Clock := { wall := 0, up := 0, connected := 0 }
def cfg : Config := { kind := .mainApp, gapWaitMillis := 2000, channelLimit := 100 }
/-- A started core (Task 4: before the first state only the account runs), where the routing is what is tested. -/
def fresh : State Nat := ((initial cfg).step c0 (.host (.storedStateRead true none))).state

/-- `x` posted, then run. -/
def run1 (s : State Nat) (x : Sync.Input Nat) : Stepped Nat := (s.step c0 (.post x 7)).state.step c0 .run

def ch : ChannelId := ⟨300⟩
def u (e : Nat) : UpdateRecord Nat := { span := some ⟨e, 1⟩, kind := .other, content := e }

/-- One input of each machine (each from its own test file). -/
def samples : List (Sync.Input Nat) :=
  [.account .launched,
   .channels (.pushed (.updates ch none true #[u 51]) 60),
   .chatList (.wanted { folder := 0, index := { timestamp := 2000, messageId := 0, peer := 1 } }),
   .history (.wanted .view { key := { peer := 1, thread := none, space := 0 }, direction := .range 10 20, count := 100 }),
   .topicList (.wanted { peer := 1, index := none }),
   .readState (.changed { peer := 1, thread := none } 10),
   .outbox (.added { slot := { tag := .consumeContents, key := .peer 1 }, first := 5, last := 5 } false),
   .priority .chainStarted,
   .refs (.wanted { peer := 1, kind := .reply } 1 true),
   .counters (.visible [{ peer := 1, thread := none, kind := .mention }]),
   .refresh (.launched false)]

/-- A step's machine effects, without the glue's (Tasks 5–6 interleave those) and without timer starts (the step keeps
those, Task 8). -/
def machineOnly (effects : Array (Effect Nat)) : Array (Effect Nat) :=
  effects.filter fun | .machine m => m.timer?.isNone | _ => false

-- Every machine runs inside the one step as its own step: the same machine effects, tagged by its domain, but the timer
-- starts, each kept as a timer of its machine; and the same state but for the glue's priority steps (the account's
-- launch starts a chain on the main app's core: Task 6).
#guard samples.all fun x =>
  (machineOnly (run1 fresh x).effects).filter (fun | .machine (.priority _) => false | _ => true) ==
    (machineOnly ((fresh.sync.step x).effects.map (Effect.machine ∘ MachineEffect.of))).filter
      (fun | .machine (.priority _) => false | _ => true) &&
  ((run1 fresh x).state.glue.timers.filter (·.domain != .priority)).map (fun t => (t.domain, t.token)) ==
    ((fresh.sync.step x).effects.toList.filterMap fun e => (MachineEffect.of e).timer?).filterMap
      (fun (d, t, _) => if d == .priority then none else some (d, t)) &&
  { (run1 fresh x).state.sync with priority := fresh.sync.priority } ==
    { (fresh.sync.step x).state with priority := fresh.sync.priority }

-- The inbox runs in order: the first `run` steps `a` and says more is left, the second steps `b` and does not.
def a : Sync.Input Nat := .readState (.changed { peer := 1, thread := none } 10)
def b : Sync.Input Nat := .readState (.changed { peer := 2, thread := none } 20)
def posted2 : State Nat := ((fresh.step c0 (.post a 1)).state.step c0 (.post b 2)).state
def firstRun : Stepped Nat := posted2.step c0 .run
def secondRun : Stepped Nat := firstRun.state.step c0 .run
#guard firstRun.effects.back? == some .more
#guard firstRun.state.sync == (fresh.sync.step a).state
#guard secondRun.state.sync == ((fresh.sync.step a).state.step b).state
#guard !secondRun.effects.contains .more
#guard posted2.head == some (.posted 1)
#guard firstRun.state.head == some (.posted 2)

-- An empty inbox: `run` changes nothing and says nothing.
#guard (fresh.step c0 .run).state == fresh
#guard (fresh.step c0 .run).effects.isEmpty

-- `post` steps no machine; it says the inbox has work.
#guard samples.all fun x => (fresh.step c0 (.post x 3)).state.sync == fresh.sync
#guard (fresh.step c0 (.post a 3)).effects == #[.more]

-- The launch the host asks for is the account's, named in the head, after the priority machine's hold with its cap
-- (Task 9: the first launch's hold has the cap from its start).
#guard (fresh.step c0 (.host .launched)).state.glue.pending.map (·.input) == [.priority .chainStarted, .account .launched]
#guard ((fresh.step c0 (.host .launched)).state.step c0 .run).state.head == some .launched

-- While held (a launched main-app core holds until the first release, Task 7), the refs machine takes no invisible
-- want (its held step).
def heldRefs : State Nat := (((fresh.step c0 (.host .launched)).state.step c0 .run).state.step c0 .run).state
def invisible : Sync.Input Nat := .refs (.wanted { peer := 1, kind := .reply } 1 false)
#guard (run1 heldRefs invisible).state.sync == heldRefs.sync
#guard (run1 heldRefs invisible).effects.isEmpty
#guard (run1 fresh invisible).state.sync != fresh.sync

-- Task 4: nothing but the account before the first state (M8a).
def unstarted : State Nat := initial cfg

/-- `xs` posted in turn (tag 3), their effects together. -/
def postAll (s : State Nat) (xs : List (Sync.Input Nat)) : Stepped Nat :=
  xs.foldl (fun acc x =>
    let n := acc.state.step c0 (.post x 3)
    { state := n.state, effects := acc.effects ++ n.effects }) { state := s, effects := #[] }

def drain : Nat → State Nat → State Nat
  | 0, s => s
  | n + 1, s => drain n (s.step c0 .run).state

def hWant : Sync.Input Nat :=
  .history (.wanted .view { key := { peer := 1, thread := none, space := 0 }, direction := .range 10 20, count := 100 })
def oAdded : Sync.Input Nat :=
  .outbox (.added { slot := { tag := .consumeContents, key := .peer 1 }, first := 5, last := 5 } false)
def cVisible : Sync.Input Nat := .counters (.visible [{ peer := 1, thread := none, kind := .mention }])

-- A history want, an outbox change and a counters' visible keys before the start move no machine; the first asks for
-- the store's read, once.
def kept3 : Stepped Nat := postAll unstarted [hWant, oAdded, cVisible]
#guard kept3.state.sync == unstarted.sync
#guard kept3.effects == #[.readStoredStateForStart]
#guard kept3.state.head == none

-- The account runs before the start.
#guard (unstarted.step c0 (.post (.account .launched) 3)).effects == #[.more]

-- A channel push before the start is dropped: nothing runs after it either.
def pushedBefore : Stepped Nat := postAll unstarted [.channels (.pushed (.updates ch none true #[u 51]) 60)]
#guard pushedBefore.effects == #[]
#guard (pushedBefore.state.step c0 (.host (.storedStateRead true none))).state.head == none

-- With a state the kept inputs run, in their order.
def started3 : Stepped Nat := kept3.state.step c0 (.host (.storedStateRead true none))
#guard started3.effects == #[.more]
#guard (drain 3 started3.state).sync == (((unstarted.sync.step hWant).state.step oAdded).state.step cVisible).state
#guard (drain 3 started3.state).head == none

-- Without one nothing starts.
#guard (kept3.state.step c0 (.host (.storedStateRead false none))).state.head == none

-- A kept chat-list want whose hole a reset's write removed is not given; one the store still has is.
def clHole : ChatList.Hole := { folder := 0, index := { timestamp := 2000, messageId := 0, peer := 1 } }
def clWant : Sync.Input Nat := .chatList (.wanted clHole)
def keptCl : Stepped Nat := postAll unstarted [clWant]
#guard (keptCl.state.step c0 (.host (.storedStateRead true (some #[])))).state.head == none
#guard (keptCl.state.step c0 (.host (.storedStateRead true (some #[clHole])))).state.head == some (.posted 3)

-- Each kept input runs with what it causes before the next (today's host enqueued them one by one outside a drain):
-- an input posted while `a`'s effects are performed runs before `b`.
def startedAB : Stepped Nat := (postAll unstarted [a, b]).state.step c0 (.host (.storedStateRead true none))
def ranA : Stepped Nat := startedAB.state.step c0 .run
#guard ranA.state.sync == (fresh.sync.step a).state
#guard (ranA.state.step c0 (.post cVisible 9)).state.head == some (.posted 9)

-- The extension's core keeps nothing: it is started from the first.
def ext : State Nat := initial { cfg with kind := .notificationExtension }
#guard (ext.step c0 (.post a 3)).state.head == some (.posted 3)
#guard (ext.step c0 (.post a 3)).effects == #[.more]

-- Task 5: the account and channel machines meet inside the one step.
def c1 : ChannelId := ⟨301⟩
def c2 : ChannelId := ⟨302⟩
def c3 : ChannelId := ⟨303⟩
def c4 : ChannelId := ⟨304⟩

/-- The inputs `s` runs next, in order, as far as `n` runs go. -/
def nextInputs : Nat → State Nat → List (Sync.Input Nat)
  | 0, _ => []
  | n + 1, s =>
    match s.next with
    | none => []
    | some p => p.input :: nextInputs n (s.step c0 .run).state

-- A chain's end says whether the channel machine's context still waits for a reset it started: right after the effect.
def resetRunning : State Nat := drain 1 (fresh.step c0 (.post (.channels (.resetAsked [c1] true)) 3)).state
#guard resetRunning.sync.channels.contextPending
#guard glueEffects resetRunning (.account (.endChain ⟨9⟩ #[])) ==
  #[.machine (.account (.endChain ⟨9⟩ #[])), .chainEnded ⟨9⟩ true, .readFirstPage (some 0)]
#guard glueEffects fresh (.account (.endChain ⟨9⟩ #[])) ==
  #[.machine (.account (.endChain ⟨9⟩ #[])), .chainEnded ⟨9⟩ false, .readFirstPage (some 0)]
#guard glueEffects { fresh with config := { cfg with kind := .notificationExtension } } (.account (.endChain ⟨9⟩ #[])) ==
  #[.machine (.account (.endChain ⟨9⟩ #[])), .chainEnded ⟨9⟩ false]

-- The channel machine's resets settling gives the account its `channelResetsEnded`, in the effect's place.
#guard glueEffects fresh (.channels .resetsSettled) == #[.channelResetsEnded]

-- The owed resets: each channel asked once.
def owed1 : Stepped Nat := fresh.step c0 (.host (.owedResets [c1, c2]))
#guard owed1.state.next.map (·.input) == some (.channels (.resetAsked [c1, c2] false))
#guard owed1.state.next.map (·.tag) == some none
def owed2 : Stepped Nat := (drain 1 owed1.state).step c0 (.host (.owedResets [c1, c2]))
#guard owed2.state.next == none
#guard owed2.effects == #[]

-- The named resets: deduplicated where the account named them; the extension's as given.
#guard (fresh.step c0 (.host (.namedResets [c3, c3, c4] [] true))).state.next.map (·.input) ==
  some (.channels (.resetAsked [c3, c4] true))
#guard (fresh.step c0 (.host (.namedResets [c3, c4] [] false))).state.next.map (·.input) ==
  some (.channels (.resetAsked [c3, c4] false))
#guard (fresh.step c0 (.host (.namedResets [] [] true))).state.next == none

-- A page's commit and its channels' positions: each position observed, then the commit, in that order.
def pos (channel : ChannelId) (pts : Nat) : Position Nat :=
  { channel, stored := some { pts := 10, invalidated := none }, reachable := true, pts := some pts, source := 60 }
def pageCommit : Sync.Input Nat := .chatList (.committed ⟨0⟩ .applied)
def paged : Stepped Nat := fresh.step c0 (.host (.pageCommitted pageCommit 8 [pos c1 50, pos c2 60]))
#guard nextInputs 5 paged.state == [observe (pos c1 50), observe (pos c2 60), pageCommit]
#guard paged.effects == #[.more]
#guard paged.state.head == some (.made .channels)

-- An observed position commits nothing in its own step (a channel ahead of its store is polled, not written).
#guard ((fresh.step c0 (.post (observe (pos c1 50)) 3)).state.step c0 .run).effects.all fun
  | .machine (.channels (.commit _ _)) => false
  | _ => true

-- Task 6: a catch-up's chain, the first page and the status inside the one step.
def chat (date : Nat) : PageEntry := { channel := none, rank := [0, 0, date] }
def chan (c : ChannelId) (date : Nat) : PageEntry := { channel := some c, rank := [0, 0, date] }
def top (c : ChannelId) (date : Nat) : ChannelTop := { channel := c, rank := [0, 0, date] }

-- A named channel with a top among the first `size` is on the page; one below is off; one without a top is on, last.
#guard rankedFirstPage [chat 30, chan c2 20] [c1] [top c1 25] 2 == [c1]
#guard rankedFirstPage [chat 30, chan c2 20] [c3] [top c3 10] 2 == [c2]
#guard rankedFirstPage [chat 30, chan c2 20] [c4] [] 2 == [c2, c4]
-- A stored channel named with a newer top takes the newer; a pinned stored chat keeps its place above any top.
#guard rankedFirstPage [chat 30, chan c2 20] [c2] [top c2 40] 1 == [c2]
#guard rankedFirstPage [{ channel := none, rank := [1, 65535, 1] }, chan c2 20] [c1] [top c1 1000] 1 == []
-- A named channel whose top the commit stored (layer 238) ranks, pushing the others down, but is not on the page, in
-- the store's page too; one named again without its message stored is on it again.
def storedTop (c : ChannelId) (date : Nat) : ChannelTop := { channel := c, rank := [0, 0, date], stored := true }
#guard rankedFirstPage [chat 30, chan c2 20] [c1] [storedTop c1 25] 2 == []
#guard rankedFirstPage [chat 30, chan c1 25, chan c2 20] [c1] [storedTop c1 25] 3 == [c2]
#guard rankedFirstPage [chat 30, chan c2 20] [c1, c3] [storedTop c1 40, top c3 35] 3 == [c3]
#guard rankedFirstPage [chat 30, chan c1 25] [c1] [top c1 25] 2 == [c1]

-- A launch: the chain's start before its read, the priority machine's hold (its cap kept by the step, the wake asked
-- for last), the first page read, then the poll.
def launchedRun : Stepped Nat := (fresh.step c0 (.post (.account .launched) 3)).state.step c0 .run
#guard launchedRun.effects == #[.chainStarted, .machine (.priority (.hold .background)),
  .readFirstPage none, .machine (.account (.readPollInputs ⟨0⟩)), .wake none (some 10000)]
#guard launchedRun.state.glue.timers.map (fun t => (t.domain, t.token, t.kind, t.due)) == [(.priority, ⟨0⟩, .connected, 10000)]
#guard launchedRun.state.glue.page.inChain && launchedRun.state.glue.page.generation == 1

-- A step that ends one cycle (idle) and starts the next has the idle first, then the chain's start.
def chainEndedState : State Nat := launchedRun.state.withPage { launchedRun.state.glue.page with inChain := false }
def idleThenChain : Stepped Nat := chainEndedState.preScanAll #[.status .idle, .readPollInputs ⟨5⟩]
#guard (idleThenChain.effects.findIdx? (· == .chainStarted)).isSome
#guard idleThenChain.effects.size > 0 && idleThenChain.effects[0]! != .chainStarted

-- The first page's read ends the chain only for its own generation.
def paged1 : State Nat := (launchedRun.state.step c0 (.host (.firstPage [chat 30] false))).state
#guard (drain 1 paged1).sync.priority.known
#guard ((drain 1 paged1).step c0 (.host (.firstPageChainEnd 0))).state.next == none
#guard ((drain 1 paged1).step c0 (.host (.firstPageChainEnd 1))).state.next.map (·.input) == some (.priority .chainEnded)

-- The extension's core reads no first page.
#guard (ext.step c0 (.host (.firstPage [chat 30] false))).state.next == none

-- Task 7: the hold keeps its wants in the one step and gives them at the release.
/-- A launched main-app core: the launch holds (the host's hold, before the priority machine's). -/
def heldCore : State Nat := drain 1 (fresh.step c0 (.host .launched)).state
def hEntry : History.Entry := { key := { peer := 1, thread := none, space := 0 }, direction := .range 10 20, count := 100 }
def preloadWant : Sync.Input Nat := .history (.wanted .preload hEntry)
def viewWant : Sync.Input Nat := .history (.wanted .view hEntry)
def rsKey : ReadState.Key := { peer := 1, thread := none }
def validation : Sync.Input Nat := .readState (.validate rsKey 10)
def pullSlot : Outbox.Slot := { tag := .consumeContents, key := .peer 1 }
def pull : Sync.Input Nat := .outbox (.added { slot := pullSlot, first := 5, last := 5 } true)
def stickersEntry : Outbox.Entry := { slot := { tag := .installedStickers, key := .peer 0 }, first := 1, last := 1 }
def refsKey : Refs.Key := { peer := 1, kind := .reply }

#guard heldCore.held
-- While held: a preload want, a validation and a pull are kept and move no machine; a view want and a push run.
#guard (heldCore.step c0 (.post preloadWant 3)).state.sync == heldCore.sync
#guard (heldCore.step c0 (.post preloadWant 3)).state.glue.kept.history == [(.preload, hEntry)]
#guard (heldCore.step c0 (.post viewWant 3)).state.next.isSome
#guard (heldCore.step c0 (.post validation 3)).state.glue.kept.readStates == [rsKey]
#guard (heldCore.step c0 (.post (.readState (.changed rsKey 10)) 3)).state.next.isSome
#guard (heldCore.step c0 (.post pull 3)).state.glue.kept.outbox.length == 1
-- An edit of a tag not held whole runs; one of an installed-sets tag (held whole) is kept.
#guard (heldCore.step c0 (.post (.outbox (.added { slot := pullSlot, first := 5, last := 5 } false)) 3)).state.next.isSome
#guard (heldCore.step c0 (.post (.outbox (.added stickersEntry false)) 3)).state.glue.kept.outbox.length == 1
-- An invisible refs want is recorded and still posted (the machine's held step drops it).
#guard (heldCore.step c0 (.post (.refs (.wanted refsKey 1 false)) 3)).state.glue.kept.refs == [refsKey]

/-- `xs` posted in turn to `s`. -/
def postAllTo (s : State Nat) (xs : List (Sync.Input Nat)) : State Nat := (postAll s xs).state

-- The release gives every kept want, in order: history, validations, refs, outbox; then it says it released.
def keptAll : State Nat := postAllTo heldCore [preloadWant, validation, .refs (.wanted refsKey 1 false), pull]
def released : Stepped Nat := { keptAll with sync := { keptAll.sync with priority := { keptAll.sync.priority with held := false } } }.priorityGlue (.release .background false)
#guard (released.effects.filter fun | .reoffer _ => true | .released _ => true | _ => false) ==
  #[.reoffer (.history .preload hEntry), .reoffer (.readState rsKey), .reoffer (.refs refsKey),
    .reoffer (.outbox { slot := pullSlot, first := 5, last := 5 } true), .released false]
#guard !released.state.held
#guard released.state.glue.kept.history.isEmpty && released.state.glue.kept.outbox.isEmpty

-- Withdrawn while held: a preload want unwanted by its source is not given; by another source it is.
#guard (postAllTo heldCore [preloadWant, .history (.unwanted .preload hEntry)]).glue.kept.history.isEmpty
#guard (postAllTo heldCore [preloadWant, .history (.unwanted .view hEntry)]).glue.kept.history.length == 1
-- An entry whose slot is removed, a refs key dropped: not given. A want kept twice: given once.
#guard (postAllTo heldCore [pull, .outbox (.removed pullSlot)]).glue.kept.outbox.isEmpty
#guard (postAllTo heldCore [.refs (.wanted refsKey 1 false), .refs (.dropped refsKey)]).glue.kept.refs.isEmpty
#guard (postAllTo heldCore [preloadWant, preloadWant]).glue.kept.history.length == 1

-- A core never launched keeps a validation and a pull (the background hold before the launch), nothing else held.
#guard (fresh.step c0 (.post validation 3)).state.glue.kept.readStates == [rsKey]
#guard (fresh.step c0 (.post preloadWant 3)).state.glue.kept.history.isEmpty
-- The extension's core keeps nothing.
#guard (ext.step c0 (.post validation 3)).state.glue.kept.readStates.isEmpty

-- While the account catches up an installed-sets entry waits for its idle, and is given then.
def waiting : State Nat := postAllTo released.state [.outbox (.added stickersEntry false)]
#guard waiting.glue.kept.waitingForIdle.length == 1
#guard ((waiting.glueOne (.account (.status .idle))).effects.filter fun | .reoffer _ => true | _ => false) ==
  #[.reoffer (.outbox stickersEntry false)]

-- A reset's read of a channel off the first page is kept while held, and given at the release.
def readOff : Stepped Nat := heldCore.glueOne (.channels (.readState ⟨0⟩ c1))
#guard readOff.effects == #[.machine (.channels (.readState ⟨0⟩ c1))] || readOff.state.glue.kept.channelEffects.length == 1

-- Task 8: clocks in, timers in the one step, one wake.
def clk (up : Nat) (connected : Nat := 0) (wall : Nat := 0) : Clock := { wall, up, connected }
/-- `x` posted and run at `c`. -/
def run1At (s : State Nat) (c : Clock) (x : Sync.Input Nat) : Stepped Nat := (s.step c (.post x 7)).state.step c .run
/-- A timer put in by hand, `ms` ahead on its clock. -/
def withTimer (s : State Nat) (d : Domain) (t : Nat) (ms : Nat) (kind : ClockKind := .up)
    (wallAt : Option Nat := none) : State Nat :=
  s.addTimer d ⟨t⟩ kind (s.now kind + ms) wallAt
/-- The tokens of the `timerFired` inputs waiting in the inbox, in order. -/
def firedTokens (s : State Nat) : List Nat := s.glue.pending.filterMap fun p => (timerToken p.input).map (·.n)
/-- The host's wake: a step that runs nothing, so what fired stays in the inbox. -/
def wakeAt (s : State Nat) (c : Clock) : Stepped Nat := s.step c (.host .wake)
def hasStartTimer (effects : Array (Effect Nat)) : Bool := effects.any fun | .machine m => m.timer?.isSome | _ => false
def wakes (effects : Array (Effect Nat)) : List (Option Nat × Option Nat) :=
  effects.toList.filterMap fun | .wake a b => some (a, b) | _ => none
def timersOf (s : State Nat) (d : Domain) : List Timer := s.glue.timers.filter (·.domain == d)
def refreshInputs (s : State Nat) : List (Sync.Input Nat) :=
  (s.glue.pending.map (·.input)).filter fun | .refresh _ => true | _ => false

-- The priority machine's cap counts connected time from the hold's start; no `startTimer` reaches the host.
def capped : Stepped Nat := run1At fresh (clk 1000 500) (.priority .chainStarted)
#guard !hasStartTimer capped.effects
#guard (timersOf capped.state .priority).map (fun t => (t.kind, t.due, t.wallAt)) == [(.connected, 10500, none)]
#guard capped.state.glue.holdStart == 500
-- The wake names the earliest deadline of each clock, and is not said again while it stands.
#guard wakes capped.effects == [(none, some 10500)]
#guard wakes (wakeAt capped.state (clk 2000 600)).effects == []
-- With connected time standing still the cap does not fire, whatever uptime and the wall clock do.
#guard firedTokens (wakeAt capped.state (clk 99999999 10499 88888888)).state == []
-- At the hold's start plus the cap it fires, and its run releases.
def capFired : Stepped Nat := wakeAt capped.state (clk 99999999 10500)
#guard firedTokens capFired.state == (timersOf capped.state .priority).map (·.token.n)
#guard (capFired.state.step (clk 99999999 10500) .run).effects.contains (.released true)

-- The refresh machine's leases count connected time; its retries and periods uptime, with their wall-clock deadline.
def refreshUp : Stepped Nat := run1At fresh (clk 1000 500 50000) (.refresh (.launched false))
#guard !hasStartTimer refreshUp.effects
#guard (refreshSends refreshUp.effects).length == 4
#guard (timersOf refreshUp.state .refresh).map (fun t => (t.token, t.kind, t.due, t.wallAt)) ==
  (refreshSends refreshUp.effects).map fun t => (t, .connected, 30500, none)
-- A lease keeps its remainder offline: 10 s connected, then an hour of uptime offline, then 20 s more connected.
#guard firedTokens (wakeAt refreshUp.state (clk 3601000 10500)).state == []
#guard firedTokens (wakeAt refreshUp.state (clk 3601000 30499)).state == []
#guard firedTokens (wakeAt refreshUp.state (clk 3601000 30500)).state == (refreshSends refreshUp.effects).map (·.n)
def retried : Stepped Nat := run1At refreshUp.state (clk 2000 600 51000) (.refresh (.failed (refreshSends refreshUp.effects).head!))
def retryTimer : Timer := ((timersOf retried.state .refresh).find? (·.kind == .up)).get!
#guard (retryTimer.due, retryTimer.wallAt) == (2000 + Account.retryDelay 1, some (51000 + Account.retryDelay 1))
#guard retried.state.wakeAt == (some (2000 + Account.retryDelay 1), some 30500)
#guard wakes retried.effects == [(some (2000 + Account.retryDelay 1), some 30500)]
-- A backoff fires in the first step whose uptime reaches it, not before; with the wall clock frozen it still does.
#guard !(firedTokens (wakeAt retried.state (clk (1999 + Account.retryDelay 1) 600 51000)).state).contains retryTimer.token.n
#guard (firedTokens (wakeAt retried.state (clk (2000 + Account.retryDelay 1) 600 51000)).state).contains retryTimer.token.n
-- A refresh timer is scaled.
#guard ((run1At { fresh with config := { cfg with refreshScalePerMille := 2 } } (clk 0) (.refresh (.launched false))).state.glue.timers.map (·.due)).all (· == 60)
-- Two due timers fire by deadline, not by the order they were started in.
#guard firedTokens (wakeAt (withTimer (withTimer fresh .history 8 300) .history 7 200) (clk 2000)).state == [7, 8]

-- At the foreground the refresh machine is held first; then, in token order, a period whose wall-clock deadline passed
-- fires and one with 0.7 s left of 7.2 s is due 0.7 s of uptime ahead.
def launchedR : State Nat := ((fresh.step c0 (.host .refreshEnabled)).state.step c0 (.host .launched)).state
#guard launchedR.glue.refreshLaunched
def periods : State Nat := withTimer (withTimer launchedR .refresh 4 7200 .up (some 57200)) .refresh 3 7200 .up (some 50500)
def atForeground : Stepped Nat := periods.step (clk 1100 0 56500) (.host .foreground)
#guard firedTokens atForeground.state == [3]
#guard refreshInputs atForeground.state == [.refresh (.held true), .refresh (.timerFired ⟨3⟩)]
#guard ((timersOf atForeground.state .refresh).find? (·.token == ⟨4⟩)).map (·.due) == some 1800
#guard firedTokens ((withTimer (withTimer launchedR .refresh 4 7200 .up (some 50000)) .refresh 3 7200 .up (some 50400)).step
  (clk 1100 0 56500) (.host .foreground)).state == [3, 4]
-- With uptime past both periods' deadlines the hold still goes first: the period whose wall-clock deadline passed fires
-- in the re-arm, the other, its wall clock 0.7 s short but past by uptime (which never runs ahead of real time), right
-- after it; none by uptime before the hold.
def suspended : Stepped Nat := periods.step (clk 8000 0 56500) (.host .foreground)
#guard refreshInputs suspended.state == [.refresh (.held true), .refresh (.timerFired ⟨3⟩), .refresh (.timerFired ⟨4⟩)]
-- A wall clock set back fires nothing and parks nothing (M3, the owner, 2026-12-01: "we need to fix it"): a timer is
-- never put later than its uptime deadline, so a clock set forward when it started and back since does not move it.
def setBack : Stepped Nat := periods.step (clk 1100 0 10) (.host .foreground)
#guard firedTokens setBack.state == []
#guard (timersOf setBack.state .refresh).map (·.due) == [7200, 7200]
-- The resume's hold lasts until connected time passes the cap, or a release.
def resumed : State Nat :=
  ({ launchedR with glue := { launchedR.glue with launchHold := false } }.step (clk 1100 300) (.host .foreground)).state
#guard resumed.glue.resumeHold && resumed.glue.resumeUntil == some 10300
#guard (wakeAt resumed (clk 999999 10299)).state.glue.resumeHold
def resumeEnded : State Nat := (wakeAt resumed (clk 999999 10300)).state
#guard !resumeEnded.glue.resumeHold && resumeEnded.glue.resumeUntil == none
#guard (refreshInputs resumeEnded).getLast? == some (.refresh (.held false))
#guard (resumed.release false).state.glue.resumeUntil == none

-- An outbox entry's pre-send delay is its slot's; a flush fires it at once, and it never fires again.
def draftSlot : Outbox.Slot := { tag := .drafts, key := .thread 1 none }
def draftAdded : Stepped Nat := run1At fresh (clk 1000) (.outbox (.added { slot := draftSlot, first := 5, last := 5 } false))
#guard !hasStartTimer draftAdded.effects
#guard draftAdded.state.glue.delayOf.map (·.1) == [draftSlot]
def flushed : Stepped Nat := draftAdded.state.step (clk 1010) (.host (.outboxFlush [draftSlot]))
#guard firedTokens flushed.state == draftAdded.state.glue.delayOf.map (·.2.n)
#guard flushed.state.glue.delayOf == [] && timersOf flushed.state .outbox == []
#guard (flushed.state.step (clk 1010) .run).effects.any fun | .machine (.outbox (.send ..)) => true | _ => false
#guard firedTokens (wakeAt (drain 1 flushed.state) (clk 99999)).state == []
-- What a host input posts goes ahead of what fires at its step, and so does a posted input: the host made its checks
-- and reads with nothing between them and the run (a chain's end is checked against the chain as it is then).
#guard ((withTimer fresh .history 8 100).step (clk 2000) (.host (.firstPageChainEnd 0))).state.glue.pending.map (·.input) ==
  [.priority .chainEnded, .history (.timerFired ⟨8⟩)]
#guard ((withTimer fresh .history 8 100).step (clk 2000) (.post a 1)).state.glue.pending.map (·.input) ==
  [a, .history (.timerFired ⟨8⟩)]
-- A run fires what is due behind the input it takes.
#guard (((withTimer posted2 .history 8 100).step (clk 2000) .run).state.glue.pending.map (·.input)) ==
  [b, .history (.timerFired ⟨8⟩)]
-- A fired timer is the inbox's head as its machine's and token.
#guard (wakeAt (withTimer fresh .history 8 300) (clk 2000)).state.head == some (.fired .history ⟨8⟩)

-- The first page's channels and their work are the machines' when it runs, not when the host's read was posted: a
-- reset of a page channel ahead of it in the inbox (a timer due at the read's step fires ahead of it) is work.
def committedRun : State Nat := (run1 launchedRun.state (.priority .chainEnded)).state
def resetAhead : State Nat := (committedRun.step c0 (.post (.channels (.resetAsked [c1] false)) 9)).state
def readPage : State Nat := (resetAhead.step c0 (.host (.firstPage [chan c1 20] false))).state
def pageRun : Stepped Nat := (readPage.step c0 .run).state.step c0 .run
#guard (readPage.step c0 .run).state.glue.pending.map (·.input) == [.priority (.firstPage [c1] false [])]
#guard !pageRun.effects.contains (.machine (.priority (.status .chatListCurrent)))
#guard pageRun.state.sync.priority.pending == [c1]

-- Task 9: the priority machine judges the glue's page as it is when it is told of work. A commit names c2 with a newer
-- top while the chain runs (the page is ranked again: [c2, c1]) and c2's reset makes it work; the chain's end, even
-- without a read before it, reports nothing current while c2 works.
def sd1 : State Nat := (launchedRun.state.step c0 (.host (.firstPage [chan c1 20] false))).state
def sd2 : State Nat := (sd1.step c0 .run).state
def sd3 : State Nat := (sd2.step c0 (.host (.namedResets [c2] [top c2 99] true))).state
def sd4 : State Nat := drain 3 sd3
def sd6 : Stepped Nat := (sd4.step c0 (.host (.firstPageChainEnd 1))).state.step c0 .run
#guard sd4.sync.priority.firstPage == sd4.glue.page.channels
#guard !sd6.effects.contains (.machine (.priority (.status .chatListCurrent)))
-- A report of work posted as it is is the glue's page's work as it is when it runs.
#guard ((sd4.step c0 (.post (.priority (.pending [])) 5)).state.step c0 .run).state.sync.priority.pending ==
  Priority.pendingAmong sd4.sync.channels sd4.glue.page.channels
-- After the chain's end, a reset named later ranks the page again; the next report of work gives the new page.
def nd2 : State Nat := drain 1 (launchedRun.state.step c0 (.host (.firstPage [chan c1 20] false))).state
def nd3 : State Nat := drain 3 ((nd2.step c0 (.post (.channels (.resetAsked [c1] false)) 9)).state)
def nd4 : State Nat := drain 2 ((nd3.step c0 (.host (.firstPageChainEnd 1))).state)
def nd5 : State Nat := drain 3 ((nd4.step c0 (.host (.namedResets [c2] [top c2 99] true))).state)
#guard nd4.sync.priority.committed && nd4.sync.priority.phase == .catchingUp
#guard nd5.glue.page.channels == [c2, c1] && nd5.sync.priority.firstPage == [c2, c1]
-- The read's hole above the page is the glue's, and goes with every report.
#guard (drain 1 (launchedRun.state.step c0 (.host (.firstPage [chan c1 20] true))).state).sync.priority.holeAbove

-- Task 9: the first launch's hold has its cap. An account launch the host posted itself started a chain whose cap
-- released before the host's launch; the host's launch holds again, with a cap armed.
def rl1 : State Nat := (run1At fresh (clk 0) (.account .launched)).state
def rl2 : State Nat := drain 3 (wakeAt rl1 (clk 999999 10000)).state
def rl4 : State Nat := drain 5 (rl2.step (clk 999999 10000) (.host .launched)).state
#guard !rl2.held
#guard rl4.held && rl4.sync.priority.held && (timersOf rl4 .priority).length == 1

-- The final review's I1: an account timer start is the step's (kept in `Glue.timers`) and still reported among its
-- effects, which the host's recorder records (a replay into a fresh account core starts it again); the host performs
-- nothing for it. A launch's getDifference that fails transiently retries after the account's backoff.
def pollToken : Token :=
  (launchedRun.effects.toList.findSome? fun | .machine (.account (.readPollInputs t)) => some t | _ => none).get!
def storedState : AccountState := { pts := 100, qts := 0, date := 0, seq := 0 }
def pollInputs : Account.PollInputs := { stored := some storedState, ptsTotalLimit := none }
def polledRun : Stepped Nat := run1 launchedRun.state (.account (.pollInputs pollToken pollInputs))
def sendToken : Token :=
  (polledRun.effects.toList.findSome? fun | .machine (.account (.send t _)) => some t | _ => none).get!
def failedRun : Stepped Nat := run1 polledRun.state (.account (.answered sendToken (.failed .transient)))
#guard failedRun.effects.toList.any fun | .machine (.account (.startTimer _ _)) => true | _ => false
#guard (timersOf failedRun.state .account).length == 1
-- Every other machine's start stays the step's alone: the priority machine's cap reaches the host as no effect.
#guard !hasStartTimer capped.effects

end SyncCore.Tests.OneTests
