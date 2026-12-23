import Foundation
import XCTest
import SwiftSignalKit
import TgVoipWebrtc
import BroadcastPlayback
import TelegramVoip

// The broadcast player's fetches through the call's part source (`NetworkBroadcastPartSource`), as the controller reads
// them: the engine's status mapping, response times in seconds, unified parts as video channel 1.
final class GroupCallBroadcastFetcherTests: XCTestCase {
    final class FakeSource: BroadcastPartSource {
        struct Request {
            let timestampMilliseconds: Int64
            let subject: BroadcastPartSubject
            let completion: (BroadcastPartResponse) -> Void
            let rejoinNeeded: () -> Void
        }

        private(set) var timeCompletions: [(Int64) -> Void] = []
        private(set) var requests: [Request] = []
        private(set) var cancelled = 0

        func requestTime(completion: @escaping (Int64) -> Void) -> Disposable {
            self.timeCompletions.append(completion)
            return EmptyDisposable
        }

        func requestPart(timestampMilliseconds: Int64, durationMilliseconds: Int64, subject: BroadcastPartSubject, completion: @escaping (BroadcastPartResponse) -> Void, rejoinNeeded: @escaping () -> Void) -> Disposable {
            self.requests.append(Request(timestampMilliseconds: timestampMilliseconds, subject: subject, completion: completion, rejoinNeeded: rejoinNeeded))
            return ActionDisposable { [weak self] in
                self?.cancelled += 1
            }
        }
    }

    private func load(_ fetcher: GroupCallBroadcastFetcher, _ request: BroadcastPartRequest) -> () -> (BroadcastPartOutcome, Data?)? {
        var result: (BroadcastPartOutcome, Data?)?
        let _ = fetcher.load(request, completion: { outcome, data in
            result = (outcome, data)
        })
        return {
            return result
        }
    }

    func testOutcomesMapAsTheEngineRead() {
        let source = FakeSource()
        let fetcher = GroupCallBroadcastFetcher(source: source)
        let video = BroadcastPartRequest(timestampMs: 5000, kind: .video(channelId: 2, quality: .medium))

        let success = self.load(fetcher, video)
        XCTAssertEqual(source.requests.last?.timestampMilliseconds, 5000)
        source.requests[0].completion(BroadcastPartResponse(timestampMilliseconds: 5000, responseTimestamp: 7.25, status: .success, data: Data(count: 300)))
        XCTAssertEqual(success()?.0, .data(bytes: 300, responseTimestamp: 7.25, info: BroadcastPartInfo()))
        XCTAssertEqual(success()?.1?.count, 300)

        let notReady = self.load(fetcher, video)
        source.requests[1].completion(BroadcastPartResponse(timestampMilliseconds: 5000, responseTimestamp: 7.5, status: .notReady, data: Data()))
        XCTAssertEqual(notReady()?.0, .notReady)
        XCTAssertNil(notReady()?.1)

        let resync = self.load(fetcher, video)
        source.requests[2].completion(BroadcastPartResponse(timestampMilliseconds: 5000, responseTimestamp: 9.5, status: .resyncNeeded, data: Data()))
        XCTAssertEqual(resync()?.0, .resyncNeeded(responseTimestamp: 9.5))

        let rejoin = self.load(fetcher, BroadcastPartRequest(timestampMs: 6000, kind: .audio))
        source.requests[3].rejoinNeeded()
        XCTAssertEqual(rejoin()?.0, .rejoinNeeded)
        if case .audio = source.requests[3].subject {
        } else {
            XCTFail("an audio part is asked as audio")
        }
    }

    func testUnifiedLoadsChannelOne() {
        let source = FakeSource()
        let fetcher = GroupCallBroadcastFetcher(source: source)
        let _ = fetcher.load(BroadcastPartRequest(timestampMs: 5000, kind: .unified(quality: .medium)), completion: { _, _ in })
        guard case let .video(channelId, quality) = source.requests.last?.subject else {
            XCTFail("a unified part is a video part")
            return
        }
        XCTAssertEqual(channelId, 1)
        XCTAssertEqual(quality, .medium)
    }

    func testTheEdgeIsTheSourcesTimeAndZeroFails() {
        let source = FakeSource()
        let fetcher = GroupCallBroadcastFetcher(source: source)
        var outcomes: [BroadcastEdgeOutcome] = []
        let _ = fetcher.edge(completion: { outcomes.append($0) })
        let _ = fetcher.edge(completion: { outcomes.append($0) })
        source.timeCompletions[0](1_700_000_000_500)
        source.timeCompletions[1](0)
        XCTAssertEqual(outcomes, [.edge(reportedMs: 1_700_000_000_500), .failed])
    }

    func testThePartSliceIsWhatTheHeaderPointsAt() {
        let payload = Data((0 ..< 200).map { UInt8($0 % 251) })
        let part = BroadcastPartTestData.header(endpointId: "ep-12345") + payload
        XCTAssertEqual(broadcastPartSlice(part), payload)
        XCTAssertNil(broadcastPartSlice(Data(count: 16)))
    }
}
