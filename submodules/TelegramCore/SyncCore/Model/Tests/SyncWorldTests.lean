import Model.SyncWorld

/-! `#guard`s of the one step's first world (phase B, Task 10): seeded sessions over `Shape.small` (a broadcast
channel and a megagroup beside the account's chats), every check true at every step, quiesced to synced and released;
the counts summed over the seeds are not zero, so no check passes by never meeting its case. -/

namespace Model.SyncWorldTests

open Model SyncCore

def limits : Limits := { differenceSlice := 2, channelDifferenceTooLong := 5, channelTooLongMessages := 2 }

/-- Seeds 46–65: a taken chain end's events dispatched at once (layer 238, 2026-12-08) moved every run's draws, and
seeds 1–20 no longer met `chatListCurrent` (2 before, 0 after; 137 and 142 of seeds 1–2000), so the window moved to
one meeting every count (`Tools/run-world-native.sh 46 65 one small`: 4 of it). Seeds 1–20 still pass every check
(`Tools/run-world-native.sh 1 20 one small`: 20 of 20, `chatListCurrent` 0): only that count's coverage moved. -/
def runs : List SyncRunSummary := (List.range 20).map fun i => syncRun (i + 46) 300 3 Shape.small limits

def passes (s : SyncRunSummary) : Bool :=
  s.agreedEveryStep && s.soundEveryStep && s.keptEveryStep && s.silentEveryStep && s.observedEveryStep &&
    s.inboxEveryStep && s.refinedEveryStep && s.historyAgreedEveryStep && s.synced

/-! Moves are taken: a world whose moves all fail would pass every check. -/

def movesTaken (seed : Nat) : Nat :=
  let start : SyncRunState :=
    { world := { main := World.initial Shape.small 1700000000 limits {} none }, rng := { state := seed.toUInt64 } }
  let rec go : Nat → SyncRunState → Nat → Nat
    | 0, _, n => n
    | k + 1, r, n =>
      let next := r.advance 3
      go k next (if next.world.main.store != r.world.main.store || next.world.main.chan.effects.length != r.world.main.chan.effects.length || next.world.prio != r.world.prio ||
        next.world.glue != r.world.glue || next.world.main.pages.length != r.world.main.pages.length then n + 1 else n)
  go 200 start 0

#guard movesTaken 1 > 50

#guard runs.all passes

/-- Each count summed over the seeds. -/
def total (f : SyncRunSummary → Nat) : Nat := runs.foldl (fun acc s => acc + f s) 0

#guard total (·.currents) > 0
#guard total (·.holds) > 0
#guard total (·.keptReads) > 0
#guard total (·.handedBack) > 0
#guard total (·.observes) > 0
#guard total (·.observesPolled) > 0
#guard total (·.capReleases) > 0
-- G's invariant (phase C4b.3b): no step of any run breaks a clause.
#guard runs.all fun s => s.brokenClauses == List.replicate 22 0

/-- The two writes `runs` never reach: a first launch's, from a fresh login, and an account reset's past its answer,
with the extension overtaking the reset (`SyncRunMode`; the seeds are ones that reach it). -/
def freshRuns : List SyncRunSummary := (List.range 10).map fun i => syncRun (i + 1) 300 3 Shape.small limits .fresh
def overtakeRuns : List SyncRunSummary :=
  [3, 83, 89, 93, 154].map fun seed => syncRun seed 300 3 Shape.small limits .overtake

#guard (freshRuns ++ overtakeRuns).all fun s => passes s && s.brokenClauses == List.replicate 22 0
#guard freshRuns.any (·.writes.getD 6 0 > 0)
#guard overtakeRuns.all (·.writes.getD 5 0 > 0)

-- The finer store's rows (phase C3, `writeRow`): an account plan's commit, the extension's, a channel's push or
-- difference, its too-long answer or reset plan, the account reset. (A reset past its answer and a first launch:
-- `freshRuns` and `overtakeRuns` below; a kept post: `RStoreTests`.)
#guard [0, 1, 2, 3, 4].all fun k => total (·.writes.getD k 0) > 0

/-! The one step's glue after a machine's step is `stepNow`'s (the equation is `stepNow_afterMachine`). -/

#guard
  let w : SyncWorld := { main := World.initial Shape.small 1700000000 limits {} none }
  let launched := (w.next (.main .launch)).get!
  launched.glue.launched && launched.glue.launchHold && launched.prio.held && launched.glue.started

-- A kill takes the glue with the app's machines.
#guard
  let w : SyncWorld := { main := World.initial Shape.small 1700000000 limits {} none }
  let launched := (w.next (.main .launch)).get!
  let killed := (launched.next (.main .kill)).get!
  !killed.glue.launched && !killed.prio.held && killed.glue.timers.isEmpty

-- The launch's hold has its cap's timer, and the host's timer at its deadline releases it.
#guard
  let w : SyncWorld := { main := World.initial Shape.small 1700000000 limits {} none }
  let launched := (w.next (.main .launch)).get!
  let ticked := (launched.tickChoice?.bind launched.next).get!
  let ran := (ticked.next .run).get!
  launched.glue.timers.length == 1 && ticked.view.next.isSome && !ran.prio.held && !ran.glue.launchHold

-- A fresh login: nothing but the account and the priority machine runs before the first state.
#guard
  let w : SyncWorld := { main := World.fresh Shape.small 1700000000 limits {} none 50 }
  let launched := (w.next (.main .launch)).get!
  !launched.glue.started && launched.main.chan.core.isNone

/-! ### The queue domains are projections (phase C3, Task 2, O2)

A move of the one world steps each domain's world as that world's own move does: an M3 move as its `.main` move (a
page's record and its observation as `.main (.recordPage _)` and `.main (.observe _)`), a domain's move as its own,
which leaves everything else as it was. Worlds are compared by their `repr` (the domain worlds have no `BEq`). -/

def sameRepr {α : Type} [Repr α] (a b : α) : Bool := reprStr a == reprStr b

def domainsWorld : SyncWorld :=
  { main := World.initial Shape.small 1700000000 limits {} none,
    cl := { dialogs := [{ peer := 1, key := { timestamp := 10, messageId := 10, peer := 1 } },
                        { peer := 2, key := { timestamp := 30, messageId := 30, peer := 2 } }], nextDate := 100 },
    tl := { topics := [{ peer := 1, thread := 1, key := { timestamp := 10, messageId := 10, thread := 1 }, readId := 0 },
                       { peer := 1, thread := 2, key := { timestamp := 30, messageId := 30, thread := 2 }, readId := 0 }],
            nextDate := 100 },
    rs := { chats := [{ key := { peer := 1, thread := none }, server := 5, top := 20, localMark := 5 }] },
    rf := { chats := [{ key := { peer := 1, kind := .reply }, settled := 0, gen := 0 }] },
    ct := { chats := [{ key := { peer := 1, thread := none, kind := .mention }, server := [10, 20], top := 30,
                        chat := some (.user ⟨1⟩) }] } }

/-- The M3 move `c` steps every domain's world as its own `.main c` move does. -/
def mainProjects (w : SyncWorld) (c : Choice) : Bool :=
  let n := w.next (.main c)
  n.isSome && sameRepr (n.map (·.cWorld)) (w.cWorld.next (.main c)) &&
    sameRepr (n.map (·.tWorld)) (w.tWorld.next (.main c)) && sameRepr (n.map (·.rWorld)) (w.rWorld.next (.main c)) &&
    sameRepr (n.map (·.oWorld)) (w.oWorld.next (.main c)) && sameRepr (n.map (·.fWorld)) (w.fWorld.next (.main c)) &&
    sameRepr (n.map (·.rxWorld)) (w.rxWorld.next (.main c)) && sameRepr (n.map (·.uWorld)) (w.uWorld.next (.main c))

/-- The one world's move `s` steps every domain's world as the M3 move `c` does (a page's record, its observation). -/
def pageProjects (w : SyncWorld) (s : SChoice) (c : Choice) : Bool :=
  let n := w.next s
  n.isSome && sameRepr (n.map (·.cWorld)) (w.cWorld.next (.main c)) &&
    sameRepr (n.map (·.tWorld)) (w.tWorld.next (.main c)) && sameRepr (n.map (·.rWorld)) (w.rWorld.next (.main c)) &&
    sameRepr (n.map (·.oWorld)) (w.oWorld.next (.main c)) && sameRepr (n.map (·.fWorld)) (w.fWorld.next (.main c)) &&
    sameRepr (n.map (·.rxWorld)) (w.rxWorld.next (.main c)) && sameRepr (n.map (·.uWorld)) (w.uWorld.next (.main c))

def launchedDomains : SyncWorld := (domainsWorld.next (.main .launch)).get!

#guard mainProjects domainsWorld .launch
#guard mainProjects launchedDomains .kill
#guard mainProjects launchedDomains (.mutate (.receive (.user 201) none))
-- A session reset owed by a dropped push, after an unsignalled change of a push-signalled entry: the refresh world
-- makes the entry due.
def droppedPush : SyncWorld :=
  ((((launchedDomains.next (.main (.mutate (.receive (.user 201) none)))).bind (·.next (.main (.dropPush 0)))).bind
    (·.next (.rx (.serverChange .attachMenuBots false))))).get!
#guard mainProjects droppedPush .deliverReset
#guard !sameRepr ((droppedPush.next (.main .deliverReset)).get!.rx) droppedPush.rx
-- The launch starts every domain's machine (the store has a state).
#guard launchedDomains.cl.core.isSome && launchedDomains.tl.core.isSome && launchedDomains.rs.core.isSome &&
  launchedDomains.ob.core.isSome && launchedDomains.rf.core.isSome && launchedDomains.ct.core.isSome
-- A kill takes every domain's machine with the app's.
#guard
  let killed := (launchedDomains.next (.main .kill)).get!
  killed.cl.core.isNone && killed.tl.core.isNone && killed.rs.core.isNone && killed.ob.core.isNone &&
    killed.rf.core.isNone && killed.ct.core.isNone
-- A page's record and its observation are each domain's `.main` move.
#guard pageProjects launchedDomains (.answerPage 301) (.recordPage 301)
#guard
  let recorded := (launchedDomains.next (.answerPage 301)).get!
  pageProjects recorded (.observe 0) (.observe 0)

/-- A domain's move: its world's own move, everything else as it was. -/
def clMoves (w : SyncWorld) (d : ClChoice) : Bool :=
  match w.next (.cl d) with
  | some w' => sameRepr (some w'.cWorld) (w.cWorld.next (.cl d)) && sameRepr { w' with cl := w.cl } w && !sameRepr w'.cl w.cl
  | none => false

def tlMoves (w : SyncWorld) (d : TlChoice) : Bool :=
  match w.next (.tl d) with
  | some w' => sameRepr (some w'.tWorld) (w.tWorld.next (.tl d)) && sameRepr { w' with tl := w.tl } w && !sameRepr w'.tl w.tl
  | none => false

def rsMoves (w : SyncWorld) (d : RsChoice) : Bool :=
  match w.next (.rs d) with
  | some w' => sameRepr (some w'.rWorld) (w.rWorld.next (.rs d)) && sameRepr { w' with rs := w.rs } w && !sameRepr w'.rs w.rs
  | none => false

def obMoves (w : SyncWorld) (d : ObChoice) : Bool :=
  match w.next (.ob d) with
  | some w' => sameRepr (some w'.oWorld) (w.oWorld.next (.ob d)) && sameRepr { w' with ob := w.ob } w && !sameRepr w'.ob w.ob
  | none => false

def rfMoves (w : SyncWorld) (d : RfChoice) : Bool :=
  match w.next (.rf d) with
  | some w' => sameRepr (some w'.fWorld) (w.fWorld.next (.rf d)) && sameRepr { w' with rf := w.rf } w && !sameRepr w'.rf w.rf
  | none => false

def rxMoves (w : SyncWorld) (d : RxChoice) : Bool :=
  match w.next (.rx d) with
  | some w' => sameRepr (some w'.rxWorld) (w.rxWorld.next (.rx d)) && sameRepr { w' with rx := w.rx } w && !sameRepr w'.rx w.rx
  | none => false

def ctMoves (w : SyncWorld) (d : CtChoice) : Bool :=
  match w.next (.ct d) with
  | some w' => sameRepr (some w'.uWorld) (w.uWorld.next (.ct d)) && sameRepr { w' with ct := w.ct } w && !sameRepr w'.ct w.ct
  | none => false

#guard clMoves launchedDomains .viewOn
#guard tlMoves launchedDomains (.viewOn 1)
#guard rsMoves launchedDomains (.readLocal { peer := 1, thread := none } 12)
#guard obMoves launchedDomains (.change { tag := .consumeContents, key := .peer 1 } false)
#guard rfMoves launchedDomains (.register { peer := 1, kind := .reply } 5 true false)
#guard rxMoves launchedDomains (.serverChange .attachMenuBots true)
#guard ctMoves launchedDomains (.member { peer := 1, thread := none, kind := .mention } 25 true)

/-! Phase C4d: with history's moves, the runs quiesce history and the domains too, and ask history's projection synced
(`historySynced`), a left channel's views excused (phase C4f); at least 3 of these 5 end with no channel left. Without
history's moves in the quiescence, 89 of the native runs' seeds 1–300 fail it. -/

def historyRuns : List SyncRunSummary := (List.range 5).map fun i => syncRun (i + 1) 600 3 Shape.small limits .initial true

#guard historyRuns.all fun s => passes s && s.domainsSynced && s.historySynced && s.brokenGood.all (· == 0)
#guard (historyRuns.filter fun s => !s.leftAtEnd).length ≥ 3
-- A chat-list page's dialog top is history's move (H7): it writes a chat's history in the finer store, and a page
-- never gives a channel its state through it.
def topWorld : SyncWorld :=
  let main := World.initial Shape.small 1700000000 limits {} none
  ({ main, rstore := RStore.ofStore main.store } : SyncWorld).next (.main (.mutate (.receive (.user 201) none))) |>.get!

#guard (oneChats topWorld.rstore topWorld.main.server).any fun c =>
  match topWorld.next (.hs (.dialogTop c.chat.peer false)) with
  | some w => (w.rstore.chat c.peer).history != (topWorld.rstore.chat c.peer).history
  | none => false
#guard (oneChats topWorld.rstore topWorld.main.server).all fun c =>
  (topWorld.next (.hs (.dialogTop c.chat.peer true))).isNone

-- Phase C4f: a confirmation is refused by the chat its answer reads, its page's, not the chat it names. The core
-- confirms with its fill's own entry, so on the runs the two are one (`historyCases` counts them apart: never); here
-- they differ by hand.
def leftKey5 : Nat := histKey (.channel ⟨5⟩)
def pageOf5 (t : Token) : PageRec :=
  let e : History.Entry := default
  let entry : History.Entry := { e with key := { e.key with peer := leftKey5 } }
  { (default : PageRec) with token := t, entry }
def confirmsOf (named : Nat) : OneHistory :=
  let t : Token := default
  { world := { chats := [], nextId := 0, stores := [], gaps := 1, answered := [pageOf5 t],
               confirms := [(t, some t, named, [])] } }

#guard ((confirmsOf 999).refused [5] (.confirmAnswer 0)).isSome
#guard ((confirmsOf 999).refused [] (.confirmAnswer 0)).isNone
#guard ((confirmsOf leftKey5).refused [6] (.confirmAnswer 0)).isNone

end Model.SyncWorldTests
