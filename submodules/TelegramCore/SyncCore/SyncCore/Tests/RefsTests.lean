import SyncCore.Refs.Step

/-! `SyncCore.Refs.State.step` against the M7b addendum's per-kind rules (approved 2026-11-03). Content is `Nat`:
answers from 90. A failing `#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Refs

namespace SyncCore.Tests.RefsTests

def t (n : Nat) : Token := ⟨n⟩
def reply (peer : Nat) : Key := { peer, kind := .reply }
def story (peer : Nat) : Key := { peer, kind := .story }
def emoji : Key := { peer := 0, kind := .emoji }
def fresh : State := initial
def go (s : State) (i : Input Nat) : Stepped Nat := s.step i
def feed (s : State) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)

-- A registration is fetched at once; its answer commits through the host's guard; the key is then done.
def one := go fresh (.wanted (reply 1) 1 false)
#guard one.effects == #[.send (t 0) (reply 1) { gen := 1 }]
def answered := go one.state (.answered (t 0) (.resolved 90))
#guard answered.effects == #[.commit (t 1) (.resolved (reply 1) 1 90)]
def done := go answered.state (.committed (t 1) .applied)
#guard done.effects == #[] && done.state.wanted == [] && done.state.running == []

-- Coalescing: a newer registration under a running key waits as the key's want (the higher generation) and is fetched
-- once the running one commits; one already covered is not asked again.
def newer := feed fresh [.wanted (reply 1) 1 false, .wanted (reply 1) 2 false]
#guard newer.effects == #[.send (t 0) (reply 1) { gen := 1 }]
#guard newer.state.wanted == [⟨reply 1, 2, false⟩]
#guard (feed newer.state [.answered (t 0) (.resolved 90), .committed (t 1) .applied]).effects ==
  #[.commit (t 1) (.resolved (reply 1) 1 90), .send (t 2) (reply 1) { gen := 2 }]
#guard (feed one.state [.wanted (reply 1) 1 false]).state.wanted == []
-- A visible registration of a running refs-class key is not covered: it waits, visible.
#guard (feed one.state [.wanted (reply 1) 1 true]).state.wanted == [⟨reply 1, 1, true⟩]

-- At most three at once; visible wants first, then the oldest (the owner: "Visible first (Recommended)").
def four := feed fresh [.wanted (reply 1) 1 false, .wanted (reply 2) 1 false, .wanted (reply 3) 1 false,
  .wanted (reply 4) 1 false, .wanted (story 5) 1 true]
#guard four.effects == #[.send (t 0) (reply 1) { gen := 1 }, .send (t 1) (reply 2) { gen := 1 }, .send (t 2) (reply 3) { gen := 1 }]
#guard four.state.wanted == [⟨reply 4, 1, false⟩, ⟨story 5, 1, true⟩]
-- Within a class the oldest first.
#guard (feed fresh [.wanted (reply 1) 1 false, .wanted (reply 2) 1 false, .wanted (reply 3) 1 false,
  .wanted (reply 4) 1 false, .wanted (reply 5) 1 false, .answered (t 0) (.resolved 90), .committed (t 3) .applied]).effects ==
  #[.send (t 0) (reply 1) { gen := 1 }, .send (t 1) (reply 2) { gen := 1 }, .send (t 2) (reply 3) { gen := 1 },
    .commit (t 3) (.resolved (reply 1) 1 90), .send (t 4) (reply 4) { gen := 1 }]
#guard (feed four.state [.answered (t 1) (.resolved 90), .committed (t 3) .applied]).effects ==
  #[.commit (t 3) (.resolved (reply 2) 1 90), .send (t 4) (story 5) { gen := 1 }]

-- A transient failure backs off with the account's curve and frees the slot; the want is asked again after the timer.
def failed := go four.state (.answered (t 0) (.failed .transient))
#guard failed.effects == #[.startTimer (t 3) 200, .send (t 4) (story 5) { gen := 1 }]
#guard (feed fresh [.wanted emoji 3 false, .answered (t 0) (.failed .transient), .timerFired (t 1),
  .answered (t 2) (.failed (.floodWait 2))]).effects ==
  #[.send (t 0) emoji { gen := 3 }, .startTimer (t 1) 200, .send (t 2) emoji { gen := 3 }, .startTimer (t 3) 400]

-- A definite answer ends the generation (the host logs it and settles the key).
#guard (go one.state (.answered (t 0) (.failed (.definite 400 "MSG_ID_INVALID")))).effects ==
  #[.commit (t 1) (.rejected (reply 1) 1 (.definite 400 "MSG_ID_INVALID"))]

-- An answer too old to store is asked again.
#guard (feed answered.state [.committed (t 1) .tooOld]).effects == #[.send (t 2) (reply 1) { gen := 1 }]

-- Every source gone: the want is dropped and a running request cancelled.
#guard (go one.state (.dropped (reply 1))).effects == #[.cancel (t 0)]
#guard (feed fresh [.wanted (reply 1) 1 false, .wanted (reply 2) 1 false, .wanted (reply 3) 1 false,
  .wanted (reply 4) 1 false, .dropped (reply 4)]).state.wanted == []

-- The hold: a refs-class registration is not taken while `background` is held; a visible one is, and so is everything
-- already running.
#guard (fresh.stepHeld true (.wanted (reply 1) 1 false) : Stepped Nat).effects == #[]
#guard (fresh.stepHeld true (.wanted (reply 1) 1 true) : Stepped Nat).effects == #[.send (t 0) (reply 1) { gen := 1 }]
#guard (one.state.stepHeld true (.answered (t 0) (.resolved 90)) : Stepped Nat).effects ==
  #[.commit (t 1) (.resolved (reply 1) 1 90)]
#guard (fresh.stepHeld false (.wanted (reply 1) 1 false) : Stepped Nat).effects == #[.send (t 0) (reply 1) { gen := 1 }]

end SyncCore.Tests.RefsTests
