import XCTest
import Postbox
@testable import TelegramCore

final class PollModelTests: XCTestCase {
    func testOptionCodecPreservesBytesAuthorAndTextOffsets() {
        initializeAccountManagement()
        let option = TelegramMediaPollOption(
            text: "\u{FEFF}High", entities: [MessageTextEntity(range: 1 ..< 5, type: .Bold)],
            opaqueIdentifier: Data([0, 255, 42]), media: TelegramMediaUnsupported(), date: 0,
            addedBy: PeerId(9007199254740993)
        )
        let encoder = PostboxEncoder()
        option.encode(encoder)

        let fields = decoder(for: encoder)
        XCTAssertEqual(fields.decodeDataForKey("i"), Data([0, 255, 42]))
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("ab"), 9007199254740993)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("d"), 0)

        let decoded = TelegramMediaPollOption(decoder: decoder(for: encoder))
        XCTAssertEqual(decoded.text, "\u{FEFF}High")
        XCTAssertEqual(decoded.entities, [MessageTextEntity(range: 1 ..< 5, type: .Bold)])
        XCTAssertEqual(decoded.opaqueIdentifier, Data([0, 255, 42]))
        XCTAssertEqual(decoded.date, 0)
        XCTAssertEqual(decoded.addedBy, PeerId(9007199254740993))
        XCTAssertTrue(decoded.media is TelegramMediaUnsupported)
        let withoutMedia = TelegramMediaPollOption(
            text: "\u{FEFF}High", entities: [MessageTextEntity(range: 1 ..< 5, type: .Bold)],
            opaqueIdentifier: Data([0, 255, 42]), date: 0, addedBy: PeerId(9007199254740993)
        )
        XCTAssertNotEqual(decoded, withoutMedia)
    }

    func testVoterCodecNormalizesFlagsAndKeepsMissingCount() {
        let stored = PostboxEncoder()
        stored.encodeInt32(-2, forKey: "s")
        stored.encodeData(Data([4, 0]), forKey: "i")
        stored.encodeInt32(3, forKey: "cr")
        stored.encodeInt64Array([12, 13, 12], forKey: "orv")

        let voters = TelegramMediaPollOptionVoters(decoder: decoder(for: stored))
        XCTAssertTrue(voters.selected)
        XCTAssertTrue(voters.isCorrect)
        XCTAssertNil(voters.count)
        XCTAssertEqual(voters.opaqueIdentifier, Data([4, 0]))
        XCTAssertEqual(voters.recentVoters, [PeerId(12), PeerId(13), PeerId(12)])

        let encoder = PostboxEncoder()
        voters.encode(encoder)
        let fields = decoder(for: encoder)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("s"), 1)
        XCTAssertTrue(fields.decodeNilForKey("c"))
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("cr"), 1)
        XCTAssertEqual(fields.decodeInt64ArrayForKey("orv"), [12, 13, 12])
    }

    func testMissingOptionMetadataEncodesExplicitNil() {
        let option = TelegramMediaPollOption(decoder: decoder(for: PostboxEncoder()))

        let encoder = PostboxEncoder()
        option.encode(encoder)

        XCTAssertEqual(option.text, "")
        XCTAssertEqual(option.entities, [])
        XCTAssertEqual(option.opaqueIdentifier, Data())
        XCTAssertNil(option.media)
        XCTAssertNil(option.date)
        XCTAssertNil(option.addedBy)
        let fields = decoder(for: encoder)
        XCTAssertTrue(fields.decodeNilForKey("md"))
        XCTAssertTrue(fields.decodeNilForKey("d"))
        XCTAssertTrue(fields.decodeNilForKey("ab"))
    }

    func testResultsCodecDistinguishesUnknownAndEmptyValues() {
        let absent = TelegramMediaPollResults(decoder: decoder(for: PostboxEncoder()))
        XCTAssertNil(absent.voters)
        XCTAssertNil(absent.totalVoters)
        XCTAssertNil(absent.solution)
        XCTAssertNil(absent.hasUnseenVotes)
        XCTAssertFalse(absent.canViewStats)
        let nilEncoder = PostboxEncoder()
        absent.encode(nilEncoder)
        let nilFields = decoder(for: nilEncoder)
        XCTAssertTrue(nilFields.decodeNilForKey("v"))
        XCTAssertTrue(nilFields.decodeNilForKey("t"))
        XCTAssertTrue(nilFields.decodeNilForKey("sol"))
        XCTAssertTrue(nilFields.decodeNilForKey("uns"))

        let knownEmpty = TelegramMediaPollResults(
            voters: [], totalVoters: 0, recentVoters: [], solution: .init(text: "", entities: []),
            hasUnseenVotes: false, canViewStats: true
        )
        let encoder = PostboxEncoder()
        knownEmpty.encode(encoder)
        let fields = decoder(for: encoder)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("t"), 0)
        XCTAssertEqual(fields.decodeOptionalStringForKey("sol"), "")
        XCTAssertEqual(fields.decodeOptionalBoolForKey("uns"), false)
        XCTAssertEqual(fields.decodeOptionalBoolForKey("cvs"), true)

        let decoded = TelegramMediaPollResults(decoder: decoder(for: encoder))
        XCTAssertEqual(decoded.voters, [])
        XCTAssertEqual(decoded.totalVoters, 0)
        XCTAssertEqual(decoded.solution?.text, "")
        XCTAssertEqual(decoded.hasUnseenVotes, false)
        XCTAssertTrue(decoded.canViewStats)
        XCTAssertNotEqual(decoded, absent)
    }

    func testKindCodecUsesIndependentKindAndMultipleAnswerFields() {
        let variants: [(TelegramMediaPollKind, Int32, Int32)] = [
            (.poll(multipleAnswers: false), 0, 0), (.poll(multipleAnswers: true), 0, 1),
            (.quiz(multipleAnswers: false), 1, 0), (.quiz(multipleAnswers: true), 1, 1)
        ]
        for (kind, tag, multipleAnswers) in variants {
            let encoder = PostboxEncoder()
            kind.encode(encoder)

            let fields = decoder(for: encoder)
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("_v"), tag)
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("m"), multipleAnswers)
            let decoded = TelegramMediaPollKind(decoder: decoder(for: encoder))
            XCTAssertEqual(decoded, kind)
            XCTAssertEqual(decoded.multipleAnswers, multipleAnswers == 1)
        }
    }

    func testPollCodecPreservesQuizAndPublishingFields() throws {
        initializeAccountManagement()
        let answer = Data([7, 0, 255])
        let option = TelegramMediaPollOption(text: "First", entities: [], opaqueIdentifier: answer, date: nil, addedBy: PeerId(18))
        let votes = TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: answer, count: 0, isCorrect: true, recentVoters: [PeerId(17)])
        let results = TelegramMediaPollResults(
            voters: [votes], totalVoters: 6, recentVoters: [PeerId(16), PeerId(17)],
            solution: .init(text: "Why", entities: [MessageTextEntity(range: 0 ..< 3, type: .Italic)], media: TelegramMediaUnsupported()),
            hasUnseenVotes: true, canViewStats: true
        )
        let poll = TelegramMediaPoll(
            pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 9007199254740995),
            publicity: .public, kind: .quiz(multipleAnswers: true), text: "Question",
            textEntities: [MessageTextEntity(range: 0 ..< 8, type: .Bold)], options: [option], correctAnswers: [answer],
            results: results, isClosed: true, deadlineTimeout: 90, deadlineDate: 1234, pollHash: Int64.min,
            openAnswers: true, revotingDisabled: true, shuffleAnswers: true, hideResultsUntilClose: true,
            isCreator: true, attachedMedia: TelegramMediaUnsupported(), restrictToSubscribers: true, countries: ["AE", "JP"]
        )

        let encoder = PostboxEncoder()
        poll.encode(encoder)
        let fields = decoder(for: encoder)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("pb"), 1)
        XCTAssertEqual(fields.decodeOptionalDataArrayForKey("ca"), [Data([7, 0, 255])])
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("ic"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("dt"), 90)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("dd"), 1234)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("ph"), Int64.min)
        for flag in ["oa", "rd", "sa", "hr", "cr", "sub"] {
            XCTAssertEqual(fields.decodeOptionalInt32ForKey(flag), 1, flag)
        }
        XCTAssertEqual(fields.decodeStringArrayForKey("cnt"), ["AE", "JP"])

        let decoded = TelegramMediaPoll(decoder: decoder(for: encoder))
        XCTAssertEqual(decoded.id, MediaId(namespace: Namespaces.Media.CloudPoll, id: 9007199254740995))
        XCTAssertEqual(decoded.kind, .quiz(multipleAnswers: true))
        XCTAssertEqual(decoded.text, "Question")
        XCTAssertEqual(decoded.textEntities, [MessageTextEntity(range: 0 ..< 8, type: .Bold)])
        XCTAssertEqual(try XCTUnwrap(decoded.options.first).text, "First")
        XCTAssertEqual(try XCTUnwrap(decoded.results.voters?.first).count, 0)
        XCTAssertEqual(decoded.results.solution?.text, "Why")
        XCTAssertTrue(decoded.results.solution?.media is TelegramMediaUnsupported)
        XCTAssertTrue(decoded.attachedMedia is TelegramMediaUnsupported)
        XCTAssertEqual(decoded.peerIds, [PeerId(16), PeerId(17), PeerId(17), PeerId(18)])
        XCTAssertTrue(decoded.isSemanticallyEqual(to: poll))
    }

    func testLegacyPollDefaultsAndKeepsExplicitEmptyCorrectAnswers() {
        let stored = PostboxEncoder()
        stored.encodeInt32(Int32.max, forKey: "pb")
        stored.encodeDataArray([], forKey: "ca")

        let decoded = TelegramMediaPoll(decoder: decoder(for: stored))

        XCTAssertEqual(decoded.pollId, MediaId(namespace: Namespaces.Media.LocalPoll, id: 0))
        XCTAssertEqual(decoded.publicity, .anonymous)
        XCTAssertEqual(decoded.kind, .poll(multipleAnswers: false))
        XCTAssertEqual(decoded.correctAnswers, [])
        XCTAssertNil(decoded.results.voters)
        XCTAssertNil(decoded.results.hasUnseenVotes)
        XCTAssertNil(decoded.deadlineTimeout)
        XCTAssertNil(decoded.deadlineDate)
        XCTAssertFalse(decoded.openAnswers)
        XCTAssertEqual(decoded.countries, [])
        XCTAssertNil(TelegramMediaPoll(decoder: decoder(for: PostboxEncoder())).correctAnswers)
    }

    func testMinimalUpdateFollowsOpaqueIDsAndKeepsLocalSelection() {
        let first = Data([1])
        let second = Data([2])
        let third = Data([3])
        let current = TelegramMediaPollResults(
            voters: [
                .init(selected: true, opaqueIdentifier: first, count: 5, isCorrect: false),
                .init(selected: false, opaqueIdentifier: second, count: 4, isCorrect: true)
            ], totalVoters: 9, recentVoters: [PeerId(10)], solution: .init(text: "Keep", entities: []),
            hasUnseenVotes: true, canViewStats: false
        )
        let incoming = TelegramMediaPollResults(
            voters: [
                .init(selected: false, opaqueIdentifier: second, count: 6, isCorrect: false, recentVoters: [PeerId(13)]),
                .init(selected: false, opaqueIdentifier: first, count: 7, isCorrect: true),
                .init(selected: true, opaqueIdentifier: third, count: nil, isCorrect: false)
            ], totalVoters: 13, recentVoters: [PeerId(12)], solution: nil, hasUnseenVotes: nil, canViewStats: true
        )
        let poll = makePoll(results: current)

        let updated = poll.withUpdatedResults(incoming, min: true)

        XCTAssertEqual(updated.results.voters?.map(\.opaqueIdentifier), [second, first, third])
        XCTAssertEqual(updated.results.voters?.map(\.selected), [false, true, false])
        XCTAssertEqual(updated.results.voters?.map(\.isCorrect), [true, true, false])
        XCTAssertEqual(updated.results.voters?.map(\.count), [6, 7, nil])
        XCTAssertEqual(updated.peerIds, [PeerId(12), PeerId(13)])
        XCTAssertEqual(updated.results.totalVoters, 13)
        XCTAssertEqual(updated.results.solution?.text, "Keep")
        XCTAssertEqual(updated.results.hasUnseenVotes, true)
        XCTAssertTrue(updated.results.canViewStats)
        XCTAssertEqual(poll.results.totalVoters, 9)
    }

    func testUpdatesDistinguishMissingAndEmptyVotersAndClearUnreadState() {
        let vote = TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: Data([1]), count: 4, isCorrect: true)
        let current = TelegramMediaPollResults(voters: [vote], totalVoters: 4, recentVoters: [PeerId(20)], solution: nil, hasUnseenVotes: true, canViewStats: true)
        let missing = TelegramMediaPollResults(voters: nil, totalVoters: 7, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
        let empty = TelegramMediaPollResults(voters: [], totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false)
        let poll = makePoll(results: current)

        let retained = poll.withUpdatedResults(missing, min: true)
        let cleared = poll.withUpdatedResults(empty, min: true)
        let replaced = poll.withUpdatedResults(missing, min: false)
        let populated = replaced.withUpdatedResults(current, min: true)
        let read = poll.withoutUnreadResults()

        XCTAssertEqual(retained.results.voters, [vote])
        XCTAssertEqual(retained.results.totalVoters, 7)
        XCTAssertEqual(retained.results.hasUnseenVotes, true)
        XCTAssertEqual(cleared.results.voters, [])
        XCTAssertEqual(cleared.results.hasUnseenVotes, false)
        XCTAssertNil(replaced.results.voters)
        XCTAssertNil(replaced.results.hasUnseenVotes)
        XCTAssertEqual(populated.results.voters, [vote])
        XCTAssertEqual(populated.results.hasUnseenVotes, true)
        XCTAssertEqual(read.results.hasUnseenVotes, false)
        XCTAssertEqual(read.results.voters, [vote])
        XCTAssertEqual(read.peerIds, [PeerId(20)])
        XCTAssertTrue(read.results.canViewStats)
        XCTAssertEqual(poll.results.hasUnseenVotes, true)
    }

    private func decoder(for encoder: PostboxEncoder) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    private func makePoll(results: TelegramMediaPollResults) -> TelegramMediaPoll {
        TelegramMediaPoll(
            pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 99),
            publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Question",
            textEntities: [], options: [], correctAnswers: nil, results: results,
            isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0
        )
    }
}
