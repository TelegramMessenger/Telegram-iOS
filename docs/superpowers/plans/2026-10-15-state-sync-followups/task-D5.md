# Task D5: Format the getDifference log durations only when logging is on

## Goal

The State log lines the differenceTooLong plan added should cost nothing while logging is off. `Logger.log` already
builds its string lazily; the only eager formatting left is the duration string in `DifferenceChainLog.swift`. Move it
inside the logged strings. Logging only; no behaviour change.

## Today (HEAD 2ffe3d39aa)

- `Utils/Log.swift:284-290`: `public func log(_ tag: String, _ what: @autoclosure () -> String)` returns before
  calling `what()` when neither `logToFile` nor `logToConsole` is set. So every interpolation inside a
  `Logger.shared.log(...)` literal is already deferred. Logger exposes no `isEnabled`; none is needed (and adding one
  would be new public API).
- `State/DifferenceChainLog.swift:37` `logEnd(endPts:)` starts with
  `let totalTime = differenceLogSeconds(CFAbsoluteTimeGetCurrent() - self.startTime)`, and `:54`
  `logDifferenceAnswer` with `let wallTime = differenceLogSeconds(CFAbsoluteTimeGetCurrent() - requestStartTime)`.
  `differenceLogSeconds` (`:47-49`) is `String(format: "%.3f s", seconds)`: it runs on every call, logging on or off.
  `logDifferenceAnswer` is called for every getDifference answer of the main app's poll.
- Every other line the differenceTooLong plan added (ResetState, Holes, StoredMessageConfirmation, the reset-delay
  line in AccountStateManager) interpolates only values that exist anyway inside the literal, so it is already lazy and
  needs nothing. The remaining eager work in DifferenceChainLog (`covered`, `gap`, the `newPts` switch) is integer
  arithmetic, not formatting, and stays for readability.

## Design

- Replace `differenceLogSeconds(_ seconds:)` with `differenceLogElapsed(since startTime:)`, which reads the clock and
  formats, and call it inside each interpolation: `\(differenceLogElapsed(since: self.startTime))` in both `logEnd`
  lines, `\(differenceLogElapsed(since: requestStartTime))` in the four `logDifferenceAnswer` lines.
- The clock is now read when `Logger.log` evaluates the string, which it does synchronously at the start of `log`,
  a few instructions later than before: the logged duration is the same to the microsecond.
- Rejected: guarding with `if Logger.shared.logToFile || Logger.shared.logToConsole`. It duplicates Logger's own
  check, and the autoclosure already gives the same laziness.
- `DifferenceChainLog`'s own bookkeeping in AccountStateManager (`CFAbsoluteTimeGetCurrent()` for the chain start and
  each request start, `noteRequest`, `noteTooLong`) is plain stores, not formatting; it stays as it is.

## Edits

`tasks-D.json` entry `D5`, 6 replacements, all in `DifferenceChainLog.swift`:

1. `logEnd(endPts:)` and the formatting helper become:
```swift
    func logEnd(endPts: Int32?) {
        if let endPts = endPts {
            let covered = Int64(endPts) - Int64(self.startPts)
            Logger.shared.log("State", "getDifference chain: pts \(self.startPts) -> \(endPts) (\(covered) pts), \(self.requestCount) request(s), \(self.tooLongCount) differenceTooLong (gaps \(self.tooLongGapPts) pts), \(differenceLogElapsed(since: self.startTime))")
        } else {
            Logger.shared.log("State", "getDifference chain from pts \(self.startPts) ended without a difference: \(self.requestCount) request(s), \(self.tooLongCount) differenceTooLong (gaps \(self.tooLongGapPts) pts), \(differenceLogElapsed(since: self.startTime))")
        }
    }
}

/// The time since `startTime`, formatted for a State log line. Call it inside the logged string: `Logger.log`
/// takes the string as an autoclosure and builds it only while logging is on.
private func differenceLogElapsed(since startTime: Double) -> String {
    return String(format: "%.3f s", CFAbsoluteTimeGetCurrent() - startTime)
}
```
2. `logDifferenceAnswer`: delete the line `let wallTime = differenceLogSeconds(...)`.
3. - 6. In the four `Logger.shared.log` lines of `logDifferenceAnswer` (final, slice, empty, differenceTooLong),
   `\(wallTime)` becomes `\(differenceLogElapsed(since: requestStartTime))`. The text of every line is otherwise
   unchanged.

## Tests

None added (log formatting only; no test reads the log). The suite is the check:

```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D5 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D5 --tests   # 0 test edits
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D5 --prod
git grep -n "differenceLogSeconds\|wallTime\|totalTime" -- submodules/TelegramCore/Sources/State    # expect no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green, same count
```

To eyeball the lines, run one reset test with `STATE_SYNC_LOG=1` and look for "getDifference answer:" and
"getDifference chain:"; the durations print as before (`0.012 s`).

There is no RED step. D5 is the last task of area D; run `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build`
once after it if the area gate asks for a full app build (`-warnings-as-errors` applies to TelegramCore in both).

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 441 tests and `//submodules/Postbox:PostboxTests` 193 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests. TelegramCoreTests stays 441.

## Risks

- None for behaviour. The autoclosure is non-escaping, so `self` in `logEnd` (a struct method) needs no capture
  annotation, and nothing here is a local closure (no Swift 6.4 `[weak]` miscompile shape).

## Commit message

```
TelegramCore: format getDifference log durations only when logging is on

Logger.log takes its string as an autoclosure, so the differenceTooLong
log lines were already lazy except for their durations, which
DifferenceChainLog formatted with String(format:) before every call.
The duration is now formatted inside the logged string. No behaviour
change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
