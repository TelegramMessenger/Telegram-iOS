import XCTest
import UIKit
import CoreText
@testable import Display

/// `TextNodeLayout.hasEmojiContent`: whether a text node drawing only `.emoji` (`TextNode.renderContentTypes`) draws
/// anything. A host that splits a text into a tinted node without emoji and an untinted one with only them (Profile v2's
/// look switch, `ItemListPeerItem.tintsText`) creates the second one only then.
final class TextNodeEmojiContentTests: XCTestCase {
    private final class RunDelegateData {
        let width: CGFloat

        init(width: CGFloat) {
            self.width = width
        }
    }

    private let font = UIFont.systemFont(ofSize: 15.0)

    private func string(_ text: String, attachment renderingMode: UIImage.RenderingMode? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [.font: self.font, .foregroundColor: UIColor.white])
        guard let renderingMode else {
            return result
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16.0, height: 16.0)).image { _ in }.withRenderingMode(renderingMode)
        let nsText = text as NSString
        for index in 0 ..< nsText.length where nsText.character(at: index) == 0xfffc {
            var callbacks = CTRunDelegateCallbacks(
                version: kCTRunDelegateCurrentVersion,
                dealloc: { dataRef in
                    Unmanaged<RunDelegateData>.fromOpaque(dataRef).release()
                },
                getAscent: { _ in
                    return 12.0
                },
                getDescent: { _ in
                    return 4.0
                },
                getWidth: { dataRef in
                    return Unmanaged<RunDelegateData>.fromOpaque(dataRef).takeUnretainedValue().width
                }
            )
            let runDelegate = CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(RunDelegateData(width: 16.0)).toOpaque())!
            let range = NSRange(location: index, length: 1)
            result.addAttribute(NSAttributedString.Key(kCTRunDelegateAttributeName as String), value: runDelegate, range: range)
            result.addAttribute(.attachment, value: image, range: range)
        }
        return result
    }

    private func layout(_ string: NSAttributedString, width: CGFloat = 1000.0) -> TextNodeLayout {
        return TextNode.calculateLayout(
            attributedString: string,
            minimumNumberOfLines: 0,
            maximumNumberOfLines: 1,
            truncationType: .end,
            backgroundColor: nil,
            constrainedSize: CGSize(width: width, height: .greatestFiniteMagnitude),
            alignment: .natural,
            verticalAlignment: .top,
            lineSpacingFactor: 0.12,
            cutout: nil,
            insets: UIEdgeInsets(),
            lineColor: nil,
            textShadowColor: nil,
            textShadowBlur: nil,
            textStroke: nil,
            displaySpoilers: false,
            displayEmbeddedItemsUnderSpoilers: false,
            customTruncationToken: nil
        )
    }

    func testPlainTextHasNoEmojiContent() {
        XCTAssertFalse(self.layout(self.string("Peter Isaac")).hasEmojiContent)
    }

    func testAnEmojiIsEmojiContent() {
        XCTAssertTrue(self.layout(self.string("Peter 😊 Isaac")).hasEmojiContent)
    }

    /// An image drawn as it is goes with the emoji (`TextNode.shouldRenderAttachment`).
    func testAnOriginalImageAttachmentIsEmojiContent() {
        XCTAssertTrue(self.layout(self.string("Peter \u{fffc}", attachment: .alwaysOriginal)).hasEmojiContent)
    }

    /// A template image goes with the text, in its colour.
    func testATemplateImageAttachmentIsNotEmojiContent() {
        XCTAssertFalse(self.layout(self.string("Peter \u{fffc}", attachment: .alwaysTemplate)).hasEmojiContent)
    }

    /// Only what is drawn counts: an emoji truncated away is not.
    func testAnEmojiTruncatedAwayIsNotEmojiContent() {
        let text = self.string("Peter Isaac and a long tail of words 😊")
        XCTAssertTrue(self.layout(text).hasEmojiContent)
        XCTAssertFalse(self.layout(text, width: 80.0).hasEmojiContent)
    }
}
