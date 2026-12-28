#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private final class CustomPlaceholderMedia: EngineCustomMedia {
    let number: Int64

    init(number: Int64) {
        self.number = number
    }

    init(decoder: PostboxDecoder) {
        self.number = decoder.decodeInt64ForKey("n", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.number, forKey: "n")
    }

    var id: MediaId? {
        MediaId(namespace: 99, id: self.number)
    }

    var peerIds: [PeerId] {
        []
    }

    func isEqual(to other: Media) -> Bool {
        (other as? CustomPlaceholderMedia)?.number == self.number
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        self.isEqual(to: other)
    }
}

private func engineMediaFixture(_ kind: String, _ n: Int32) throws -> Media {
    let wide = Int64(n)
    let resource = LocalFileMediaResource(fileId: wide)
    let peerId = PeerId(1000)
    switch kind {
    case "image":
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: wide), representations: [],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "file":
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: wide), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: 1,
            attributes: [], alternativeRepresentations: [])
    case "geo":
        return TelegramMediaMap(latitude: Double(n), longitude: 1, heading: nil, accuracyRadius: nil, venue: nil)
    case "contact":
        return TelegramMediaContact(firstName: "\(n)", lastName: "", phoneNumber: "", peerId: nil, vCardData: nil)
    case "action":
        return TelegramMediaAction(action: .gameScore(gameId: wide, score: 1))
    case "dice":
        return TelegramMediaDice(emoji: "d", value: n)
    case "expiredContent":
        return TelegramMediaExpiredContent(data: n == 1 ? .image : .file)
    case "game":
        return TelegramMediaGame(gameId: wide, accessHash: 1, name: "g", title: "t", description: "d", image: nil, file: nil)
    case "invoice":
        return TelegramMediaInvoice(title: "\(n)", description: "d", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: wide,
            startParam: "", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
    case "poll":
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: wide), publicity: .anonymous,
            kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil,
                canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    case "unsupported":
        return TelegramMediaUnsupported()
    case "webFile":
        return TelegramMediaWebFile(resource: resource, mimeType: "text/plain", size: n, attributes: [])
    case "webpage":
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: wide), content: .Pending(1, nil))
    case "story":
        return TelegramMediaStory(storyId: StoryId(peerId: peerId, id: n), isMention: false)
    case "giveaway":
        return TelegramMediaGiveaway(flags: [], channelPeerIds: [], countries: [], quantity: n, prize: .premium(months: 1), untilDate: 0,
            prizeDescription: nil)
    case "giveawayResults":
        return TelegramMediaGiveawayResults(flags: [], launchMessageId: MessageId(peerId: peerId, namespace: 0, id: 1),
            additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: n, unclaimedCount: 0, prize: .stars(amount: 1), untilDate: 0,
            prizeDescription: nil)
    case "paidContent":
        return TelegramMediaPaidContent(amount: wide, extendedMedia: [])
    case "todo":
        return TelegramMediaTodo(flags: [], text: "\(n)", textEntities: [], items: [])
    case "liveStream":
        return TelegramMediaLiveStream(call: GroupCallReference(id: wide, accessHash: 1), kind: .rtmp)
    case "widget":
        return TelegramMediaWidget(width: n, height: 1, payload: Data())
    case "custom":
        return CustomPlaceholderMedia(number: wide)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedMsgmoreMedia(_ input: [String: Any]) throws -> Any {
    let kinds = input["kinds"] as! [String]
    let cases: [[Any]] = try kinds.map { kind in
        let media = try engineMediaFixture(kind, 1)
        let engine = EngineMedia(media)
        let label = Mirror(reflecting: engine).children.first!.label!
        let id: Any = engine.id.map { [Int64($0.namespace), $0.id] as Any } ?? NSNull()
        return [label, id, engine._asMedia() === media,
            engine == EngineMedia(try engineMediaFixture(kind, 1)),
            engine == EngineMedia(try engineMediaFixture(kind, 2))] as [Any]
    }
    let all = try kinds.map { EngineMedia(try engineMediaFixture($0, 1)) }
    var equalPairs: [[Int]] = []
    for i in 0 ..< all.count {
        for j in 0 ..< all.count where all[i] == all[j] {
            equalPairs.append([i, j])
        }
    }
    return ["cases": cases, "equalPairs": equalPairs]
}
#endif
