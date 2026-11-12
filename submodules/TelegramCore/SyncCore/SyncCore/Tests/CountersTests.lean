import SyncCore.Counters.Step

/-! `SyncCore.Counters.State.step` against plan 2's confirmation, fill and read-all rules as the machine keeps them
(unread counters plan 3, D7–D9). Content is `Nat`: answers from 90. A failing `#guard` fails the build of
`SyncCoreLeanTests`. -/

open SyncCore SyncCore.Counters

namespace SyncCore.Tests.CountersTests

def t (n : Nat) : Token := ⟨n⟩
def chat (peer : Nat) (kind : Kind := .mention) : Key := { peer, thread := none, kind }
def topic (peer thread : Nat) (kind : Kind := .mention) : Key := { peer, thread := some thread, kind }
def fresh : State := initial
def go (s : State) (i : Input Nat) : Stepped Nat := s.step i
def feed (s : State) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)
def definite : RequestError := .definite 400 "PEER_ID_INVALID"

-- Keys coming on screen one after another wait for the quiet timer, restarted by each, and are asked in one request;
-- a quiet timer an arrival replaced changes nothing.
def arriving := feed fresh [.visible [chat 1], .visible [chat 1, chat 2], .visible [chat 1, chat 2, chat 3]]
#guard arriving.effects ==
  #[.startTimer (t 0) quietMillis, .startTimer (t 1) capMillis, .startTimer (t 2) quietMillis, .startTimer (t 3) quietMillis]
#guard (go arriving.state (.timerFired (t 0))).effects == #[]
#guard (feed arriving.state [.timerFired (t 0), .timerFired (t 3)]).effects == #[.send (t 4) (.confirm [chat 1, chat 2, chat 3])]

-- The cap timer asks what arrived while arrivals keep coming.
#guard (feed fresh [.visible [chat 1], .visible [chat 1, chat 2], .timerFired (t 1)]).effects ==
  #[.startTimer (t 0) quietMillis, .startTimer (t 1) capMillis, .startTimer (t 2) quietMillis,
    .send (t 3) (.confirm [chat 1, chat 2])]

-- A key that passed through the screen before the timers fired is not asked.
def passed := feed fresh [.visible [chat 1], .visible [], .timerFired (t 0), .timerFired (t 1)]
#guard passed.effects == #[.startTimer (t 0) quietMillis, .startTimer (t 1) capMillis]
#guard passed.state.wanted == [] && passed.state.running == []

-- Chat keys go in batches of a hundred peers.
def many : List Key := (List.range 101).map fun n => chat (n + 1)
def batched : State := { fresh with visible := many, wanted := many.map .confirm }
#guard (batched.start : Stepped Nat).effects == #[.send (t 0) (.confirm (many.take 100)), .send (t 1) (.confirm [chat 101])]

-- A forum's topic keys go together, before chat keys.
def mixed : State :=
  { fresh with visible := [chat 1, topic 5 1, topic 6 2, topic 5 3],
               wanted := [.confirm (chat 1), .confirm (topic 5 1), .confirm (topic 6 2), .confirm (topic 5 3)] }
#guard (mixed.start : Stepped Nat).effects ==
  #[.send (t 0) (.confirm [topic 5 1, topic 5 3]), .send (t 1) (.confirm [topic 6 2]), .send (t 2) (.confirm [chat 1])]

-- At most three requests at once; a fourth waits for a slot.
def four := feed fresh [.jump (chat 1) 1 10, .jump (chat 2) 1 10, .jump (chat 3) 1 10, .jump (chat 4) 1 10]
#guard four.effects == #[.send (t 0) (.fill (chat 1) 1 10), .send (t 1) (.fill (chat 2) 1 10), .send (t 2) (.fill (chat 3) 1 10)]
#guard four.state.wanted == [.fill (chat 4) 1 10]

-- A transient failure backs the want off with the account's curve and frees the slot; the timer readies it again.
def failedOnce := feed fresh [.jump (chat 1) 1 10, .answered (t 0) (.failed .transient)]
#guard failedOnce.effects == #[.send (t 0) (.fill (chat 1) 1 10), .startTimer (t 1) 200]
#guard failedOnce.state.running == []
#guard (feed failedOnce.state [.timerFired (t 1), .answered (t 2) (.failed .transient)]).effects ==
  #[.send (t 2) (.fill (chat 1) 1 10), .startTimer (t 3) 400]

-- A definite answer ends a confirmation's keys until they leave the screen: an unconfirmed bit asks nothing then.
def shownAsked := feed fresh [.visible [chat 1], .timerFired (t 0)]
#guard shownAsked.effects == #[.startTimer (t 0) quietMillis, .startTimer (t 1) capMillis, .send (t 2) (.confirm [chat 1])]
def ended := feed shownAsked.state [.answered (t 2) (.failed definite), .committed (t 3) (.done [] [])]
#guard ended.effects == #[.commit (t 3) (.rejected (.confirm [chat 1]) definite)]
#guard ended.state.ended == [chat 1]
#guard (go ended.state (.stats (chat 1) false)).effects == #[]
#guard (feed ended.state [.visible [], .visible [chat 1]]).effects == #[.startTimer (t 4) quietMillis, .startTimer (t 5) capMillis]

-- A shown key that becomes unconfirmed is asked again after 1 s, then 2 s, then 4 s.
def confirmedOnce := feed shownAsked.state [.answered (t 2) (.answered 90), .committed (t 3) (.done [] [])]
#guard confirmedOnce.effects == #[.commit (t 3) (.confirmed [chat 1] 90)]
def reAsked := feed confirmedOnce.state [.stats (chat 1) false, .timerFired (t 4)]
#guard reAsked.effects == #[.startTimer (t 4) 1000, .send (t 5) (.confirm [chat 1])]
def reAskedTwice := feed reAsked.state [.answered (t 5) (.answered 91), .committed (t 6) (.done [] []),
  .stats (chat 1) false, .timerFired (t 7), .answered (t 8) (.answered 92), .committed (t 9) (.done [] []),
  .stats (chat 1) false]
#guard reAskedTwice.effects == #[.commit (t 6) (.confirmed [chat 1] 91), .startTimer (t 7) 2000,
  .send (t 8) (.confirm [chat 1]), .commit (t 9) (.confirmed [chat 1] 92), .startTimer (t 10) 4000]

-- Confirmed for `settleMillis`, the key's re-ask step goes back to 1 s.
def settled := feed reAsked.state [.answered (t 5) (.answered 91), .committed (t 6) (.done [] []), .stats (chat 1) true,
  .timerFired (t 7), .stats (chat 1) false]
#guard settled.effects == #[.commit (t 6) (.confirmed [chat 1] 91), .startTimer (t 7) settleMillis, .startTimer (t 8) 1000]

-- A confirmation's raced keys go through the re-ask path.
#guard (feed shownAsked.state [.answered (t 2) (.answered 90), .committed (t 3) (.done [chat 1] [])]).effects ==
  #[.commit (t 3) (.confirmed [chat 1] 90), .startTimer (t 4) 1000]

-- A key reported unconfirmed while its confirmation runs (between its write and its end) is asked again after it ends.
#guard (feed shownAsked.state [.answered (t 2) (.answered 90), .stats (chat 1) false, .committed (t 3) (.done [] [])]).effects ==
  #[.commit (t 3) (.confirmed [chat 1] 90), .startTimer (t 4) 1000]

-- A jump's fill goes before waiting confirmations.
def jumpFirst : State := { fresh with visible := [chat 1], wanted := [.confirm (chat 1), .fill (chat 2) 1 9] }
#guard (jumpFirst.start : Stepped Nat).effects == #[.send (t 0) (.fill (chat 2) 1 9), .send (t 1) (.confirm [chat 1])]

-- A raced fill is sent again at once.
#guard (feed fresh [.jump (chat 1) 1 10, .answered (t 0) (.answered 90), .committed (t 1) (.done [chat 1] [])]).effects ==
  #[.send (t 0) (.fill (chat 1) 1 10), .commit (t 1) (.filled (chat 1) 1 10 90), .send (t 2) (.fill (chat 1) 1 10)]

-- A read-all whose answer says there is more is sent again.
#guard (feed fresh [.readAll (chat 1) 5, .answered (t 0) (.answered 90), .committed (t 1) .more]).effects ==
  #[.send (t 0) (.readAll (chat 1) 5), .commit (t 1) (.read (chat 1) 5 90), .send (t 2) (.readAll (chat 1) 5)]

-- A newer read-all stored while one runs is sent after it; the same one again asks nothing.
def newerReadAll := feed fresh [.readAll (chat 1) 5, .readAll (chat 1) 5, .readAll (chat 1) 6]
#guard newerReadAll.effects == #[.send (t 0) (.readAll (chat 1) 5)]
#guard (feed newerReadAll.state [.answered (t 0) (.answered 90), .committed (t 1) (.done [] [])]).effects ==
  #[.commit (t 1) (.read (chat 1) 5 90), .send (t 2) (.readAll (chat 1) 6)]

-- An unknown token changes nothing.
#guard go fresh (.answered (t 9) (.answered 1)) == Stepped.none fresh
#guard go fresh (.committed (t 9) (.done [] [])) == Stepped.none fresh
#guard go fresh (.timerFired (t 9)) == Stepped.none fresh

end SyncCore.Tests.CountersTests
