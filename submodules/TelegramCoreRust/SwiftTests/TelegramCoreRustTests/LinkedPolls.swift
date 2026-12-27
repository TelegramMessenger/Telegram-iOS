#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias PollFields = [String: Any]

private func pollReader(_ encoder: PostboxEncoder) -> PostboxDecoder {
    PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
}

private func pollRecord<T: PostboxCoding>(_ fields: PollFields) throws -> T {
    let encoder = PostboxEncoder()
    for (key, value) in fields {
        switch key {
        case "textUtf8":
            encoder.encodeString(String(decoding: value as! [UInt8], as: UTF8.self), forKey: "t")
        case "pollId":
            let parts = value as! [Int64]
            let buffer = WriteBuffer()
            MediaId(namespace: Int32(parts[0]), id: parts[1]).encodeToBuffer(buffer)
            encoder.encodeBytes(buffer, forKey: "i")
        case "kn":
            let kind: TelegramMediaPollKind = try pollRecord(value as! PollFields)
            encoder.encodeObject(kind, forKey: key)
        case "rs":
            let results: TelegramMediaPollResults = try pollRecord(value as! PollFields)
            encoder.encodeObject(results, forKey: key)
        case "os":
            let options: [TelegramMediaPollOption] = try (value as! [PollFields]).map(pollRecord)
            encoder.encodeObjectArray(options, forKey: key)
        case "v":
            let voters: [TelegramMediaPollOptionVoters] = try (value as! [PollFields]).map(pollRecord)
            encoder.encodeObjectArray(voters, forKey: key)
        case "et", "te", "solent":
            let data = try JSONSerialization.data(withJSONObject: value)
            encoder.encodeObjectArray(try JSONDecoder().decode([MessageTextEntity].self, from: data), forKey: key)
        case "md", "am", "solmd":
            encoder.encodeObject(TelegramMediaUnsupported(), forKey: key)
        case "ab", "ph":
            encoder.encodeInt64(value as! Int64, forKey: key)
        case "orv", "rv":
            encoder.encodeInt64Array(value as! [Int64], forKey: key)
        case "uns", "cvs":
            encoder.encodeBool(value as! Bool, forKey: key)
        case "i":
            encoder.encodeData(Data(value as! [UInt8]), forKey: key)
        case "ca":
            encoder.encodeDataArray((value as! [[UInt8]]).map { Data($0) }, forKey: key)
        case "cnt":
            encoder.encodeStringArray(value as! [String], forKey: key)
        default:
            if let text = value as? String {
                encoder.encodeString(text, forKey: key)
            } else {
                encoder.encodeInt32(value as! Int32, forKey: key)
            }
        }
    }
    return T(decoder: pollReader(encoder))
}

private func pollEntities(_ entities: [MessageTextEntity]) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(entities))
}

private func pollOption(_ value: TelegramMediaPollOption) throws -> [Any] {
    [value.text, try pollEntities(value.entities), Array(value.opaqueIdentifier), value.media is TelegramMediaUnsupported,
     value.date as Any, value.addedBy?.toInt64() as Any]
}

private func pollVoter(_ value: TelegramMediaPollOptionVoters) -> [Any] {
    [Array(value.opaqueIdentifier), value.selected, value.count as Any, value.isCorrect, value.recentVoters.map { $0.toInt64() }]
}

private func pollResults(_ value: TelegramMediaPollResults) throws -> [Any] {
    let solution = try value.solution.map { item -> [Any] in
        [item.text, try pollEntities(item.entities), item.media is TelegramMediaUnsupported]
    }
    return [value.voters?.map(pollVoter) as Any, value.totalVoters as Any, value.recentVoters.map { $0.toInt64() },
            solution as Any, value.hasUnseenVotes as Any, value.canViewStats]
}

private func pollKind(_ kind: TelegramMediaPollKind) -> [Any] {
    switch kind {
    case .poll: return ["poll", kind.multipleAnswers]
    case .quiz: return ["quiz", kind.multipleAnswers]
    }
}

func observeLinkedPolls(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    let fields = input["fields"] as! PollFields
    let encoder = PostboxEncoder()
    let keys = input["keys"] as? [String] ?? []
    switch input["op"] as! String {
    case "option":
        let option: TelegramMediaPollOption = try pollRecord(fields)
        option.encode(encoder)
        let raw = pollReader(encoder)
        let decoded = TelegramMediaPollOption(decoder: pollReader(encoder))
        return [try pollOption(decoded), decoded == option, raw.decodeDataForKey("i").map { Array($0) } as Any,
                raw.decodeOptionalInt64ForKey("ab") as Any, raw.decodeOptionalInt32ForKey("d") as Any,
                keys.map { raw.decodeNilForKey($0) }] as [Any]
    case "voter":
        let voter: TelegramMediaPollOptionVoters = try pollRecord(fields)
        voter.encode(encoder)
        let raw = pollReader(encoder)
        return [pollVoter(TelegramMediaPollOptionVoters(decoder: pollReader(encoder))),
                keys.map { raw.decodeOptionalInt32ForKey($0) }, raw.decodeNilForKey("c"), raw.decodeInt64ArrayForKey("orv")] as [Any]
    case "results":
        let results: TelegramMediaPollResults = try pollRecord(fields)
        results.encode(encoder)
        let raw = pollReader(encoder)
        let decoded = TelegramMediaPollResults(decoder: pollReader(encoder))
        return [try pollResults(decoded), decoded == results, keys.map { raw.decodeNilForKey($0) },
                raw.decodeOptionalInt32ForKey("t") as Any, raw.decodeOptionalStringForKey("sol") as Any,
                raw.decodeOptionalBoolForKey("uns") as Any, raw.decodeOptionalBoolForKey("cvs") as Any] as [Any]
    case "kind":
        let kind: TelegramMediaPollKind = try pollRecord(fields)
        kind.encode(encoder)
        let raw = pollReader(encoder)
        return [pollKind(TelegramMediaPollKind(decoder: pollReader(encoder))), keys.map { raw.decodeOptionalInt32ForKey($0) }] as [Any]
    case "poll":
        let original: TelegramMediaPoll = try pollRecord(fields)
        var poll = original
        var output: [Any] = []
        for action in input["actions"] as! [PollFields] {
            switch action["op"] as! String {
            case "roundtrip":
                let storage = PostboxEncoder()
                poll.encode(storage)
                poll = TelegramMediaPoll(decoder: pollReader(storage))
            case "stored":
                let storage = PostboxEncoder()
                poll.encode(storage)
                let raw = pollReader(storage)
                output.append([keys.map { raw.decodeOptionalInt32ForKey($0) }, raw.decodeOptionalInt64ForKey("ph") as Any,
                               raw.decodeOptionalDataArrayForKey("ca")?.map { Array($0) } as Any, raw.decodeStringArrayForKey("cnt")] as [Any])
            case "update":
                poll = poll.withUpdatedResults(try pollRecord(action["results"] as! PollFields), min: action["min"] as! Bool)
            case "read":
                poll = poll.withoutUnreadResults()
            case "original":
                poll = original
            case "compare":
                let other: TelegramMediaPoll = try pollRecord(action["fields"] as! PollFields)
                output.append([poll == other, poll.isEqual(to: other), poll.isSemanticallyEqual(to: other),
                               poll.options == other.options, poll.results == other.results])
            case "results":
                output.append([try pollResults(poll.results), poll.peerIds.map { $0.toInt64() }] as [Any])
            case "metadata":
                output.append([
                    poll.pollId.namespace, poll.pollId.id, poll.publicity.rawValue, pollKind(poll.kind), poll.text,
                    try pollEntities(poll.textEntities), try poll.options.map(pollOption), poll.correctAnswers?.map { Array($0) } as Any,
                    poll.isClosed, poll.deadlineTimeout as Any, poll.deadlineDate as Any, poll.pollHash,
                    poll.openAnswers, poll.revotingDisabled, poll.shuffleAnswers, poll.hideResultsUntilClose,
                    poll.isCreator, poll.attachedMedia is TelegramMediaUnsupported, poll.restrictToSubscribers, poll.countries
                ] as [Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        return output
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif
