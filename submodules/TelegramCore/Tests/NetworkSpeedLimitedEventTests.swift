import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import Postbox
@testable import TelegramApi
@testable import TelegramCore

/// Telegram Premium's speed limit toasts. The server answers a throttled media part `420 FLOOD_PREMIUM_WAIT_<seconds>`;
/// the request's error policy reports it (`networkRequestErrorPolicy`), the network turns it into an upload or download
/// event (`NetworkSpeedLimitedEventState`), and a screen that shows the toast claims it, which starts that direction's
/// period: one toast per direction per period, counted from a toast someone saw.
final class NetworkSpeedLimitedEventTests: XCTestCase {
    private static let interval: Double = 3600.0
    private static let download = NetworkSpeedLimitedEvent.download(.message(MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 1)))

    private func makeState() -> NetworkSpeedLimitedEventState {
        let state = NetworkSpeedLimitedEventState()
        state.notifyInterval = NetworkSpeedLimitedEventTests.interval
        return state
    }

    private func context(_ seconds: Int, _ text: String?) -> NetworkEngineErrorContext {
        return NetworkEngineErrorContext(floodWaitSeconds: seconds, floodWaitErrorText: text, internalServerErrorCount: 0)
    }

    /// The texts a request's error policy reports for `context`, and whether it continues.
    private func reported(_ context: NetworkEngineErrorContext) -> (texts: [String], continues: Bool) {
        var texts: [String] = []
        let policy = networkRequestErrorPolicy(automaticFloodWait: true, onFloodWaitError: { text in
            texts.append(text)
        }, failOnServerErrors: false)
        let continues = policy(context)
        return (texts, continues)
    }

    // MARK: - One period per direction

    func testADownloadToastLeavesUploadsFree() {
        let state = self.makeState()
        XCTAssertTrue(state.claim(Self.download, at: 1000.0))

        XCTAssertTrue(state.canNotify(.upload, at: 1001.0), "a download toast held back the upload one")
        XCTAssertTrue(state.claim(.upload, at: 1001.0))
        XCTAssertFalse(state.canNotify(Self.download, at: 1001.0))
    }

    func testAnUploadToastLeavesDownloadsFree() {
        let state = self.makeState()
        XCTAssertTrue(state.claim(.upload, at: 1000.0))

        XCTAssertTrue(state.canNotify(Self.download, at: 1001.0), "an upload toast held back the download one")
        XCTAssertFalse(state.canNotify(.upload, at: 1001.0))
    }

    func testAClaimHoldsItsDirectionForThePeriod() {
        let state = self.makeState()
        XCTAssertTrue(state.claim(.upload, at: 1000.0))

        XCTAssertFalse(state.canNotify(.upload, at: 1000.0 + Self.interval - 1.0))
        XCTAssertFalse(state.claim(.upload, at: 1000.0 + Self.interval - 1.0))
        XCTAssertTrue(state.canNotify(.upload, at: 1000.0 + Self.interval + 1.0))
        XCTAssertTrue(state.claim(.upload, at: 1000.0 + Self.interval + 1.0))
    }

    /// The period starts from a toast someone saw: an event no screen claimed (no chat on screen, the app in the
    /// background) spends nothing, so the next one may still show.
    func testAnEventNobodyClaimedSpendsNothing() {
        let state = self.makeState()
        XCTAssertTrue(state.canNotify(.upload, at: 1000.0))
        XCTAssertTrue(state.canNotify(.upload, at: 1001.0))
        XCTAssertTrue(state.claim(.upload, at: 1002.0))
    }

    /// Two chats that receive one event show one toast: the second claim fails.
    func testOneEventIsClaimedOnce() {
        let state = self.makeState()
        XCTAssertTrue(state.claim(.upload, at: 1000.0))
        XCTAssertFalse(state.claim(.upload, at: 1000.0))
    }

    // MARK: - The error policy

    /// The server may answer FLOOD_PREMIUM_WAIT_0: the part is throttled all the same, so the speed limit is reported.
    func testAZeroSecondPremiumWaitReportsTheSpeedLimit() {
        let result = self.reported(self.context(0, "FLOOD_PREMIUM_WAIT_0"))
        XCTAssertEqual(result.texts, ["FLOOD_PREMIUM_WAIT_0"])
        XCTAssertTrue(result.continues)
    }

    func testAPremiumWaitWithSecondsReportsTheSpeedLimit() {
        let result = self.reported(self.context(3, "FLOOD_PREMIUM_WAIT_3"))
        XCTAssertEqual(result.texts, ["FLOOD_PREMIUM_WAIT_3"])
        XCTAssertTrue(result.continues)
    }

    /// Unchanged: a plain flood wait of no seconds reports nothing.
    func testAZeroSecondFloodWaitReportsNothing() {
        let result = self.reported(self.context(0, "FLOOD_WAIT_0"))
        XCTAssertEqual(result.texts, [])
        XCTAssertTrue(result.continues)
    }

    func testNoFloodWaitReportsNothing() {
        XCTAssertEqual(self.reported(self.context(0, nil)).texts, [])
    }

    // MARK: - The simulated speed limit (Debug Settings)

    #if DEBUG
    private final class AnsweringService: NetworkEngineRequestService {
        func add(_ request: NetworkEngineRequest) -> Disposable {
            request.completed(.success(NetworkEngineResponse(result: true, info: NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0))))
            return EmptyDisposable
        }
    }

    private static let mediaPartPayloads: [Data] = [
        Api.functions.upload.saveFilePart(fileId: 1, filePart: 0, bytes: Buffer(data: Data(count: 16))).1.makeData(),
        Api.functions.upload.saveBigFilePart(fileId: 1, filePart: 0, fileTotalParts: 2, bytes: Buffer(data: Data(count: 16))).1.makeData(),
        Api.functions.upload.getFile(flags: 0, location: .inputDocumentFileLocation(.init(id: 1, accessHash: 2, fileReference: Buffer(data: Data([1])), thumbSize: "")), offset: 0, limit: 131072).1.makeData(),
        Api.functions.upload.getCdnFile(fileToken: Buffer(data: Data([1])), offset: 0, limit: 131072).1.makeData()
    ]

    private static func constructorId(_ payload: Data) -> UInt32 {
        return UInt32(littleEndian: payload.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
    }

    /// Sends `payload` through a gate with the simulation on; returns the texts its error policy reported and whether
    /// it was answered.
    private func sendSimulated(_ payload: Data) -> (texts: [String], answered: Bool) {
        NetworkSpeedLimitDebug.simulatesPremiumWait = true
        defer {
            NetworkSpeedLimitDebug.simulatesPremiumWait = false
        }
        let texts = Atomic<[String]>(value: [])
        let answered = Atomic<Bool>(value: false)
        let request = NetworkEngineRequest(
            payload: payload,
            metadata: WrappedRequestMetadata(metadata: "media part", tag: nil),
            shortMetadata: WrappedRequestShortMetadata(shortMetadata: "media part"),
            parse: { _ in true },
            options: NetworkEngineRequestOptions(),
            shouldContinueAfterError: networkRequestErrorPolicy(automaticFloodWait: true, onFloodWaitError: { text in
                let _ = texts.modify { $0 + [text] }
            }, failOnServerErrors: false),
            dependsOn: nil,
            acknowledged: nil,
            progress: nil,
            completed: { result in
                if case .success = result {
                    let _ = answered.swap(true)
                }
            }
        )
        let disposable = NetworkRequestGate().add(request, to: AnsweringService())
        disposable.dispose()
        return (texts.with { $0 }, answered.with { $0 })
    }

    func testMediaPartFunctionIdsMatchTheSchema() {
        XCTAssertEqual(Set(Self.mediaPartPayloads.map(Self.constructorId)), NetworkSpeedLimitDebug.mediaPartFunctions)
        XCTAssertFalse(NetworkSpeedLimitDebug.isMediaPart(payload: Api.functions.help.test().1.makeData()))
        XCTAssertFalse(NetworkSpeedLimitDebug.isMediaPart(payload: Data([0x21, 0xa6])), "a payload shorter than a constructor id")
    }

    /// Each media part reports FLOOD_PREMIUM_WAIT_0 once and is still sent and answered.
    func testTheSimulatedSpeedLimitAnswersEveryMediaPartOnce() {
        for payload in Self.mediaPartPayloads {
            let result = self.sendSimulated(payload)
            XCTAssertEqual(result.texts, ["FLOOD_PREMIUM_WAIT_0"], String(Self.constructorId(payload), radix: 16))
            XCTAssertTrue(result.answered, String(Self.constructorId(payload), radix: 16))
        }
    }

    func testTheSimulatedSpeedLimitLeavesOtherCallsAlone() {
        let result = self.sendSimulated(Api.functions.help.test().1.makeData())
        XCTAssertEqual(result.texts, [])
        XCTAssertTrue(result.answered)
    }
    #endif
}
