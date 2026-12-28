#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func msgPeersParse(_ value: Any?) -> Any? {
    (value as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
}

private func msgPeersPeer(_ value: Any?) -> Peer? {
    switch msgPeersParse(value) {
    case let user as Api.User: return TelegramUser(user: user)
    case let chat as Api.Chat: return parseTelegramGroupOrChannel(chat: chat)
    default: return nil
    }
}

private func msgPeersTraits(_ peer: Peer, account: PeerId) -> String {
    var result: [String] = []
    func text(_ name: String, _ value: String?) {
        if let value { result.append("\(name)=\(value)") }
    }
    func flag(_ name: String, _ value: Bool) {
        if value { result.append(name) }
    }
    let settings = ContentSettings(ignoreContentRestrictionReasons: ["ignored"], addContentRestrictionReasons: ["extra"])
    text("title", peer.debugDisplayTitle.isEmpty ? nil : peer.debugDisplayTitle)
    text("restriction", peer.restrictionText(platform: "ios", contentSettings: settings))
    text("address", peer.addressName)
    text("usernames", peer.usernames.isEmpty ? nil : peer.usernames.map { $0.username + ($0.isActive ? "+" : "") }.joined(separator: ","))
    text("editable", peer.editableUsername)
    text("letters", peer.displayLetters.isEmpty ? nil : peer.displayLetters.joined(separator: ","))
    text("small", peer.smallProfileImage.map { "\($0.dimensions.width)" })
    text("large", peer.largeProfileImage.map { "\($0.dimensions.width)" })
    flag("deleted", peer.isDeleted)
    flag("generic", peer.isGenericUser)
    flag("scam", peer.isScam)
    flag("fake", peer.isFake)
    flag("verified", peer.isVerified)
    flag("premium", peer.isPremium)
    flag("subscription", peer.isSubscription)
    flag("closeFriend", peer.isCloseFriend)
    flag("protected", peer.isCopyProtectionEnabled)
    flag("sensitive", peer.hasSensitiveContent(platform: "ios", contentSettings: settings))
    flag("forum", peer.isForum)
    flag("monoforum", peer.isMonoForum)
    flag("tabs", peer.displayForumAsTabs)
    flag("forumOrMonoforum", peer.isForumOrMonoForum)
    text("nameColor", peer.nameColor.flatMap { msgStoreDump($0) })
    flag("customColor", peer.hasCustomNameColor)
    text("verification", peer.verificationIconFileId.map { "\($0)" })
    text("profileColor", peer.profileColor.map { "\($0.rawValue)" })
    text("effectiveColor", peer.effectiveProfileColor.map { "\($0.rawValue)" })
    text("status", peer.emojiStatus.flatMap { msgStoreDump($0.content) })
    text("background", peer.backgroundEmojiId.map { "\($0)" })
    text("profileBackground", peer.profileBackgroundEmojiId.map { "\($0)" })
    flag("service", isServicePeer(peer))
    let id = peer.id
    flag("groupOrChannel", id.isGroupOrChannel)
    flag("notifications", id.isTelegramNotifications)
    flag("replies", id.isReplies)
    flag("codes", id.isVerificationCodes)
    flag("repliesOrSaved", id.isRepliesOrSavedMessages(accountPeerId: account))
    flag("import", id.isImport)
    flag("anonymous", id.isAnonymousSavedMessages)
    flag("secret", id.isSecretChat)
    return result.joined(separator: " ")
}

private func msgPeersObserve(_ peer: Peer?) -> Any {
    guard let peer else { return "-" }
    return msgStoreDump(peer) ?? "-"
}

func observeLinkedMsgPeers(_ input: [String: Any]) throws -> Any {
    let account = PeerId(1000)
    let lhs = msgPeersPeer(input["lhs"])
    switch input["op"] as! String {
    case "peer":
        guard let peer = msgPeersPeer(input["rhs"]) else { return "unparsed" }
        return [msgPeersObserve(peer), msgPeersTraits(peer, account: account)]
    case "mergeApiUser":
        guard let api = msgPeersParse(input["rhs"]) as? Api.User else { return "unparsed" }
        return msgPeersObserve(TelegramUser.merge(lhs as? TelegramUser, rhs: api))
    case "mergeUser":
        guard let rhs = msgPeersPeer(input["rhs"]) as? TelegramUser else { return "unparsed" }
        return msgPeersObserve(TelegramUser.merge(lhs: lhs as? TelegramUser, rhs: rhs))
    case "mergeApiChat":
        guard let api = msgPeersParse(input["rhs"]) as? Api.Chat else { return "unparsed" }
        return msgPeersObserve(mergeGroupOrChannel(lhs: lhs, rhs: api))
    case "mergeChannel":
        guard let rhs = msgPeersPeer(input["rhs"]) as? TelegramChannel else { return "unparsed" }
        return msgPeersObserve(mergeChannel(lhs: lhs as? TelegramChannel, rhs: rhs))
    case "mergeCommunity":
        guard let rhs = msgPeersPeer(input["rhs"]) as? TelegramCommunity else { return "unparsed" }
        return msgPeersObserve(mergeCommunity(lhs: lhs as? TelegramCommunity, rhs: rhs))
    case "verification":
        guard let api = msgPeersParse(input["rhs"]) as? Api.BotVerification else { return "unparsed" }
        return msgStoreDump(PeerVerification(apiBotVerification: api)) ?? "-"
    case "relations":
        let peers = (input["peers"] as! [Any]).compactMap(msgPeersPeer)
        var dictionary = SimpleDictionary<PeerId, Peer>()
        for peer in peers { dictionary[peer.id] = peer }
        var result: [String: Any] = [:]
        result["titles"] = peerDebugDisplayTitles(peers.map(\.id) + [PeerId(9999)], dictionary)
        result["emptyTitles"] = peerDebugDisplayTitles([Peer]())
        if let user = peers[0] as? TelegramUser {
            let secret = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(5)), creationDate: 1,
                regularPeerId: user.id, accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
            dictionary[secret.id] = secret
            result["secretTraits"] = msgPeersTraits(secret, account: account)
        }
        var rendered: [Any] = []
        var ids = peers.map(\.id)
        ids.append(PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(5)))
        ids.append(PeerId(9999))
        for id in ids {
            let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: id, namespace: 0, id: 1), globallyUniqueId: nil,
                groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: dictionary, associatedMessages: SimpleDictionary(),
                associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let renderedPeer = RenderedPeer(message: message)
            let main = messageMainPeer(EngineMessage(message))?.id
            rendered.append([
                msgStorePeer(id),
                main.map(msgStorePeer) ?? "-",
                renderedPeer.peers.map { msgStorePeer($0.0) }.sorted().joined(separator: ","),
                renderedPeer.chatMainPeer.map { msgStorePeer($0.id) } ?? "-",
                renderedPeer.chatOrMonoforumMainPeer.map { msgStorePeer($0.id) } ?? "-"
            ])
        }
        result["rendered"] = rendered
        result["wrapped"] = peers.first.map { msgStorePeer(RenderedPeer(peer: EnginePeer($0)).peerId) } ?? "-"
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
