import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func pollWireBytes(_ bytes: Data) -> Data {
    var encoded: Data
    if bytes.count < 254 {
        encoded = Data([UInt8(bytes.count)])
    } else {
        encoded = Data([254, UInt8(truncatingIfNeeded: bytes.count), UInt8(truncatingIfNeeded: bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count >> 16)])
    }
    encoded.append(bytes)
    encoded.append(Data(count: (4 - encoded.count % 4) % 4))
    return encoded
}

private func pollWireText(_ text: String) -> Data {
    pollWireBytes(Data(text.utf8))
}

private func pollWireTextEntities(_ text: String, entities: [Data] = []) -> Data {
    wireWords(0x751f3146) + pollWireText(text) + wireVector(entities)
}

private func pollWireInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func pollWirePeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private func pollWireUser(_ id: Int64, name: String) -> Data {
    wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + pollWireText(name)
}

private func pollWireUpdates(_ updates: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

private func pollWireAnswer(_ text: String, option: Data, entities: [Data] = [], author: Int64? = nil) -> Data {
    let value = wireWords(0x4b7d786a, author == nil ? 0 : 2) + pollWireTextEntities(text, entities: entities) + pollWireBytes(option)
    return value + (author.map { pollWirePeer($0) + wireWords(7100) } ?? Data())
}

private func pollWireVoterCount(_ option: Data, flags: UInt32, count: UInt32, recent: [Int64] = []) -> Data {
    wireWords(0x3645230a, flags | 4) + pollWireBytes(option) + wireWords(count) + wireVector(recent.map(pollWirePeer))
}

private func pollWireVotesPage(count: UInt32, votes: [Data] = [], users: [Data] = [], next: String? = nil) -> Data {
    let header = wireWords(0x4899484e, next == nil ? 0 : 1, count)
    return header + wireVector(votes) + wireVector([]) + wireVector(users) + (next.map(pollWireText) ?? Data())
}

private let pollFixtureId: Int64 = 9_007_199_254_740_993
private let pollFirstOption = Data([0, 255, 42])
private let pollSecondOption = Data([255, 0])

final class PollNetworkContracts: OfflineAccountCase {
    private func recovered<T, E>(_ signal: Signal<T, E>) throws -> T {
        let outcome = try first(signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) })
        return try XCTUnwrap(outcome)
    }

    private func message(_ id: Int32 = 77, peer: Int64 = 11) -> MessageId {
        MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: id)
    }

    private func option(_ id: Data = pollFirstOption, text: String = "First", entities: [MessageTextEntity] = []) -> TelegramMediaPollOption {
        TelegramMediaPollOption(text: text, entities: entities, opaqueIdentifier: id, date: nil, addedBy: nil)
    }

    private func poll(id: Int64 = pollFixtureId, namespace: Int32 = Namespaces.Media.CloudPoll, count: Int32? = nil, options: [TelegramMediaPollOption]? = nil, attached: Media? = nil) -> TelegramMediaPoll {
        let voters = count.map { [TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: pollFirstOption, count: $0, isCorrect: true)] }
        let results = TelegramMediaPollResults(voters: voters, totalVoters: count, recentVoters: [], solution: .init(text: "Keep", entities: []), hasUnseenVotes: true, canViewStats: true)
        return TelegramMediaPoll(pollId: MediaId(namespace: namespace, id: id), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Original poll", textEntities: [], options: options ?? [option()], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 31, attachedMedia: attached)
    }

    private func seedMessages(_ account: Account, _ entries: [(MessageId, [Media])]) throws {
        let messages = entries.map { id, media in
            StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "Fixture", attributes: [], media: media)
        }
        _ = try first(account.postbox.transaction { transaction in
            transaction.addMessages(messages, location: .Random)
        })
    }

    private func seedUnaddressablePeer(_ account: Account) throws {
        let peer = TelegramUser(id: PeerId(12), accessHash: nil, firstName: "Local peer", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, value in value })
        })
    }

    func testMinimalVoteMergesCountsAndPreservesSelectionAcrossStoredMessages() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let firstMessage = message()
            let secondMessage = message(78)
            let initial = poll(count: 5, options: [option(), option(pollSecondOption, text: "Second")])
            try seedMessages(account, [(firstMessage, [initial]), (secondMessage, [initial])])
            let method = "messages.sendVote"
            let firstVoters = pollWireVoterCount(pollFirstOption, flags: 0, count: 6, recent: [12])
            let secondVoters = pollWireVoterCount(pollSecondOption, flags: 2, count: 2, recent: [13])
            let results = wireWords(0xba7bb15e, 15) + wireVector([secondVoters, firstVoters]) + wireWords(8) + wireVector([pollWirePeer(13)])
            let update = wireWords(0xd64c522b, 0) + wireLong(pollFixtureId) + results
            engine.enqueue(method, [.value(pollWireUpdates([update]))])

            let signal = _internal_requestMessageSelectPollOption(account: account, messageId: firstMessage, opaqueIdentifiers: [pollSecondOption, pollFirstOption])
            let returned = try XCTUnwrap(recovered(signal))
            XCTAssertEqual(returned.pollId, initial.pollId)
            XCTAssertEqual(returned.text, "Original poll")
            XCTAssertEqual(returned.pollHash, 31)
            XCTAssertEqual(returned.results.voters?.map(\.opaqueIdentifier), [pollSecondOption, pollFirstOption])
            XCTAssertEqual(returned.results.voters?.map(\.selected), [false, true])
            XCTAssertEqual(returned.results.voters?.map(\.isCorrect), [true, true])
            XCTAssertEqual(returned.results.voters?.map(\.count), [2, 6])
            XCTAssertEqual(returned.results.voters?.map(\.recentVoters), [[PeerId(13)], [PeerId(12)]])
            XCTAssertEqual(returned.results.totalVoters, 8)
            XCTAssertEqual(returned.results.recentVoters, [PeerId(13)])
            XCTAssertEqual(returned.results.solution?.text, "Keep")
            XCTAssertEqual(returned.results.hasUnseenVotes, true)
            XCTAssertFalse(returned.results.canViewStats)

            let stored = try first(account.postbox.transaction { transaction in
                [firstMessage, secondMessage].map { transaction.getMessage($0)?.media.first as? TelegramMediaPoll }
            })
            XCTAssertEqual(stored, [returned, returned])
            let payload = wireWords(0x10ea6184) + pollWireInputPeer(11) + wireWords(77)
            let expected: [Data] = [payload + wireVector([pollWireBytes(pollSecondOption), pollWireBytes(pollFirstOption)])]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testFullVoteReplacesPollDefinitionAndRetainsStoredAttachment() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let id = message()
            let attached = TelegramMediaMap(latitude: 10, longitude: 20, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
            try seedMessages(account, [(id, [poll(count: 5, attached: attached)])])
            let method = "messages.sendVote"
            let bold = wireWords(0xbd610bc9, 0, 4)
            let question = pollWireTextEntities("Quiz now", entities: [bold])
            let answer = pollWireAnswer("First", option: pollFirstOption, author: 15)
            let pollHeader = wireWords(0x966e2dbf) + wireLong(pollFixtureId) + wireWords(0x1bff)
            let policy = wireWords(90, 8000) + wireVector([pollWireText("AE"), pollWireText("JP")]) + wireLong(-4_294_967_298)
            let definition = pollHeader + question + wireVector([answer]) + policy
            let statistic = pollWireVoterCount(pollFirstOption, flags: 3, count: 8, recent: [15])
            let solution = pollWireText("Why") + wireVector([wireWords(0x826f8b60, 0, 3)])
            let results = wireWords(0xba7bb15e, 0xde) + wireVector([statistic]) + wireWords(8) + wireVector([pollWirePeer(15)]) + solution
            let update = wireWords(0xd64c522b, 1) + wireLong(pollFixtureId) + definition + results
            engine.enqueue(method, [.value(pollWireUpdates([update]))])

            let returned = try XCTUnwrap(recovered(_internal_requestMessageSelectPollOption(account: account, messageId: id, opaqueIdentifiers: [])))
            XCTAssertEqual(returned.pollId.id, pollFixtureId)
            XCTAssertEqual(returned.publicity, .public)
            XCTAssertEqual(returned.kind, .quiz(multipleAnswers: true))
            XCTAssertEqual(returned.text, "Quiz now")
            XCTAssertEqual(returned.textEntities, [MessageTextEntity(range: 0 ..< 4, type: .Bold)])
            XCTAssertEqual(returned.options.first?.opaqueIdentifier, pollFirstOption)
            XCTAssertEqual(returned.options.first?.addedBy, PeerId(15))
            XCTAssertEqual(returned.options.first?.date, 7100)
            XCTAssertNil(returned.correctAnswers)
            XCTAssertTrue(returned.isClosed)
            XCTAssertEqual(returned.deadlineTimeout, 90)
            XCTAssertEqual(returned.deadlineDate, 8000)
            XCTAssertEqual(returned.pollHash, -4_294_967_298)
            XCTAssertTrue(returned.openAnswers)
            XCTAssertTrue(returned.revotingDisabled)
            XCTAssertTrue(returned.shuffleAnswers)
            XCTAssertTrue(returned.hideResultsUntilClose)
            XCTAssertTrue(returned.restrictToSubscribers)
            XCTAssertEqual(returned.countries, ["AE", "JP"])
            XCTAssertTrue(returned.attachedMedia?.isEqual(to: attached) ?? false)
            XCTAssertEqual(returned.results.totalVoters, 8)
            XCTAssertEqual(returned.results.solution?.text, "Why")
            XCTAssertEqual(returned.results.solution?.entities, [MessageTextEntity(range: 0 ..< 3, type: .Italic)])
            XCTAssertEqual(returned.results.hasUnseenVotes, true)
            XCTAssertTrue(returned.results.canViewStats)
            let stored = try first(account.postbox.transaction { $0.getMessage(id)?.media.first as? TelegramMediaPoll })
            XCTAssertEqual(stored, returned)
            let expected: [Data] = [wireWords(0x10ea6184) + pollWireInputPeer(11) + wireWords(77) + wireVector([])]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testVoteClassifiesRestrictionGenericFailureAndNoPollResponses() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressablePeer(account)
            let method = "messages.sendVote"
            let updateWithoutMedia = wireWords(0xd64c522b, 0) + wireLong(999) + wireWords(0xba7bb15e, 0)
            let combined = wireWords(0x725b04c3) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0, 0)
            engine.enqueue(method, [
                .error("POLL_MEMBER_RESTRICTED"), .error("POLL_CLOSED"),
                .value(pollWireUpdates([wireWords(0xe5bdf8de) + wireLong(11) + wireWords(0x9d05049), updateWithoutMedia])), .value(combined)
            ])
            let ids = [pollFirstOption]
            func classification() throws -> String {
                let signal = _internal_requestMessageSelectPollOption(account: account, messageId: message(), opaqueIdentifiers: ids)
                    |> map { _ in "success" }
                    |> `catch` { error -> Signal<String, NoError> in
                        switch error {
                        case .restrictedToSubscribers: return .single("restriction")
                        case .generic: return .single("generic")
                        }
                    }
                return try first(signal)
            }
            XCTAssertEqual(try classification(), "restriction")
            XCTAssertEqual(try classification(), "generic")
            XCTAssertNil(try recovered(_internal_requestMessageSelectPollOption(account: account, messageId: message(), opaqueIdentifiers: ids)))
            XCTAssertNil(try recovered(_internal_requestMessageSelectPollOption(account: account, messageId: message(), opaqueIdentifiers: ids)))
            XCTAssertNil(try recovered(_internal_requestMessageSelectPollOption(account: account, messageId: message(peer: 12), opaqueIdentifiers: ids)))
            let payload = wireWords(0x10ea6184) + pollWireInputPeer(11) + wireWords(77) + wireVector([pollWireBytes(pollFirstOption)])
            let expected: [Data] = Array(repeating: payload, count: 4)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testAddPollAnswerEncodesCloudPhotoDocumentMapVenueAndLinkAndOmitsUnsupportedMedia() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressablePeer(account)
            let method = "messages.addPollAnswer"
            let photo = TelegramMediaImage(
                imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 51), representations: [], immediateThumbnailData: nil,
                reference: .cloud(imageId: 52, accessHash: -53, fileReference: nil), partialReference: nil, flags: []
            )
            let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 62, accessHash: -63, size: 8, fileReference: Data([0, 128, 255]), fileName: "file")
            let document = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 61), partialReference: nil, resource: resource,
                previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream",
                size: 8, attributes: [], alternativeRepresentations: []
            )
            let map = TelegramMediaMap(latitude: 10.25, longitude: -20.5, heading: nil, accuracyRadius: 15.0, venue: nil)
            let venue = TelegramMediaMap(latitude: 10.25, longitude: -20.5, heading: nil, accuracyRadius: nil, venue: .init(title: "Cafe", address: nil, provider: "maps", id: nil, type: nil))
            let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 71), content: .Pending(7200, "https://example.test/link"))
            let linkWithoutURL = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 72), content: .Pending(7200, nil))
            let media: [Media?] = [photo, document, map, venue, webpage, linkWithoutURL, nil]
            engine.enqueue(method, Array(repeating: .value(pollWireUpdates()), count: media.count) + [.error("POLL_CLOSED")])

            let entities = [MessageTextEntity(range: 0 ..< 3, type: .Bold)]
            for attachment in media {
                XCTAssertTrue(try terminal(_internal_addPollOption(account: account, messageId: message(), text: "Add 📌", entities: entities, mediaReference: attachment.map { .standalone(media: $0) })))
            }
            XCTAssertFalse(try terminal(_internal_addPollOption(account: account, messageId: message(), text: "Rejected", entities: [], mediaReference: nil)))
            XCTAssertTrue(try terminal(_internal_addPollOption(account: account, messageId: message(peer: 12), text: "Unaddressable", entities: [], mediaReference: nil)))

            let photoPayload = wireWords(0xe3af4434, 0, 0x3bb3b94a) + wireLong(52) + wireLong(-53) + pollWireBytes(Data())
            let documentPayload = wireWords(0xa8763ab5, 0, 0x1abfb575) + wireLong(62) + wireLong(-63) + pollWireBytes(Data([0, 128, 255]))
            let coordinate = wireLong(Int64(bitPattern: Double(10.25).bitPattern)) + wireLong(Int64(bitPattern: Double(-20.5).bitPattern))
            let mapPayload = wireWords(0xf9c44144, 0x48222faf, 1) + coordinate + wireWords(15)
            let venueInfo = pollWireText("Cafe") + pollWireText("") + pollWireText("maps") + pollWireText("") + pollWireText("")
            let venuePayload = wireWords(0xc13d1c11, 0x48222faf, 0) + coordinate + venueInfo
            let pagePayload = wireWords(0xc21b8849, 4) + pollWireText("https://example.test/link")
            let header = wireWords(0x19bc4b6d) + pollWireInputPeer(11) + wireWords(77, 0x199fed96)
            let body = pollWireTextEntities("Add 📌", entities: [wireWords(0xbd610bc9, 0, 3)])
            let supported = [photoPayload, documentPayload, mapPayload, venuePayload, pagePayload]
            let mediaPrefix = header + wireWords(1) + body
            let plainPrefix = header + wireWords(0)
            var expected: [Data] = supported.map { mediaPrefix + $0 }
            expected.append(plainPrefix + body)
            expected.append(plainPrefix + body)
            expected.append(plainPrefix + pollWireTextEntities("Rejected"))
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testDeletePollOptionPreservesOpaqueBytesAndPropagatesRPCFailure() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressablePeer(account)
            let method = "messages.deletePollAnswer"
            let longOption = Data(repeating: 0xfa, count: 255)
            engine.enqueue(method, [.value(pollWireUpdates()), .error("POLL_ANSWER_INVALID")])
            XCTAssertTrue(try terminal(_internal_deletePollOption(account: account, messageId: message(), opaqueIdentifier: longOption)))
            XCTAssertFalse(try terminal(_internal_deletePollOption(account: account, messageId: message(78), opaqueIdentifier: Data())))
            XCTAssertTrue(try terminal(_internal_deletePollOption(account: account, messageId: message(peer: 12), opaqueIdentifier: pollFirstOption)))
            let header = wireWords(0xac8505a5) + pollWireInputPeer(11)
            let expected: [Data] = [
                header + wireWords(77) + Data([254, 255, 0, 0]) + longOption + Data([0]),
                header + wireWords(78) + Data([0, 0, 0, 0])
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testCloseQuizSendsDefinitionCorrectIndexesSolutionAndPoliciesAndSkipsUnsupportedRows() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressablePeer(account)
            let method = "messages.editMessage"
            let questionEntities = [MessageTextEntity(range: 0 ..< 4, type: .Bold)]
            let solutionEntities = [MessageTextEntity(range: 0 ..< 3, type: .Italic)]
            let options = [option(), option(pollSecondOption, text: "Second"), option(Data([3]), text: "Third", entities: questionEntities)]
            let results = TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: .init(text: "Why", entities: solutionEntities), hasUnseenVotes: nil, canViewStats: false)
            let quiz = TelegramMediaPoll(
                pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: pollFixtureId),
                publicity: .public, kind: .quiz(multipleAnswers: true), text: "Quiz", textEntities: questionEntities, options: options,
                correctAnswers: [Data([3]), Data([99]), pollFirstOption], results: results, isClosed: false,
                deadlineTimeout: 90, deadlineDate: 8000, pollHash: Int64.min, openAnswers: true, revotingDisabled: true,
                shuffleAnswers: true, hideResultsUntilClose: true, restrictToSubscribers: true, countries: ["AE", "JP"]
            )
            let anonymous = TelegramMediaPoll(
                pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 44), publicity: .anonymous,
                kind: .poll(multipleAnswers: false), text: "Plain", textEntities: [], options: [option()],
                correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 123
            )
            try seedMessages(account, [
                (message(77), [quiz]), (message(78), [anonymous]), (message(79), [poll(id: 47, namespace: Namespaces.Media.LocalPoll)]),
                (message(80), []), (message(81, peer: 12), [quiz])
            ])
            engine.enqueue(method, [.value(pollWireUpdates()), .error("MESSAGE_EDIT_TIME_EXPIRED")])
            for id in [message(77), message(78), message(79), message(80), message(81, peer: 12), message(99)] {
                XCTAssertTrue(try terminal(_internal_requestClosePoll(postbox: account.postbox, network: account.network, stateManager: account.stateManager, messageId: id)))
            }

            let bold = wireWords(0xbd610bc9, 0, 4)
            let wireOptions: [Data] = [
                pollWireAnswer("First", option: pollFirstOption),
                pollWireAnswer("Second", option: pollSecondOption),
                pollWireAnswer("Third", option: Data([3]), entities: [bold])
            ]
            let header = wireWords(0x56a3cbbd, 1 << 14) + pollWireInputPeer(11)
            let quizHead = wireWords(77, 0x883a4108, 3, 0x966e2dbf) + wireLong(pollFixtureId) + wireWords(0x1bff)
            let quizText = pollWireTextEntities("Quiz", entities: [bold]) + wireVector(wireOptions)
            let deadlines = wireWords(90, 8000) + wireVector([pollWireText("AE"), pollWireText("JP")]) + wireLong(0)
            let solution = wireVector([wireWords(0), wireWords(2)]) + pollWireText("Why") + wireVector([wireWords(0x826f8b60, 0, 3)])
            let plainHead = wireWords(78, 0x883a4108, 0, 0x966e2dbf) + wireLong(44) + wireWords(1)
            let plainText = pollWireTextEntities("Plain") + wireVector([wireOptions[0]]) + wireLong(0)
            let expected: [Data] = [
                header + quizHead + quizText + deadlines + solution,
                header + plainHead + plainText
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    private func votePayload(_ option: Data, offset: String? = nil) -> Data {
        let base = wireWords(0xb86e380e, offset == nil ? 1 : 3) + pollWireInputPeer(11) + wireWords(77) + pollWireBytes(option)
        return base + (offset.map(pollWireText) ?? Data()) + wireWords(offset == nil ? 10 : 50)
    }

    private func pollOptionState(_ context: PollResultsContext, option: Data = pollFirstOption, matching: @escaping (PollResultsOptionState) -> Bool) throws -> PollResultsOptionState {
        let state = context.state
            |> map { $0.options[option] }
            |> filter { $0.map(matching) ?? false }
        return try XCTUnwrap(first(state))
    }

    func testVoterPagesResolveThreeWireVariantsDeduplicateAndCacheOnlyFirstPage() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "messages.getPollVotes"
            let first = wireWords(0xb6cc2d5c) + pollWirePeer(15) + pollWireBytes(pollFirstOption) + wireWords(7101)
            let second = wireWords(0x74cda504) + pollWirePeer(16) + wireWords(7102)
            let third = wireWords(0x4628f6e6) + pollWirePeer(17) + wireVector([pollWireBytes(pollFirstOption), pollWireBytes(pollSecondOption)]) + wireWords(7103)
            let missing = wireWords(0x74cda504) + pollWirePeer(99) + wireWords(7104)
            let duplicate = wireWords(0x74cda504) + pollWirePeer(15) + wireWords(7199)
            let fourth = wireWords(0x74cda504) + pollWirePeer(18) + wireWords(7105)
            let cursor = "next-🧭"
            engine.enqueue(method, [
                .value(pollWireVotesPage(count: 2, votes: [first, second, third, missing], users: [
                    pollWireUser(15, name: "First voter"), pollWireUser(16, name: "Second voter"), pollWireUser(17, name: "Third voter")
                ], next: cursor)),
                .value(pollWireVotesPage(count: 45, votes: [duplicate, fourth, missing], users: [pollWireUser(18, name: "Fourth voter")]))
            ])

            let model = poll(count: 2)
            let context = PollResultsContext(account: account, messageId: message(), poll: model)
            let initial = try pollOptionState(context) { $0.hasLoadedOnce && !$0.isLoadingMore }
            XCTAssertEqual(initial.peers.map { $0.peer.peerId }, [PeerId(15), PeerId(16), PeerId(17)])
            XCTAssertEqual(initial.peers.map(\.date), [7101, 7102, 7103])
            XCTAssertEqual(initial.count, 3)
            XCTAssertTrue(initial.canLoadMore)

            context.loadMore(optionOpaqueIdentifier: Data([99]))
            context.loadMore(optionOpaqueIdentifier: pollFirstOption)
            let complete = try pollOptionState(context) { $0.hasLoadedOnce && !$0.isLoadingMore && !$0.canLoadMore }
            XCTAssertEqual(complete.peers.map { $0.peer.peerId }, [PeerId(15), PeerId(16), PeerId(17), PeerId(18)])
            XCTAssertEqual(complete.peers.map(\.date), [7101, 7102, 7103, 7105])
            XCTAssertEqual(complete.count, 4)

            let key = CachedPollOptionResult.key(pollId: model.pollId, optionOpaqueIdentifier: pollFirstOption)
            XCTAssertEqual(key.getInt32(0), Namespaces.Media.CloudPoll)
            XCTAssertEqual(key.getInt64(4), pollFixtureId)
            XCTAssertEqual(key.getData(12, length: pollFirstOption.count), pollFirstOption)
            let cached = try XCTUnwrap(self.first(account.postbox.transaction { transaction in
                transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPollResults, key: key))?.get(CachedPollOptionResult.self)
            }))
            XCTAssertEqual(cached.peerIds, [PeerId(15), PeerId(16), PeerId(17)])
            XCTAssertEqual(cached.dates, [7101, 7102, 7103])
            XCTAssertEqual(cached.count, 2)
            let added = try self.first(account.postbox.transaction { ($0.getPeer(PeerId(18)) as? TelegramUser)?.firstName })
            XCTAssertEqual(added, "Fourth voter")
            let expected: [Data] = [votePayload(pollFirstOption), votePayload(pollFirstOption, offset: cursor)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testVoterCacheUsesMatchingCountsAndExistingPeersWhileRefreshIsPending() throws {
        try withAccount { account, _ in
            try seedUsers([11, 15], in: account)
            let warm = poll(id: 81, count: 2)
            let stale = poll(id: 82, count: 3)
            let missingPeer = poll(id: 83, count: 2)
            let values = [
                (warm.pollId, CachedPollOptionResult(peerIds: [PeerId(15)], dates: [7120], count: 2)),
                (stale.pollId, CachedPollOptionResult(peerIds: [PeerId(15)], dates: [7121], count: 2)),
                (missingPeer.pollId, CachedPollOptionResult(peerIds: [PeerId(15), PeerId(99)], dates: [7122, 7123], count: 2))
            ]
            _ = try first(account.postbox.transaction { transaction in
                for (id, cached) in values {
                    if let entry = CodableEntry(cached) {
                        let key = CachedPollOptionResult.key(pollId: id, optionOpaqueIdentifier: pollFirstOption)
                        transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPollResults, key: key), entry: entry)
                    }
                }
            })

            let warmed = PollResultsContext(account: account, messageId: message(), poll: warm)
            let pending = try pollOptionState(warmed) { $0.isLoadingMore }
            XCTAssertTrue(pending.hasLoadedOnce)
            XCTAssertTrue(pending.canLoadMore)
            XCTAssertEqual(pending.count, 2)
            XCTAssertEqual(pending.peers.map { $0.peer.peerId }, [PeerId(15)])
            XCTAssertEqual(pending.peers.map(\.date), [7120])

            for model in [stale, missingPeer] {
                let context = PollResultsContext(account: account, messageId: message(), poll: model)
                let state = try pollOptionState(context) { $0.isLoadingMore }
                XCTAssertFalse(state.hasLoadedOnce)
                XCTAssertTrue(state.canLoadMore)
                XCTAssertTrue(state.peers.isEmpty)
                XCTAssertEqual(state.count, model.results.totalVoters.map(Int.init))
            }
        }
    }

    func testVoterPaginationFailureKeepsLoadedPeersAndUnavailableChatCompletesEmpty() throws {
        try withAccount { account, engine in
            try seedUsers([11, 15], in: account)
            try seedUnaddressablePeer(account)
            let method = "messages.getPollVotes"
            let vote = wireWords(0x74cda504) + pollWirePeer(15) + wireWords(7101)
            engine.enqueue(method, [
                .value(pollWireVotesPage(count: 9, votes: [vote], next: "more")),
                .error("POLL_VOTE_REQUIRED")
            ])
            let context = PollResultsContext(account: account, messageId: message(), poll: poll())
            let intermediate = try pollOptionState(context) { $0.hasLoadedOnce && !$0.isLoadingMore }
            XCTAssertEqual(intermediate.count, 9)
            XCTAssertTrue(intermediate.canLoadMore)
            context.loadMore(optionOpaqueIdentifier: pollFirstOption)
            let stopped = try pollOptionState(context) { $0.hasLoadedOnce && !$0.isLoadingMore && !$0.canLoadMore }
            XCTAssertEqual(stopped.peers, intermediate.peers)
            XCTAssertEqual(stopped.count, 1)

            let missing = PollResultsContext(account: account, messageId: message(peer: 12), poll: poll(id: 48))
            let empty = try pollOptionState(missing) { $0.hasLoadedOnce && !$0.isLoadingMore }
            XCTAssertEqual(empty.count, 0)
            XCTAssertTrue(empty.peers.isEmpty)
            XCTAssertFalse(empty.canLoadMore)
            let expected: [Data] = [votePayload(pollFirstOption), votePayload(pollFirstOption, offset: "more")]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }
}
