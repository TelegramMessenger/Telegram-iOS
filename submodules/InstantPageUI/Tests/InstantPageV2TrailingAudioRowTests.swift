import XCTest
import TelegramCore
@testable import InstantPageUI

private let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil))

private func pageMedia(_ id: Int64) -> InstantPageMedia {
    let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [], alternativeRepresentations: [])
    return InstantPageMedia(index: Int(id), media: .file(file), url: nil, caption: nil, credit: nil)
}

private func audioRow(y: CGFloat) -> InstantPageV2LaidOutItem {
    return .mediaAudio(InstantPageV2MediaAudioItem(frame: CGRect(x: 0.0, y: y, width: 300.0, height: 44.0), media: pageMedia(1), webPage: webpage))
}

private func documentRow(y: CGFloat) -> InstantPageV2LaidOutItem {
    return .document(InstantPageV2DocumentItem(frame: CGRect(x: 0.0, y: y, width: 300.0, height: 52.0), media: pageMedia(2), webPage: webpage))
}

private func layout(_ items: [InstantPageV2LaidOutItem], closingSpacing: CGFloat = 0.0) -> InstantPageV2Layout {
    let height = (items.map { $0.frame.maxY }.max() ?? 0.0) + closingSpacing
    return InstantPageV2Layout(contentSize: CGSize(width: 300.0, height: height), items: items, detailsIndices: [])
}

/// Which pages end with an audio row, after which the chat bubble gives the reactions the extra
/// gap a music message gives them (issue #142). An audio row is flush below (the page adds no
/// closing spacing) and draws its 40pt cover 2pt short of its 44pt frame, so reactions stacked
/// under the page with the text gap nearly touched the cover.
final class InstantPageV2TrailingAudioRowTests: XCTestCase {
    func testPageEndingWithAudioRow() {
        XCTAssertTrue(instantPageV2EndsWithAudioRow(layout([audioRow(y: 0.0)])))
        XCTAssertTrue(instantPageV2EndsWithAudioRow(layout([documentRow(y: 0.0), audioRow(y: 60.0)])))
    }

    /// Only the bottom-most item counts, wherever it sits in the item list.
    func testAudioRowAboveOtherContentDoesNotCount() {
        XCTAssertFalse(instantPageV2EndsWithAudioRow(layout([audioRow(y: 0.0), documentRow(y: 50.0)])))
        XCTAssertFalse(instantPageV2EndsWithAudioRow(layout([documentRow(y: 50.0), audioRow(y: 0.0)])))
    }

    /// An audio row that ends a list item has the list's closing padding below it already.
    func testAudioRowWithPaddingBelowDoesNotCount() {
        XCTAssertFalse(instantPageV2EndsWithAudioRow(layout([audioRow(y: 0.0)], closingSpacing: 4.0)))
        // The smallest such padding: extra-small text, less the bubble's 2pt edge trim.
        XCTAssertFalse(instantPageV2EndsWithAudioRow(layout([audioRow(y: 0.0)], closingSpacing: 1.0)))
    }

    /// A file row keeps 6pt below its icon inside its own 52pt frame: it already has the room.
    func testPageEndingWithDocumentRowDoesNotCount() {
        XCTAssertFalse(instantPageV2EndsWithAudioRow(layout([documentRow(y: 0.0)])))
    }

    func testEmptyPageDoesNotCount() {
        XCTAssertFalse(instantPageV2EndsWithAudioRow(layout([])))
    }
}
