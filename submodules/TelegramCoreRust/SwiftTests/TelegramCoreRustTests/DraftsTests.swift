import XCTest
import Postbox
@testable import TelegramCore

private typealias Draft = SynchronizeableChatInputState
private typealias Fields = [String: Any]

private func draft(_ fields: Fields) throws -> Draft {
    var raw = fields
    for key in ["messageEffectId", "m.p"] {
        if let value = fields[key] as? String, let number = Int64(value) { raw[key] = number }
    }
    return try JSONDecoder().decode(Draft.self, from: JSONSerialization.data(withJSONObject: raw))
}

private func observeDraft(_ input: Fields) throws -> Any {
    let fields = input["fields"] as? Fields ?? [:]
    switch input["op"] as! String {
    case "mediaEqual":
        func media(_ record: Fields) -> MediaDraftState {
            MediaDraftState(contentType: .init(rawValue: record["t"] as! Int32)!, timestamp: record["s"] as! Int32)
        }
        return media(fields) == media(input["other"] as! Fields)
    case "construct":
        let entities = try JSONDecoder().decode([MessageTextEntity].self, from: JSONSerialization.data(withJSONObject: fields["e"] ?? []))
        let suggestion = Draft.SuggestedPost(price: nil, timestamp: input["scheduled"] as? Int32)
        let value = Draft(replySubject: nil, text: fields["t"] as! String, entities: entities, timestamp: fields["s"] as! Int32, textSelection: nil, messageEffectId: nil, suggestedPost: suggestion)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return ["stored": encoded, "text": value.text, "entityCount": value.entities.count] as Fields
    case "pageProjection":
        let text = fields["t"] as! String
        let page = InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let value = Draft(replySubject: nil, content: .instantPage(page), timestamp: 4, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        return ["text": value.text, "entityCount": value.entities.count] as Fields
    case "modernReply":
        let id = MessageId(peerId: PeerId(Int64(input["peer"] as! String)!), namespace: input["namespace"] as! Int32, id: input["message"] as! Int32)
        let subject = EngineMessageReplySubject(messageId: id, quote: nil, innerSubject: nil)
        var merged = fields
        merged["rep"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(subject))
        guard let actual = try draft(merged).replySubject?.messageId else { return NSNull() }
        return [String(actual.peerId.toInt64()), actual.namespace, actual.id] as [Any]
    case "media":
        let data = try JSONSerialization.data(withJSONObject: fields)
        let media = try JSONDecoder().decode(MediaDraftState.self, from: data)
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(media))
    case "clear":
        let active = (input["timestamp"] as? Int32).map {
            Draft(replySubject: nil, text: "", entities: [], timestamp: $0, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        }
        let state = InternalChatInterfaceState(synchronizeableInputState: active, historyScrollMessageIndex: nil, mediaDraftState: nil, opaqueData: nil, clearedAt: input["clear"] as? Int32)
        return [state.clearedAt, state.localDraftTimestamp].map { $0.map { $0 as Any } ?? NSNull() }
    case "equal":
        return try draft(fields) == draft(input["other"] as! Fields)
    case "reply":
        guard let id = try draft(fields).replySubject?.messageId else { return NSNull() }
        return [String(id.peerId.toInt64()), id.namespace, id.id] as [Any]
    case "normalize":
        let value = try draft(fields)
        var result = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! Fields
        if let effect = value.messageEffectId { result["messageEffectId"] = String(effect) }
        return result
    default: fatalError()
    }
}

final class DraftsTests: XCTestCase {
    func testDraftFixtures() throws {
        try replay("drafts", evaluate: observeDraftFixtures)
    }

    func observeDraftFixtures(_ input: [String: Any]) throws -> Any {
        do { return try observeDraft(input) } catch { return "invalid" }
    }

    func testStructuredDraftKeepsPageAndExposesPlainFallback() throws {
        let page = InstantPage(blocks: [
            .paragraph(.bold(.plain("Title"))), .divider,
            .preformatted(text: .plain("let n = 1"), language: "swift"),
            .blockQuote(blocks: [.paragraph(.textCustomEmoji(fileId: 8, alt: "⭐"))], caption: .empty, collapsed: true)
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let value = Draft(replySubject: nil, content: .instantPage(page), timestamp: 19, textSelection: 0..<5, messageEffectId: 82, suggestedPost: nil)
        let data = try AdaptedPostboxEncoder().encode(value)
        let decoded = try AdaptedPostboxDecoder().decode(Draft.self, from: data)
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(decoded.text, "Title\nlet n = 1\n⭐")
        XCTAssertEqual(decoded.entities, [])
        XCTAssertNotEqual(decoded.content, .textEntities(text: decoded.text, entities: []))
    }

    func testModernReplyOverridesLegacyAndEncodesOnlyTheModernKey() throws {
        let id = MessageId(peerId: PeerId(4), namespace: 1, id: 39)
        let subject = EngineMessageReplySubject(messageId: id, quote: nil, innerSubject: nil)
        let rep = try JSONSerialization.jsonObject(with: JSONEncoder().encode(subject))
        let value = try draft(["rep": rep, "m.p": 7, "m.n": 0, "m.i": 6])
        XCTAssertEqual(value.replySubject, subject)
        let output = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? Fields)
        XCTAssertEqual(Set(output.keys), ["rep", "s", "t", "e"])
    }

    func testSelectionClampsToStoredInt32Bounds() throws {
        let entity = MessageTextEntity(range: 0..<2, type: .Bold)
        let value = Draft(replySubject: nil, text: "🚀", entities: [entity], timestamp: 0, textSelection: Int.min..<Int.max, messageEffectId: nil, suggestedPost: nil)
        let decoded = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded.textSelection, Int(Int32.min)..<Int(Int32.max))
        XCTAssertEqual(decoded.text, "🚀")
        XCTAssertEqual(decoded.entities, [entity])
    }

    func testMediaEqualityIncludesKindAndTimestamp() {
        let value = MediaDraftState(contentType: .video, timestamp: 12)
        XCTAssertEqual(value, MediaDraftState(contentType: .video, timestamp: 12))
        XCTAssertNotEqual(value, MediaDraftState(contentType: .audio, timestamp: 12))
        XCTAssertNotEqual(value, MediaDraftState(contentType: .video, timestamp: 13))
    }
}
