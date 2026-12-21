import Model.PriorityWorld

/-! The priority world (M7 Task 2): a launch's chain holds `background`; the start of an off-page channel's reset waits
for the release while the first page's goes; `chatListCurrent` only when its definition holds; the cap releases;
quiescence ends synced and released; the domain worlds' holds keep a background want back until the release; and seeded
random sessions checking agreement, the phase against its definition and the cap's timer after every step. A failing
`#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.PriorityWorldTests

def go (w : PWorld) : List PChoice → PWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

/-- Quiescent M3 moves the hold allows, in `quiescentChoice?`'s order, never the cap: stops where only held moves (or
none) are left. -/
def untilHeld : Nat → PWorld → PWorld
  | 0, w => w
  | n + 1, w =>
    if w.prio.phase != .catchingUp then w else
    let allowed := [Choice.perform 0, .deliver 0, .answer 0, .fire 0, .chDeliver 0, .chAnswer 0, .chFire 0]
      ++ (List.range w.main.chan.effects.length).map Choice.chPerform
    match allowed.find? fun c => !w.holds c && (w.next (.main c)).isSome with
    | some c => untilHeld n ((w.next (.main c)).getD w)
    | none => w

def heldIndex? (w : PWorld) : Option Nat :=
  (List.range w.main.chan.effects.length).find? fun i => w.holds (.chPerform i)

def w0 : PWorld := { main := World.initial Shape.small 1700000000 Limits.small {} }

-- A launch's chain holds `background` from its poll's read, with the cap's timer on its way.
def launched := go w0 [.main .launch, .main (.perform 0)]
#guard launched.prio.held && launched.prio.phase == .catchingUp && launched.timers == [⟨0⟩] && launched.timerOkB

-- Offline, channel 302 gets posts and the private chats newer messages: the server's three newest chats are private
-- chats, so 302 is off the first page. The first page read (no channel on it); the chain names both channels; 301 is
-- not on the page either, so both resets' starts are held, and the chain's commit makes the page current at once.
def offline : PWorld := go w0 [.main (.mutate (.receive (.channel 302) none)), .main (.mutate (.receive (.channel 302) none)),
  .main (.mutate (.receive (.user 201) none)), .main (.mutate (.receive (.user 202) none)),
  .main (.mutate (.receive (.user 203) none))]
#guard offline.drawnPage 3 == []
def ran := untilHeld 200 (go offline [.main .launch, .firstPage (offline.drawnPage 3) false])
#guard ran.prio.phase == .chatListCurrent && !ran.prio.held && ran.pageCurrentB
-- nothing held: the hold ended with the page current, before any off-page reset was asked
#guard (heldIndex? ran).isNone

-- With channel 302 on the first page and 301 off it: 302's reset goes, 301's waits while held.
def onPage := untilHeld 200 (go offline [.main .launch, .main (.mutate (.receive (.channel 301) none)),
  .firstPage [302] false])
#guard onPage.prio.firstPage == [⟨302⟩]
-- the page became current with 302 reset and 301's reset not asked: its start was held until the release
#guard onPage.prio.phase == .chatListCurrent && !onPage.prio.held && onPage.pageCurrentB
#guard onPage.main.chan.requests.all fun (_, r) => r != .dialog ⟨301⟩

-- A first page with a hole above it is never current; the cap's timer then releases the hold.
def holed := untilHeld 200 (go offline [.main .launch, .firstPage [] true])
#guard holed.prio.phase == .catchingUp && holed.prio.held && !holed.pageCurrentB
#guard (heldIndex? holed).isSome
def capped := go holed [.fireCap 0]
#guard !capped.prio.held && (heldIndex? capped).isNone && capped.prio.phase == .catchingUp
-- quiescence after the cap: synced, released
def cappedQuiet := capped.quiesce 2000
#guard cappedQuiet.main.syncedB && cappedQuiet.main.channelsSyncedB && cappedQuiet.main.terminalB && !cappedQuiet.prio.held

-- Quiescence from the held world fires the cap itself and ends synced.
def heldQuiet := holed.quiesce 2000
#guard heldQuiet.main.syncedB && heldQuiet.main.channelsSyncedB && !heldQuiet.prio.held

-- A foreground re-reads the account state and polls nothing: no request, no effect, the priority machine untouched.
def idleWorld := (go w0 [.main .launch]).quiesce 2000
def fore := go idleWorld [.main .foreground]
#guard fore.main.requests == idleWorld.main.requests && fore.main.effects == idleWorld.main.effects &&
  fore.prio == idleWorld.prio

-- The extension's moves leave the priority machine alone.
def extd := go launched [.main .extLaunch, .main (.extPerform 0)]
#guard extd.prio == launched.prio && extd.timers == launched.timers

-- A kill takes the machine with the app's.
#guard (go launched [.main .kill]).prio == Priority.initial {} && (go launched [.main .kill]).timers == []

/-! ### The domain worlds' holds -/

def h0 : HHeldWorld := { h := { chats := [{ peer := 1, server := [1, 2, 3], reconciles := false }], nextId := 4, stores := [] } }
def hLaunched : HHeldWorld := { h0 with h := h0.h.launched }
-- An open chat's revalidation batch is visible: given while held too.
#guard (hLaunched.next .hold).bind (·.next (.inner (.viewOn 1 Space.main))) |>.isSome
def hHeld := ((hLaunched.next .hold).bind (·.next (.inner (.viewOn 1 Space.main)))).getD hLaunched
#guard (hHeld.next (.inner (.validate 1 Space.main))).isSome == (hHeld.h.next (.validate 1 Space.main)).isSome
#guard ((hHeld.next .release).map (·.held)) == some false

-- Read state: a stored validation is not given while held, a push is.
def rsValidate : RsChat :=
  { key := { peer := 1, thread := none }, server := 0, localMark := 0, top := 5, pending := some RsOp.validate }
def rsPush : RsChat :=
  { key := { peer := 2, thread := none }, server := 0, localMark := 3, top := 5, pending := some RsOp.push }
def rsChats : List RsChat := [rsValidate, rsPush]
def r0 : RHeldWorld := { w := { main := World.initial Shape.small 1700000000 Limits.small {}, rs := { chats := rsChats } } }
def rLaunched := ((r0.next (.inner (.main .launch))).bind (·.next .hold)).getD r0
#guard rLaunched.held && rLaunched.w.rs.core.isSome
#guard (rLaunched.next (.inner (.rs (.want { peer := 1, thread := none })))).isNone
#guard (rLaunched.next (.inner (.rs (.want { peer := 2, thread := none })))).isSome
#guard ((rLaunched.next .release).bind (·.next (.inner (.rs (.want { peer := 1, thread := none }))))).isSome

-- The outbox: a background tag's entry is not given while held, a user's change is.
def o0 : OHeldWorld := { w := { main := World.initial Shape.small 1700000000 Limits.small {}, ob := {} } }
def oChanged := ((((o0.next (.inner (.main .launch))).bind (·.next (.inner (.ob (.change ⟨.peerStories, .peer 1⟩ false))))).bind
  (·.next (.inner (.ob (.change ⟨.consumeContents, .peer 1⟩ false))))).bind (·.next .hold)).getD o0
#guard oChanged.held && oChanged.w.ob.stored.length == 2
#guard (oChanged.next (.inner (.ob (.want 0)))).isNone
#guard (oChanged.next (.inner (.ob (.want 1)))).isSome
#guard ((oChanged.next .release).bind (·.next (.inner (.ob (.want 0))))).isSome

-- The per-kind hold (launch sync time, Part 4c): while held, a pull of an edit tag is not given, an edit of the same tag
-- is, and an installed sticker tag's entry is held whole; the release gives them; a pull is not a local change.
def oKinds := (((((o0.next (.inner (.main .launch))).bind (·.next (.inner (.ob (.change ⟨.savedGifs, .global⟩ true))))).bind
  (·.next (.inner (.ob (.change ⟨.savedGifs, .global⟩ false))))).bind
  (·.next (.inner (.ob (.change ⟨.installedStickers, .global⟩ false))))).bind (·.next .hold)).getD o0
#guard oKinds.held && oKinds.w.ob.stored.length == 3 && oKinds.w.ob.localChanges.length == 2
#guard (oKinds.next (.inner (.ob (.want 0)))).isNone
#guard (oKinds.next (.inner (.ob (.want 1)))).isSome
#guard (oKinds.next (.inner (.ob (.want 2)))).isNone
#guard ((oKinds.next .release).bind (·.next (.inner (.ob (.want 0))))).isSome

/-! ### Seeded random sessions -/

def runOk (seed : Nat) : Bool :=
  let s := priorityRun seed 200 3 Shape.small Limits.small
  s.agreedEveryStep && s.soundEveryStep && s.timerEveryStep && s.synced

#guard (List.range 40).all fun i => runOk (i + 1)

end Model.Tests.PriorityWorldTests
