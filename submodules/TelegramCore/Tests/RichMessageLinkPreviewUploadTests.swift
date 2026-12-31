import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// What `messageContentToUpload` makes of a message carrying a link preview (#456). A text message's preview goes as
/// `inputMediaWebPage` through `messages.sendMedia`; a rich message's does not, since `sendMedia` has no
/// `rich_message`: sent that way, the article was lost and the server answered 400 MESSAGE_EMPTY. A rich message goes
/// through `messages.sendMessage` (`.text`, its `RichTextMessageAttribute` read by `PendingMessageManager`), which takes
/// no media: the preview is the server's, from the page's links.
final class RichMessageLinkPreviewUploadTests: StateSyncTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(500))

    private var webpage: TelegramMediaWebpage {
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 77), content: .Loaded(TelegramMediaWebpageLoadedContent(url: "https://telegram.org/", displayUrl: "telegram.org", hash: 0, type: "telegram_bot", websiteName: "Telegram", title: "Telegram – a new era of messaging", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
    }

    /// "1. One\n2. Two\n\nhttps://telegram.org", as the composer's rich route sends it (`instantPage(from:)`).
    private var richText: RichTextMessageAttribute {
        let page = InstantPage(blocks: [
            .list(items: [.text(.plain("One"), "1.", nil), .text(.plain("Two"), "2.", nil)], ordered: true),
            .paragraph(.url(text: .plain("https://telegram.org"), url: "https://telegram.org", webpageId: nil))
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
    }

    private func preview(leading: Bool = false, forceLargeMedia: Bool? = nil) -> WebpagePreviewMessageAttribute {
        return WebpagePreviewMessageAttribute(leadingPreview: leading, forceLargeMedia: forceLargeMedia, isManuallyAdded: true, isSafe: false)
    }

    /// The content `messageContentToUpload` gives a message of `text`, `attributes` and `media`, and its type.
    private func upload(text: String, attributes: [MessageAttribute], media: [Media]) -> (PendingMessageUploadedContent?, PendingMessageUploadedContentType) {
        let contentToUpload = messageContentToUpload(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: MessageMediaPreuploadManager(), revalidationContext: MediaReferenceRevalidationContext(currentTime: { 0.0 }), forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: self.peerId, messageId: nil, attributes: attributes, text: text, media: media)
        let signal: Signal<PendingMessageUploadedContentResult, PendingMessageUploadError>
        switch contentToUpload {
        case let .signal(value, _):
            signal = value
        case let .immediate(value, _):
            signal = .single(value)
        }
        let content = self.fixture.wait(signal
        |> mapToSignal { result -> Signal<PendingMessageUploadedContent?, PendingMessageUploadError> in
            if case let .content(content) = result {
                return .single(content.content)
            } else {
                return .complete()
            }
        }
        |> `catch` { _ -> Signal<PendingMessageUploadedContent?, NoError> in
            return .single(nil)
        }
        |> take(1))
        return (content ?? nil, contentToUpload.type)
    }

    /// The url and flags of `content` when it is a webpage sent as media, nil otherwise.
    private func webpageMedia(_ content: PendingMessageUploadedContent?) -> (url: String, flags: Int32, text: String)? {
        if case let .media(inputMedia, text)? = content, case let .inputMediaWebPage(data) = inputMedia {
            return (data.url, data.flags, text)
        }
        return nil
    }

    func testARichMessageWithAPreviewIsSentAsARichMessage() {
        let (content, type) = self.upload(text: "", attributes: [self.richText, self.preview()], media: [self.webpage])
        guard case .text("")? = content else {
            XCTFail("a rich message with a link preview went as \(String(describing: content)), not through messages.sendMessage")
            return
        }
        XCTAssertEqual(type, .text)
    }

    /// A preview the user put above the text, at its large size: still a rich message (the position goes as
    /// `invert_media`, read by `PendingMessageManager` from the attribute; the size cannot be sent).
    func testARichMessageWithAPreviewAboveIsSentAsARichMessage() {
        let (content, _) = self.upload(text: "", attributes: [self.richText, self.preview(leading: true, forceLargeMedia: true)], media: [self.webpage])
        guard case .text("")? = content else {
            XCTFail("a rich message with a link preview went as \(String(describing: content)), not through messages.sendMessage")
            return
        }
    }

    func testARichMessageWithoutAPreviewIsSentAsARichMessage() {
        let (content, type) = self.upload(text: "", attributes: [self.richText], media: [])
        guard case .text("")? = content else {
            XCTFail("a rich message went as \(String(describing: content))")
            return
        }
        XCTAssertEqual(type, .text)
    }

    func testATextMessagesPreviewIsSentAsWebpageMedia() {
        let (content, _) = self.upload(text: "https://telegram.org", attributes: [self.preview()], media: [self.webpage])
        guard let webpage = self.webpageMedia(content) else {
            XCTFail("a text message's link preview went as \(String(describing: content))")
            return
        }
        XCTAssertEqual(webpage.url, "https://telegram.org/")
        XCTAssertEqual(webpage.text, "https://telegram.org")
        XCTAssertEqual(webpage.flags, 1 << 2)
    }

    func testATextMessagesPreviewKeepsItsSize() {
        let (large, _) = self.upload(text: "https://telegram.org", attributes: [self.preview(forceLargeMedia: true)], media: [self.webpage])
        XCTAssertEqual(self.webpageMedia(large)?.flags, (1 << 2) | (1 << 0))
        let (small, _) = self.upload(text: "https://telegram.org", attributes: [self.preview(forceLargeMedia: false)], media: [self.webpage])
        XCTAssertEqual(self.webpageMedia(small)?.flags, (1 << 2) | (1 << 1))
    }
}
