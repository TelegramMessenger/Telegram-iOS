#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedBytes(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedMediaFacts(_ media: Media) -> [String: Any] {
    [
        "id": linkedDump(media.id as Any),
        "peerIds": media.peerIds.map(linkedDump),
        "foreign": media.isEqual(to: TelegramMediaUnsupported()),
        "self": [media.isEqual(to: media), media.isSemanticallyEqual(to: media)],
        "updates": media.isLikelyToBeUpdated()
    ]
}

private func linkedMedia<T: Media>(_ type: T.Type, _ extra: @escaping (T) -> [String: Any] = { _ in [:] }) -> LinkedCodec {
    linkedPostbox(T.self).probing { (value: T) -> Any in
        linkedMediaFacts(value).merging(extra(value), uniquingKeysWith: { $1 })
    }
}

private var linkedMediaItemTypes: [String: LinkedCodec] {
    [
        "story": linkedMedia(TelegramMediaStory.self) { ["storyIds": $0.storyIds.map(linkedDump)] },
        "live": linkedMedia(TelegramMediaLiveStream.self),
        "paid": linkedMedia(TelegramMediaPaidContent.self),
        "extended": linkedPostbox(TelegramExtendedMedia.self),
        "dice": linkedMedia(TelegramMediaDice.self),
        "webfile": linkedMedia(TelegramMediaWebFile.self) {
            ["dimensions": linkedDump($0.dimensions as Any), "duration": linkedDump($0.duration as Any)]
        },
        "game": linkedMedia(TelegramMediaGame.self),
        "giveaway": linkedMedia(TelegramMediaGiveaway.self),
        "invoice": linkedMedia(TelegramMediaInvoice.self),
        "map": linkedMedia(TelegramMediaMap.self),
        "venue": linkedPostbox(MapVenue.self),
        "address": linkedPostbox(MapGeoAddress.self),
        "todo": linkedMedia(TelegramMediaTodo.self),
        "task": linkedPostbox(TelegramMediaTodo.Item.self),
        "completion": linkedPostbox(TelegramMediaTodo.Completion.self),
        "widget": linkedMedia(TelegramMediaWidget.self) { widget in
            [
                "html": linkedDump(widget.html() as Any),
                "forwarded": linkedBytes(widget.forwardedCopy()),
                "inverted": linkedBytes(widget.withUpdatedCaptionInversion(true))
            ]
        }
    ]
}

private func linkedRebuilt<T: PostboxCoding & Equatable>(_ records: [Data], _ copy: (T) -> T) -> [Any] {
    let value = T(decoder: linkedDecoder(records[0]))
    let other = T(decoder: linkedDecoder(records[1]))
    let rebuilt = copy(value)
    return [linkedBytes(rebuilt), value == rebuilt, value == other]
}

private func linkedRebuiltItem(_ type: String, _ records: [Data]) throws -> Any {
    switch type {
    case "dice":
        return linkedRebuilt(records) { (value: TelegramMediaDice) in
            TelegramMediaDice(emoji: value.emoji, tonAmount: value.tonAmount, value: value.value, gameOutcome: value.gameOutcome)
        }
    case "game":
        return linkedRebuilt(records) { (value: TelegramMediaGame) in
            TelegramMediaGame(gameId: value.gameId, accessHash: value.accessHash, name: value.name, title: value.title, description: value.description, image: value.image, file: value.file)
        }
    case "giveaway":
        return linkedRebuilt(records) { (value: TelegramMediaGiveaway) in
            TelegramMediaGiveaway(flags: value.flags, channelPeerIds: value.channelPeerIds, countries: value.countries, quantity: value.quantity, prize: value.prize, untilDate: value.untilDate, prizeDescription: value.prizeDescription)
        }
    case "invoice":
        return linkedRebuilt(records) { (value: TelegramMediaInvoice) in
            TelegramMediaInvoice(title: value.title, description: value.description, photo: value.photo, receiptMessageId: value.receiptMessageId, currency: value.currency, totalAmount: value.totalAmount, startParam: value.startParam, extendedMedia: value.extendedMedia, subscriptionPeriod: value.subscriptionPeriod, flags: value.flags, version: value.version)
        }
    case "live":
        return linkedRebuilt(records) { (value: TelegramMediaLiveStream) in
            TelegramMediaLiveStream(call: value.call, kind: value.kind)
        }
    case "paid":
        return linkedRebuilt(records) { (value: TelegramMediaPaidContent) in
            TelegramMediaPaidContent(amount: value.amount, extendedMedia: value.extendedMedia)
        }
    case "story":
        return linkedRebuilt(records) { (value: TelegramMediaStory) in
            TelegramMediaStory(storyId: value.storyId, isMention: value.isMention)
        }
    case "address":
        return linkedRebuilt(records) { (value: MapGeoAddress) in
            MapGeoAddress(country: value.country, state: value.state, city: value.city, street: value.street)
        }
    case "map":
        return linkedRebuilt(records) { (value: TelegramMediaMap) in
            TelegramMediaMap(latitude: value.latitude, longitude: value.longitude, heading: value.heading, accuracyRadius: value.accuracyRadius, venue: value.venue, address: value.address, liveBroadcastingTimeout: value.liveBroadcastingTimeout, liveProximityNotificationRadius: value.liveProximityNotificationRadius)
        }
    case "completion":
        return linkedRebuilt(records) { (value: TelegramMediaTodo.Completion) in
            TelegramMediaTodo.Completion(id: value.id, date: value.date, completedBy: value.completedBy)
        } + [TelegramMediaTodo.Flags().rawValue]
    case "webfile":
        return linkedRebuilt(records) { (value: TelegramMediaWebFile) in
            TelegramMediaWebFile(resource: value.resource, mimeType: value.mimeType, size: value.size, attributes: value.attributes)
        }
    case "widget":
        return linkedRebuilt(records) { (value: TelegramMediaWidget) in
            TelegramMediaWidget(width: value.width, height: value.height, payload: value.payload, isCopy: value.isCopy, canQuery: value.canQuery, backgroundQuery: value.backgroundQuery, chatData: value.chatData, publicData: value.publicData, publicDataHash: value.publicDataHash, widgetId: value.widgetId, invertMedia: value.invertMedia)
        }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func linkedMediaItemsMade(_ input: [String: Any]) throws -> Any {
    let records = (input["records"] as! [String]).map(linkedData)
    switch input["made"] as! String {
    case "rebuilt":
        return try linkedRebuiltItem(input["type"] as! String, records)
    case "todo":
        let todo = TelegramMediaTodo(decoder: linkedDecoder(records[0]))
        let other = TelegramMediaTodo(decoder: linkedDecoder(records[1]))
        return [
            linkedBytes(todo.withUpdated(items: other.items)),
            linkedBytes(todo.withUpdated(completions: other.completions))
        ]
    case "paid":
        let paid = TelegramMediaPaidContent(decoder: linkedDecoder(records[0]))
        let other = TelegramMediaPaidContent(decoder: linkedDecoder(records[1]))
        return linkedBytes(paid.withUpdatedExtendedMedia(other.extendedMedia))
    case "invoice":
        let invoice = TelegramMediaInvoice(decoder: linkedDecoder(records[0]))
        return linkedBytes(invoice.withUpdatedExtendedMedia(TelegramExtendedMedia(decoder: linkedDecoder(records[1]))))
    case "html":
        let widgets = (input["texts"] as! [String]).map { TelegramMediaWidget(html: $0, width: 3, height: 4)! }
        return widgets.map { widget -> [String: Any] in
            [
                "header": linkedHex(widget.payload.prefix(2)),
                "html": linkedDump(widget.html() as Any),
                "size": [widget.width, widget.height]
            ]
        }
    case "webfile":
        let file = TelegramMediaWebFile(decoder: linkedDecoder(records[0]))
        let data = try JSONEncoder().encode(file)
        let decoded = try JSONDecoder().decode(TelegramMediaWebFile.self, from: data)
        let foreign = try JSONSerialization.data(withJSONObject: ["data": records[1].base64EncodedString()])
        return [
            "json": linkedHex(data),
            "back": linkedBytes(decoded),
            "foreign": (try? JSONDecoder().decode(TelegramMediaWebFile.self, from: foreign)) == nil
        ] as [String: Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedCodecMediaItems(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if input["made"] != nil {
        return try linkedMediaItemsMade(input)
    }
    return try linkedCodecRun(input, linkedMediaItemTypes)
}
#endif
