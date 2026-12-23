import XCTest
import SwiftSignalKit
@testable import ChatEmptyNode

final class ChatEmptyNodeGreetingStickerTests: XCTestCase {
    private func values(_ signal: Signal<Int?, NoError>) -> [Int?] {
        var result: [Int?] = []
        let _ = signal.start(next: { value in
            result.append(value)
        })
        return result
    }

    // The preloaded sticker is shown when there is one, without picking another.
    func testPreloadedStickerIsUsed() {
        var randomSubscribed = false
        let random = Signal<Int?, NoError> { subscriber in
            randomSubscribed = true
            subscriber.putNext(2)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        XCTAssertEqual(self.values(chatEmptyNodeGreetingSticker(preloaded: .single(1), random: random)), [1])
        XCTAssertFalse(randomSubscribed)
    }

    // #308: a chat opened before a sticker is preloaded (right after launch, e.g. from a t.me link) gets nil from the
    // prefetch manager, and must fall back to a random greeting sticker instead of showing none.
    func testNilPreloadedStickerFallsBackToRandom() {
        XCTAssertEqual(self.values(chatEmptyNodeGreetingSticker(preloaded: .single(nil), random: .single(2))), [2])
    }

    func testNoPreloadedSignalUsesRandom() {
        XCTAssertEqual(self.values(chatEmptyNodeGreetingSticker(preloaded: nil, random: .single(2))), [2])
    }

    // The greeting stickers are not stored yet: the sticker appears once they arrive.
    func testFallbackWaitsForGreetingStickersToLoad() {
        let pipe = ValuePipe<Int?>()
        var result: [Int?] = []
        let disposable = chatEmptyNodeGreetingSticker(preloaded: .single(nil), random: pipe.signal()).start(next: { value in
            result.append(value)
        })
        XCTAssertEqual(result, [])
        pipe.putNext(3)
        XCTAssertEqual(result, [3])
        disposable.dispose()
    }
}
