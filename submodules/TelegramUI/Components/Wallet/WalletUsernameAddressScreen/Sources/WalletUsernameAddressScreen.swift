import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import ComponentFlow
import ViewControllerComponent
import ChatListHeaderComponent
import NavigationBarComponent
import GlassBackgroundComponent
import SearchBarNode
import MultilineTextComponent
import AvatarComponent
import AlertComponent
import AlertTransferHeaderComponent
import UndoUI
import SideColumnLayout
import WalletUsernameCollectibleComponent
import WalletTransactionItemComponent
import WalletContext
import TelegramStringFormatting

private enum WalletUsernameAddressItemId: Hashable {
    case wallet
    case peer(EnginePeer.Id)
}

private struct WalletUsernameAddressItem: Equatable {
    let id: WalletUsernameAddressItemId
    let peer: EnginePeer?
    let title: String
    let subtitle: String
}

/// The blue round "wallet" avatar.
func walletUsernameWalletAvatarImage(size: CGFloat) -> UIImage? {
    return generateImage(CGSize(width: size, height: size), rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.addEllipse(in: CGRect(origin: .zero, size: size))
        context.clip()
        let colors = [UIColor(rgb: 0x72d5fd).cgColor, UIColor(rgb: 0x2a9ef1).cgColor] as CFArray
        var locations: [CGFloat] = [0.0, 1.0]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: [])
        }
        context.resetClip()
        // The white wallet glyph is drawn for a 40-point circle at 30 points.
        if let icon = UIImage(bundleImageName: "Wallet/UsernameAddressWallet"), let cgImage = icon.cgImage {
            let iconSide = size.width * 0.75
            let iconFrame = CGRect(x: (size.width - iconSide) / 2.0, y: (size.height - iconSide) / 2.0, width: iconSide, height: iconSide)
            context.saveGState()
            // The context is flipped to UIKit's coordinates; CGImages draw bottom-up.
            context.translateBy(x: 0.0, y: size.height)
            context.scaleBy(x: 1.0, y: -1.0)
            context.draw(cgImage, in: iconFrame)
            context.restoreGState()
        }
    })
}

/// The username's round "@" avatar, on its plate's colours.
func walletUsernameAtAvatarImage(username: String, theme: PresentationTheme, size: CGFloat) -> UIImage? {
    let backdrop = WalletUsernameBackdrops.shared.backdrop(username: username, theme: theme)
    return generateImage(CGSize(width: size, height: size), rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.addEllipse(in: CGRect(origin: .zero, size: size))
        context.clip()
        let colors = [UIColor(rgb: backdrop.centerColor).cgColor, UIColor(rgb: backdrop.edgeColor).cgColor] as CFArray
        var locations: [CGFloat] = [0.0, 1.0]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) {
            context.drawRadialGradient(gradient, startCenter: CGPoint(x: size.width / 2.0, y: size.height / 2.0), startRadius: 0.0, endCenter: CGPoint(x: size.width / 2.0, y: size.height / 2.0), endRadius: size.width / 2.0, options: .drawsAfterEndLocation)
        }
        context.resetClip()
        let string = NSAttributedString(string: "@", attributes: [.font: walletUsernameFont(size: size.width * 0.56), .foregroundColor: backdrop.titleColor])
        let bounds = string.boundingRect(with: size, options: .usesLineFragmentOrigin, context: nil)
        UIGraphicsPushContext(context)
        string.draw(at: CGPoint(x: (size.width - bounds.width) / 2.0, y: (size.height - bounds.height) / 2.0 - size.height * 0.03))
        UIGraphicsPopContext()
    })
}

private final class WalletUsernameAddressImageComponent: Component {
    let image: UIImage?

    init(image: UIImage?) {
        self.image = image
    }

    static func ==(lhs: WalletUsernameAddressImageComponent, rhs: WalletUsernameAddressImageComponent) -> Bool {
        return lhs.image === rhs.image
    }

    final class View: UIImageView {
        func update(component: WalletUsernameAddressImageComponent, availableSize: CGSize) -> CGSize {
            self.image = component.image
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}

/// A row of the list: an avatar, a title and a subtitle (or the wallet's address on chips).
private final class WalletUsernameAddressRowView: UIControl {
    let avatar = ComponentView<Empty>()
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let separator = UIView()
    private let addressTitle = ComponentView<Empty>()
    private let highlightView = UIView()
    var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.highlightView.alpha = 0.0
        self.highlightView.isUserInteractionEnabled = false
        self.addSubview(self.highlightView)
        self.addSubview(self.titleLabel)
        self.addSubview(self.subtitleLabel)
        self.addSubview(self.separator)
        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            if self.isHighlighted {
                self.highlightView.alpha = 1.0
            } else {
                UIView.animate(withDuration: 0.25, animations: {
                    self.highlightView.alpha = 0.0
                })
            }
        }
    }

    @objc private func pressed() {
        self.action?()
    }

    func update(
        context: AccountContext,
        theme: PresentationTheme,
        item: WalletUsernameAddressItem,
        walletAddress: String?,
        isCurrent: Bool,
        currentText: String,
        hasSeparator: Bool,
        size: CGSize,
        sideInset: CGFloat
    ) {
        self.highlightView.backgroundColor = theme.list.itemHighlightedBackgroundColor
        self.highlightView.frame = CGRect(origin: .zero, size: size)

        let avatarSize: CGFloat = 40.0
        let avatarComponent: AnyComponent<Empty>
        if let peer = item.peer {
            avatarComponent = AnyComponent(AvatarComponent(context: context, theme: theme, peer: peer))
        } else {
            avatarComponent = AnyComponent(WalletUsernameAddressImageComponent(image: walletUsernameWalletAvatarImage(size: avatarSize)))
        }
        let _ = self.avatar.update(transition: .immediate, component: avatarComponent, environment: {}, containerSize: CGSize(width: avatarSize, height: avatarSize))
        if let avatarView = self.avatar.view {
            if avatarView.superview == nil {
                avatarView.isUserInteractionEnabled = false
                self.addSubview(avatarView)
            }
            avatarView.frame = CGRect(x: sideInset + 16.0, y: floor((size.height - avatarSize) / 2.0), width: avatarSize, height: avatarSize)
        }

        let textX = sideInset + 16.0 + avatarSize + 12.0
        let textWidth = max(1.0, size.width - textX - sideInset - 16.0)
        self.titleLabel.font = Font.semibold(17.0)
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        self.titleLabel.text = item.title
        self.titleLabel.frame = CGRect(x: textX, y: floor(size.height / 2.0) - 22.0, width: textWidth, height: 22.0)

        let subtitleFrame = CGRect(x: textX, y: floor(size.height / 2.0) + 1.0, width: textWidth, height: 20.0)
        if !isCurrent, item.id == .wallet, let walletAddress, walletAddress.count > 12 {
            self.subtitleLabel.isHidden = true
            let addressSize = self.addressTitle.update(
                transition: .immediate,
                component: AnyComponent(WalletTransactionAddressTitleComponent(
                    address: walletAddress,
                    textColor: theme.list.itemSecondaryTextColor,
                    backgroundColor: theme.list.itemSecondaryTextColor.withAlphaComponent(0.08),
                    isRegular: true
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 22.0)
            )
            if let addressView = self.addressTitle.view {
                if addressView.superview == nil {
                    self.addSubview(addressView)
                }
                addressView.isHidden = false
                addressView.frame = CGRect(origin: CGPoint(x: textX, y: subtitleFrame.minY), size: addressSize)
            }
        } else {
            self.addressTitle.view?.isHidden = true
            self.subtitleLabel.isHidden = false
            self.subtitleLabel.font = Font.regular(15.0)
            self.subtitleLabel.textColor = isCurrent ? theme.list.itemAccentColor : theme.list.itemSecondaryTextColor
            self.subtitleLabel.text = isCurrent ? currentText : item.subtitle
            self.subtitleLabel.frame = subtitleFrame
        }

        self.separator.backgroundColor = theme.list.itemPlainSeparatorColor
        self.separator.isHidden = !hasSeparator
        self.separator.frame = CGRect(x: textX, y: size.height - UIScreenPixel, width: size.width - textX, height: UIScreenPixel)

        self.accessibilityLabel = item.title
        self.accessibilityValue = isCurrent ? currentText : item.subtitle
    }
}

private final class WalletUsernameAddressScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let username: String
    let completion: (WalletUsernameAddressTarget) -> Void

    init(context: AccountContext, username: String, completion: @escaping (WalletUsernameAddressTarget) -> Void) {
        self.context = context
        self.username = username
        self.completion = completion
    }

    static func ==(lhs: WalletUsernameAddressScreenComponent, rhs: WalletUsernameAddressScreenComponent) -> Bool {
        return lhs.context === rhs.context && lhs.username == rhs.username
    }

    final class View: UIView, UIScrollViewDelegate {
        private let scrollView = UIScrollView()
        private let navigationGlassContainer = GlassBackgroundContainerView()
        private let navigationBarView = ComponentView<Empty>()
        private var searchBarNode: SearchBarNode?
        private var activeSearch: ChatListNavigationBar.ActiveSearch?
        private var rowViews: [WalletUsernameAddressItemId: WalletUsernameAddressRowView] = [:]
        private var sectionLabels: [String: UILabel] = [:]
        private let emptyLabel = UILabel()

        private var component: WalletUsernameAddressScreenComponent?
        private var environment: EnvironmentType?
        private weak var state: EmptyComponentState?
        private var isUpdating = false
        private var navigationHeight: CGFloat = 0.0

        private var candidatesDisposable: Disposable?
        private var targetDisposable: Disposable?
        private var infoDisposable: Disposable?
        private var botPaymentDisposable: Disposable?
        private var botPaymentEventsDisposable: Disposable?
        private let commitDisposable = MetaDisposable()
        private var isCommitting = false
        private var candidates: WalletUsernameAddressCandidates?
        private var currentTarget: WalletUsernameAddressTarget?
        private var query = ""

        var navigationTransitionHeader: ChatListNavigationBar.View? {
            return self.navigationBarView.view as? ChatListNavigationBar.View
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.scrollView.delegate = self
            self.scrollView.alwaysBounceVertical = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.scrollView.keyboardDismissMode = .onDrag
            self.addSubview(self.scrollView)
            self.addSubview(self.navigationGlassContainer)
            self.emptyLabel.textAlignment = .center
            self.emptyLabel.alpha = 0.0
            self.scrollView.addSubview(self.emptyLabel)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.candidatesDisposable?.dispose()
            self.targetDisposable?.dispose()
            self.infoDisposable?.dispose()
            self.botPaymentDisposable?.dispose()
            self.botPaymentEventsDisposable?.dispose()
            self.commitDisposable.dispose()
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let result = self.navigationGlassContainer.hitTest(self.convert(point, to: self.navigationGlassContainer), with: event), result !== self.navigationGlassContainer, result !== self.navigationGlassContainer.contentView {
                return result
            }
            return super.hitTest(point, with: event)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            self.updateNavigationScrolling(transition: .immediate)
        }

        private func updateNavigationScrolling(transition: ComponentTransition) {
            guard let navigationBarView = self.navigationBarView.view as? ChatListNavigationBar.View else {
                return
            }
            var offset = max(0.0, min(self.scrollView.contentOffset.y, ChatListNavigationBar.searchScrollHeight))
            if self.activeSearch != nil {
                offset = 0.0
            }
            navigationBarView.applyScroll(
                offset: offset,
                allowAvatarsExpansion: false,
                forceUpdate: false,
                transition: transition.withUserData(ChatListNavigationBar.AnimationHint(disableStoriesAnimations: false, crossfadeStoryPeers: false))
            )
        }

        private func items(strings: PresentationStrings) -> (main: [WalletUsernameAddressItem], channels: [WalletUsernameAddressItem], groups: [WalletUsernameAddressItem], bots: [WalletUsernameAddressItem]) {
            guard let candidates = self.candidates, let component = self.component else {
                return ([], [], [], [])
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            var main: [WalletUsernameAddressItem] = []
            if let accountPeer = candidates.accountPeer {
                main.append(WalletUsernameAddressItem(id: .peer(accountPeer.id), peer: accountPeer, title: strings.Wallet_Username_MyProfile, subtitle: accountPeer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)))
            }
            main.append(WalletUsernameAddressItem(id: .wallet, peer: nil, title: strings.Wallet_Username_MyWallet, subtitle: ""))

            func chatItem(_ peer: EnginePeer, isChannel: Bool) -> WalletUsernameAddressItem {
                var subtitle = ""
                if let count = candidates.subscriberCounts[peer.id] {
                    subtitle = isChannel ? strings.Conversation_StatusSubscribers(Int32(clamping: count)) : strings.Conversation_StatusMembers(Int32(clamping: count))
                } else if let addressName = peer.addressName {
                    subtitle = "@" + addressName
                }
                return WalletUsernameAddressItem(id: .peer(peer.id), peer: peer, title: peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder), subtitle: subtitle)
            }
            var channels = candidates.channels.map { chatItem($0, isChannel: true) }
            var groups = candidates.groups.map { chatItem($0, isChannel: false) }
            // A username that does not allow bots yet (`bot_allowed`) is paid for once on the way
            // (`presentBotPaymentAlert`); the bot it goes to says so while the payment waits.
            let pendingBotPeerId = WalletUsernameBotPayments.shared.payment(context: component.context, username: component.username).flatMap { EnginePeer.Id($0.botPeerId) }
            var bots = candidates.bots.map { peer in
                let subtitle = peer.id == pendingBotPeerId ? strings.Wallet_Username_BotPaymentPending : (peer.addressName.map { "@" + $0 } ?? "")
                return WalletUsernameAddressItem(id: .peer(peer.id), peer: peer, title: peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder), subtitle: subtitle)
            }

            let query = self.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !query.isEmpty {
                let matches: (WalletUsernameAddressItem) -> Bool = { item in
                    return item.title.lowercased().contains(query) || item.subtitle.lowercased().contains(query) || (item.peer?.addressName?.lowercased().contains(query) ?? false)
                }
                main = main.filter(matches)
                channels = channels.filter(matches)
                groups = groups.filter(matches)
                bots = bots.filter(matches)
            }
            return (main, channels, groups, bots)
        }

        private func isCurrent(_ id: WalletUsernameAddressItemId) -> Bool {
            switch (self.currentTarget, id) {
            case (.wallet?, .wallet):
                return true
            case let (.peer(peer)?, .peer(peerId)):
                return peer.id == peerId
            default:
                return false
            }
        }

        private func selected(_ item: WalletUsernameAddressItem) {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            if self.isCurrent(item.id) {
                environment.controller()?.dismiss()
                return
            }
            let target: WalletUsernameAddressTarget
            if let peer = item.peer {
                target = .peer(peer)
            } else {
                target = .wallet
            }
            if case .wallet = target {
                self.presentWalletAlert()
                return
            }
            if case let .user(user) = item.peer, user.botInfo != nil {
                // A payment already sent is never sent again: the username goes to its bot once it is confirmed.
                if WalletUsernameBotPayments.shared.payment(context: component.context, username: component.username) != nil {
                    self.presentBotPaymentPendingAlert()
                    return
                }
                // Not allowed yet: the payment's alert comes instead of the reassignment's, and says where it goes.
                if WalletUsernameBackdrops.shared.info(username: component.username)?.isBotAllowed != true {
                    self.commit(target)
                    return
                }
            }
            guard let currentTarget = self.currentTarget else {
                self.commit(target)
                return
            }

            let strings = environment.strings
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let currentTitle: String
            let fromComponent: AnyComponent<Empty>
            switch currentTarget {
            case .wallet:
                currentTitle = strings.Wallet_Username_MyWallet
            case let .peer(peer):
                currentTitle = peer.id == component.context.account.peerId ? strings.Wallet_Username_MyProfile : peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
            }
            fromComponent = AnyComponent(WalletUsernameAddressImageComponent(image: walletUsernameAtAvatarImage(username: component.username, theme: environment.theme, size: 60.0)))
            let toComponent: AnyComponent<Empty>
            if let peer = item.peer {
                toComponent = AnyComponent(AvatarComponent(context: component.context, theme: environment.theme, peer: peer))
            } else {
                toComponent = AnyComponent(WalletUsernameAddressImageComponent(image: walletUsernameWalletAvatarImage(size: 60.0)))
            }

            var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
            content.append(AnyComponentWithIdentity(id: "header", component: AnyComponent(AlertTransferHeaderComponent(
                fromComponent: AnyComponentWithIdentity(id: "username", component: fromComponent),
                toComponent: AnyComponentWithIdentity(id: "target", component: toComponent),
                type: .transfer
            ))))
            content.append(AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: strings.Wallet_Username_ReassignTitle))))
            content.append(AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(
                strings.Wallet_Username_ReassignText("@" + component.username, currentTitle, item.title).string
            )))))
            // The alert stays, its button in progress, until the username is assigned: then it closes with the screen.
            let progress = ValuePromise<Bool>(false)
            let alert = AlertScreen(
                context: component.context,
                content: content,
                actions: [
                    .init(title: strings.Common_Cancel),
                    .init(title: strings.Wallet_Username_Proceed, type: .default, action: { [weak self] in
                        guard let self, !self.isCommitting else {
                            return
                        }
                        progress.set(true)
                        self.commit(target)
                    }, autoDismiss: false, progress: progress.get())
                ]
            )
            self.reassignAlert = alert
            environment.controller()?.present(alert, in: .window(.root))
        }

        private weak var reassignAlert: AlertScreen?

        private func commit(_ target: WalletUsernameAddressTarget) {
            guard let component = self.component, !self.isCommitting else {
                return
            }
            self.isCommitting = true
            self.isUserInteractionEnabled = false
            self.searchBarNode?.deactivate()
            self.commitDisposable.set((component.context.engine.peers.assignCollectibleUsername(
                username: component.username,
                to: target.peerId,
                previousPeerId: self.currentTarget?.peerId
            )
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case .assigned:
                    self.finishCommit(target)
                case let .wallet(nftAddress, payload, amount):
                    self.endCommit()
                    // A bot, for a username that does not allow bots yet: the permission's payment. (Binding to the
                    // wallet goes through `presentWalletAlert`.)
                    if case let .peer(peer) = target {
                        self.presentBotPaymentAlert(bot: peer, nftAddress: nftAddress, payload: payload, amount: amount)
                    }
                }
            }, error: { [weak self] error in
                guard let self, let component = self.component else {
                    return
                }
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                let text: String
                switch error {
                case .activeLimitReached:
                    if case let .peer(peer) = target, case let .user(user) = peer, user.botInfo != nil {
                        text = presentationData.strings.Username_BotActiveLimitReachedError
                    } else {
                        text = presentationData.strings.Username_ActiveLimitReachedError
                    }
                case .floodWait:
                    text = presentationData.strings.Login_CodeFloodError
                case .generic:
                    text = presentationData.strings.Login_UnknownError
                }
                self.failCommit(text: text)
            }))
        }

        private func endCommit() {
            self.isCommitting = false
            self.isUserInteractionEnabled = true
            self.dismissReassignAlert()
        }

        private func dismissReassignAlert() {
            if let alert = self.reassignAlert {
                self.reassignAlert = nil
                alert.dismiss()
            }
        }

        private func failCommit(text: String) {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            self.endCommit()
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            environment.controller()?.present(textAlertController(context: component.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
        }

        private func finishCommit(_ target: WalletUsernameAddressTarget) {
            guard let component = self.component else {
                return
            }
            // What the username is the address of comes from its info: fetch it again.
            WalletUsernameBackdrops.shared.reload(context: component.context, username: component.username)
            component.completion(target)
            self.dismissReassignAlert()
            self.environment?.controller()?.dismiss()
        }

        /// Binding the username's domain to the wallet, confirmed in an alert of its own (not the wallet's transfer window):
        /// the server's transaction is prepared by the wallet as soon as the alert opens, its fee added as the alert's
        /// last line, and sent unchanged on Proceed (the wallet's passcode if protection is on). Binding moves nothing
        /// from where the username is active; it shows (`is_assigned_to_my_wallet`) once the transaction is indexed.
        private func presentWalletAlert() {
            guard let component = self.component, let environment = self.environment, !self.isCommitting else {
                return
            }
            let context = component.context
            let strings = environment.strings
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            guard let walletContext = context.walletContext else {
                self.failCommit(text: presentationData.strings.Login_UnknownError)
                return
            }
            let prepare: Signal<WalletContext.UsernameBindingTransaction, WalletUsernameBindingError> = context.engine.peers.assignCollectibleUsername(username: component.username, to: nil, previousPeerId: nil)
            |> mapError { error -> WalletUsernameBindingError in
                return .assign(error)
            }
            |> mapToSignal { result -> Signal<WalletContext.UsernameBindingTransaction, WalletUsernameBindingError> in
                guard case let .wallet(nftAddress, payload, amount) = result else {
                    return .fail(.assign(.generic))
                }
                return walletContext.whenIdle {
                    return walletContext.prepareUsernameBinding(nftAddress: nftAddress, payload: payload, amount: amount, applicationName: "@" + component.username, domain: "fragment.com")
                }
                |> mapError { error -> WalletUsernameBindingError in
                    return .wallet(error)
                }
            }
            self.presentTransactionAlert(
                walletContext: walletContext,
                toComponent: AnyComponent(WalletUsernameAddressImageComponent(image: walletUsernameWalletAvatarImage(size: 60.0))),
                title: strings.Wallet_Username_AssignAddressTitle,
                text: strings.Wallet_Username_AssignWalletText("@" + component.username).string,
                proceedTitle: strings.Wallet_Username_Proceed,
                feeText: { prepared in
                    return prepared.totalCost.flatMap { walletUsernameFeeText($0, walletContext: walletContext, presentationData: presentationData) }
                },
                requiredAmount: nil,
                prepare: prepare,
                submitted: { [weak self] in
                    self?.finishCommit(.wallet)
                }
            )
        }

        /// The payment that lets the username be assigned to bots (`fragment.assignUsername` with `bot` returned it), in
        /// the same kind of alert as the wallet binding: the amount on the button, the network fee as the last line.
        /// The button stays in progress until the whole process is over: the payment sent, then waited for on the server
        /// (`WalletUsernameBotPayments`) and the username assigned to the bot, when the screen closes with the toast of
        /// any assignment (`botPaymentEvent`). An error at any step closes the alert and shows one of its own.
        private func presentBotPaymentAlert(bot: EnginePeer, nftAddress: String, payload: Data, amount: Int64) {
            guard let component = self.component, let environment = self.environment, !self.isCommitting else {
                return
            }
            let context = component.context
            let strings = environment.strings
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            guard let walletContext = context.walletContext else {
                self.failCommit(text: presentationData.strings.Login_UnknownError)
                return
            }
            let username = component.username
            let amountText = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 9, formatString: strings.Currency_Grams)
            let botTitle = bot.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
            let prepare: Signal<WalletContext.UsernameBindingTransaction, WalletUsernameBindingError> = walletContext.whenIdle {
                return walletContext.prepareUsernameBinding(nftAddress: nftAddress, payload: payload, amount: amount, applicationName: "@" + username, domain: "fragment.com")
            }
            |> mapError { error -> WalletUsernameBindingError in
                return .wallet(error)
            }
            self.presentTransactionAlert(
                walletContext: walletContext,
                toComponent: AnyComponent(AvatarComponent(context: context, theme: environment.theme, peer: bot)),
                title: strings.Wallet_Username_BotPaymentTitle,
                text: strings.Wallet_Username_BotPaymentText("@" + username, amountText, botTitle).string,
                proceedTitle: strings.Wallet_Username_BotPaymentPay(amountText).string,
                feeText: { prepared in
                    return walletUsernameFeeText(prepared.fee, walletContext: walletContext, presentationData: presentationData)
                },
                requiredAmount: amount,
                prepare: prepare,
                submitted: {
                    // The button stays in progress: the payment's event ends it.
                    WalletUsernameBotPayments.shared.begin(context: context, username: username, botPeerId: bot.id)
                }
            )
        }

        private func botPaymentEvent(_ event: WalletUsernameBotPayments.Event, accountPeerId: EnginePeer.Id, username: String) {
            guard let component = self.component else {
                return
            }
            switch event {
            case let .assigned(eventAccountPeerId, eventUsername, botPeerId):
                guard eventAccountPeerId == accountPeerId, eventUsername == username else {
                    return
                }
                let _ = (component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: botPeerId))
                |> deliverOnMainQueue).start(next: { [weak self] peer in
                    guard let self else {
                        return
                    }
                    if let peer {
                        self.finishCommit(.peer(peer))
                    } else {
                        WalletUsernameBackdrops.shared.reload(context: component.context, username: component.username)
                    }
                })
            case let .failed(eventAccountPeerId, eventUsername, _, error):
                guard eventAccountPeerId == accountPeerId, eventUsername == username else {
                    return
                }
                let strings = component.context.sharedContext.currentPresentationData.with { $0 }.strings
                switch error {
                case .activeLimitReached:
                    self.failCommit(text: strings.Username_BotActiveLimitReachedError)
                case .floodWait:
                    self.failCommit(text: strings.Login_CodeFloodError)
                case .generic:
                    self.failCommit(text: strings.Login_UnknownError)
                }
            }
        }

        private func presentBotPaymentPendingAlert() {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let strings = environment.strings
            var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
            content.append(AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: strings.Wallet_Username_BotPaymentPendingTitle))))
            content.append(AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(
                strings.Wallet_Username_BotPaymentPendingText("@" + component.username).string
            )))))
            let alert = AlertScreen(
                context: component.context,
                content: content,
                actions: [
                    .init(title: strings.Common_OK, type: .default)
                ]
            )
            environment.controller()?.present(alert, in: .window(.root))
        }

        /// A transaction from the server, confirmed in an alert: prepared by the wallet as soon as the alert opens, its
        /// cost (`feeText`) added as the alert's last line, and sent unchanged on the alert's button (the wallet's
        /// passcode if protection is on); `submitted` once it is sent, the button still in progress. A balance short of
        /// `requiredAmount`, or of the prepared transaction's cost, shows the top-up alert on the button, not before.
        private func presentTransactionAlert(
            walletContext: WalletContext,
            toComponent: AnyComponent<Empty>,
            title: String,
            text: String,
            proceedTitle: String,
            feeText: @escaping (WalletContext.UsernameBindingTransaction) -> String?,
            requiredAmount: Int64?,
            prepare: Signal<WalletContext.UsernameBindingTransaction, WalletUsernameBindingError>,
            submitted: @escaping () -> Void
        ) {
            guard let component = self.component, let environment = self.environment, !self.isCommitting else {
                return
            }
            let context = component.context
            let strings = environment.strings
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }

            // The prepared transaction, or the shortfall the wallet found preparing it (shown on the button).
            let prepared = Promise<Result<WalletContext.UsernameBindingTransaction, WalletContext.WalletError>?>(nil)
            var preparedValue: WalletContext.UsernameBindingTransaction?
            var isSubmitted = false
            let progress = ValuePromise<Bool>(false)
            let prepareDisposable = MetaDisposable()
            let submitDisposable = MetaDisposable()

            let fee: Signal<String?, NoError> = prepared.get()
            |> map { prepared -> String? in
                guard case let .success(prepared)? = prepared else {
                    return nil
                }
                return feeText(prepared)
            }

            var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
            content.append(AnyComponentWithIdentity(id: "header", component: AnyComponent(AlertTransferHeaderComponent(
                fromComponent: AnyComponentWithIdentity(id: "username", component: AnyComponent(WalletUsernameAddressImageComponent(image: walletUsernameAtAvatarImage(username: component.username, theme: environment.theme, size: 60.0)))),
                toComponent: AnyComponentWithIdentity(id: "target", component: toComponent),
                type: .transfer
            ))))
            content.append(AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: title))))
            content.append(AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(text)))))
            content.append(AnyComponentWithIdentity(id: "fee", component: AnyComponent(WalletUsernameAlertDeferredTextComponent(text: fee))))

            let discard = {
                prepareDisposable.dispose()
                if !isSubmitted, let preparedValue {
                    walletContext.discardUsernameBinding(preparedValue)
                }
            }

            let alert = AlertScreen(
                context: context,
                content: content,
                actions: [
                    .init(title: strings.Common_Cancel),
                    .init(title: proceedTitle, type: .default, action: { [weak self] in
                        guard let self, !self.isCommitting else {
                            return
                        }
                        // Not enough Grams for the amount alone: the top-up alert at once, before the fee is known.
                        if preparedValue == nil, let requiredAmount, let balance = walletContext.stateValue.balance.currentValue, balance < requiredAmount {
                            self.presentInsufficientBalance(required: nil)
                            return
                        }
                        self.isCommitting = true
                        self.isUserInteractionEnabled = false
                        self.searchBarNode?.deactivate()
                        progress.set(true)
                        // Still being prepared: the button waits in progress for it.
                        let submit: Signal<Never, WalletContext.WalletError> = prepared.get()
                        |> mapToSignal { value -> Signal<Result<WalletContext.UsernameBindingTransaction, WalletContext.WalletError>, NoError> in
                            return value.flatMap { .single($0) } ?? .complete()
                        }
                        |> take(1)
                        |> castError(WalletContext.WalletError.self)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Never, WalletContext.WalletError> in
                            switch value {
                            case let .success(value):
                                isSubmitted = true
                                return walletContext.submitUsernameBinding(value)
                            case let .failure(error):
                                return .fail(error)
                            }
                        }
                        submitDisposable.set((submit
                        |> deliverOnMainQueue).start(error: { [weak self] error in
                            guard let self else {
                                return
                            }
                            if case .authorizationCancelled = error {
                                // The passcode was dismissed: the alert stays, ready to try again.
                                self.isCommitting = false
                                self.isUserInteractionEnabled = true
                                isSubmitted = false
                                progress.set(false)
                                return
                            }
                            self.handleWalletBindingError(error)
                        }, completed: {
                            submitted()
                        }))
                    }, autoDismiss: false, progress: progress.get())
                ]
            )
            alert.dismissed = { [weak self, weak alert] _ in
                submitDisposable.dispose()
                discard()
                // Closed by the user while in progress (the screen's own closing forgets the alert first): a payment
                // already sent goes on (`WalletUsernameBotPayments`), and the screen is usable again.
                if let self, let alert, self.reassignAlert === alert {
                    self.reassignAlert = nil
                    self.isCommitting = false
                    self.isUserInteractionEnabled = true
                }
            }
            self.reassignAlert = alert
            environment.controller()?.present(alert, in: .window(.root))

            prepareDisposable.set((prepare
            |> deliverOnMainQueue).start(next: { value in
                preparedValue = value
                prepared.set(.single(.success(value)))
            }, error: { [weak self] error in
                switch error {
                case let .wallet(.insufficientBalance(required)):
                    prepared.set(.single(.failure(.insufficientBalance(required: required))))
                case let .wallet(error):
                    self?.handleWalletBindingError(error)
                case .assign(.floodWait):
                    self?.failCommit(text: presentationData.strings.Login_CodeFloodError)
                case .assign:
                    self?.failCommit(text: presentationData.strings.Login_UnknownError)
                }
            }))
        }

        private func handleWalletBindingError(_ error: WalletContext.WalletError) {
            guard let component = self.component else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            if case let .insufficientBalance(required) = error {
                self.presentInsufficientBalance(required: required)
                return
            }
            self.failCommit(text: presentationData.strings.Login_UnknownError)
        }

        /// Not enough Grams: the transaction's alert closes for the one the gifts' on-chain purchase shows, whose Top Up
        /// opens the wallet's address to receive them. `required` (the amount and its fee) once the wallet knows it.
        private func presentInsufficientBalance(required: Int64?) {
            guard let component = self.component else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let strings = presentationData.strings
            self.endCommit()
            guard let address = context.walletContext?.stateValue.walletAddress else {
                self.failCommit(text: strings.Wallet_Transfer_TopUpText)
                return
            }
            let text: String
            if let required {
                text = strings.Gift_Onchain_InsufficientBalance_Text(formatTonAmountText(required, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)).string
            } else {
                text = strings.Wallet_Transfer_TopUpText
            }
            let alert = textAlertController(context: context, title: strings.Wallet_Backup_InsufficientFundsTitle, text: text, actions: [
                TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: strings.Wallet_Backup_TopUp, action: { [weak self] in
                    self?.environment?.controller()?.push(context.sharedContext.makeWalletReceiveScreen(context: context, address: address))
                })
            ], parseMarkdown: true)
            self.environment?.controller()?.present(alert, in: .window(.root))
        }

        private func cancelSearch() {
            self.searchBarNode?.deactivate()
            self.query = ""
            self.activeSearch = nil
            self.state?.updated(transition: .spring(duration: 0.4))
        }

        private func updateNavigationBar(component: WalletUsernameAddressScreenComponent, environment: EnvironmentType, size: CGSize, statusBarHeight: CGFloat, isModal: Bool, transition: ComponentTransition) -> CGFloat {
            let theme = environment.theme
            let strings = environment.strings
            let headerContent = ChatListHeaderComponent.Content(
                title: "",
                titleComponent: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: strings.Wallet_Username_UseAsAddressFor, font: Font.semibold(17.0), textColor: theme.rootController.navigationBar.primaryTextColor)),
                    maximumNumberOfLines: 1
                )),
                chatListTitle: nil,
                leftButton: isModal ? NavigationBarComponent.Button(id: "close", content: .icon(imageName: "Navigation/Close"), action: { [weak self] _ in
                    self?.environment?.controller()?.dismiss()
                }) : nil,
                rightButtons: [],
                backPressed: isModal ? nil : { [weak self] in
                    self?.environment?.controller()?.dismiss()
                }
            )
            let navigationBarSize = self.navigationBarView.update(
                transition: transition,
                component: AnyComponent(ChatListNavigationBar(
                    context: component.context,
                    theme: theme,
                    strings: strings,
                    statusBarHeight: statusBarHeight,
                    leftInset: environment.safeInsets.left,
                    rightInset: environment.safeInsets.right,
                    trailingButtonsInset: environment.navigationBarTrailingButtonsInset,
                    search: ChatListNavigationBar.Search(isEnabled: true, placeholder: strings.Common_Search, displayGlassBackgroundWhenInactive: true),
                    activeSearch: self.activeSearch,
                    primaryContent: headerContent,
                    secondaryContent: nil,
                    secondaryTransition: 0.0,
                    storySubscriptions: nil,
                    storiesIncludeHidden: false,
                    uploadProgress: [:],
                    headerPanels: nil,
                    tabsNode: nil,
                    tabsNodeIsSearch: false,
                    accessoryPanelContainer: nil,
                    accessoryPanelContainerHeight: 0.0,
                    edgeEffectColor: theme.list.modalPlainBackgroundColor,
                    hasOwnGlassContainer: false,
                    activateSearch: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        self.activeSearch = ChatListNavigationBar.ActiveSearch(isExternal: false)
                        self.state?.updated(transition: .spring(duration: 0.4))
                    },
                    openStatusSetup: { _ in
                    },
                    allowAutomaticOrder: {
                    },
                    sideColumn: pushedScreenSideColumnRegion(layout: self.environment?.controller()?.currentlyAppliedLayout)
                )),
                environment: {},
                containerSize: size
            )
            if let navigationBarView = self.navigationBarView.view as? ChatListNavigationBar.View {
                navigationBarView.deferScrollApplication = true
                if navigationBarView.superview == nil {
                    self.navigationGlassContainer.contentView.addSubview(navigationBarView)
                }
                let edgeEffectBackgroundView = navigationBarView.edgeEffectBackgroundView
                if edgeEffectBackgroundView.superview !== self {
                    edgeEffectBackgroundView.isUserInteractionEnabled = false
                    self.insertSubview(edgeEffectBackgroundView, belowSubview: self.navigationGlassContainer)
                }
                transition.setFrame(view: navigationBarView, frame: CGRect(origin: .zero, size: navigationBarSize))
                return navigationBarSize.height
            }
            return 0.0
        }

        func update(component: WalletUsernameAddressScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            let environment = environment[EnvironmentType.self].value
            let themeUpdated = self.environment?.theme !== environment.theme
            self.component = component
            self.environment = environment
            self.state = state

            if self.candidatesDisposable == nil {
                self.candidatesDisposable = (walletUsernameAddressCandidates(context: component.context)
                |> deliverOnMainQueue).start(next: { [weak self] candidates in
                    guard let self else {
                        return
                    }
                    self.candidates = candidates
                    if !self.isUpdating {
                        self.state?.updated(transition: .immediate)
                    }
                    self.environment?.controller()?.ready.set(.single(true))
                })
                // Whether bots may take the username comes with its info.
                self.infoDisposable = (WalletUsernameBackdrops.shared.updated
                |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let self, !self.isUpdating else {
                        return
                    }
                    self.state?.updated(transition: .immediate)
                })
                // A bot payment sent before: the bot says so, and the screen closes once the username is assigned.
                let botPayments = WalletUsernameBotPayments.shared
                botPayments.resume(context: component.context, username: component.username)
                self.botPaymentDisposable = (botPayments.paymentSignal(context: component.context, username: component.username)
                |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let self, !self.isUpdating else {
                        return
                    }
                    self.state?.updated(transition: .immediate)
                })
                let accountPeerId = component.context.account.peerId
                let username = component.username.lowercased()
                self.botPaymentEventsDisposable = (botPayments.events
                |> deliverOnMainQueue).start(next: { [weak self] event in
                    self?.botPaymentEvent(event, accountPeerId: accountPeerId, username: username)
                })
                self.targetDisposable = (walletUsernameAddressTarget(context: component.context, username: component.username)
                |> deliverOnMainQueue).start(next: { [weak self] target in
                    guard let self else {
                        return
                    }
                    self.currentTarget = target
                    if !self.isUpdating {
                        self.state?.updated(transition: .immediate)
                    }
                })
            }

            if themeUpdated {
                self.backgroundColor = environment.theme.list.modalPlainBackgroundColor
            }

            transition.setFrame(view: self.navigationGlassContainer, frame: CGRect(origin: .zero, size: availableSize))
            self.navigationGlassContainer.update(size: availableSize, isDark: environment.theme.overallDarkAppearance, transition: transition)

            let isModal = environment.controller()?.navigationPresentation == .modal
            var statusBarHeight = environment.statusBarHeight
            if isModal {
                statusBarHeight = max(statusBarHeight, self.activeSearch == nil ? 6.0 : 1.0)
            }
            let navigationHeight = self.updateNavigationBar(component: component, environment: environment, size: availableSize, statusBarHeight: statusBarHeight, isModal: isModal, transition: transition)
            self.navigationHeight = navigationHeight

            var removedSearchBar: SearchBarNode?
            if self.activeSearch != nil {
                let searchBarNode: SearchBarNode
                var searchBarTransition = transition
                if let current = self.searchBarNode {
                    searchBarNode = current
                } else {
                    searchBarTransition = .immediate
                    let searchBarTheme = SearchBarNodeTheme(theme: environment.theme, hasSeparator: false)
                    searchBarNode = SearchBarNode(theme: searchBarTheme, presentationTheme: environment.theme, strings: environment.strings, fieldStyle: .glass, displayBackground: false, hasOwnGlassContainer: false)
                    searchBarNode.placeholderString = NSAttributedString(string: environment.strings.Common_Search, font: Font.regular(17.0), textColor: searchBarTheme.placeholder)
                    searchBarNode.autocapitalization = .none
                    searchBarNode.cancel = { [weak self] in
                        self?.cancelSearch()
                    }
                    searchBarNode.textUpdated = { [weak self] query, _ in
                        guard let self else {
                            return
                        }
                        self.query = query
                        self.state?.updated(transition: .immediate)
                    }
                    self.searchBarNode = searchBarNode
                }
                let searchBarFrame = CGRect(origin: CGPoint(x: 0.0, y: environment.statusBarHeight + 16.0), size: CGSize(width: availableSize.width - environment.navigationBarTrailingButtonsInset, height: 54.0))
                searchBarNode.updateLayout(boundingSize: searchBarFrame.size, leftInset: environment.safeInsets.left, rightInset: environment.safeInsets.right, transition: searchBarTransition.containedViewLayoutTransition)
                searchBarTransition.setFrame(view: searchBarNode.view, frame: searchBarFrame)
                if searchBarNode.view.superview == nil {
                    self.navigationGlassContainer.contentView.addSubview(searchBarNode.view)
                    searchBarNode.layout()
                    searchBarNode.activate()
                    searchBarNode.text = self.query
                    if case let .curve(duration, _) = transition.animation,
                       let navigationBarView = self.navigationBarView.view as? ChatListNavigationBar.View,
                       let placeholderNode = navigationBarView.searchContentNode?.placeholderNode {
                        searchBarNode.animateIn(from: placeholderNode, duration: duration, timingFunction: kCAMediaTimingFunctionSpring)
                    }
                }
            } else if let searchBarNode = self.searchBarNode {
                searchBarNode.deactivate()
                self.searchBarNode = nil
                removedSearchBar = searchBarNode
            }

            // The list.
            transition.setFrame(view: self.scrollView, frame: CGRect(origin: .zero, size: availableSize))
            let sideInset = environment.safeInsets.left
            let rowHeight: CGFloat = 64.0
            let items = self.items(strings: environment.strings)
            var contentHeight = navigationHeight
            var validIds = Set<WalletUsernameAddressItemId>()
            var validSections = Set<String>()

            func layoutSection(id: String, title: String?, items: [WalletUsernameAddressItem]) {
                guard !items.isEmpty else {
                    return
                }
                if let title {
                    validSections.insert(id)
                    let label: UILabel
                    if let current = self.sectionLabels[id] {
                        label = current
                    } else {
                        label = UILabel()
                        label.accessibilityTraits = .header
                        self.sectionLabels[id] = label
                        self.scrollView.addSubview(label)
                    }
                    label.font = Font.regular(13.0)
                    label.textColor = environment.theme.list.itemSecondaryTextColor
                    label.text = title
                    label.frame = CGRect(x: sideInset + 16.0, y: contentHeight + 14.0, width: availableSize.width - sideInset * 2.0 - 32.0, height: 18.0)
                    contentHeight += 38.0
                }
                for (index, item) in items.enumerated() {
                    validIds.insert(item.id)
                    let rowView: WalletUsernameAddressRowView
                    if let current = self.rowViews[item.id] {
                        rowView = current
                    } else {
                        rowView = WalletUsernameAddressRowView()
                        self.rowViews[item.id] = rowView
                        self.scrollView.addSubview(rowView)
                    }
                    rowView.action = { [weak self] in
                        self?.selected(item)
                    }
                    let rowFrame = CGRect(x: 0.0, y: contentHeight, width: availableSize.width, height: rowHeight)
                    rowView.frame = rowFrame
                    rowView.update(
                        context: component.context,
                        theme: environment.theme,
                        item: item,
                        walletAddress: component.context.walletContext?.stateValue.walletAddress,
                        isCurrent: self.isCurrent(item.id),
                        currentText: environment.strings.Wallet_Username_CurrentlyUsed,
                        hasSeparator: index != items.count - 1 || title == nil,
                        size: rowFrame.size,
                        sideInset: sideInset
                    )
                    contentHeight += rowHeight
                }
            }
            layoutSection(id: "main", title: nil, items: items.main)
            layoutSection(id: "channels", title: environment.strings.Wallet_Username_Channels, items: items.channels)
            layoutSection(id: "groups", title: environment.strings.Wallet_Username_Groups, items: items.groups)
            layoutSection(id: "bots", title: environment.strings.Wallet_Username_Bots, items: items.bots)

            for (id, view) in self.rowViews where !validIds.contains(id) {
                view.removeFromSuperview()
                self.rowViews.removeValue(forKey: id)
            }
            for (id, label) in self.sectionLabels where !validSections.contains(id) {
                label.removeFromSuperview()
                self.sectionLabels.removeValue(forKey: id)
            }

            let isEmpty = validIds.isEmpty && self.candidates != nil
            self.emptyLabel.font = Font.regular(15.0)
            self.emptyLabel.textColor = environment.theme.list.itemSecondaryTextColor
            self.emptyLabel.text = environment.strings.Wallet_Username_NoResults
            self.emptyLabel.frame = CGRect(x: 16.0, y: navigationHeight + 60.0, width: availableSize.width - 32.0, height: 22.0)
            self.emptyLabel.alpha = isEmpty ? 1.0 : 0.0

            let bottomInset = max(environment.safeInsets.bottom, environment.inputHeight) + 16.0
            let contentSize = CGSize(width: availableSize.width, height: max(contentHeight + bottomInset, availableSize.height + (self.activeSearch == nil ? ChatListNavigationBar.searchScrollHeight : 0.0)))
            if self.scrollView.contentSize != contentSize {
                self.scrollView.contentSize = contentSize
            }

            self.updateNavigationScrolling(transition: transition)
            if let navigationBarView = self.navigationBarView.view as? ChatListNavigationBar.View {
                navigationBarView.deferScrollApplication = false
                navigationBarView.applyCurrentScroll(transition: transition)
            }

            if let removedSearchBar {
                if !transition.animation.isImmediate,
                   let navigationBarView = self.navigationBarView.view as? ChatListNavigationBar.View,
                   let placeholderNode = navigationBarView.searchContentNode?.placeholderNode {
                    removedSearchBar.transitionOut(to: placeholderNode, transition: transition.containedViewLayoutTransition, completion: { [weak removedSearchBar] in
                        removedSearchBar?.view.removeFromSuperview()
                    })
                } else {
                    removedSearchBar.view.removeFromSuperview()
                }
            }

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// "Use as Address For": picks what a collectible username is the address of — the profile, the wallet, or a chat the
/// account owns.
public final class WalletUsernameAddressScreen: ViewControllerComponentContainer {
    override public var navigationBarTransitionSource: NavigationBarTransitionSource? {
        guard self.isNodeLoaded else {
            return nil
        }
        return (self.node.hostView.componentView as? WalletUsernameAddressScreenComponent.View)?.navigationTransitionHeader
    }

    public init(context: AccountContext, username: String, completion: @escaping (WalletUsernameAddressTarget) -> Void) {
        let updatedPresentationData = presentationDataWithDefaultAccent((
            initial: context.sharedContext.currentPresentationData.with { $0 },
            signal: context.sharedContext.presentationData
        ))
        super.init(
            context: context,
            component: WalletUsernameAddressScreenComponent(context: context, username: username, completion: completion),
            navigationBarAppearance: .none,
            theme: .default,
            updatedPresentationData: updatedPresentationData
        )
        self.ready.set(.never())
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(customView: UIView())
        self.navigationPresentation = .modal
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func preferredContentSizeForLayout(_ layout: ContainerViewLayout) -> CGSize? {
        guard layout.metrics.widthClass == .regular else {
            return nil
        }
        return CGSize(width: min(480.0, layout.size.width - 20.0), height: min(layout.size.width, layout.size.height) - 88.0)
    }
}

/// Opens the picker for `username` over `controller`; the picker assigns the username (`fragment.assignUsername`), and
/// `controller` confirms it with a toast.
public func openWalletUsernameAddressScreen(context: AccountContext, username: String, from controller: ViewController) {
    WalletUsernameBackdrops.shared.load(context: context, usernames: [username])
    let screen = WalletUsernameAddressScreen(context: context, username: username, completion: { [weak controller] target in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let strings = presentationData.strings
        let title: String
        switch target {
        case .wallet:
            title = strings.Wallet_Username_MyWallet
        case let .peer(peer):
            title = peer.id == context.account.peerId ? strings.Wallet_Username_MyProfile : peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
        }
        controller?.present(UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: strings.Wallet_Username_AssignedToast("@" + username, title).string, timeout: nil, customUndoText: nil),
            elevatedLayout: false,
            animateInAsReplacement: false,
            action: { _ in return false }
        ), in: .current)
    })
    controller.push(screen)
}

private enum WalletUsernameBindingError {
    case assign(AssignCollectibleUsernameError)
    case wallet(WalletContext.WalletError)
}

/// A transaction's cost as an alert's last line (`Wallet.Sign.Fee`, with its fiat value where the wallet has a rate): the
/// wallet binding's is the amount sent to the NFT and the network fee, a bot payment's the network fee alone (its
/// amount is on the button).
private func walletUsernameFeeText(_ fee: Int64, walletContext: WalletContext, presentationData: PresentationData) -> String? {
    let strings = presentationData.strings
    let dateTimeFormat = presentationData.dateTimeFormat
    let formattedFee = formatTonAmountText(fee, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 9, formatString: strings.Currency_Grams)
    let fiat = walletContext.stateValue.fiat
    if let rate = fiat.selectedRate {
        let currency = fiat.selectedCurrency
        let fiatValue = Double(fee) / 1_000_000_000.0 * rate.unitsPerGram
        let fiatFee: String
        if fiatValue > 0.0, fiatValue < 0.01 {
            fiatFee = "<\(currency.symbol)0\(dateTimeFormat.decimalSeparator)01"
        } else {
            fiatFee = formatTonFiatValue(fee, rate: rate.unitsPerGram, currencySymbol: currency.symbol, maxDecimalPositions: 2, dateTimeFormat: dateTimeFormat)
        }
        return strings.Wallet_Sign_FeeWithFiat(formattedFee, fiatFee).string
    }
    return strings.Wallet_Sign_Fee(formattedFee).string
}

/// An alert's text that appears once `text` gives one (nothing until then).
private final class WalletUsernameAlertDeferredTextComponent: Component {
    typealias EnvironmentType = AlertComponentEnvironment

    let text: Signal<String?, NoError>

    init(text: Signal<String?, NoError>) {
        self.text = text
    }

    static func ==(lhs: WalletUsernameAlertDeferredTextComponent, rhs: WalletUsernameAlertDeferredTextComponent) -> Bool {
        return lhs === rhs
    }

    final class View: UIView {
        private let textView = ComponentView<AlertComponentEnvironment>()
        private var disposable: Disposable?
        private var value: String?
        private weak var state: EmptyComponentState?

        deinit {
            self.disposable?.dispose()
        }

        func update(component: WalletUsernameAlertDeferredTextComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
            self.state = state
            if self.disposable == nil {
                self.disposable = (component.text
                |> deliverOnMainQueue).start(next: { [weak self] value in
                    guard let self, self.value != value else {
                        return
                    }
                    self.value = value
                    self.state?.updated(transition: .spring(duration: 0.4))
                })
            }
            guard let value = self.value else {
                self.textView.view?.isHidden = true
                return CGSize(width: availableSize.width, height: 0.0)
            }
            let size = self.textView.update(
                transition: transition,
                component: AnyComponent(AlertTextComponent(content: .plain(value), color: .secondary)),
                environment: { environment[AlertComponentEnvironment.self] },
                containerSize: availableSize
            )
            if let view = self.textView.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    self.addSubview(view)
                    view.frame = CGRect(origin: .zero, size: size)
                    ComponentTransition.easeInOut(duration: 0.25).setAlpha(view: view, alpha: 1.0)
                }
                view.isHidden = false
                transition.setFrame(view: view, frame: CGRect(origin: .zero, size: size))
            }
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
