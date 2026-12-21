import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

/// In-chat search finds voice messages by their transcription (spec 2026-12-14-voice-transcription-shown-at-once,
/// "Search"): the server never searches a transcription, and a secret chat's text index holds none, so a chat's stored
/// voice messages whose finished transcription has every query word, as the bubble's highlight matches words
/// (`findSubstringRanges`), join the results.
final class TranscriptionSearchTests: XCTestCase {
    private var fixture: StateSyncFixture!

    private let chat = StateSyncFixture.userPeerId(200)
    private let other = StateSyncFixture.userPeerId(201)
    private let channel = StateSyncFixture.channelPeerId(300)
    private let secretChat = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(400))
    private let baseDate: Int32 = 1_700_000_000

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture = try StateSyncFixture(name: "transcription-search")
    }

    override func tearDown() {
        let _ = self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: The words

    func testAQueryWordFindsItsWordInTheText() {
        XCTAssertTrue(transcriptionMatchesSearchQuery("We landed in Lisbon at noon", query: "lisbon"))
        XCTAssertTrue(transcriptionMatchesSearchQuery("Никаких льгот не будет", query: "Льгот"))
    }

    /// The highlight's rule: a shared start covering all but under 37% of the longer word.
    func testAWordMatchesAsTheHighlightMatchesIt() {
        XCTAssertTrue(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "lisb"))
        XCTAssertTrue(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "lisbons"))
        XCTAssertFalse(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "li"))
        XCTAssertFalse(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "isbon"))
    }

    func testEveryQueryWordMustBeInTheText() {
        XCTAssertTrue(transcriptionMatchesSearchQuery("We landed in Lisbon at noon", query: "noon lisbon"))
        XCTAssertFalse(transcriptionMatchesSearchQuery("We landed in Lisbon at noon", query: "lisbon paris"))
    }

    func testAQueryWithNoWordsMatchesNothing() {
        XCTAssertFalse(transcriptionMatchesSearchQuery("We landed in Lisbon", query: ""))
        XCTAssertFalse(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "  , "))
        XCTAssertFalse(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "#"))
    }

    func testALeadingHashOrAtIsNotPartOfTheWord() {
        XCTAssertTrue(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "#lisbon"))
        XCTAssertTrue(transcriptionMatchesSearchQuery("We landed in Lisbon", query: "@landed"))
    }

    // MARK: The chat's voice messages

    private func voice(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: nil, attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
    }

    private func music(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [.Audio(isVoice: false, duration: 120, title: "Lisbon", performer: nil, waveform: nil)], alternativeRepresentations: [])
    }

    private func roundVideo(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 5, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
    }

    private func transcription(_ text: String, isPending: Bool = false, error: AudioTranscriptionMessageAttribute.TranscriptionError? = nil) -> AudioTranscriptionMessageAttribute {
        return AudioTranscriptionMessageAttribute(id: 0, text: text, isPending: isPending, didRate: false, error: error)
    }

    /// A message stored as the sync stores one, its tags from its media.
    @discardableResult
    private func store(_ peerId: PeerId, _ id: Int32, namespace: MessageId.Namespace = Namespaces.Message.Cloud, threadId: Int64? = nil, author: PeerId? = nil, date: Int32? = nil, media: TelegramMediaFile, attributes: [MessageAttribute]) -> MessageId {
        let messageId = MessageId(peerId: peerId, namespace: namespace, id: id)
        let (tags, globalTags) = tagsForStoreMessage(incoming: true, attributes: attributes, media: [media], textEntities: nil, isPinned: false)
        let message = StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: date ?? (self.baseDate + id), flags: [.Incoming], tags: tags, globalTags: globalTags, localTags: [], forwardInfo: nil, authorId: author ?? peerId, text: "", attributes: attributes, media: [media])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
        return messageId
    }

    private func found(_ peerId: PeerId, _ query: String, threadId: Int64? = nil, fromId: PeerId? = nil, minDate: Int32? = nil, maxDate: Int32? = nil, file: StaticString = #filePath, line: UInt = #line) -> [MessageId] {
        return self.fixture.transaction({ transaction -> [MessageId] in
            return _internal_searchTranscribedVoiceMessages(transaction: transaction, peerId: peerId, query: query, threadId: threadId, fromId: fromId, minDate: minDate, maxDate: maxDate).map(\.id)
        }, file: file, line: line) ?? []
    }

    func testAVoiceMessageIsFoundByItsTranscriptionNewestFirst() {
        let older = self.store(self.chat, 5, media: self.voice(1), attributes: [self.transcription("We landed in Lisbon")])
        let newer = self.store(self.chat, 9, media: self.voice(2), attributes: [self.transcription("Lisbon is sunny today")])
        self.store(self.chat, 7, media: self.voice(3), attributes: [self.transcription("Nothing to see here")])

        XCTAssertEqual(self.found(self.chat, "lisbon"), [newer, older])
    }

    func testOnlyAFinishedTranscriptionOfAVoiceMessageCounts() {
        let finished = self.store(self.chat, 1, media: self.voice(1), attributes: [self.transcription("Lisbon at noon")])
        self.store(self.chat, 2, media: self.voice(2), attributes: [self.transcription("Lisbon at", isPending: true)])
        self.store(self.chat, 3, media: self.voice(3), attributes: [self.transcription("Lisbon", error: .generic)])
        self.store(self.chat, 4, media: self.voice(4), attributes: [])
        self.store(self.chat, 5, media: self.roundVideo(5), attributes: [self.transcription("Lisbon at noon")])
        self.store(self.chat, 6, media: self.music(6), attributes: [self.transcription("Lisbon at noon")])

        XCTAssertEqual(self.found(self.chat, "lisbon"), [finished])
    }

    func testOnlyTheChatSearchedIsScanned() {
        let mine = self.store(self.chat, 1, media: self.voice(1), attributes: [self.transcription("Lisbon at noon")])
        self.store(self.other, 2, media: self.voice(2), attributes: [self.transcription("Lisbon at noon")])

        XCTAssertEqual(self.found(self.chat, "lisbon"), [mine])
    }

    private func user(_ peerId: PeerId) -> TelegramUser {
        return TelegramUser(id: peerId, accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testTheSearchsFiltersApply() {
        let author = StateSyncFixture.userPeerId(500)
        // Senders are stored with their messages, as the sync stores them (a message's `author` is the stored peer).
        self.fixture.seedPeers([self.user(author), self.user(self.other)])
        let inTopic = self.store(self.channel, 10, threadId: 7, author: author, media: self.voice(1), attributes: [self.transcription("Lisbon at noon")])
        let otherTopic = self.store(self.channel, 11, threadId: 1, author: self.other, media: self.voice(2), attributes: [self.transcription("Lisbon at noon")])
        let early = self.store(self.channel, 12, threadId: 1, author: author, date: self.baseDate - 1000, media: self.voice(3), attributes: [self.transcription("Lisbon at noon")])

        XCTAssertEqual(self.found(self.channel, "lisbon", threadId: 7), [inTopic])
        XCTAssertEqual(self.found(self.channel, "lisbon", fromId: author), [inTopic, early])
        XCTAssertEqual(self.found(self.channel, "lisbon", minDate: self.baseDate), [otherTopic, inTopic])
        XCTAssertEqual(self.found(self.channel, "lisbon", maxDate: self.baseDate), [early])
        // The server's 0: no bound.
        XCTAssertEqual(self.found(self.channel, "lisbon", minDate: 0, maxDate: 0), [otherTopic, inTopic, early])
    }

    func testASecretChatsVoiceMessagesAreFound() {
        let incoming = self.store(self.secretChat, 3, namespace: Namespaces.Message.SecretIncoming, media: self.voice(1), attributes: [self.transcription("Lisbon at noon")])
        let outgoing = self.store(self.secretChat, 8, namespace: Namespaces.Message.Local, media: self.voice(2), attributes: [self.transcription("Noon in Lisbon")])

        XCTAssertEqual(Set(self.found(self.secretChat, "lisbon noon")), Set([incoming, outgoing]))
    }

    // MARK: Joining the server's results

    private func messages(_ ids: [MessageId]) -> [Message] {
        return self.fixture.transaction { transaction -> [Message] in
            return ids.compactMap(transaction.getMessage)
        } ?? []
    }

    /// While the server has more pages, a transcription match older than its last result waits for the page that
    /// reaches it, so the results stay in order as they page in.
    func testAMatchJoinsOnlyThePagesThatReachIt() {
        let serverIds = (20 ... 22).map { self.store(self.chat, $0, media: self.voice(Int64($0)), attributes: []) }
        let newer = self.store(self.chat, 30, media: self.voice(30), attributes: [self.transcription("Lisbon")])
        let older = self.store(self.chat, 10, media: self.voice(10), attributes: [self.transcription("Lisbon")])
        let server = self.messages(Array(serverIds.reversed()))
        let local = self.messages([newer, older])

        XCTAssertEqual(searchMessagesAppendingLocalMatches(server, serverCompleted: false, local: local).map(\.id), [newer] + serverIds.reversed())
        XCTAssertEqual(searchMessagesAppendingLocalMatches(server, serverCompleted: true, local: local).map(\.id), [newer] + serverIds.reversed() + [older])
    }

    /// A voice message the server found too (by its caption) is listed once.
    func testAMessageTheServerFoundIsListedOnce() {
        let both = self.store(self.chat, 20, media: self.voice(20), attributes: [self.transcription("Lisbon")])
        let server = self.messages([both])

        XCTAssertEqual(searchMessagesAppendingLocalMatches(server, serverCompleted: true, local: self.messages([both])).map(\.id), [both])
    }
}
