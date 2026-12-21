import SyncCore.Account.Step

/-! `SyncCore.Account.State.step` against today's account sequence: the map's runners and `StateOperationQueue`
placement, for every kind of the queue (the Swift characterization test each case follows is named where there is
one). Events and content are `Nat`s, so each handle can be told apart: groups' peers from 50, pushes' sources from
60, answers' content from 90. A failing `#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Account

namespace SyncCore.Tests.AccountTests

def s10 : AccountState := { pts := 10, qts := 0, date := 100, seq := 1 }
def sP : AccountState := { s10 with date := 105, seq := 2 }
def s11 : AccountState := { sP with pts := 11 }
def s20 : AccountState := { pts := 20, qts := 0, date := 110, seq := 2 }
def s21 : AccountState := { s20 with pts := 21 }
def s30 : AccountState := { pts := 30, qts := 0, date := 120, seq := 1 }
def s40 : AccountState := { pts := 40, qts := 0, date := 120, seq := 1 }
def s500 : AccountState := { s10 with pts := 500 }
def s501 : AccountState := { s10 with pts := 501 }
def s900 : AccountState := { s10 with pts := 900 }
def t (n : Nat) : Token := ⟨n⟩
def m (n : Nat) : MessageRecord Nat := { key := { peer := .user ⟨201⟩, id := n }, date := 0, editDate := none, content := n }
def u (e : Nat) : UpdateRecord Nat := { span := some ⟨e, 1⟩, kind := .newMessage (m e), content := e }
def w (e : Nat) : UpdateRecord Nat := { span := some ⟨e, 1⟩, kind := .webPage, content := 1000 + e }
def pi (stored : Option AccountState) (limit : Option Nat) : PollInputs := { stored, ptsTotalLimit := limit }
/-- A difference's plan (`differencePlan`). -/
def dplan (basis : AccountState) (content : Nat) (messages : Array (MessageRecord Nat))
    (updates : Array (UpdateRecord Nat)) (state : AccountState) : WritePlan Nat :=
  { origin := .difference, guard := .state basis, sources := #[content], merges := #[], messages, updates,
    updatesDate := none, state := some state }
/-- A pushed batch's plan (`batchPlan`). -/
def bplan (guard : StateGuard) (sources merges : Array Nat) (updates : Array (UpdateRecord Nat))
    (state : Option AccountState) : WritePlan Nat :=
  { origin := .batch, guard, sources, merges, messages := #[], updates, updatesDate := none, state }
def fresh : State Nat := initial {}
/-- The inputs in order: the last state, and every effect. -/
def feed (s : State Nat) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (·.step i)) (Stepped.none s)
def ops (s : State Nat) : List (Op Nat) := s.queue.map (·.op)

-- launchReadsThenPolls: the poll reads the stored state and the limit first (`fetchAndApplyDifference`).
def launch := fresh.step .launched
#guard launch.effects == #[.readPollInputs (t 0)]
def polling := launch.state.step (.pollInputs (t 0) (pi (some s10) none))
#guard polling.effects == #[.send (t 1) (.getDifference s10 none)]

-- limitRidesInTheRequestAndItsRetries
def limited := launch.state.step (.pollInputs (t 0) (pi (some s10) (some 10000)))
#guard limited.effects == #[.send (t 1) (.getDifference s10 (some 10000))]
#guard (feed limited.state [.answered (t 1) (.failed (.definite 500 "X")), .timerFired (t 2)]).effects ==
  #[.startTimer (t 2) 200, .send (t 3) (.getDifference s10 (some 10000))]

-- emptyDifferenceEndsTheCycle: the chain's end asks the coordinator first (`endDifferenceChain`).
def afterEmpty := polling.state.step (.answered (t 1) (.differenceEmpty 105 2 99))
#guard afterEmpty.effects == #[.commit (t 2) (dplan s10 99 #[] #[] sP)]
def emptyCommitted := afterEmpty.state.step (.committed (t 2) (.applied none false))
#guard emptyCommitted.effects == #[.endChain (t 3) #[]]
def idleAtP := emptyCommitted.state.step (.chainEnded (t 3) false)
#guard idleAtP.effects == #[.status .idle]
#guard idleAtP.state.stored == some sP && idleAtP.state.queue == [] && idleAtP.state.status == .idle

-- sliceChainContinuesFromIntermediateState (testSliceChainContinuesFromIntermediateState)
def slice1 := polling.state.step (.answered (t 1) (.differenceSlice #[m 11] #[] s30 98))
#guard slice1.effects == #[.commit (t 2) (dplan s10 98 #[m 11] #[] s30)]
def slice1done := slice1.state.step (.committed (t 2) (.applied (some 7) false))
#guard slice1done.effects == #[.readPollInputs (t 3)]
def slice2 := slice1done.state.step (.pollInputs (t 3) (pi (some s30) none))
#guard slice2.effects == #[.send (t 4) (.getDifference s30 none)]
def final1 := slice2.state.step (.answered (t 4) (.difference #[] #[] s40 97))
#guard final1.effects == #[.commit (t 5) (dplan s30 97 #[] #[] s40)]
def final1done := final1.state.step (.committed (t 5) (.applied (some 8) false))
#guard final1done.effects == #[.endChain (t 6) #[7, 8]]

-- chainEndQueuesThenDispatches: `finishPollCycle` queues the events, sets `isUpdating` false, then they run.
def chainEnded1 := final1done.state.step (.chainEnded (t 6) false)
#guard chainEnded1.effects == #[.status .idle, .dispatch (t 7) #[7, 8]]
def dispatched1 := chainEnded1.state.step (.dispatched (t 7) none)
#guard dispatched1.effects == #[] && dispatched1.state.queue == []

-- takenChainWaitsForChannelResets: a pending reset context keeps `catchingUp`; the chain's events go out at once (the
-- core path's context carries none of them, layer 238), the context's when it ends; the queue goes on meanwhile.
def taken := final1done.state.step (.chainEnded (t 6) true)
#guard taken.effects == #[.dispatch (t 7) #[7, 8]] && taken.state.status == .catchingUp
#guard ops taken.state == [.dispatchEvents #[7, 8]]
def takenDispatched := taken.state.step (.dispatched (t 7) none)
#guard takenDispatched.effects == #[] && takenDispatched.state.queue == [] && takenDispatched.state.status == .catchingUp
#guard (takenDispatched.state.step (.channelResetsEnded (some 9))).effects == #[.status .idle, .dispatch (t 8) #[9]]
-- The context ending while the chain's events are still being delivered: the cycle ends, its events queued behind.
def takenEndedDelivering := taken.state.step (.channelResetsEnded (some 9))
#guard takenEndedDelivering.effects == #[.status .idle]
#guard ops takenEndedDelivering.state == [.dispatchEvents #[7, 8], .dispatchEvents #[9]]
def takenPush := takenDispatched.state.step (.pushed #[.withPts #[u 41] 50] 60)
#guard takenPush.effects == #[.startTimer (t 8) 0] && takenPush.state.status == .catchingUp

-- channelResetsEndedDuringEndChain (Review Focus 3): the coordinator ends a context with nothing pending inside
-- `endDifferenceChain`, before it answers; the events still go in front of the batch queued behind the poll.
def endingWithPush := final1done.state.step (.pushed #[.withPts #[u 41] 50] 60)
#guard endingWithPush.effects == #[]
def early := endingWithPush.state.step (.channelResetsEnded (some 9))
#guard early.effects == #[]
def earlyEnded := early.state.step (.chainEnded (t 6) true)
#guard earlyEnded.effects == #[.status .idle, .dispatch (t 7) #[7, 8, 9]]
#guard ops earlyEnded.state == [.dispatchEvents #[7, 8, 9], .batchUpdates #[.withPts #[u 41] 50] #[60]]

-- tooLongResetsThenPollsAgain (testDifferenceTooLongRunsTheResetThenPollsFromItsPts): the poll keeps the head
-- while the reset runs (invariant 11).
def tooLong := polling.state.step (.answered (t 1) (.differenceTooLong 500))
#guard tooLong.effects == #[.waitBeforeReset (t 2) 1]
def resetting := tooLong.state.step (.timerFired (t 2))
#guard resetting.effects == #[.resetAccount (t 3) 500]
def resetDone1 := resetting.state.step (.resetDone (t 3) (some s500))
#guard resetDone1.effects == #[.readPollInputs (t 4)] && resetDone1.state.stored == some s500
#guard (resetDone1.state.step (.pollInputs (t 4) (pi (some s500) none))).effects ==
  #[.send (t 5) (.getDifference s500 none)]

-- consecutiveResetsCountUp (testConsecutiveResetCountStartsOverAfterAPollWithoutReset)
def secondTooLong := feed resetDone1.state
  [.pollInputs (t 4) (pi (some s500) none), .answered (t 5) (.differenceTooLong 900)]
#guard secondTooLong.effects == #[.send (t 5) (.getDifference s500 none), .waitBeforeReset (t 6) 2]
def counted := feed secondTooLong.state
  [.timerFired (t 6), .resetDone (t 7) (some s900), .pollInputs (t 8) (pi (some s900) none),
   .answered (t 9) (.difference #[] #[] s900 96), .committed (t 10) (.applied none false), .chainEnded (t 11) false]
#guard counted.state.resets == 0 && counted.state.status == .idle
def recounted := feed counted.state
  [.launched, .pollInputs (t 12) (pi (some s900) none), .answered (t 13) (.differenceTooLong 950)]
#guard recounted.effects.back? == some (.waitBeforeReset (t 14) 1)

-- resetKeepsTheChainsEvents
def resetChain := feed slice1done.state
  [.pollInputs (t 3) (pi (some s30) none), .answered (t 4) (.differenceTooLong 500), .timerFired (t 5),
   .resetDone (t 6) (some s500), .pollInputs (t 7) (pi (some s500) none), .answered (t 8) (.difference #[] #[] s501 95),
   .committed (t 9) (.applied (some 8) false)]
#guard resetChain.effects.back? == some (.endChain (t 10) #[7, 8])

-- pushDuringResetWaitsBehindIt: the follow-up poll goes in at the head, before the batch.
def pushDuringReset := resetting.state.step (.pushed #[.withPts #[u 501] 50] 60)
#guard pushDuringReset.effects == #[]
def afterReset := feed pushDuringReset.state
  [.resetDone (t 3) (some s500), .pollInputs (t 4) (pi (some s500) none), .answered (t 5) (.differenceEmpty 106 3 94),
   .committed (t 6) (.applied none false), .chainEnded (t 7) false]
#guard afterReset.effects ==
  #[.readPollInputs (t 4), .send (t 5) (.getDifference s500 none), .commit (t 6) (dplan s500 94 #[] #[] { s500 with date := 106, seq := 3 }),
    .endChain (t 7) #[], .status .idle, .startTimer (t 8) 0]

-- batchPlanCarriesSourcesAndMerges, inOrderPushAppliesWithoutRequests (testInOrderPushIsAppliedWithoutRequests)
def push11 := idleAtP.state.step (.pushed #[.withPts #[u 11] 50] 60)
#guard push11.effects == #[.startTimer (t 4) 0]
def batch11 := push11.state.step (.timerFired (t 4))
#guard batch11.effects == #[.commit (t 5) (bplan (.state sP) #[60] #[50] #[u 11] (some s11))]
def applied11 := batch11.state.step (.committed (t 5) (.applied (some 9) false))
#guard applied11.effects == #[.dispatch (t 6) #[9]] && applied11.state.stored == some s11
#guard (applied11.state.step (.dispatched (t 6) none)).effects == #[]

-- pushesJoinTheWaitingBatch: a second push before the batch's timer fires joins it, its source too.
def twoPushes := feed idleAtP.state [.pushed #[.withPts #[u 11] 50] 60, .pushed #[.withPts #[u 12] 51] 61, .timerFired (t 4)]
#guard twoPushes.effects.back? == some (.commit (t 5) (bplan (.state sP) #[60, 61] #[50, 51] #[u 11, u 12] (some { s11 with pts := 12 })))

-- holeAppliesPrefixThenPollsAfterGapWait (testCommonPtsHoleAppliesPrefixThenPollsAfterGapWait)
def hole := feed idleAtP.state [.pushed #[.withPts #[u 11, u 13] 50] 60, .timerFired (t 4)]
#guard hole.effects.back? == some (.commit (t 5) (bplan (.state sP) #[60] #[50] #[u 11] (some s11)))
def holeWait := hole.state.step (.committed (t 5) (.applied none false))
#guard holeWait.effects == #[.startTimer (t 6) 2000]
#guard (holeWait.state.step (.timerFired (t 6))).effects == #[.status .catchingUp, .readPollInputs (t 7)]

-- groupsArrivingDuringGapWaitAreDropped (testGroupsArrivingDuringGapWaitAreDropped, Q5)
def duringWait := holeWait.state.step (.pushed #[.withPts #[u 12] 51] 61)
#guard duringWait.effects == #[] && duringWait.state == holeWait.state

-- resetGroupPollsAfterTheBatch (testResetInBatchCommitsAndDeliversEvents): the batch's events wait behind the poll.
def withReset := feed idleAtP.state [.pushed #[.reset, .withPts #[u 11] 50] 60, .timerFired (t 4)]
def resetPolled := withReset.state.step (.committed (t 5) (.applied (some 9) false))
#guard resetPolled.effects == #[.status .catchingUp, .readPollInputs (t 6)]
#guard ops resetPolled.state == [.fetchDifference #[], .dispatchEvents #[9]]

-- coveredResetQueuesNoPoll (launch sync time, Part 2): a session reset pushed while the poll runs, which the engine says
-- that poll will answer (its request is valid in the new session), adds no poll after the chain; an uncovered one does.
-- The batch waits for the chain, then for its timer (`t 4`), then commits (`t 5`); its follow-up decides.
def resetDuringPoll (g : UpdateGroup Nat) : Stepped Nat :=
  (feed polling.state [.pushed #[g] 60, .answered (t 1) (.differenceEmpty 105 2 99), .committed (t 2) (.applied none false),
    .chainEnded (t 3) false, .timerFired (t 4)]).state.step (.committed (t 5) (.applied none false))
#guard (resetDuringPoll .coveredReset).effects == #[]
#guard ops (resetDuringPoll .coveredReset).state == []
#guard (resetDuringPoll .reset).effects == #[.status .catchingUp, .readPollInputs (t 6)]

-- forcedPollQueuesTheBatchsEventsBehindIt: a channel answered CHANNEL_PRIVATE or a reference stage failed.
def forced := batch11.state.step (.committed (t 5) (.applied (some 9) true))
#guard forced.effects == #[.status .catchingUp, .readPollInputs (t 6)]
def forcedChain := feed forced.state
  [.pollInputs (t 6) (pi (some s11) none), .answered (t 7) (.differenceEmpty 107 3 93),
   .committed (t 8) (.applied (some 8) false), .chainEnded (t 9) false]
#guard forcedChain.effects.toList.drop 3 == [.status .idle, .dispatch (t 10) #[9]]
#guard (forcedChain.state.step (.dispatched (t 10) none)).effects == #[.dispatch (t 11) #[8]]

-- discardedBatchPolls (a reference stage failed: nothing replayed)
def discarded := batch11.state.step (.committed (t 5) .discarded)
#guard discarded.effects == #[.status .catchingUp, .readPollInputs (t 6)] && discarded.state.stored == some sP

-- rejectedBatchPolls
def rejectedBatch := batch11.state.step (.committed (t 5) (.rejected (some s20)))
#guard rejectedBatch.effects == #[.status .catchingUp, .readPollInputs (t 6)] && rejectedBatch.state.stored == some s20

-- storeChangedMovesTheProjection (another process wrote the store; the app came to the foreground)
def changed := idleAtP.state.step (.storeChanged (some s20))
#guard changed.effects == #[] && changed.state.stored == some s20
#guard (feed changed.state [.pushed #[.withPts #[u 21] 50] 60, .timerFired (t 4)]).effects.back? ==
  some (.commit (t 5) (bplan (.state s20) #[60] #[50] #[u 21] (some s21)))

-- stateChangedMeanwhileRestarts (testStateChangedDuringGetDifferenceAppliesNothingAndPollsAgainFromTheNewState)
def restarted := feed polling.state [.answered (t 1) (.difference #[] #[] s40 92), .committed (t 2) (.rejected (some s20))]
#guard restarted.effects.back? == some (.readPollInputs (t 3)) && restarted.state.stored == some s20

-- restartQueuesEventsBehindTheNewPoll: the chain's events go in first, then `replace` moves them behind the poll.
def restartedWithEvents := feed slice2.state [.answered (t 4) (.difference #[] #[] s40 92), .committed (t 5) (.rejected (some s20))]
#guard restartedWithEvents.effects == #[.commit (t 5) (dplan s30 92 #[] #[] s40), .readPollInputs (t 6)]
#guard ops restartedWithEvents.state == [.fetchDifference #[], .dispatchEvents #[7]]
def restartedEnd := feed restartedWithEvents.state
  [.pollInputs (t 6) (pi (some s20) none), .answered (t 7) (.differenceEmpty 111 3 91),
   .committed (t 8) (.applied (some 8) false), .chainEnded (t 9) false]
#guard restartedEnd.effects.toList.drop 3 == [.status .idle, .dispatch (t 10) #[7]]
#guard (restartedEnd.state.step (.dispatched (t 10) none)).effects == #[.dispatch (t 11) #[8]]

-- authKeyDuplicatedEndsTheCycle (testAuthKeyDuplicatedEndsTheCycle)
def authDuplicated := polling.state.step (.answered (t 1) (.failed (.definite 406 "AUTH_KEY_DUPLICATED")))
#guard authDuplicated.effects == #[.endChain (t 2) #[]]
def authEnded := authDuplicated.state.step (.chainEnded (t 2) false)
#guard authEnded.effects == #[.status .idle] && authEnded.state.queue == []

-- transientFailuresBackOff
/-- Fails the awaited request `n` times, firing each backoff timer: each timer's millis, then the token and request
resent. -/
def backoff (error : RequestError) : Nat → State Nat → Token → List (Nat × Token × Request)
  | 0, _, _ => []
  | n + 1, s, awaited =>
    let failed := s.step (.answered awaited (.failed error))
    match failed.effects.toList with
    | [.startTimer timer millis] =>
      let fired := failed.state.step (.timerFired timer)
      match fired.effects.toList with
      | [.send next request] => (millis, next, request) :: backoff error n fired.state next
      | _ => []
    | _ => []
def backoffs (error : RequestError) := backoff error 26 polling.state (t 1)
#guard (backoffs .transient).map (·.1) == (List.range 24).map (fun k => 200 * (k + 1)) ++ [5000, 5000]
#guard (backoffs .transient).all (·.2.2 == .getDifference s10 none)
#guard ((backoffs .transient).map (·.2.1)).eraseDups.length == 26
#guard (backoffs (.floodWait 30)).map (·.1) == (backoffs .transient).map (·.1)
#guard (backoffs (.definite 500 "X")).map (·.1) == (backoffs .transient).map (·.1)

-- noInnerStateBootstrapsWithTheBatch (testNoInnerStateBootstrapsWithTheBatch): a first launch sends one batch, getState
-- and the root's and the archive's top pages (M8b), and commits its state with the page in one write (M8a); the chain
-- goes on with a poll from it.
def bare := launch.state.step (.pollInputs (t 0) (pi none none))
#guard bare.effects == #[.send (t 1) (.firstPage 50 32)]
#guard Request.firstLaunchBatch == .firstPage 50 32
def gotState := bare.state.step (.answered (t 1) (.firstPage s10))
#guard gotState.effects == #[.firstLaunchCommit (t 2) (t 1) s10]
def firstLaunched := gotState.state.step (.resetDone (t 2) (some s10))
#guard firstLaunched.effects == #[.readPollInputs (t 3)] && firstLaunched.state.stored == some s10
-- A first-launch commit that wrote nothing (no record, or answers too old) sends the batch again after the backoff,
-- never at once; then after 400 ms.
def notWritten := gotState.state.step (.resetDone (t 2) none)
#guard notWritten.effects == #[.startTimer (t 3) 200]
#guard (notWritten.state.step (.timerFired (t 3))).effects == #[.send (t 4) (.firstPage 50 32)]
#guard (feed notWritten.state [.timerFired (t 3), .answered (t 4) (.firstPage s10), .resetDone (t 5) none]).effects ==
  #[.send (t 4) (.firstPage 50 32), .firstLaunchCommit (t 5) (t 4) s10, .startTimer (t 6) 400]
-- A failed batch (an error, or a batch that may have run twice or unchained) is sent again after 200, then 400 ms.
def batchFailed := bare.state.step (.answered (t 1) (.failed .transient))
#guard batchFailed.effects == #[.startTimer (t 2) 200]
#guard (feed batchFailed.state [.timerFired (t 2), .answered (t 3) (.failed .transient)]).effects ==
  #[.send (t 3) (.firstPage 50 32), .startTimer (t 4) 400]
-- A push while the first-launch reset runs commits nothing: its batch waits behind the reset and the poll after it.
def pushDuringFirstLaunch := gotState.state.step (.pushed #[.withPts #[u 11] 50] 60)
#guard pushDuringFirstLaunch.effects == #[]
#guard (pushDuringFirstLaunch.state.step (.resetDone (t 2) (some s10))).effects == #[.readPollInputs (t 3)]

-- relaunchKeepsTheRunningCommit
def relaunched := batch11.state.step .launched
#guard relaunched.effects == #[]
#guard (relaunched.state.step (.committed (t 5) (.applied none false))).effects == #[.status .catchingUp, .readPollInputs (t 6)]

-- sliceRunsBeforeGroupsPushedMidPoll (testSliceContinuationRunsBeforeGroupsPushedMidPoll)
def pushedMidPoll (update : UpdateRecord Nat) : Stepped Nat := feed polling.state
  [.pushed #[.withPts #[update] 50] 60, .answered (t 1) (.differenceSlice #[] #[] s30 98), .committed (t 2) (.applied none false),
   .pollInputs (t 3) (pi (some s30) none), .answered (t 4) (.difference #[] #[] s40 97), .committed (t 5) (.applied none false),
   .chainEnded (t 6) false]
#guard (pushedMidPoll (u 31)).effects.toList.drop 5 == [.status .idle, .startTimer (t 7) 0]
#guard ((pushedMidPoll (u 31)).state.step (.timerFired (t 7))).effects == #[.commit (t 8) (bplan .unguarded #[60] #[] #[] none)]

-- latePushIsAlreadyApplied: an already-applied web page is still collected, and merges nothing.
#guard ((pushedMidPoll (w 31)).state.step (.timerFired (t 7))).effects == #[.commit (t 8) (bplan .unguarded #[60] #[] #[w 31] none)]

-- customRunsInItsTurn (`addCustomOperation`, the harness's `drainOperationQueue`)
def custom := polling.state.step (.customAdded 7)
#guard custom.effects == #[]
def customTurn := feed custom.state
  [.answered (t 1) (.differenceEmpty 105 2 99), .committed (t 2) (.applied none false), .chainEnded (t 3) false]
#guard customTurn.effects.toList.drop 2 == [.status .idle, .runCustom (t 4) 7]
def customDone := customTurn.state.step (.customDone (t 4))
#guard customDone.effects == #[] && customDone.state.queue == []

-- barrierAloneProbesThenPasses (`pollStateUpdateCompletion`, Q7)
def barrierAlone := idleAtP.state.step (.barrierAdded 1)
#guard barrierAlone.effects == #[.probe (t 4)]
#guard (barrierAlone.state.step (.probed (t 4))).effects == #[.barrierPassed #[1] #[]]

-- barrierStepsAsideAndCollectsIncoming: incoming ids of a delivery go to the queued barrier; subscribers join and leave.
def collecting := feed batch11.state [.barrierAdded 1, .committed (t 5) (.applied (some 9) false)]
#guard collecting.effects == #[.dispatch (t 6) #[9]]
def collected := collecting.state.step (.dispatched (t 6) (some 5))
#guard collected.effects == #[.probe (t 7)]
#guard (feed collected.state [.barrierAdded 2, .barrierRemoved 1, .probed (t 7)]).effects == #[.barrierPassed #[2] #[5]]
-- A probe that ends with something queued behind it postpones the barrier to the end.
def postponed := feed collected.state [.pushed #[.withPts #[u 12] 51] 61, .probed (t 7)]
#guard postponed.effects == #[.startTimer (t 8) 0]
#guard ops postponed.state == [.batchUpdates #[.withPts #[u 12] 51] #[61], .stateBarrier [1] #[5]]

-- queuedBarrierLetsNewerEventsOvertake (Q4-order, testForcedPollEventsOvertakeTheBatchEventsWhenABarrierIsQueued)
def withBarrier := batch11.state.step (.barrierAdded 1)
#guard withBarrier.effects == #[]
def barrierForced := withBarrier.state.step (.committed (t 5) (.applied (some 9) true))
#guard barrierForced.effects == #[.status .catchingUp, .readPollInputs (t 6)]
#guard ops barrierForced.state == [.fetchDifference #[], .stateBarrier [1] #[], .dispatchEvents #[9]]
def barrierChain := feed barrierForced.state
  [.pollInputs (t 6) (pi (some s11) none), .answered (t 7) (.differenceEmpty 107 3 93),
   .committed (t 8) (.applied (some 8) false), .chainEnded (t 9) false]
#guard barrierChain.effects.toList.drop 3 == [.status .idle, .dispatch (t 10) #[8]]
#guard (feed barrierChain.state [.dispatched (t 10) none, .dispatched (t 11) none, .probed (t 12)]).effects ==
  #[.dispatch (t 11) #[9], .probe (t 12), .barrierPassed #[1] #[]]

-- replaceKeepsTheLegacyEntriesInOrder (`replace(with:nextId:)`)
def legacyQueued : State Nat :=
  let base := (feed holeWait.state [.customAdded 7, .prebuiltAdded 40]).state
  { base with queue := base.queue ++ [{ op := .dispatchEvents #[3], running := none }] }
def replaced := feed legacyQueued [.barrierAdded 1, .timerFired (t 6)]
#guard ops replaced.state ==
  [.fetchDifference #[], .stateBarrier [1] #[], .replayPrebuilt 40, .dispatchEvents #[3], .custom 7]
#guard replaced.effects == #[.status .catchingUp, .readPollInputs (t 7)]

-- prebuiltReplaysAndQueuesItsEvents (`addReplayAsynchronouslyBuiltFinalState`, `runReplayPrebuilt`)
def prebuilt := idleAtP.state.step (.prebuiltAdded 40)
#guard prebuilt.effects == #[.replayPrebuilt (t 4) 40]
#guard (prebuilt.state.step (.committed (t 4) (.applied (some 9) false))).effects == #[.dispatch (t 5) #[9]]
#guard (prebuilt.state.step (.committed (t 4) (.rejected none))).effects == #[] &&
  (prebuilt.state.step (.committed (t 4) (.rejected none))).state.queue == []

-- unknownTokenIsIgnored: every input with a token, for one the head does not wait for.
def unknown : List (Input Nat) :=
  [.answered (t 9) (.differenceEmpty 1 1 90), .committed (t 9) (.applied none false), .timerFired (t 9),
   .pollInputs (t 9) (pi (some s20) none), .resetDone (t 9) (some s20), .dispatched (t 9) none,
   .chainEnded (t 9) true, .customDone (t 9), .probed (t 9)]
#guard unknown.all fun i => polling.state.step i == { state := polling.state, effects := #[] }

-- pushBeforeLaunchQueuesABatch (M1b's deferred minor 3): a push before `launched` queues a batch, which finds no
-- stored state and becomes a poll. The host never feeds one: it drops pushes before the first `reset()` (Q8).
#guard (feed fresh [.pushed #[.withPts #[u 11] 50] 60, .timerFired (t 0)]).effects ==
  #[.startTimer (t 0) 0, .readPollInputs (t 1)]

/-! The notification extension's poll (`DifferencePolicy.notificationExtension`, `standalonePollDifference`): the
same queue, but the poll keeps the stored date, never resets (differenceTooLong ends it), asks no `getState`, gathers
and delivers no events and asks no coordinator. -/

def extFresh : State Nat := initial { kind := .notificationExtension }
def extFeed (s : State Nat) (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun acc i => acc.andThen (·.stepByPolicy i)) (Stepped.none s)
def extLaunch := extFresh.stepByPolicy .launched
#guard extLaunch.effects == #[.readPollInputs (t 0)]
def extPolling := extLaunch.state.stepByPolicy (.pollInputs (t 0) (pi (some s10) (some 10)))
#guard extPolling.effects == #[.send (t 1) (.getDifference s10 (some 10))]

-- extensionNoInnerStateEndsWithoutGetState: `.noInnerState`, no request.
def extNoState := extLaunch.state.stepByPolicy (.pollInputs (t 0) (pi none none))
#guard extNoState.effects == #[.status .idle] && extNoState.state.queue == []
-- extensionNeverInstallsAFirstState: a batch's answer (which it never asks for) ends its poll, with no reset (M8a).
def extGotState := { bare.state with policy := { kind := .notificationExtension } }.stepByPolicy (.answered (t 1) (.firstPage s10))
#guard extGotState.effects == #[.status .idle] && extGotState.state.queue == []

-- extensionTooLongEndsWithoutAReset (invariant 13): done, nothing written, no wait, no reset.
def extTooLong := extPolling.state.stepByPolicy (.answered (t 1) (.differenceTooLong 500))
#guard extTooLong.effects == #[.status .idle] && extTooLong.state.queue == [] && extTooLong.state.resets == 0

-- extensionAuthKeyDuplicatedEnds: the cycle ends, no coordinator.
#guard (extPolling.state.stepByPolicy (.answered (t 1) (.failed (.definite 406 "AUTH_KEY_DUPLICATED")))).effects ==
  #[.status .idle]

-- extensionRetriesLikeTheApp: 200 ms more per failure, the same request.
#guard (extFeed extPolling.state [.answered (t 1) (.failed (.definite 500 "X")), .timerFired (t 2)]).effects ==
  #[.startTimer (t 2) 200, .send (t 3) (.getDifference s10 (some 10))]

-- extensionKeepsStoredDate (`.verifiedKeepingStoredDate`): the plan's state is what the store will hold. The stored seq
-- is kept too (the truth server's drafts, B; owner, 2026-11-05: B's recommended fix, taken under the standing
-- instruction): the extension's date-max difference carries no update with no pts, so a seq that counts them would make
-- the app drop their sequenced pushes as already applied.
#guard (extPolling.state.stepByPolicy (.answered (t 1) (.differenceEmpty 105 2 99))).effects ==
  #[.commit (t 2) (dplan s10 99 #[] #[] s10)]
def extFinal := extPolling.state.stepByPolicy (.answered (t 1) (.difference #[] #[] s40 97))
#guard extFinal.effects == #[.commit (t 2) (dplan s10 97 #[] #[] { s40 with date := s10.date, seq := s10.seq })]

-- extensionChainEndsWithoutEventsOrCoordinator: the events are dropped, the cycle ends.
def extDone := extFinal.state.stepByPolicy (.committed (t 2) (.applied (some 7) false))
#guard extDone.effects == #[.status .idle] && extDone.state.queue == [] &&
  extDone.state.stored == some { s40 with date := s10.date, seq := s10.seq }

-- extensionSliceGoesOnWithoutGatheringEvents
def extSlice := extPolling.state.stepByPolicy (.answered (t 1) (.differenceSlice #[m 11] #[] s30 98))
def extSliceDone := extSlice.state.stepByPolicy (.committed (t 2) (.applied (some 7) false))
#guard extSliceDone.effects == #[.readPollInputs (t 3)] && ops extSliceDone.state == [.fetchDifference #[]]

-- extensionRejectedPollsAgain: another writer moved the state; a new poll reads it.
def extRejected := extFinal.state.stepByPolicy (.committed (t 2) (.rejected (some s20)))
#guard extRejected.effects == #[.readPollInputs (t 3)] && extRejected.state.stored == some s20

-- mainAppIsStep: at the main app's policy, `stepByPolicy` is `step`.
#guard [Input.launched, .pollInputs (t 0) (pi (some s10) none), .answered (t 1) (.differenceTooLong 500)].all fun i =>
  polling.state.stepByPolicy i == polling.state.step i && fresh.stepByPolicy i == fresh.step i

end SyncCore.Tests.AccountTests
