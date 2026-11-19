import SyncCore.ReadState.Step

/-! `SyncCore.ReadState.State.step` against today's read-state sync after Part 0's fixes (`ReadStateFixesTests`: R-1
to R-6 on both paths) and the M6 plan's decision 2. Content is `Nat`: answers from 90. A failing `#guard` fails the
build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.ReadState

namespace SyncCore.Tests.ReadStateTests

def t (n : Nat) : Token := ⟨n⟩
def chat (peer : Nat) : Key := { peer, thread := none }
def topic (peer thread : Nat) : Key := { peer, thread := some thread }
def fresh : State := initial
def go (s : State) (i : Input Nat) : Stepped Nat := s.step i
def feed (s : State) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)

-- A local read pushes its mark at once; the push the server took commits guarded by the mark; the slot is then done.
def readOne := go fresh (.changed (chat 1) 10)
#guard readOne.effects == #[.send (t 0) (chat 1) (.push 10)]
def pushedOne := go readOne.state (.answered (t 0) (.pushed 90))
#guard pushedOne.effects == #[.commit (t 1) (.pushed (chat 1) 10 90)]
def doneOne := go pushedOne.state (.committed (t 1) .applied)
#guard doneOne.effects == #[]
#guard doneOne.state.wanted == [] && doneOne.state.running == []

-- Thread, topic and saved-dialog reads are slots too (R-6), beside their chat's.
#guard (feed fresh [.changed (chat 1) 10, .changed (topic 1 7) 4]).effects ==
  #[.send (t 0) (chat 1) (.push 10), .send (t 1) (topic 1 7) (.push 4)]

-- At most three requests at once, the most recently changed first; a fourth waits for a slot.
def four := feed fresh [.changed (chat 1) 1, .changed (chat 2) 2, .changed (chat 3) 3, .changed (chat 4) 4]
#guard four.effects == #[.send (t 0) (chat 1) (.push 1), .send (t 1) (chat 2) (.push 2), .send (t 2) (chat 3) (.push 3)]
#guard (feed four.state [.answered (t 1) (.pushed 90), .committed (t 3) .applied]).effects ==
  #[.commit (t 3) (.pushed (chat 2) 2 90), .send (t 4) (chat 4) (.push 4)]
def queued : State := { fresh with wanted := [⟨chat 4, 4, true⟩, ⟨chat 3, 3, true⟩, ⟨chat 2, 2, true⟩, ⟨chat 1, 1, true⟩] }
#guard (queued.start : Stepped Nat).effects ==
  #[.send (t 0) (chat 4) (.push 4), .send (t 1) (chat 3) (.push 3), .send (t 2) (chat 2) (.push 2)]

-- One request per slot: a newer local read waits for the running push, then pushes its own mark (R-1: a push is asked
-- again until the server has the local mark).
def newer := feed fresh [.changed (chat 1) 10, .changed (chat 1) 12]
#guard newer.effects == #[.send (t 0) (chat 1) (.push 10)]
#guard newer.state.wanted == [⟨chat 1, 12, true⟩]
#guard (feed newer.state [.answered (t 0) (.pushed 90), .committed (t 1) .superseded]).effects ==
  #[.commit (t 1) (.pushed (chat 1) 10 90), .send (t 2) (chat 1) (.push 12)]
-- A change the running push already covers is not asked again.
#guard (feed readOne.state [.changed (chat 1) 8]).state.wanted == []
-- Newer changes merge into the slot's want, which moves first.
#guard (feed four.state [.changed (chat 9) 1, .changed (chat 8) 2, .changed (chat 9) 5]).state.wanted ==
  [⟨chat 9, 5, true⟩, ⟨chat 8, 2, true⟩, ⟨chat 4, 4, true⟩]

-- A validation that finds the server at or past the local mark commits its read state guarded by the mark the request
-- saw; one that finds the server behind it pushes the local mark (R-2: it never spins on validations).
def validating := go fresh (.validate (chat 1) 10)
#guard validating.effects == #[.send (t 0) (chat 1) .validate]
#guard (go validating.state (.answered (t 0) (.state 15 90))).effects == #[.commit (t 1) (.validated (chat 1) 15 90)]
#guard (go validating.state (.answered (t 0) (.state 10 90))).effects == #[.commit (t 1) (.validated (chat 1) 10 90)]
def behind := go validating.state (.answered (t 0) (.state 7 90))
#guard behind.effects == #[.send (t 1) (chat 1) (.push 10)]
#guard (feed behind.state [.answered (t 1) (.pushed 91)]).effects == #[.commit (t 2) (.pushed (chat 1) 10 91)]
-- A push wanted makes a validation of the slot redundant; a validation does not turn a push into one.
#guard (feed readOne.state [.validate (chat 1) 10]).state.wanted == []
#guard (feed four.state [.changed (chat 5) 5, .validate (chat 5) 6]).state.wanted == [⟨chat 5, 6, true⟩, ⟨chat 4, 4, true⟩]

-- A failure backs off with the account's curve (R-4) and frees the slot for another want (D-b); the want goes back and
-- is asked again when its timer fires.
def failed := go four.state (.answered (t 0) (.failed .transient))
#guard failed.effects == #[.startTimer (t 3) 200, .send (t 4) (chat 4) (.push 4)]
#guard (feed failed.state [.timerFired (t 3)]).effects == #[]
#guard (feed failed.state [.timerFired (t 3), .answered (t 1) (.pushed 90), .committed (t 5) .applied]).effects ==
  #[.commit (t 5) (.pushed (chat 2) 2 90), .send (t 6) (chat 1) (.push 1)]
#guard (feed fresh [.changed (chat 1) 3, .answered (t 0) (.failed (.floodWait 2)), .timerFired (t 1),
  .answered (t 2) (.failed .transient)]).effects ==
  #[.send (t 0) (chat 1) (.push 3), .startTimer (t 1) 200, .send (t 2) (chat 1) (.push 3), .startTimer (t 3) 400]
-- A change while the slot backs off merges into its want, which still waits for the timer.
#guard (feed fresh [.changed (chat 1) 3, .answered (t 0) (.failed .transient), .changed (chat 1) 5]).state.wanted ==
  [⟨chat 1, 5, true⟩]
-- A failure is not definite until the server means it: a definite answer ends the operation (R-5), committed as
-- rejected so that the host logs it and settles the stored operation; nothing backs off.
def rejected := go readOne.state (.answered (t 0) (.failed (.definite 400 "PEER_ID_INVALID")))
#guard rejected.effects == #[.commit (t 1) (.rejected (chat 1) 10 (.definite 400 "PEER_ID_INVALID"))]
#guard (go rejected.state (.committed (t 1) .applied)).state == { fresh with nextToken := 2 }

-- A slot that is gone drops its request; a running commit ends on its own.
#guard (go readOne.state (.dropped (chat 1))).effects == #[.cancel (t 0)]
#guard (go pushedOne.state (.dropped (chat 1))).effects == #[]
#guard (go failed.state (.dropped (chat 1))).state.wanted == []

-- Answers and results for a token no operation holds, or at another stage, change nothing.
#guard (go readOne.state (.committed (t 0) .applied)).effects == #[]
#guard (go pushedOne.state (.answered (t 1) (.pushed 90))).effects == #[]
#guard (go readOne.state (.answered (t 9) (.pushed 90))).effects == #[]
#guard (go readOne.state (.timerFired (t 0))).effects == #[]

end SyncCore.Tests.ReadStateTests
