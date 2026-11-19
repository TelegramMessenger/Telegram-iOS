# Task LOG: State log lines for getDifference answers, chains and differenceTooLong gaps

## Goal

Log, in the `State` log, what spec section 5 asks for to tune `pts_total_limit` later: each getDifference answer
(request pts -> new pts, counts of new messages and other updates, slice or final, wall time); once per chain the
total pts covered and the total time; each differenceTooLong (request pts, the reply's pts, the gap). Behaviour does
not change.

## Today (after RG)

- `pollDifference` logs only a state mismatch and a slow `replayFinalState` (HEAD `AccountStateManager.swift:880`,
  `:901`); `StateReplay` logs "apply state". Nothing records a chain or a differenceTooLong gap.

## Design

- New file `submodules/TelegramCore/Sources/State/DifferenceChainLog.swift`: `struct DifferenceChainLog` (chain
  start, request count, differenceTooLong count and gap total; `logEnd(endPts:)`) and
  `logDifferenceAnswer(_:requestPts:requestStartTime:)`. Gaps are summed per answer rather than "skipped": a reset
  that got `dialogsNotModified` moves nothing and the next request asks from the same pts again.
- `Impl.differenceChainLog: DifferenceChainLog?`, touched only on the manager queue: created by the first request of
  a cycle (in the `[weak self]` closure that already calls `addAsyncResetChannels`), noted on every request, noted on
  each differenceTooLong in `handleResult`, logged and cleared where `handleResult` calls `finishPollCycle` (final
  difference, AUTH_KEY_DUPLICATED skip). The state-mismatch restart continues the chain.
- Per answer: logged from the answer closure (network thread; `Logger` is thread-safe), with
  `let requestStartTime = CFAbsoluteTimeGetCurrent()` taken just before the request is built.
- Not touched: area D's lines (`let flags`, the `pts_total_limit` comment and `let ptsTotalLimit`, the request line).
  The start-time line goes between the `addAsyncResetChannels` block and the request line.
- `standalonePollDifference` (the extension) is not logged here: it is outside area A's region.
- Rule 5: `requestStartTime` is a `let`; `handleResult` captures nothing new.

## Edits

1. New production file `DifferenceChainLog.swift`:
```swift
import Foundation
internal import TelegramApi

/// What the `State` log reports about one getDifference chain of the main app's poll cycle, to tune
/// `pts_total_limit` later (spec section 5 of the differenceTooLong design). It only logs: nothing reads it
/// to decide anything. Kept on the state manager's queue.
struct DifferenceChainLog {
    let startPts: Int32
    let startTime: Double
    private(set) var lastRequestPts: Int32
    private(set) var requestCount: Int = 0
    private(set) var tooLongCount: Int = 0
    private(set) var tooLongGapPts: Int64 = 0

    init(startPts: Int32, startTime: Double) {
        self.startPts = startPts
        self.startTime = startTime
        self.lastRequestPts = startPts
    }

    mutating func noteRequest(pts: Int32) {
        self.lastRequestPts = pts
        self.requestCount += 1
    }

    /// A differenceTooLong answer to the last request, carrying `replyPts`. A reset that got
    /// messages.dialogsNotModified moves nothing, so the next request may ask from the same pts again.
    mutating func noteTooLong(replyPts: Int32) {
        self.tooLongCount += 1
        self.tooLongGapPts += Int64(replyPts) - Int64(self.lastRequestPts)
    }

    /// Once per chain: the pts it covered and the total time. `endPts` is nil when the chain ended without a
    /// difference (AUTH_KEY_DUPLICATED).
    func logEnd(endPts: Int32?) {
        let totalTime = differenceLogSeconds(CFAbsoluteTimeGetCurrent() - self.startTime)
        if let endPts = endPts {
            let covered = Int64(endPts) - Int64(self.startPts)
            Logger.shared.log("State", "getDifference chain: pts \(self.startPts) -> \(endPts) (\(covered) pts), \(self.requestCount) request(s), \(self.tooLongCount) differenceTooLong (gaps \(self.tooLongGapPts) pts), \(totalTime)")
        } else {
            Logger.shared.log("State", "getDifference chain from pts \(self.startPts) ended without a difference: \(self.requestCount) request(s), \(totalTime)")
        }
    }
}

private func differenceLogSeconds(_ seconds: Double) -> String {
    return String(format: "%.3f s", seconds)
}

/// One `State` log line per getDifference answer of the main app's poll: request pts -> new pts, what it
/// carried, slice or final, and the request's wall time; for differenceTooLong the reply's pts and the gap.
func logDifferenceAnswer(_ difference: Api.updates.Difference, requestPts: Int32, requestStartTime: Double) {
    let wallTime = differenceLogSeconds(CFAbsoluteTimeGetCurrent() - requestStartTime)
    switch difference {
    case let .difference(differenceData):
        let newPts: Int32
        switch differenceData.state {
        case let .state(stateData):
            newPts = stateData.pts
        }
        Logger.shared.log("State", "getDifference answer: pts \(requestPts) -> \(newPts), \(differenceData.newMessages.count) new messages, \(differenceData.newEncryptedMessages.count) encrypted, \(differenceData.otherUpdates.count) other updates, final, \(wallTime)")
    case let .differenceSlice(differenceSliceData):
        let newPts: Int32
        switch differenceSliceData.intermediateState {
        case let .state(stateData):
            newPts = stateData.pts
        }
        Logger.shared.log("State", "getDifference answer: pts \(requestPts) -> \(newPts), \(differenceSliceData.newMessages.count) new messages, \(differenceSliceData.newEncryptedMessages.count) encrypted, \(differenceSliceData.otherUpdates.count) other updates, slice, \(wallTime)")
    case let .differenceEmpty(differenceEmptyData):
        Logger.shared.log("State", "getDifference answer: pts \(requestPts) -> \(requestPts), empty (date \(differenceEmptyData.date), seq \(differenceEmptyData.seq)), final, \(wallTime)")
    case let .differenceTooLong(differenceTooLongData):
        let gap = Int64(differenceTooLongData.pts) - Int64(requestPts)
        Logger.shared.log("State", "getDifference answer: pts \(requestPts): differenceTooLong, reply pts \(differenceTooLongData.pts), gap \(gap), \(wallTime)")
    }
}
```
2. `AccountStateManager.swift`, `Impl`, after RB's counter:
```swift
        private var consecutiveResetCount: Int = 0

        /// The getDifference chain being logged (DifferenceChainLog.swift); nil between poll cycles.
        private var differenceChainLog: DifferenceChainLog?
```
3. `AccountStateManager.swift`, the `if let strongSelf = self` block before the request:
```swift
                        if let strongSelf = self {
                            if strongSelf.differenceChainLog == nil {
                                strongSelf.differenceChainLog = DifferenceChainLog(startPts: authorizedState.pts, startTime: CFAbsoluteTimeGetCurrent())
                            }
                            strongSelf.differenceChainLog?.noteRequest(pts: authorizedState.pts)
                            if !invalidatedChannels.isEmpty {
                                strongSelf.addAsyncResetChannels(peers: invalidatedChannels)
                            }
                        }
                        // The wall time of this request, for the State log.
                        let requestStartTime = CFAbsoluteTimeGetCurrent()
```
4. `AccountStateManager.swift`, the answer closure, after its `guard`:
```swift
                        |> mapToSignal { difference -> Signal<(difference: Api.updates.Difference?, finalStatte: AccountReplayedFinalState?, skipBecauseOfError: Bool, resetState: Bool), NoError> in
                            guard let difference = difference else {
                                return .single((nil, nil, true, false))
                            }
                            logDifferenceAnswer(difference, requestPts: authorizedState.pts, requestStartTime: requestStartTime)
```
5. `AccountStateManager.swift`, `handleResult`'s reset branch, before `consecutiveResetCount += 1`:
```swift
                        strongSelf.differenceChainLog?.noteTooLong(replyPts: differenceTooLongData.pts)
                        strongSelf.consecutiveResetCount += 1
```
6. `AccountStateManager.swift`, `handleResult`'s chain end:
```swift
                            if let difference = difference {
                                switch difference {
                                case .differenceSlice:
                                    strongSelf.addOperation(.pollDifference(strongSelf.getNextId(), events), position: .first)
                                default:
                                    strongSelf.differenceChainLog?.logEnd(endPts: finalState?.state.state.state.pts)
                                    strongSelf.differenceChainLog = nil
                                    strongSelf.finishPollCycle(events: events)
                                }
                            } else if skipBecauseOfError {
                                strongSelf.differenceChainLog?.logEnd(endPts: nil)
                                strongSelf.differenceChainLog = nil
                                strongSelf.finishPollCycle(events: events)
                            } else {
```

## Tests

None added. The whole TelegramCoreTests suite must stay green with the same count as before this task (the log calls
change no behaviour); there is no RED step.

```sh
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . LOG --check
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . LOG --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green, same count
```

To eyeball the lines, run one reset test with `STATE_SYNC_LOG=1` and look for "getDifference answer:" and
"getDifference chain:".

## Expected count

+0 tests. Executed stays 426 (LOG is last in plan order).

## Risks

- Logging only: check that no branch of `handleResult` changed order or condition.
- Log volume: one line per getDifference answer (already about that frequent as "apply state").
- No message contents or ids are logged, only pts, counts and times.

## Commit message

```
TelegramCore: log getDifference answers, chains and differenceTooLong gaps

Each answer of the main app's getDifference is logged with its request
pts, new pts, counts, slice/final and wall time; each differenceTooLong
with the reply's pts and the gap; each chain, once it ends, with the pts
it covered and its total time. This is what tuning pts_total_limit
needs. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
