import Foundation
import XCTest
@testable import ShareItems

/// `shareItemGroupingKeys`: which shared items the share extension sends as albums (`standaloneSendEnqueueMessages`
/// sends a run of one key as one `messages.sendMultiMedia`).
final class ShareItemGroupingKeysTests: XCTestCase {
    private func keys(_ kinds: [ShareItemGroupingKind]) -> [Int64?] {
        var nextKey: Int64 = 0
        return shareItemGroupingKeys(kinds: kinds, makeKey: {
            nextKey += 1
            return nextKey
        })
    }

    func testPhotosAndVideosShareOneAlbum() {
        XCTAssertEqual(self.keys([.visualMedia, .visualMedia, .visualMedia]), [1, 1, 1])
    }

    func testMoreThanTenAreSplitIntoAlbumsOfTenInOrder() {
        let result = self.keys(Array(repeating: .visualMedia, count: 12))
        XCTAssertEqual(result, Array(repeating: 1, count: 10) + [2, 2])

        let twentyFive = self.keys(Array(repeating: .visualMedia, count: 25))
        XCTAssertEqual(twentyFive, Array(repeating: 1, count: 10) + Array(repeating: 2, count: 10) + Array(repeating: 3, count: 5))
    }

    func testASingleItemIsNotGrouped() {
        XCTAssertEqual(self.keys([.visualMedia]), [nil])
        XCTAssertEqual(self.keys([]), [])
    }

    func testFilesAndMusicAreGroupedOnlyAmongThemselves() {
        XCTAssertEqual(self.keys([.file, .file]), [1, 1])
        XCTAssertEqual(self.keys([.music, .music, .music]), [1, 1, 1])
        XCTAssertEqual(self.keys([.visualMedia, .visualMedia, .file]), [nil, nil, nil])
        XCTAssertEqual(self.keys([.music, .file]), [nil, nil])
    }

    func testAGifStickerOrVoiceMessageLeavesEverythingUngrouped() {
        XCTAssertEqual(self.keys([.visualMedia, .standalone, .visualMedia]), [nil, nil, nil])
        XCTAssertEqual(self.keys([.standalone, .standalone]), [nil, nil])
    }

    func testTextItemsHaveNoKey() {
        XCTAssertEqual(self.keys([.visualMedia, .text, .visualMedia]), [1, nil, 1])
        XCTAssertEqual(self.keys([.text, .text]), [nil, nil])
    }
}
