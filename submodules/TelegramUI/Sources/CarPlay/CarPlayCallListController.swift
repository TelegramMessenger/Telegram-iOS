import Foundation
import UIKit
import CarPlay
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import LocalizedPeerData
import TelegramStringFormatting

/// The Calls tab of the CarPlay scene: the active account's recent one-to-one calls, grouped as
/// the app's own call list groups them. Picking one calls that peer back as a voice call; the
/// call runs through CallKit, which is what puts it on the car's screen.
///
/// Conference calls and deleted accounts are left out: there is no one to call back.
///
/// From iOS 26 the calls are cards (`CPListImageRowItemCondensedElement`: avatar, name, the call's
/// kind and time, a direction icon), all in one `CPListImageRowItem` that wraps them onto as many
/// lines as it needs. CarPlay lays that out as a grid (two columns on a wide screen) with tight
/// spacing; a row item per card left a list cell's gap between every two. Before iOS 26, a call
/// is a plain row with the time on the right.
final class CarPlayCallListController {
    private struct Row: Equatable {
        let id: EngineMessage.Id
        let peer: EnginePeer
        let title: String
        /// Only a missed call says what it was; the direction icon tells the rest.
        let detail: String?
        let timestamp: Int32
        let isOutgoing: Bool
        let isVideo: Bool
    }

    /// One call: a card element from iOS 26, a plain row before.
    private final class Item {
        let plainItem: CPListItem?
        /// A `CPListImageRowItemCondensedElement`, from iOS 26.
        let cardElement: AnyObject?

        private var time: String?
        private var image: UIImage?

        init(row: Row, image: UIImage?, placeholderImage: UIImage, action: @escaping () -> Void) {
            self.image = image
            if #available(iOS 26.0, *) {
                self.cardElement = CPListImageRowItemCondensedElement(image: image ?? placeholderImage, imageShape: .circular, title: row.title, subtitle: row.detail, accessorySymbolName: Item.symbolName(row: row))
                self.plainItem = nil
            } else {
                let item = CPListItem(text: row.title, detailText: row.detail, image: image)
                item.handler = { _, completion in
                    action()
                    completion()
                }
                self.plainItem = item
                self.cardElement = nil
            }
        }

        private static func symbolName(row: Row) -> String {
            if row.isVideo {
                return row.isOutgoing ? "arrow.up.right.video" : "arrow.down.left.video"
            } else {
                return row.isOutgoing ? "phone.arrow.up.right" : "phone.arrow.down.left"
            }
        }

        /// The time goes after the call's kind on a card, and on the right of a plain row: a plain
        /// row has no trailing text, so there it is drawn as the accessory image. Returns whether a
        /// card changed (its row item shows that once its elements are assigned again).
        func update(row: Row, time: String, timeImage: (String) -> UIImage) -> Bool {
            var cardChanged = false
            if #available(iOS 26.0, *), let element = self.cardElement as? CPListImageRowItemCondensedElement {
                let subtitle = row.detail.map { "\($0) · \(time)" } ?? time
                let symbolName = Item.symbolName(row: row)
                if element.title != row.title || element.subtitle != subtitle || element.accessorySymbolName != symbolName {
                    element.title = row.title
                    element.subtitle = subtitle
                    element.accessorySymbolName = symbolName
                    cardChanged = true
                }
            } else if let item = self.plainItem {
                if item.text != row.title {
                    item.setText(row.title)
                }
                if item.detailText != row.detail {
                    item.setDetailText(row.detail)
                }
                if self.time != time {
                    item.setAccessoryImage(timeImage(time))
                }
            }
            self.time = time
            return cardChanged
        }

        /// Returns whether a card changed.
        func setImage(_ image: UIImage) -> Bool {
            if self.image === image {
                return false
            }
            self.image = image
            if #available(iOS 26.0, *), let element = self.cardElement as? CPListImageRowItemCondensedElement {
                element.image = image
                return true
            } else {
                self.plainItem?.setImage(image)
                return false
            }
        }
    }

    private enum Content: Equatable {
        case loading
        case locked
        case loggedOut
        case calls([Row])
    }

    let template: CPListTemplate

    private var updateDisposable: Disposable?
    private var currentContent: Content = .loading
    private var currentContext: AccountContext?

    private var items: [EngineMessage.Id: Item] = [:]
    private var rows: [EngineMessage.Id: Row] = [:]
    private var itemOrder: [EngineMessage.Id] = []
    private var timeImages: [String: UIImage] = [:]
    private let avatars: CarPlayAvatarLoader
    /// A card's element needs an image from the start; this one stands in until the avatar loads.
    private let placeholderImage: UIImage
    /// The one `CPListImageRowItem` holding every card, from iOS 26.
    private var cardsItem: AnyObject?
    private var cardsReloadScheduled = false

    init(state: Signal<CarPlayAccountState, NoError>, strings: PresentationStrings) {
        let imageSize: CGSize
        if #available(iOS 26.0, *) {
            imageSize = CPListImageRowItemCondensedElement.maximumImageSize
        } else {
            imageSize = CPListItem.maximumImageSize
        }
        self.avatars = CarPlayAvatarLoader(size: imageSize)
        self.placeholderImage = CarPlayImage.render(size: imageSize, { _ in })

        self.template = CPListTemplate(title: nil, sections: [])
        self.template.tabImage = UIImage(systemName: "phone.fill")
        // Set before the account loads, or the tab shows its icon until then.
        self.template.tabTitle = strings.Calls_TabTitle
        if #available(iOS 18.4, *) {
            self.template.showsSpinnerWhileEmpty = true
        }

        self.avatars.updated = { [weak self] peerId, image in
            guard let self else {
                return
            }
            var cardsChanged = false
            for (id, item) in self.items where self.rows[id]?.peer.id == peerId {
                if item.setImage(image) {
                    cardsChanged = true
                }
            }
            if cardsChanged {
                self.scheduleCardsReload()
            }
        }

        self.updateDisposable = (state
        |> mapToSignal { state -> Signal<(Content, AccountContext?, PresentationData), NoError> in
            switch state.account {
            case .locked:
                return .single((.locked, nil, state.presentationData))
            case .loggedOut:
                return .single((.loggedOut, nil, state.presentationData))
            case let .context(context):
                return CarPlayCallListController.rows(context: context, strings: state.presentationData.strings)
                |> map { rows in
                    return (.calls(rows), context, state.presentationData)
                }
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] content, context, presentationData in
            self?.apply(content: content, context: context, presentationData: presentationData)
        })
    }

    deinit {
        self.updateDisposable?.dispose()
    }

    private static func rows(context: AccountContext, strings: PresentationStrings) -> Signal<[Row], NoError> {
        let maximumCount = Int(CPListTemplate.maximumItemCount)
        return context.engine.messages.callList(scope: .all, index: EngineMessage.Index.absoluteUpperBound(), itemCount: maximumCount + 10)
        |> map { callList -> [Row] in
            var rows: [Row] = []
            for item in callList.items {
                guard case let .message(topMessage, group) = item else {
                    continue
                }
                // A deleted account cannot be called back.
                guard let peer = topMessage.peers[topMessage.id.peerId].flatMap({ EnginePeer($0) }), case let .user(user) = peer, !user.isDeleted else {
                    continue
                }
                let messages = group.isEmpty ? [topMessage] : group

                var isCall = false
                var hasMissed = false
                var isVideo = false
                for message in messages {
                    for media in message.media {
                        if let action = media as? TelegramMediaAction, case let .phoneCall(_, discardReason, _, video) = action.action {
                            isCall = true
                            isVideo = video
                            if message.flags.contains(.Incoming), let discardReason, case .missed = discardReason {
                                hasMissed = true
                            }
                        }
                    }
                }
                guard isCall else {
                    continue
                }

                let detail: String? = hasMissed ? strings.CarPlay_Calls_Missed : nil

                var title = peer.displayTitle(strings: strings, displayOrder: .firstLast)
                if messages.count > 1 {
                    title += " (\(messages.count))"
                }
                rows.append(Row(id: topMessage.id, peer: peer, title: title, detail: detail, timestamp: topMessage.timestamp, isOutgoing: !topMessage.flags.contains(.Incoming), isVideo: isVideo))
            }
            rows.sort(by: { $0.timestamp > $1.timestamp })
            if rows.count > maximumCount {
                rows.removeLast(rows.count - maximumCount)
            }
            return rows
        }
        |> distinctUntilChanged
    }

    private func apply(content: Content, context: AccountContext?, presentationData: PresentationData) {
        if self.currentContext !== context {
            // Another account's rows: none of the current items or avatars carry over.
            self.resetItems()
            self.currentContext = context
            self.currentContent = .loading
        }

        let strings = presentationData.strings
        if self.template.tabTitle != strings.Calls_TabTitle {
            self.template.tabTitle = strings.Calls_TabTitle
        }
        if #available(iOS 18.4, *) {
            self.template.showsSpinnerWhileEmpty = content == .loading
        }
        // Siri's "call someone" cell, the Calls counterpart of the chat list's New Message row: Siri
        // asks who to call and hands the intents extension an INStartCallIntent. Only with an
        // account to call from: while locked, the extension refuses the call.
        var showsAssistantCell = false
        if case .calls = content {
            showsAssistantCell = true
        }
        if showsAssistantCell != (self.template.assistantCellConfiguration != nil) {
            self.template.assistantCellConfiguration = showsAssistantCell ? CPAssistantCellConfiguration(position: .top, visibility: .always, assistantAction: .startCall) : nil
        }
        switch content {
        case .loading:
            self.template.emptyViewTitleVariants = []
            self.template.emptyViewSubtitleVariants = []
        case .locked:
            self.template.emptyViewTitleVariants = [strings.CarPlay_Locked_Title]
            self.template.emptyViewSubtitleVariants = [strings.CarPlay_Locked_Text]
        case .loggedOut:
            self.template.emptyViewTitleVariants = [strings.CarPlay_LoggedOut_Title]
            self.template.emptyViewSubtitleVariants = [strings.CarPlay_LoggedOut_Text]
        case .calls:
            self.template.emptyViewTitleVariants = [strings.Calls_NoCallsPlaceholder]
            self.template.emptyViewSubtitleVariants = []
        }

        let now = Int32(Date().timeIntervalSince1970)
        if content == self.currentContent {
            // The time is relative ("Yesterday"), so it is recomputed on every update.
            var cardsChanged = false
            for (id, item) in self.items {
                if let row = self.rows[id], item.update(row: row, time: self.time(row: row, presentationData: presentationData, now: now), timeImage: self.timeImage) {
                    cardsChanged = true
                }
            }
            if cardsChanged {
                self.scheduleCardsReload()
            }
            return
        }
        self.currentContent = content

        guard case let .calls(rows) = content, let context, !rows.isEmpty else {
            // Empty (no sections at all), so the template shows its empty view.
            self.resetItems()
            self.template.updateSections([])
            return
        }

        var order: [EngineMessage.Id] = []
        var items: [EngineMessage.Id: Item] = [:]
        var rowsById: [EngineMessage.Id: Row] = [:]
        var cardsChanged = false
        for row in rows {
            order.append(row.id)
            rowsById[row.id] = row

            let item: Item
            if let current = self.items[row.id] {
                item = current
            } else {
                let peerId = row.peer.id
                item = Item(row: row, image: self.avatars.image(for: peerId), placeholderImage: self.placeholderImage, action: { [weak self] in
                    self?.call(peerId: peerId)
                })
                cardsChanged = true
            }
            if item.update(row: row, time: self.time(row: row, presentationData: presentationData, now: now), timeImage: self.timeImage) {
                cardsChanged = true
            }
            items[row.id] = item
        }

        let orderChanged = order != self.itemOrder || order.contains(where: { items[$0] !== self.items[$0] })
        self.items = items
        self.rows = rowsById
        self.itemOrder = order
        self.avatars.retain(only: Set(rows.map { $0.peer.id }))

        if #available(iOS 26.0, *) {
            let elements = order.compactMap { items[$0]?.cardElement as? CPListImageRowItemCondensedElement }
            if let cardsItem = self.cardsItem as? CPListImageRowItem {
                if orderChanged || cardsChanged {
                    cardsItem.elements = elements
                }
            } else {
                let cardsItem = CPListImageRowItem(text: nil, condensedElements: elements, allowsMultipleLines: true)
                cardsItem.listImageRowHandler = { [weak self] _, index, completion in
                    self?.callRow(at: index)
                    completion()
                }
                self.cardsItem = cardsItem
                self.template.updateSections([CPListSection(items: [cardsItem])])
            }
        } else if orderChanged {
            self.template.updateSections([CPListSection(items: order.compactMap { items[$0]?.plainItem })])
        }

        // After the items are stored: a letters avatar arrives synchronously.
        for row in rows {
            self.avatars.load(context: context, peer: row.peer)
        }
    }

    /// Shows changed cards: the row item reloads once its elements are assigned again. Coalesced,
    /// since every avatar that arrives changes one.
    private func scheduleCardsReload() {
        if self.cardsReloadScheduled {
            return
        }
        self.cardsReloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.cardsReloadScheduled = false
            if #available(iOS 26.0, *), let cardsItem = self.cardsItem as? CPListImageRowItem {
                cardsItem.elements = self.itemOrder.compactMap { self.items[$0]?.cardElement as? CPListImageRowItemCondensedElement }
            }
        }
    }

    private func callRow(at index: Int) {
        guard index >= 0, index < self.itemOrder.count, let row = self.rows[self.itemOrder[index]] else {
            return
        }
        self.call(peerId: row.peer.id)
    }

    private func time(row: Row, presentationData: PresentationData, now: Int32) -> String {
        return stringForRelativeTimestamp(strings: presentationData.strings, relativeTimestamp: row.timestamp, relativeTo: now, dateTimeFormat: presentationData.dateTimeFormat)
    }

    private func timeImage(_ time: String) -> UIImage {
        if let current = self.timeImages[time] {
            return current
        }
        let image = CarPlayImage.trailingText(time)
        self.timeImages[time] = image
        return image
    }

    private func call(peerId: EnginePeer.Id) {
        guard let context = self.currentContext else {
            return
        }
        // A call already in progress stays: CarPlay shows it, and the driver ends it there.
        let _ = context.sharedContext.callManager?.requestCall(context: context, peerId: peerId, isVideo: false, endCurrentIfAny: false)
    }

    private func resetItems() {
        self.avatars.reset()
        self.items = [:]
        self.rows = [:]
        self.itemOrder = []
        self.cardsItem = nil
    }
}
