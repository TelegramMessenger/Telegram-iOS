import SyncCore.TopicList.Step

/-! `SyncCore.TopicList.State.step` against today's topic-list fills (`managedForumTopicListHoles`; `TopicListFixesTests`
for decision 0's both-path fixes) and the M5c plan's rulings (decision 1). Content is `Nat`: pages from 90. A failing
`#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.TopicList

namespace SyncCore.Tests.TopicListTests

def t (n : Nat) : Token := ⟨n⟩
def top (peer : Nat) : Hole := { peer, index := none }
def below (peer date : Nat) : Hole := { peer, index := some { timestamp := date, messageId := date, thread := 1 } }
def fresh : State Nat := initial
def go (s : State Nat) (i : Input Nat) : Stepped Nat := s.step i
def feed (s : State Nat) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)

-- A wanted hole asks for its page at once; a page that leaves nothing out commits guarded by the hole; the hole is
-- then done.
def wantOne := go fresh (.wanted (top 1))
#guard wantOne.effects == #[.send (t 0) (top 1)]
def oneAnswered := go wantOne.state (.answered (t 0) (.page 90 []))
#guard oneAnswered.effects == #[.commit (t 1) { hole := top 1, content := 90, removed := [] }]
def oneDone := go oneAnswered.state (.committed (t 1) .applied)
#guard oneDone.effects == #[]
#guard oneDone.state.wanted == [] && oneDone.state.running == []

-- At most three pages at once across peers, the most recently wanted first (L-4); a fourth waits for a slot.
def four := feed fresh [.wanted (top 1), .wanted (top 2), .wanted (top 3), .wanted (top 4)]
#guard four.effects == #[.send (t 0) (top 1), .send (t 1) (top 2), .send (t 2) (top 3)]
#guard (feed four.state [.answered (t 1) (.page 90 []), .committed (t 3) .applied]).effects ==
  #[.commit (t 3) { hole := top 2, content := 90, removed := [] }, .send (t 4) (top 4)]
def queued : State Nat := { fresh with wanted := [top 4, top 3, top 2, top 1] }
#guard (feed queued []).effects == #[]
#guard (queued.start).effects == #[.send (t 0) (top 4), .send (t 1) (top 3), .send (t 2) (top 2)]

-- One page per peer: the peer's next hole waits for its running one.
#guard (feed fresh [.wanted (top 1), .wanted (below 1 50)]).effects == #[.send (t 0) (top 1)]

-- The stored topics a page leaves out are confirmed first; only those found deleted are removed (L-6).
def leftOut := feed fresh [.wanted (top 1), .answered (t 0) (.page 90 [7, 8])]
#guard leftOut.effects == #[.send (t 0) (top 1), .confirm (t 1) (top 1) [7, 8]]
#guard (go leftOut.state (.confirmed (t 1) (top 1) [8])).effects ==
  #[.commit (t 2) { hole := top 1, content := 90, removed := [8] }]

-- A failed confirmation removes nothing and closes nothing: the page is asked again after the backoff (as H-c).
def confirmFailed := go leftOut.state (.confirmFailed (t 1) .transient)
#guard confirmFailed.effects == #[.startTimer (t 2) 200]
#guard (go confirmFailed.state (.timerFired (t 2))).effects == #[.send (t 3) (top 1)]

-- A failure or a stale answer backs off with the account's curve; while it waits, the slot goes to another peer (D-b).
def failed := go (feed fresh [.wanted (top 1), .wanted (top 2), .wanted (top 3), .wanted (top 4)]).state
  (.answered (t 0) (.failed .transient))
#guard failed.effects == #[.startTimer (t 3) 200, .send (t 4) (top 4)]
#guard (feed fresh [.wanted (top 1), .answered (t 0) .stale, .timerFired (t 1), .answered (t 2) .stale]).effects ==
  #[.send (t 0) (top 1), .startTimer (t 1) 200, .send (t 2) (top 1), .startTimer (t 3) 400]

-- A hole no view wants drops its request or confirmation; a running commit ends on its own.
#guard (go wantOne.state (.unwanted (top 1))).effects == #[.cancel (t 0)]
#guard (go leftOut.state (.unwanted (top 1))).effects == #[.cancel (t 1)]
#guard (go oneAnswered.state (.unwanted (top 1))).effects == #[]
-- Its running backoff stays, as the chat list's (the owner, 2026-11-03: "Topic lists too (Recommended)"): a view that
-- wants it again within the backoff waits it out instead of asking at once; the timer then asks, and the failures
-- count on.
def failsOne := feed fresh [.wanted (top 1), .answered (t 0) (.failed .transient)]
#guard failsOne.effects == #[.send (t 0) (top 1), .startTimer (t 1) 200]
def unwantedFails := go failsOne.state (.unwanted (top 1))
#guard unwantedFails.state.waiting.map (·.hole) == [top 1]
def rewantedTopic := go unwantedFails.state (.wanted (top 1))
#guard rewantedTopic.effects == #[]
#guard (feed rewantedTopic.state [.timerFired (t 1), .answered (t 2) (.failed .transient)]).effects ==
  #[.send (t 2) (top 1), .startTimer (t 3) 400]
-- A backoff that ends with nobody wanting the hole forgets it.
#guard (go unwantedFails.state (.timerFired (t 1))).state.waiting == []

-- A guarded commit ends the hole too (the views show the store's hole, if any, as a new want).
#guard (go oneAnswered.state (.committed (t 1) .boundaryMoved)).state.wanted == []

-- Answers and results for a token no fill holds, or at another stage, change nothing.
#guard (go wantOne.state (.committed (t 0) .applied)).effects == #[]
#guard (go wantOne.state (.confirmed (t 0) (top 1) [])).effects == #[]
-- A confirmation answered for another hole than its fill's changes nothing.
#guard (go leftOut.state (.confirmed (t 1) (top 2) [8])).effects == #[]
#guard (go wantOne.state (.answered (t 9) (.page 90 []))).effects == #[]

end SyncCore.Tests.TopicListTests
