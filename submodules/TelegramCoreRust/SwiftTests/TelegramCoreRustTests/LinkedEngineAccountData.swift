#if RUST_REFERENCE
import Foundation
import Postbox
import SimBindRules
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func outcome<T, E>(_ signal: Signal<T, E>, seconds: TimeInterval = 5, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: seconds) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func pause(_ seconds: TimeInterval) {
    _ = XCTWaiter.wait(for: [XCTestExpectation(description: "pause")], timeout: seconds)
}

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func file(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
        immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 1, attributes: [], alternativeRepresentations: [])
}

private func starGift(_ fields: [String: Any]) -> StarGift.UniqueGift {
    var attributes: [StarGift.UniqueGift.Attribute] = []
    if let model = fields["model"] as? Int64 {
        attributes.append(.model(name: "Model", file: file(model), rarity: .permille(1), crafted: false))
    }
    if let pattern = fields["pattern"] as? Int64 {
        attributes.append(.pattern(name: "Pattern", file: file(pattern), rarity: .rare))
    }
    if let colors = fields["colors"] as? [Int32] {
        attributes.append(.backdrop(name: "Backdrop", id: 1, innerColor: colors[0], outerColor: colors[1], patternColor: colors[2], textColor: colors[3], rarity: .epic))
    }
    attributes.append(.originalInfo(senderPeerId: nil, recipientPeerId: PeerId(1000), date: 1, text: nil, entities: nil))
    return StarGift.UniqueGift(id: fields["id"] as! Int64, giftId: 1, title: fields["title"] as! String, number: 1, slug: fields["slug"] as! String,
        owner: nil, attributes: attributes, availability: .init(issued: 1, total: 2), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false,
        releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil,
        hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
}

private func color(_ value: PeerColor?) -> Any {
    guard let value else { return NSNull() }
    switch value {
    case let .preset(color): return ["preset", color.rawValue] as [Any]
    case let .collectible(color): return ["collectible", color.collectibleId] as [Any]
    }
}

private func status(_ value: PeerEmojiStatus?) -> Any {
    guard let value else { return NSNull() }
    switch value.content {
    case let .emoji(fileId): return ["emoji", fileId, opt(value.expirationDate)] as [Any]
    case let .starGift(id, fileId, title, slug, patternFileId, innerColor, outerColor, patternColor, textColor):
        return ["gift", id, fileId, title, slug, patternFileId, innerColor, outerColor, patternColor, textColor, opt(value.expirationDate)] as [Any]
    }
}

private func birthday(_ value: TelegramBirthday?) -> Any {
    guard let value else { return NSNull() }
    return [value.day, value.month, opt(value.year)] as [Any]
}

private func apply(_ a: [Any], account: Account, engine: ScriptedEngine, data: TelegramEngine.AccountData, host: OfflineAccountCase) throws -> Any {
    let me = account.peerId
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "self":
        let user = host.fixtureUser(me.toInt64())
        return try write { updatePeersCustom(transaction: $0, peers: [user], update: { _, updated in updated }) }
    case "peers":
        let users = (a[1] as! [Int64]).map(host.fixtureUser)
        return try write { updatePeersCustom(transaction: $0, peers: users, update: { _, updated in updated }) }
    case "cache":
        return try write { $0.updatePeerCachedData(peerIds: [me], update: { _, _ in CachedUserData().withUpdatedAbout("Old") }) }
    case "user":
        return try read { transaction in
            guard let user = transaction.getPeer(me) as? TelegramUser else { return NSNull() }
            return [opt(user.firstName), opt(user.lastName), color(user.nameColor), opt(user.backgroundEmojiId),
                    opt(user.profileColor?.rawValue), opt(user.profileBackgroundEmojiId), status(user.emojiStatus)] as [Any]
        }
    case "cached":
        return try read { transaction in
            guard let cached = transaction.getPeerCachedData(peerId: me) as? CachedUserData else { return NSNull() }
            let hours: Any = opt(cached.businessHours.map { [$0.timezoneId, $0.weeklyTimeIntervals.map { [$0.startMinute, $0.endMinute] }] as [Any] })
            let location: Any = opt(cached.businessLocation.map { [$0.address, opt($0.coordinates.map { [$0.latitude, $0.longitude] })] as [Any] })
            return [opt(cached.about), birthday(cached.birthday), hours, location, cached.flags.contains(.adsEnabled)] as [Any]
        }
    case "updateProfile":
        return outcome(data.updateProfile(firstName: a[1] as? String, lastName: a[2] as? String, about: a[3] as? String)) { _ in "value" }
    case "peerName":
        return outcome(data.updateAccountPeerName(firstName: a[1] as! String, lastName: a[2] as! String)) { _ in "value" }
    case "about":
        return outcome(data.updateAbout(about: a[1] as? String)) { _ in "value" }
    case "preset", "collectible":
        let nameColor: UpdateNameColor
        if a[0] as! String == "preset" {
            nameColor = .preset(color: PeerNameColor(rawValue: a[1] as! Int32), backgroundEmojiId: a[2] as? Int64)
        } else {
            nameColor = .collectible(PeerCollectibleColor(collectibleId: a[1] as! Int64, giftEmojiFileId: 2, backgroundEmojiId: a[2] as! Int64,
                accentColor: 3, colors: [4], darkAccentColor: nil, darkColors: nil))
        }
        return outcome(data.updateNameColorAndEmoji(nameColor: nameColor, profileColor: (a[3] as? Int32).map { PeerNameColor(rawValue: $0) },
            profileBackgroundEmojiId: a[4] as? Int64)) { _ in "value" }
    case "birthday":
        let value = (a[1] as? [Any]).map { TelegramBirthday(day: $0[0] as! Int32, month: $0[1] as! Int32, year: $0[2] as? Int32) }
        return outcome(data.updateBirthday(birthday: value)) { _ in "value" }
    case "contactBirthdays":
        let received = Atomic<[Any]>(value: [])
        var result = outcome(synchronizeContactBirthdaysOnce(postbox: account.postbox, network: account.network, accountPeerId: me, apply: { values in
            _ = received.modify { $0 + [values.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { [$0.key.toInt64(), birthday($0.value)] as [Any] }] }
        })) { String(describing: $0) }
        result.append(received.with { $0 })
        return result
    case "managedBirthdays":
        let disposable = managedContactBirthdays(stateManager: account.stateManager).start()
        defer { disposable.dispose() }
        let ready = account.stateManager.contactBirthdays |> filter { !$0.isEmpty }
        let values = try host.first(ready)
        return values.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { [$0.key.toInt64(), birthday($0.value)] as [Any] }
    case "emoji":
        let media = (a[1] as? Int64).map(file)
        if a[3] as! Bool {
            return outcome(data.setEmojiStatusWithResult(file: media, expirationDate: a[2] as? Int32)) { _ in "value" }
        }
        return outcome(data.setEmojiStatus(file: media, expirationDate: a[2] as? Int32)) { _ in "value" }
    case "gift":
        let gift = starGift(a[1] as! [String: Any])
        if a[3] as! Bool {
            return outcome(data.setStarGiftStatusWithResult(starGift: gift, expirationDate: a[2] as? Int32)) { _ in "value" }
        }
        return outcome(data.setStarGiftStatus(starGift: gift, expirationDate: a[2] as? Int32)) { _ in "value" }
    case "recentStatus":
        return try read { transaction in
            transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStatusEmoji).map { RecentMediaItemId($0.id).mediaId.id }
        }
    case "storedFiles":
        let ids = a[1] as! [Int64]
        return try read { transaction in ids.map { transaction.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: $0)) != nil } }
    case "hours":
        let value = (a[1] as? [Any]).map { fields in
            TelegramBusinessHours(timezoneId: fields[0] as! String, weeklyTimeIntervals: (fields[1] as! [[Int]]).map {
                TelegramBusinessHours.WorkingTimeInterval(startMinute: $0[0], endMinute: $0[1])
            })
        }
        return outcome(data.updateAccountBusinessHours(businessHours: value)) { _ in "value" }
    case "location":
        let value = (a[1] as? [Any]).map { fields in
            TelegramBusinessLocation(address: fields[0] as! String, coordinates: (fields[1] as? [Double]).map { .init(latitude: $0[0], longitude: $0[1]) })
        }
        return outcome(data.updateAccountBusinessLocation(businessLocation: value)) { _ in "value" }
    case "ads":
        return outcome(data.updateAdMessagesEnabled(enabled: a[1] as! Bool)) { _ in "value" }
    case "config":
        return outcome(data.refreshedAppConfiguration()) { configuration in
            [configuration.hash, opt(configuration.data?["fixture_value"] as? Double), opt(configuration.data?["sim_bind_enabled"] as? Bool)] as [Any]
        }
    case "switches":
        return try host.first(data.simBindSwitches() |> map { [$0.uiEnabled, $0.nativeEnabled] as [Any] })
    case "simState":
        let value = try host.first(data.simBindState())
        return opt(value.map { [$0.bound, $0.primary, $0.weak, opt($0.untilDate), $0.required, $0.restricted, $0.limited, opt($0.prompt?.rawValue)] as [Any] })
    case "saveSimState":
        let fields = a[1] as! [Any]
        let state = SimBindState(bound: fields[0] as! Bool, primary: fields[1] as! Bool, weak: fields[2] as! Bool, untilDate: fields[3] as? Int32,
            required: fields[4] as! Bool, restricted: fields[5] as! Bool, limited: fields[6] as! Bool, prompt: nil, nextCheck: 5, lastSeq: 9)
        return try host.terminal(saveSimBindState(postbox: account.postbox, state: state, receivedAt: 1))
    case "simInert":
        var result: [Any] = []
        data.simBindPromptShown()
        data.startSimBindReport(allow: true)
        data.startSimBindNative(fallBackToSms: true)
        data.startSimBindOutbound()
        data.reopenSimBindComposer()
        data.simBindComposerFinished(presentationId: 1, sent: true)
        data.requestSimBindCode()
        data.confirmSimBindCode("1")
        data.cancelSimBindFlow()
        result.append(outcome(data.reportSimStatusForPush()) { _ in "value" })
        result.append(outcome(data.simBindProgress()) { $0 == EngineSimBindProgress() })
        result.append(outcome(data.simBindLimitedEvents(), seconds: 0.3) { _ in "value" })
        result.append(try host.first(data.simBindDiagnosticsQueueLength()))
        return result
    case "appLog":
        let now = Date().timeIntervalSince1970
        data.addAppLogEvent(time: 5, type: "ancient")
        data.addAppLogEvent(time: now, type: "plain")
        pause(0.2)
        data.addAppLogEvent(time: now, type: "number", data: .number(2))
        pause(0.2)
        data.addAppLogEvent(time: now, type: "about", peerId: PeerId(55), data: .string("s"))
        pause(0.2)
        let context = data.createAppLogEventContext()
        data.addAppLogEvent(time: Date().timeIntervalSince1970, type: "scoped", data: .bool(true), context: context)
        pause(0.5)
        return try read { transaction in
            var events: [Any] = []
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents) { entry in
                if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case let .add(time, type, peerId, value) = operation.content {
                    events.append([type, abs(time - now) < 60, opt(peerId?.toInt64()), String(describing: value), operation.collectionId == context.identifier] as [Any])
                }
                return true
            }
            return events
        }
    case "colorsObserved":
        return try host.first(data.observeAvailableColorOptions(scope: .replies)).options.count
    case "updatePhoto":
        return outcome(data.updateAccountPhoto(resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: { _, _ in .single([:]) })) { _ in "value" }
    case "fallbackPhoto":
        return outcome(data.updateFallbackPhoto(resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: { _, _ in .single([:]) })) { _ in "value" }
    case "removePhoto":
        return outcome(data.removeAccountPhoto(reference: nil)) { _ in "value" }
    case "removeFallback":
        return outcome(data.removeFallbackPhoto(reference: nil)) { _ in "value" }
    case "existingPhoto":
        let reference = TelegramMediaImageReference.cloud(imageId: a[1] as! Int64, accessHash: 2, fileReference: Data([3]))
        return outcome(data.updatePeerPhotoExisting(reference: reference)) { opt($0?.imageId.id) }
    case "shortcuts":
        var result: [Any] = []
        data.editMessageShortcut(id: 1, shortcut: "hi")
        let completed = XCTestExpectation(description: "reordered")
        data.reorderMessageShortcuts(ids: [2, 1], completion: { completed.fulfill() })
        result.append(XCTWaiter.wait(for: [completed], timeout: 5) == .completed)
        data.deleteMessageShortcuts(ids: [3])
        data.sendMessageShortcut(peerId: PeerId(999), id: 4)
        result.append(try host.first(data.shortcutMessageList(onlyRemote: true)).items.count)
        result.append(try host.first(data.cachedTimeZoneList()) == nil)
        return result
    case "keepShortcuts":
        let first = data.keepShortcutMessageListUpdated().start()
        let second = data.keepCachedTimeZoneListUpdated().start()
        defer { first.dispose(); second.dispose() }
        let deadline = Date().addingTimeInterval(5)
        while (engine.payloads("messages.getQuickReplies").isEmpty || engine.payloads("help.getTimezonesList").isEmpty) && Date() < deadline {
            pause(0.02)
        }
        return true
    case "business":
        return [
            outcome(data.updateBusinessGreetingMessage(greetingMessage: nil)) { _ in "value" },
            outcome(data.updateBusinessAwayMessage(awayMessage: nil)) { _ in "value" },
            outcome(data.setAccountConnectedBot(bot: nil)) { _ in "value" },
            outcome(data.updateBusinessIntro(intro: nil)) { _ in "value" },
            outcome(data.createBusinessChatLink(message: "m", entities: [], title: nil)) { _ in "value" },
            outcome(data.editBusinessChatLink(url: "u", message: "m", entities: [], title: "t")) { _ in "value" },
            outcome(data.deleteBusinessChatLink(url: "u")) { _ in "value" },
            outcome(data.refreshBusinessChatLinks()) { _ in "value" },
            outcome(data.updatePersonalChannel(personalChannel: nil)) { _ in "value" },
        ] as [Any]
    case "wait":
        let method = a[1] as! String
        let count = a[2] as! Int
        let deadline = Date().addingTimeInterval(5)
        while engine.payloads(method).count < count && Date() < deadline {
            pause(0.02)
        }
        return engine.payloads(method).count
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineAccountData(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let data = TelegramEngine(account: account).accountData
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            trace.append(try apply(a, account: account, engine: engine, data: data, host: host))
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
