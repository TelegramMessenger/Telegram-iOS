import SyncCore.ChatList.Step

/-! `SyncCore.ChatList.State.step` against today's chat-list fills (`ManagedChatListHoles`, `fetchChatListHole`;
`ChatListHoleFillTests` for the page's writes, which are the host's) and the M4 plan's rulings (decision 3). Content is
`Nat`: pages from 90. A failing `#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.ChatList

namespace SyncCore.Tests.ChatListTests

def t (n : Nat) : Token := ⟨n⟩
def idx (date id : Nat) (peer := 1) : HoleIndex := { timestamp := date, messageId := id, peer }
def root (date id : Nat) : Hole := { folder := 0, index := idx date id }
def archive (date id : Nat) : Hole := { folder := 1, index := idx date id }
def top : Hole := root 2000 0
def older : Hole := root 1000 0
def arch : Hole := archive 3000 0
def fresh : State := initial
def go (s : State) (i : Input Nat) : Stepped Nat := s.step i
def feed (s : State) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)

-- A wanted hole asks for its page at once; its answer commits guarded by the hole; the hole is then done.
def wantTop := go fresh (.wanted top)
#guard wantTop.effects == #[.send (t 0) top]
def topAnswered := go wantTop.state (.answered (t 0) (.page 90))
#guard topAnswered.effects == #[.commit (t 1) { hole := top, content := some 90 }]
def topDone := go topAnswered.state (.committed (t 1) .applied)
#guard topDone.effects == #[]
#guard topDone.state.wanted == []

-- One page at a time: a second wanted hole waits for the first's commit, then goes.
def two := feed fresh [.wanted top, .wanted older]
#guard two.effects == #[.send (t 0) top]
#guard (feed two.state [.answered (t 0) (.page 90), .committed (t 1) .applied]).effects ==
  #[.commit (t 1) { hole := top, content := some 90 }, .send (t 2) older]

-- The highest hole first, across lists (`ManagedChatListHoles` sorts its entries by index).
#guard (feed fresh [.wanted older, .wanted top]).effects == #[.send (t 0) older]
#guard (feed { fresh with wanted := [older, arch, top] } []).effects == #[]
#guard ((({ fresh with wanted := [older, arch, top] } : State).start : Stepped Nat)).effects == #[.send (t 0) arch]

-- `dialogsNotModified` closes the hole, writing nothing else.
#guard (go wantTop.state (.answered (t 0) .notModified)).effects == #[.commit (t 1) { hole := top, content := none }]

-- A page over a hole that is gone (a reset rebuilt the holes) wrote nothing; the hole is not asked again.
def gone := feed wantTop.state [.answered (t 0) (.page 90), .committed (t 1) .holeGone]
#guard gone.state.wanted == [] && gone.state.running == none

-- A stale answer (older than `FetchedAnswerAge`) is asked again after the backoff, as `fetchChatListHole` restarts.
def stale := go wantTop.state (.answered (t 0) .stale)
#guard stale.effects == #[.startTimer (t 1) 200]
#guard (go stale.state (.timerFired (t 1))).effects == #[.send (t 2) top]

-- Ruling (D-b): a failing hole waits its backoff and holds only itself: the next wanted hole is filled meanwhile; the
-- failing one is asked again with its failures counted.
def failing := go (feed fresh [.wanted top, .wanted older]).state (.answered (t 0) (.failed .transient))
#guard failing.effects == #[.startTimer (t 1) 200, .send (t 2) older]
def failingAgain := feed failing.state [.timerFired (t 1), .answered (t 2) (.page 91), .committed (t 3) .applied]
#guard failingAgain.effects == #[.commit (t 3) { hole := older, content := some 91 }, .send (t 4) top]
#guard (go failingAgain.state (.answered (t 4) (.failed .transient))).effects == #[.startTimer (t 5) 400]
-- A definite error is retried too (owner decision; spec 7's liveness assumption).
#guard (go wantTop.state (.answered (t 0) (.failed (.definite 400 "INTERNAL")))).effects == #[.startTimer (t 1) 200]

-- A hole no view wants: its request is cancelled and the next hole starts.
#guard (go two.state (.unwanted top)).effects == #[.cancel (t 0), .send (t 1) older]
-- Its running backoff stays (M4's left-open M4; the owner, 2026-11-03: "Then do the deferred core items"): a view
-- that wants it again within the backoff waits it out instead of asking at once; the timer then asks.
def unwantedFailing := go failing.state (.unwanted top)
#guard unwantedFailing.state.waiting.map (·.hole) == [top]
def rewanted := feed failing.state [.unwanted top, .answered (t 2) (.page 91), .committed (t 3) .applied, .wanted top]
#guard rewanted.effects == #[.commit (t 3) { hole := older, content := some 91 }]
#guard (go rewanted.state (.timerFired (t 1))).effects == #[.send (t 4) top]
-- A backoff that ends with nobody wanting the hole forgets it.
#guard (go unwantedFailing.state (.timerFired (t 1))).state.waiting == []
-- A late answer of a cancelled request is ignored.
#guard (go (go two.state (.unwanted top)).state (.answered (t 0) (.page 90))).effects == #[]

-- A hole wanted twice is one want.
#guard (feed fresh [.wanted top, .wanted top]).effects == #[.send (t 0) top]

end SyncCore.Tests.ChatListTests
