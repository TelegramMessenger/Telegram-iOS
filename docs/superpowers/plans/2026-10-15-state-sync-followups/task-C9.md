# Task C9: scripted worker sessions; the preload (.download) fill confirms through its session

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C9`.

## Goal

Test the `.download` (preload) confirmation path, untested because the harness's worker sessions never answer
(followups, differenceTooLong test gaps). The scripted server gains opt-in answers for worker-session requests.

## Today

- `Tests/StateSync/ScriptedServer.swift:68-103` `WorkerSession.add` records the request (`noteWorkerRequest`,
  `:485-490`, name and datacenter only) and never answers. `workerRequests` (`:204-210`) is read by no test.
- `Sources/Network/Network.swift:1292-1312` `download(datacenterId:isMedia:isCdn:tag:)` makes a `Download`
  (`Sources/Network/Download.swift:40-90`) over `engine.makeSession(role: .worker)`, the scripted `WorkerSession`;
  `Download.request` (`:272-307`) completes from the engine's `completed` callback exactly as `Network.request` does.
- `Sources/State/Holes.swift:123-135` `FetchMessageHistoryHoleSource.download`; `:1315` the fill confirms through its
  own `source`; `Sources/State/ChatHistoryPreloadManager.swift:115` fills private chats through a download with
  count 60.

## Design

- `ScriptedServer.onWorker(name, answer)`: one-shot answers per name for worker sessions, delivered on `engineQueue` by
  the same `deliver` as main-session answers. Without one a worker request is still recorded and never answered, so
  every existing test behaves as before. `.hold` is treated as no answer (a worker request is never put in `held`, so
  `release`, `heldNames` and `dropHeld` keep meaning the main session). `workerRequestPayloads` records payloads in
  `workerRequests` order; `workerRequests`' tuple type is unchanged.
- The test fills a private chat through `network.download(datacenterId: network.datacenterId, isMedia: false, tag: nil)`,
  as the preload manager does, and asserts that nothing reached the main session, that the worker got
  `[getHistory, getMessages]` with the confirmation's payload `[11]`, and the storage and hole outcome
  `HistoryFillReconciliationTests` pins for a view's fill.
- Uses the shared helpers of `HistoryFillReconciliationTests.swift` (`storeHistoryFillMessages`,
  `addHistoryFillHole`, `downwardFillDirection`, `HistoryFillApi.getMessagesPayload`).
- Rejected: answering worker requests from the main script (`on`). Existing tests rely on worker requests never being
  answered, and a main-session test must not be able to satisfy a worker request by accident.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C9 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C9 --tests
```
There is no `--prod` step: area C changes test code only.

1. `submodules/TelegramCore/Tests/StateSync/ScriptedServer.swift`, replace

```swift
        /// Recorded and never answered: state sync has no business on a download or upload session.
        func add(_ request: NetworkEngineRequest) -> Disposable {
            self.server?.noteWorkerRequest(request, datacenterId: self.datacenterId)
            return ActionDisposable {
            }
        }
```

   with

```swift
        /// Recorded; answered only when `ScriptedServer.onWorker` scripted an answer for its name. State
        /// sync uses a download session only for a preload history fill (`.download` source).
        func add(_ request: NetworkEngineRequest) -> Disposable {
            guard let server = self.server else {
                return ActionDisposable {
                }
            }
            return server.addWorkerRequest(request, datacenterId: self.datacenterId)
        }
```

2. `submodules/TelegramCore/Tests/StateSync/ScriptedServer.swift`, replace

```swift
    private var workerLog: [(datacenterId: Int, name: String)] = []
```

   with

```swift
    private var workerLog: [(datacenterId: Int, name: String)] = []
    private var workerPayloadLog: [Data] = []
    private var workerOneShotAnswers: [String: [ScriptedAnswer]] = [:]
```

3. `submodules/TelegramCore/Tests/StateSync/ScriptedServer.swift`, replace

```swift
    // MARK: - Observation
```

   with

```swift
    /// Answers the next request named `name` sent on a worker (download or upload) session, which is
    /// otherwise recorded and never answered. One-shot per name, used in order, like `on`; the answer is
    /// delivered on `engineQueue` like a main-session answer. `.hold` is not supported: such a request is
    /// never answered, as an unscripted one.
    func onWorker(_ name: String, _ answer: ScriptedAnswer) {
        self.condition.lock()
        self.workerOneShotAnswers[name, default: []].append(answer)
        self.condition.unlock()
    }

    // MARK: - Observation
```

4. `submodules/TelegramCore/Tests/StateSync/ScriptedServer.swift`, replace

```swift
        return self.workerLog
    }
```

   with

```swift
        return self.workerLog
    }

    /// The payloads of `workerRequests`, in the same order.
    var workerRequestPayloads: [Data] {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.workerPayloadLog
    }
```

5. `submodules/TelegramCore/Tests/StateSync/ScriptedServer.swift`, replace

```swift
    fileprivate func noteWorkerRequest(_ request: NetworkEngineRequest, datacenterId: Int) {
        let name = request.shortMetadata.functionName ?? request.shortMetadata.description
        self.condition.lock()
        self.workerLog.append((datacenterId: datacenterId, name: name))
        self.condition.unlock()
    }
```

   with

```swift
    /// A worker session's request: recorded, then answered on `engineQueue` from `onWorker`, or never
    /// answered when nothing (or `.hold`) is scripted for its name.
    fileprivate func addWorkerRequest(_ request: NetworkEngineRequest, datacenterId: Int) -> Disposable {
        let name = request.shortMetadata.functionName ?? request.shortMetadata.description
        self.condition.lock()
        self.workerLog.append((datacenterId: datacenterId, name: name))
        self.workerPayloadLog.append(request.payload)
        var answer: ScriptedAnswer?
        if var queued = self.workerOneShotAnswers[name], !queued.isEmpty {
            answer = queued.removeFirst()
            self.workerOneShotAnswers[name] = queued
        }
        self.condition.broadcast()
        self.condition.unlock()
        guard let scripted = answer else {
            return ActionDisposable {
            }
        }
        if case .hold = scripted {
            return ActionDisposable {
            }
        }
        let entry = Entry(request: request, index: -1, name: name)
        self.engineQueue.justDispatch {
            self.deliver(scripted, to: entry)
        }
        return ActionDisposable {
        }
    }
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/PreloadFillConfirmationTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getMessages = "messages.getMessages"

/// A preload fill (`ChatHistoryPreloadManager`, source `.download`) confirms the stored messages its answer left
/// out through its own download session, as `fetchMessageHistoryHole` passes its source to
/// `confirmStoredMessages`. The fill and its confirmation go to the scripted server's worker session
/// (`ScriptedServer.onWorker`); nothing goes through the main session. Helpers are in
/// HistoryFillReconciliationTests.swift.
final class PreloadFillConfirmationTests: StateSyncTestCase {
    /// The download session `ChatHistoryPreloadManager` fills through: the account's own datacenter, not media.
    private func makeDownload(file: StaticString = #filePath, line: UInt = #line) -> Download? {
        return self.fixture.wait(self.network.download(datacenterId: self.network.datacenterId, isMedia: false, tag: nil), file: file, line: line)
    }

    /// 11 was deleted during the gap. A preload fill (count 60, as the preload manager asks) gets [10] for the
    /// range 10...top; the stored 11 it left out is confirmed with messages.getMessages on the download session,
    /// deleted, and the hole closes as for a view's fill.
    func testAPreloadFillConfirmsThroughItsDownloadSession() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11])
        self.addHistoryFillHole(peerId)
        self.server.onWorker(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))
        self.server.onWorker(getMessages, .result(StateSyncApi.messages([])))
        guard let download = self.makeDownload() else {
            XCTFail("no download session")
            return
        }

        let result = self.fixture.wait(fetchMessageHistoryHole(
            accountPeerId: StateSyncFixture.accountPeerId,
            source: .download(download),
            postbox: self.fixture.postbox,
            peerInput: .direct(peerId: peerId, threadId: nil),
            namespace: Namespaces.Message.Cloud,
            direction: self.downwardFillDirection(peerId),
            space: .everywhere,
            count: 60
        )) ?? nil

        XCTAssertEqual(self.server.requestNames, [], "a request of the preload fill went through the main session")
        XCTAssertEqual(self.server.workerRequests.map { $0.name }, [getHistory, getMessages])
        XCTAssertEqual(self.server.workerRequests.map { $0.datacenterId }, [self.network.datacenterId, self.network.datacenterId])
        XCTAssertEqual(self.server.workerRequestPayloads.last, HistoryFillApi.getMessagesPayload(ids: [11]), "exactly the stored message the answer left out is asked for")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 11)), "11 is gone from the server: deleted as a received deletion deletes")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 10 ... Int(Int32.max - 1)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }
}
```

Run:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
```
(`STATE_SYNC_LOG=1` in the test environment shows TelegramCore's State log.)

Expected: GREEN at HEAD (production already confirms through the fill's source; this is the missing test). If the fill
never completes, a worker request had no `onWorker` answer: compare `server.workerRequests` with the script.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 493 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+1 test (`PreloadFillConfirmationTests`).

## Risks

- `Download` subscribes its connection signals on `Queue.mainQueue()` (`Network.makeWorker`); the test creates it on
  the main thread, where that runs inline. Nothing in the fill waits for those signals.
- A worker answer cannot be cancelled once scripted (the returned disposable does nothing); a fill disposed after the
  answer was dispatched ignores it, as with a real engine.

## Commit message

```
TelegramCore tests: answer worker-session requests; test the preload confirmation

ScriptedServer.onWorker scripts answers for download/upload sessions, which
otherwise stay unanswered as before. A preload fill (.download source) confirms
the stored messages its answer left out through its own download session:
getHistory and getMessages go to the worker, nothing to the main session.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
