import Foundation
import TDShim
import XCTest

/// Self-destructing media (view-once, or under a timer) never reaches the watch's media views, downloads, captions or
/// thumbnails: it is a "can only be opened on your phone" placeholder everywhere the watch shows a message
/// (bugs.telegram.org/c/65890). The watch cannot start the self-destruct, so the media would otherwise stay viewable.
final class SelfDestructingMediaTests: XCTestCase {
    // MARK: - The decision

    func testViewOnceAndTimerMediaIsPhoneOnly() {
        XCTAssertTrue(CachedMessage(message(content: photo(isSecret: true), selfDestruct: viewOnce)).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: photo(isSecret: false), selfDestruct: viewOnce)).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: photo(isSecret: true), selfDestruct: timer)).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: video(isSecret: true), selfDestruct: viewOnce)).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: videoNote(isSecret: true), selfDestruct: viewOnce)).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: voiceNote, selfDestruct: viewOnce)).isPhoneOnly)
    }

    func testSecretContentIsPhoneOnlyWithoutASelfDestructType() {
        XCTAssertTrue(CachedMessage(message(content: photo(isSecret: true))).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: video(isSecret: true))).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: videoNote(isSecret: true))).isPhoneOnly)
        XCTAssertTrue(CachedMessage(message(content: animation(isSecret: true))).isPhoneOnly)
        XCTAssertFalse(CachedMessage(message(content: animation(isSecret: false))).isPhoneOnly)
    }

    /// Any other media under a timer (a secret chat's document, say) is phone-only too.
    func testOtherMediaUnderATimerIsPhoneOnly() {
        XCTAssertTrue(CachedMessage(message(content: document, selfDestruct: timer)).isPhoneOnly)
        XCTAssertFalse(CachedMessage(message(content: document)).isPhoneOnly)
        assertPhoneOnly(bubble(message(content: document, selfDestruct: timer)), label: "Disappearing message")
    }

    func testOrdinaryMediaTimedTextAndExpiredMediaAreNotPhoneOnly() {
        XCTAssertFalse(CachedMessage(message(content: photo(isSecret: false))).isPhoneOnly)
        XCTAssertFalse(CachedMessage(message(content: voiceNote)).isPhoneOnly)
        XCTAssertFalse(CachedMessage(message(content: text, selfDestruct: timer)).isPhoneOnly)
        XCTAssertFalse(CachedMessage(message(content: expiredPhoto, selfDestruct: viewOnce)).isPhoneOnly)
    }

    // MARK: - The opened chat, 1:1 and groups

    func testPhoneOnlyBubblesCarryNoMediaOrCaption() {
        assertPhoneOnly(bubble(message(content: photo(isSecret: true), selfDestruct: viewOnce)), label: "Disappearing photo")
        assertPhoneOnly(
            bubble(message(content: photo(isSecret: true), selfDestruct: viewOnce), chatType: basicGroup),
            label: "Disappearing photo"
        )
        assertPhoneOnly(bubble(message(content: video(isSecret: true), selfDestruct: viewOnce)), label: "Disappearing video")
        assertPhoneOnly(
            bubble(message(content: videoNote(isSecret: true), selfDestruct: viewOnce)),
            label: "Disappearing video message"
        )
        assertPhoneOnly(
            bubble(message(content: voiceNote, selfDestruct: viewOnce), chatType: basicGroup),
            label: "Disappearing voice message"
        )
        assertPhoneOnly(bubble(message(content: photo(isSecret: true), selfDestruct: timer)), label: "Disappearing photo")
    }

    func testOrdinaryPhotoBubbleKeepsItsPhotoAndCaption() throws {
        let b = try XCTUnwrap(bubble(message(content: photo(isSecret: false))))
        XCTAssertNotNil(b.photo)
        XCTAssertNil(b.phoneOnlyLabel)
        XCTAssertEqual(b.body, "secret caption")
    }

    // MARK: - Chat list

    func testChatListPreviewShowsTheLabel() {
        XCTAssertEqual(
            chatPreview(chat(last: message(content: photo(isSecret: true), selfDestruct: viewOnce)), userNames: [:], selfUserId: 1),
            "Disappearing photo"
        )
        XCTAssertEqual(
            chatPreview(
                chat(last: message(content: voiceNote, selfDestruct: viewOnce), type: basicGroup),
                userNames: [200: "Bob"],
                selfUserId: 1
            ),
            "Disappearing voice message"
        )
        XCTAssertEqual(chatPreview(chat(last: message(content: photo(isSecret: false))), userNames: [:], selfUserId: 1), "Photo")
    }

    // MARK: - Reply headers

    func testReplyToInChatPhoneOnlyMediaShowsOnlyTheLabel() throws {
        let source = CachedMessage(message(id: 5, content: photo(isSecret: true), selfDestruct: viewOnce))
        let header = try XCTUnwrap(bubble(message(id: 10, content: text, replyTo: replyTo(chatId: 777)), extra: [source])?.replyHeader)
        XCTAssertEqual(header.snippet, "Disappearing photo")
        XCTAssertNil(header.minithumbnail)
    }

    func testReplyQuotingPhoneOnlyMediaDropsTheQuote() throws {
        let source = CachedMessage(message(id: 5, content: photo(isSecret: true), selfDestruct: viewOnce))
        let quote = #"{"@type":"textQuote","is_manual":true,"position":0,"text":\#(caption)}"#
        let reply = message(id: 10, content: text, replyTo: replyTo(chatId: 777, quote: quote))
        let header = try XCTUnwrap(bubble(reply, extra: [source])?.replyHeader)
        XCTAssertEqual(header.snippet, "Disappearing photo")
        XCTAssertNil(header.minithumbnail)
    }

    func testReplyToInChatViewOnceVoiceMessageShowsOnlyTheLabel() throws {
        let source = CachedMessage(message(id: 5, content: voiceNote, selfDestruct: viewOnce))
        let header = try XCTUnwrap(bubble(message(id: 10, content: text, replyTo: replyTo(chatId: 777)), extra: [source])?.replyHeader)
        XCTAssertEqual(header.snippet, "Disappearing voice message")
    }

    /// TDLib builds a reply's inline content with `isSecret` false today; this pins the guard should that change.
    func testReplyToSecretMediaInAnotherChatShowsOnlyTheLabel() throws {
        let header = try XCTUnwrap(replyPreview(
            decode(MessageReplyTo.self, replyTo(chatId: 999, content: photo(isSecret: true))),
            inChatId: 777,
            isOutgoing: false,
            cache: [:],
            userNames: [:]
        ))
        XCTAssertEqual(header.snippet, "Disappearing photo")
        XCTAssertNil(header.minithumbnail)
    }

    func testReplyToAnOrdinaryPhotoKeepsCaptionAndThumbnail() throws {
        let source = CachedMessage(message(id: 5, content: photo(isSecret: false)))
        let header = try XCTUnwrap(bubble(message(id: 10, content: text, replyTo: replyTo(chatId: 777)), extra: [source])?.replyHeader)
        XCTAssertEqual(header.snippet, "secret caption")
        XCTAssertNotNil(header.minithumbnail)
    }

    // MARK: - Updates

    func testContentUpdateKeepsTheSelfDestructType() {
        var window = MessageWindow(anchor: .tail, halfLimit: 30, unreadDividerAfterId: nil)
        window.extendInitial([CachedMessage(message(id: 5, content: photo(isSecret: false), selfDestruct: viewOnce))], chatTailId: 5)
        window.applyContentUpdate(id: 5, newContent: decode(MessageContent.self, photo(isSecret: false)))
        XCTAssertEqual(window.cache[5]?.isPhoneOnly, true)
    }

    // MARK: - Helpers

    private func assertPhoneOnly(_ bubble: MessageBubble?, label: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let b = bubble else { return XCTFail("no bubble", file: file, line: line) }
        XCTAssertNil(b.photo, file: file, line: line)
        XCTAssertNil(b.video, file: file, line: line)
        XCTAssertNil(b.videoNote, file: file, line: line)
        XCTAssertNil(b.voiceNote, file: file, line: line)
        XCTAssertNil(b.audio, file: file, line: line)
        XCTAssertNil(b.document, file: file, line: line)
        XCTAssertNil(b.sticker, file: file, line: line)
        XCTAssertEqual(b.body, "", file: file, line: line)
        XCTAssertEqual(b.phoneOnlyLabel, label, file: file, line: line)
        XCTAssertFalse(b.isUnsupported, file: file, line: line)
    }

    private func bubble(_ m: Message, chatType: ChatType? = nil, extra: [CachedMessage] = []) -> MessageBubble? {
        let rows = messageRows(
            messages: [CachedMessage(m)] + extra,
            userNames: [200: "Bob"],
            chatType: chatType ?? privateChat,
            chatId: 777,
            today: Date(timeIntervalSince1970: 1715126400),
            calendar: Calendar(identifier: .gregorian)
        )
        for row in rows {
            if case .bubble(let b) = row, b.messageId == m.id { return b }
        }
        return nil
    }

    private func chat(last: Message, type: ChatType? = nil) -> CachedChat {
        CachedChat(
            id: 777, title: "Bob", lastMessage: CachedMessage(last), unreadCount: 1,
            lastReadInboxMessageId: 0, lastReadOutboxMessageId: 0, muteFor: 0, positions: [],
            draftText: nil, type: type ?? privateChat, permissions: decode(ChatPermissions.self, permissions)
        )
    }

    private var privateChat: ChatType { decode(ChatType.self, #"{"@type":"chatTypePrivate","user_id":200}"#) }
    private var basicGroup: ChatType { decode(ChatType.self, #"{"@type":"chatTypeBasicGroup","basic_group_id":5}"#) }

    private func message(id: Int64 = 10, content: String, selfDestruct: String = "null", replyTo: String = "null") -> Message {
        decode(Message.self, """
        {
          "@type":"message",
          "author_signature":"","auto_delete_in":0,"can_be_saved":false,
          "chat_id":777,"contains_unread_mention":false,"contains_unread_poll_votes":false,
          "content":\(content),
          "date":1715126400,"edit_date":0,"effect_id":"0","fact_check":null,"forward_info":null,
          "has_timestamped_media":false,"id":\(id),"import_info":null,"interaction_info":null,
          "is_channel_post":false,"is_from_offline":false,"is_outgoing":false,
          "is_paid_star_suggested_post":false,"is_paid_ton_suggested_post":false,"is_pinned":false,
          "media_album_id":"0","paid_message_star_count":0,
          "reply_markup":null,"reply_to":\(replyTo),"restriction_info":null,"scheduling_state":null,
          "self_destruct_in":0.0,"self_destruct_type":\(selfDestruct),
          "sender_boost_count":0,"sender_business_bot_user_id":0,
          "sender_id":{"@type":"messageSenderUser","user_id":200},
          "sender_tag":"","sending_state":null,"suggested_post_info":null,"summary_language_code":"",
          "topic_id":null,"unread_reactions":[],"via_bot_user_id":0
        }
        """)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: Data(json.utf8))
        } catch {
            fatalError("\(T.self): \(error)")
        }
    }

    // MARK: - TDLib JSON

    private let viewOnce = #"{"@type":"messageSelfDestructTypeImmediately"}"#
    private let timer = #"{"@type":"messageSelfDestructTypeTimer","self_destruct_time":10}"#
    private let text = #"{"@type":"messageText","text":{"@type":"formattedText","entities":[],"text":"hello"}}"#
    private let expiredPhoto = #"{"@type":"messageExpiredPhoto"}"#
    private let caption = #"{"@type":"formattedText","entities":[],"text":"secret caption"}"#
    private let minithumbnail = #"{"@type":"minithumbnail","width":40,"height":40,"data":"AAEC"}"#

    private func file(_ id: Int) -> String {
        #"{"@type":"file","id":\#(id),"size":1000,"expected_size":1000,"local":{"@type":"localFile","path":"/tmp/f\#(id)","can_be_downloaded":true,"can_be_deleted":true,"is_downloading_active":false,"is_downloading_completed":true,"download_offset":0,"downloaded_prefix_size":1000,"downloaded_size":1000},"remote":{"@type":"remoteFile","id":"r\#(id)","unique_id":"u\#(id)","is_uploading_active":false,"is_uploading_completed":true,"uploaded_size":1000}}"#
    }

    private func photo(isSecret: Bool) -> String {
        #"{"@type":"messagePhoto","caption":\#(caption),"has_spoiler":false,"is_secret":\#(isSecret),"show_caption_above_media":false,"photo":{"@type":"photo","has_stickers":false,"minithumbnail":\#(minithumbnail),"sizes":[{"@type":"photoSize","type":"x","width":800,"height":600,"progressive_sizes":[],"photo":\#(file(1))}]}}"#
    }

    private func video(isSecret: Bool) -> String {
        #"{"@type":"messageVideo","alternative_videos":[],"caption":\#(caption),"cover":null,"has_spoiler":false,"is_secret":\#(isSecret),"show_caption_above_media":false,"start_timestamp":0,"storyboards":[],"video":{"@type":"video","duration":5,"file_name":"v.mp4","has_stickers":false,"width":640,"height":360,"mime_type":"video/mp4","minithumbnail":\#(minithumbnail),"supports_streaming":true,"thumbnail":null,"video":\#(file(2))}}"#
    }

    private func videoNote(isSecret: Bool) -> String {
        #"{"@type":"messageVideoNote","is_secret":\#(isSecret),"is_viewed":false,"video_note":{"@type":"videoNote","duration":5,"length":240,"minithumbnail":\#(minithumbnail),"speech_recognition_result":null,"thumbnail":null,"waveform":"","video":\#(file(3))}}"#
    }

    private func animation(isSecret: Bool) -> String {
        #"{"@type":"messageAnimation","caption":\#(caption),"has_spoiler":false,"is_secret":\#(isSecret),"show_caption_above_media":false,"animation":{"@type":"animation","duration":3,"file_name":"a.mp4","has_stickers":false,"width":320,"height":240,"mime_type":"video/mp4","minithumbnail":\#(minithumbnail),"thumbnail":null,"animation":\#(file(5))}}"#
    }

    private var document: String {
        #"{"@type":"messageDocument","caption":\#(caption),"document":{"@type":"document","file_name":"a.pdf","mime_type":"application/pdf","minithumbnail":null,"thumbnail":null,"document":\#(file(6))}}"#
    }

    private var voiceNote: String {
        #"{"@type":"messageVoiceNote","caption":\#(caption),"is_listened":false,"voice_note":{"@type":"voiceNote","duration":3,"mime_type":"audio/ogg","speech_recognition_result":null,"waveform":"","voice":\#(file(4))}}"#
    }

    private func replyTo(chatId: Int64, content: String = "null", quote: String = "null") -> String {
        #"{"@type":"messageReplyToMessage","chat_id":\#(chatId),"message_id":5,"quote":\#(quote),"checklist_task_id":0,"poll_option_id":"","origin":null,"origin_send_date":0,"content":\#(content)}"#
    }

    private let permissions = #"{"@type":"chatPermissions","can_send_basic_messages":true,"can_send_audios":true,"can_send_documents":true,"can_send_photos":true,"can_send_videos":true,"can_send_video_notes":true,"can_send_voice_notes":true,"can_send_polls":true,"can_send_other_messages":true,"can_add_link_previews":true,"can_react_to_messages":true,"can_edit_tag":false,"can_change_info":false,"can_invite_users":false,"can_pin_messages":false,"can_create_topics":false}"#
}
