import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import SolidRoundedButtonNode
import MessageWidget
import MessageWidgetStorage
import ChatMessageWidgetBubbleContentNode
import ProfileModel
import NavigationExpansionTransition
import UIKitRuntimeUtils
import ComponentFlow
import EdgeEffect
import GlassBackgroundComponent

/// The bot's profile page as its widget (widget-sandbox bot-profile, sdk-v1 §2.19; the client design
/// `docs/superpowers/specs/2026-11-16-bot-profile-widget-design.md`): the widget the screen's width and at least the
/// viewport tall, scrolling as one page, with a header backing (the screen's own bar draws back over it) and the bottom
/// button over it, each on its own backing; their taps are the screen's.
final class ProfileWidgetPage: UIView {
    /// What the bottom button does (design §4): Start before Start, Restart for a blocked bot, then the bot's app or
    /// its chat.
    enum Phase: Equatable {
        case start
        case restart
        case openApp
        case message
    }

    /// The page's geometry, from the screen's layout: the device's edges and the bar's button row (the header is a
    /// scrolled profile's: its name and status in the bar, its bottom 26 pt under the row), the whole area edge to edge.
    struct Geometry: Equatable {
        var size: CGSize
        var deviceSafeArea: MessageWidgetSafeArea
        var rowCenterY: CGFloat
        /// The bottom button's side insets: iPhone Duo's bottom-edge rule (`bottomEdgeSideInsets()`), the safe insets
        /// on every other device.
        var buttonSideInsets: UIEdgeInsets

        /// The header's bottom (`ProfileCollapseMetrics.headerBottomOffset`).
        var headerBottom: CGFloat {
            return max(self.deviceSafeArea.top, self.rowCenterY + ProfileCollapseMetrics.headerBottomOffset)
        }
    }

    let botId: EnginePeer.Id
    let widget: BotProfileWidget
    private let context: AccountContext
    private let instance: MessageWidgetInstance
    private let backgroundView = UIView()
    private let scrollView = ProfileWidgetPageScrollView()
    /// The header as a chat's (the user, 2026-11-16: "a custom header, similar to what we do in chat, with a central
    /// island"): the profile's soft top edge over the widget, and a glass island on the bar's row with the name and the
    /// status, the chat's title pill's size, glass and type; the bar's own back and ⋯ beside it.
    private let topEdgeView = EdgeEffectView()
    /// The island's glass container: native glass fades only through its container, and the chat's expansion fades the
    /// island with the page's background (the card's own glass is the pill under it meanwhile; both at once would draw
    /// the pill twice, lighter).
    private let islandContainer = GlassBackgroundContainerView()
    private let island = GlassBackgroundView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    /// The header's labels are on loan to the chat's expansion: the layout leaves them where the renderer put them.
    private var isLentToExpansion = false
    private let buttonBacking = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
    private let button: SolidRoundedButtonNode
    private(set) var phase: Phase
    private var geometry: Geometry?
    /// The page's first layout waits, on main, for the widget's boot and its first tiles, up to this in all, so the
    /// push (or the chat's expansion) that shows the page starts with the widget laid out and painted (the user,
    /// 2026-11-17: "wait synchronously with a generous timeout"). Measured 8–28 ms on the simulator, on QuickJS and
    /// JSC; past this the page opens as a bubble does, on the placeholder, and lays out again when the widget lands.
    static let firstFrameTimeout: TimeInterval = 1.0
    /// The first layout, the painted one, is done.
    private var didLayOutFirstFrame = false
    private var presentationData: PresentationData
    private let requests = DisposableDict<Int64>()
    private let hapticFeedback = HapticFeedback()
    /// The page's `local` and `session` commits, under (account, bot) (design §6.3).
    private let storageSink: MessageWidgetStorageSink

    /// The button was tapped in `phase`.
    var onButton: ((Phase) -> Void)?
    /// Shows the wallet's window over the profile (a bubble's, sdk-v1 §2.18); false when it cannot.
    var present: ((ViewController) -> Bool)?
    private let bot: EnginePeer
    /// The widget cannot run: it did not start, or it stopped (a limit, a crash). The screen shows the normal profile
    /// (design §6.6), once per page.
    var onFailed: (() -> Void)?
    private var didFail = false
    /// The cached widget's `public_data_hash`, which each poll sends (never the loop's last answer: design §6.4).
    private var publicDataHash: Int64?
    private var isPolling = false
    private var pollTimer: SwiftSignalKit.Timer?
    /// When the poll the last answer scheduled is due (`pollClock`); nil while a poll is unanswered. Kept while the page
    /// is hidden, so showing it again keeps the answer's period.
    private var pollDue: Double?
    private let pollDisposable = MetaDisposable()
    /// A link the widget opens: `concealed`, a widget's openLink, always asks first; otherwise a t.me link, opened as a
    /// link in a message is.
    var onOpenUrl: ((String, Bool) -> Void)?
    /// The widget's copyText (sdk-v1 §2.15): the screen copies and says what was copied, or says why it may not.
    var onCopyText: ((String) -> Void)?
    /// False for the debug path's page, which polls nothing (its widget is not the bot's).
    var pollsPublicData = true

    /// The bot's shared state (bots.getProfileWidgetPublicData), which writes a new state into the cached widget; a seam
    /// for tests.
    static var requestPublicData: (AccountContext, EnginePeer.Id, Int64?) -> Signal<BotProfileWidgetPublicData, BotProfileWidgetError> = { context, botId, hash in
        return context.engine.peers.requestBotProfileWidgetPublicData(botId: botId, hash: hash)
    }

    /// The widget's request to its bot (bots.getProfileWidgetQueryAnswer); a seam for tests.
    static var requestAnswer: (AccountContext, EnginePeer.Id, BotWidgetQueryType, Data) -> Signal<Data?, BotWidgetQueryError> = { context, botId, queryType, data in
        return context.engine.peers.requestBotProfileWidgetQueryAnswer(botId: botId, data: data, queryType: queryType)
    }

    /// nil when the payload does not decode or the widget cannot be made: the screen shows the normal profile.
    init?(context: AccountContext, bot: EnginePeer, botId: EnginePeer.Id, title: String, status: String, widget: BotProfileWidget, viewer: MessageWidgetViewer?, phase: Phase, storage: MessageWidgetStorage, storageSink: MessageWidgetStorageSink, debugHTML: String? = nil, presentationData: PresentationData) {
        // `debugHTML`: the debug path's widget in place of the payload (design §6.8).
        guard let html = debugHTML ?? widget.html() else {
            return nil
        }
        // The wallet as a bubble's: ready on this device for the account (the runtime drops it without can_query).
        let wallet = MessageWidgetWalletAvailability.isReady(accountId: context.account.peerId.id._internalGetInt64Value())
        let messageContext = MessageWidgetContext(canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, viewer: viewer, wallet: wallet, surface: .profile)
        guard let instance = MessageWidgetInstance(source: html, theme: profileWidgetTheme(presentationData.theme), stoppedLabel: presentationData.strings.Message_WidgetStopped, maxMessageLength: Int(context.userLimits.maxMessageLength), locale: presentationData.strings.baseLanguageCode, storage: storage, context: messageContext, state: MessageWidgetState(chatData: widget.chatData, publicData: widget.publicData)) else {
            return nil
        }
        self.context = context
        self.botId = botId
        self.widget = widget
        self.instance = instance
        self.bot = bot
        self.storageSink = storageSink
        self.publicDataHash = widget.publicDataHash
        self.phase = phase
        self.presentationData = presentationData
        self.button = SolidRoundedButtonNode(title: ProfileWidgetPage.title(phase, presentationData.strings), theme: SolidRoundedButtonTheme(theme: presentationData.theme), glass: true, glassInset: true, height: 50.0, cornerRadius: 25.0)
        // A page's ceiling (profile.json tables.surfaces: 4000, provisional).
        instance.maximumHeight = 4000.0
        super.init(frame: .zero)

        // The page's colour as a view of its own, which the chat's expansion fades in under the card.
        self.backgroundView.backgroundColor = presentationData.theme.list.plainBackgroundColor
        self.backgroundView.isUserInteractionEnabled = false
        self.addSubview(self.backgroundView)
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.scrollView.showsVerticalScrollIndicator = false
        self.addSubview(self.scrollView)
        self.scrollView.addSubview(instance.view)
        // Touches on a page (design §6.2, SDK v1 §5.5): vertical drags are the page's scroll; a sideways drag the press
        // claims for the widget fails the back swipe (but at the screen's edge, where the policy claims nothing) and
        // the scroll's pan, as in a chat; every tap is the widget's, and a hold only where it claims one.
        let widgetView = instance.view
        widgetView.interactiveTransitionGestureRecognizerTest = { [weak widgetView] point in
            return widgetView?.claimsHorizontalDrag(at: point) ?? false
        }
        self.scrollView.widgetView = widgetView
        // The page bounces at both ends with the document's canvas colour behind it (design §6.2), not the page's own.
        widgetView.onCanvasColorChange = { [weak self] color in
            self?.scrollView.backgroundColor = color.map { UIColor(cgColor: $0) }
        }

        // The island's labels as the chat's title pill draws them (`ChatTitleComponent`).
        self.titleLabel.text = title
        self.titleLabel.font = Font.semibold(17.0)
        self.titleLabel.textColor = presentationData.theme.chat.inputPanel.panelControlColor
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.island.contentView.addSubview(self.titleLabel)
        self.statusLabel.text = status
        self.statusLabel.font = Font.regular(12.0)
        self.statusLabel.textColor = presentationData.theme.chat.inputPanel.inputControlColor
        self.statusLabel.lineBreakMode = .byTruncatingTail
        self.island.contentView.addSubview(self.statusLabel)
        self.topEdgeView.isUserInteractionEnabled = false
        self.addSubview(self.topEdgeView)
        self.island.isUserInteractionEnabled = false
        self.islandContainer.isUserInteractionEnabled = false
        self.islandContainer.contentView.addSubview(self.island)
        self.addSubview(self.islandContainer)
        self.addSubview(self.buttonBacking)
        self.addSubview(self.button.view)
        self.button.pressed = { [weak self] in
            guard let self else {
                return
            }
            self.onButton?(self.phase)
        }

        instance.onStorageCommit = { [weak storageSink] commit in
            storageSink?.commit(commit)
        }
        instance.onLayoutChange = { [weak self] in
            guard let self else {
                return
            }
            if self.instance.failedToStart {
                self.fail()
                return
            }
            self.relayout()
        }
        instance.onStopped = { [weak self] in
            self?.fail()
        }
        instance.onPublicDataPollingChange = { [weak self] wants in
            self?.setPolling(wants)
        }
        instance.onBridge = { [weak self] call in
            self?.handle(call)
        }
        instance.setVisible(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.requests.dispose()
        self.pollDisposable.dispose()
        self.pollTimer?.invalidate()
        // The page's last area is written now, not a second after (the bubble's hidden or destroyed widget).
        MessageWidgetStorageStore.shared.flush(self.storageSink.key)
        self.instance.destroy()
    }

    private static func title(_ phase: Phase, _ strings: PresentationStrings) -> String {
        switch phase {
        case .start:
            return strings.Bot_Start
        case .restart:
            return strings.Bot_Unblock
        case .openApp:
            return strings.PeerInfo_OpenAppButton
        case .message:
            return strings.PeerInfo_ButtonMessage
        }
    }

    /// The theme or the language changed: the widget gets the page's theme as an event, the page's own parts their
    /// colours and the button its title.
    func update(presentationData: PresentationData) {
        guard presentationData.theme !== self.presentationData.theme || presentationData.strings !== self.presentationData.strings else {
            return
        }
        let themeChanged = presentationData.theme !== self.presentationData.theme
        self.presentationData = presentationData
        if themeChanged {
            self.instance.setTheme(profileWidgetTheme(presentationData.theme))
            self.backgroundView.backgroundColor = presentationData.theme.list.plainBackgroundColor
            self.titleLabel.textColor = presentationData.theme.chat.inputPanel.panelControlColor
            self.statusLabel.textColor = presentationData.theme.chat.inputPanel.inputControlColor
            self.button.updateTheme(SolidRoundedButtonTheme(theme: presentationData.theme))
        }
        self.button.title = ProfileWidgetPage.title(self.phase, presentationData.strings)
        self.relayout()
    }

    func update(title: String, status: String) {
        guard title != self.titleLabel.text || status != self.statusLabel.text else {
            return
        }
        self.titleLabel.text = title
        self.statusLabel.text = status
        self.relayout()
    }

    func update(phase: Phase) {
        guard phase != self.phase else {
            return
        }
        self.phase = phase
        self.button.title = ProfileWidgetPage.title(phase, self.presentationData.strings)
        self.relayout()
    }

    /// The bot's state changed (a new full user, updateBotProfileWidgetData, polling): the running widget gets it as
    /// events, never a re-creation; the next poll sends the new hash.
    func update(state: MessageWidgetState, publicDataHash: Int64?) {
        self.publicDataHash = publicDataHash
        self.instance.setState(state)
    }

    private func fail() {
        guard !self.didFail else {
            return
        }
        self.didFail = true
        self.setPolling(false)
        self.onFailed?()
    }

    // MARK: - Polling the bot's shared state

    /// widget-sandbox W2 on a page (design §6.4): while the widget wants it (it watches, and is on screen with the app
    /// active), a poll at once with the cached hash, then after each answer's period, 30 s after a failure. Hidden and
    /// shown again, the page polls when the last answer's poll is due, not at once
    /// (`profileWidgetPublicDataPollStartDelay`).
    private func setPolling(_ isPolling: Bool) {
        let isPolling = isPolling && self.pollsPublicData
        guard self.isPolling != isPolling else {
            return
        }
        self.isPolling = isPolling
        self.pollTimer?.invalidate()
        self.pollTimer = nil
        if isPolling {
            let delay = profileWidgetPublicDataPollStartDelay(now: ProfileWidgetPage.pollClock(), due: self.pollDue)
            if delay > 0.0 {
                self.startPollTimer(after: delay)
            } else {
                self.pollNow()
            }
        } else {
            self.pollDisposable.set(nil)
        }
    }

    private func pollNow() {
        guard self.isPolling else {
            return
        }
        self.pollDue = nil
        self.pollDisposable.set((ProfileWidgetPage.requestPublicData(self.context, self.botId, self.publicDataHash)
        |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            switch result {
            case let .notModified(period), let .updated(_, _, period):
                self?.schedulePoll(after: profileWidgetPublicDataPollDelay(period: period))
            }
        }, error: { [weak self] _ in
            self?.schedulePoll(after: profileWidgetPublicDataPollDelay(period: nil))
        }))
    }

    private func schedulePoll(after delay: Double) {
        guard self.isPolling else {
            return
        }
        self.pollDue = ProfileWidgetPage.pollClock() + delay
        self.startPollTimer(after: delay)
    }

    /// Seconds on a clock that goes on while the device sleeps (Darwin's `CLOCK_MONOTONIC`) and never jumps with the
    /// wall clock: a page hidden before a night's sleep polls at once when shown again.
    private static func pollClock() -> Double {
        return Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000.0
    }

    private func startPollTimer(after delay: Double) {
        self.pollTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            self?.pollTimer = nil
            self?.pollNow()
        }, queue: Queue.mainQueue())
        self.pollTimer = timer
        timer.start()
    }

    func update(geometry: Geometry) {
        guard geometry != self.geometry else {
            return
        }
        self.geometry = geometry
        self.relayout()
    }

    /// Lays the page out for the last geometry: the button's height first, since the widget is told what it covers.
    private func relayout() {
        guard let geometry = self.geometry else {
            return
        }
        let size = geometry.size
        let device = geometry.deviceSafeArea
        let buttonMinX = 16.0 + geometry.buttonSideInsets.left
        let buttonWidth = max(0.0, size.width - buttonMinX - 16.0 - geometry.buttonSideInsets.right)
        let buttonHeight = self.button.updateLayout(width: buttonWidth, transition: .immediate)
        let buttonArea = buttonHeight + 16.0
        let buttonFrame = CGRect(x: buttonMinX, y: size.height - device.bottom - buttonArea + 8.0, width: buttonWidth, height: buttonHeight)
        self.button.frame = buttonFrame
        self.buttonBacking.frame = CGRect(x: 0.0, y: size.height - device.bottom - buttonArea, width: size.width, height: buttonArea + device.bottom)

        let headerBottom = geometry.headerBottom
        // The profile's soft edge (its scrolled page's pocket): the page's colour at 85 %, opaque to the row, clear by
        // 58 pt under it.
        let edgeHeight = geometry.rowCenterY + 58.0
        self.topEdgeView.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: edgeHeight)
        self.topEdgeView.update(content: self.presentationData.theme.list.plainBackgroundColor, blur: true, alpha: 0.85, rect: CGRect(origin: CGPoint(), size: CGSize(width: size.width, height: edgeHeight)), edge: .top, edgeSize: 72.0, transition: .immediate)

        // The island: the chat's title pill (44 pt, 14 pt inside its sides, its content at least 150 pt), centred on the
        // bar's row between its buttons.
        let bandWidth = size.width - device.left - device.right
        let room = profileTitleRoomWidth(bandWidth: bandWidth, rowButtonCount: 1)
        let sideInset: CGFloat = 14.0
        let maxContentWidth = max(0.0, room - sideInset * 2.0)
        let titleFitted = self.titleLabel.sizeThatFits(CGSize(width: maxContentWidth, height: 100.0))
        let statusFitted = self.statusLabel.sizeThatFits(CGSize(width: maxContentWidth, height: 100.0))
        let titleSize = CGSize(width: min(ceil(titleFitted.width), maxContentWidth), height: ceil(titleFitted.height))
        let statusSize = CGSize(width: min(ceil(statusFitted.width), maxContentWidth), height: ceil(statusFitted.height))
        let contentWidth = min(maxContentWidth, max(min(150.0, maxContentWidth), max(titleSize.width, statusSize.width)))
        let islandSize = CGSize(width: contentWidth + sideInset * 2.0, height: 44.0)
        let islandFrame = CGRect(x: floor(device.left + (bandWidth - islandSize.width) * 0.5), y: floor(geometry.rowCenterY - islandSize.height * 0.5), width: islandSize.width, height: islandSize.height)
        let isDark = self.presentationData.theme.overallDarkAppearance
        let containerFrame = CGRect(x: 0.0, y: 0.0, width: size.width, height: max(edgeHeight, islandFrame.maxY + 20.0))
        self.islandContainer.frame = containerFrame
        self.islandContainer.update(size: containerFrame.size, isDark: isDark, transition: .immediate)
        self.island.frame = islandFrame
        self.island.update(size: islandSize, cornerRadius: islandSize.height * 0.5, isDark: isDark, tintColor: .init(kind: .panel), transition: .immediate)
        if !self.isLentToExpansion {
            let contentHeight = titleSize.height + statusSize.height
            let top = floor((islandSize.height - contentHeight) * 0.5)
            self.titleLabel.frame = CGRect(x: floor((islandSize.width - titleSize.width) * 0.5), y: top, width: titleSize.width, height: titleSize.height)
            self.statusLabel.frame = CGRect(x: floor((islandSize.width - statusSize.width) * 0.5), y: top + titleSize.height, width: statusSize.width, height: statusSize.height)
        }

        self.backgroundView.frame = CGRect(origin: .zero, size: size)
        self.instance.safeArea = device
        self.instance.contentSafeArea = MessageWidgetContentSafeArea(top: headerBottom - device.top, bottom: buttonArea)
        self.instance.viewportHeight = size.height
        let widgetSize: CGSize
        if self.didLayOutFirstFrame {
            widgetSize = self.instance.layout(width: size.width)
        } else {
            self.didLayOutFirstFrame = true
            widgetSize = self.instance.layoutPainted(width: size.width, timeout: ProfileWidgetPage.firstFrameTimeout)
        }
        // A widget that cannot start inside the boot this layout waits for (an extension stopped for the session) gets no
        // layout change to say so: the screen shows the normal profile, on the next turn, out of this layout.
        if self.instance.failedToStart {
            DispatchQueue.main.async { [weak self] in
                self?.fail()
            }
        }
        // A page is at least the viewport tall (sdk-v1 §2.19); below a shorter document the page's background shows.
        let pageHeight = max(widgetSize.height, size.height)
        self.scrollView.frame = CGRect(origin: .zero, size: size)
        self.scrollView.contentSize = CGSize(width: size.width, height: pageHeight)
        self.instance.view.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: widgetSize.height)
    }

    // MARK: - The chat's expansion

    /// The page's side of the chat → profile expansion: the island's name and status take the chat's title and status
    /// where they stand (the chat's pill grows from the island's place, `holdsHeader`), the chat's avatar button stays
    /// in the bar and becomes ⋯ there, the page's colour, its soft top edge and the island's glass come in as the
    /// profile's background does, the widget as its cards do, the button as its buttons do. Screen coordinates.
    func lendExpansionDestination(in screenView: UIView, screenCornerRadii: CornerRadii, backButtonFrame: CGRect?) -> NavigationExpansionDestinationLoan? {
        guard !self.isLentToExpansion, let geometry = self.geometry else {
            return nil
        }
        let colors = [self.titleLabel.textColor ?? .white, self.statusLabel.textColor ?? .white]
        // Placed from the island's frame and theirs in it: the glass view's content view may not be laid out yet when a
        // push lends the page it has just made, and a conversion through it lands half the island's width off.
        let islandFrame = self.island.frame
        let labels = [self.titleLabel, self.statusLabel].map { label -> NavigationExpansionLabel in
            let center = CGPoint(x: label.bounds.midX, y: label.bounds.midY)
            let screenCenter = self.convert(CGPoint(x: islandFrame.minX + label.frame.midX, y: islandFrame.minY + label.frame.midY), to: screenView)
            return NavigationExpansionLabel(view: label, textCenter: center, textSize: label.bounds.size, screenCenter: screenCenter, coloring: .none)
        }
        // No avatar: the chat's avatar button stays in the bar, whose morph turns it into ⋯
        // (`ProfileWidgetPageExpansionDestination.keepsCompanionInBar`).
        self.isLentToExpansion = true
        return NavigationExpansionDestinationLoan(
            avatar: nil,
            photo: nil,
            avatarView: nil,
            avatarRestFrame: .zero,
            labels: labels,
            labelColors: colors,
            carriedEdge: self.convert(CGPoint(x: 0.0, y: geometry.headerBottom), to: screenView).y,
            appearingViews: [self.button.view],
            // The island's glass with the page's background: while the background is clear the card's glass is the pill.
            backgroundViews: [self.backgroundView, self.topEdgeView, self.islandContainer],
            listViews: [self.scrollView, self.buttonBacking],
            patternViews: [],
            glassTint: nil,
            screenCornerRadii: screenCornerRadii,
            backButtonFrame: backButtonFrame,
            holdsHeader: true
        )
    }

    /// The labels come home to the header and are laid out again.
    func returnExpansionDestination() {
        guard self.isLentToExpansion else {
            return
        }
        self.isLentToExpansion = false
        for label in [self.titleLabel, self.statusLabel] {
            label.removeFromSuperview()
            label.transform = .identity
            label.alpha = 1.0
            self.island.contentView.addSubview(label)
        }
        self.relayout()
    }

    private func handle(_ call: MessageWidgetInstance.BridgeCall) {
        switch call {
        case let .request(id, data, wallet):
            // sdk-v1 §2.14 on a page: bots.getProfileWidgetQueryAnswer; one outcome reaches the widget.
            let signal = ProfileWidgetPage.requestAnswer(self.context, self.botId, .data(withWallet: wallet), data)
            self.requests.set((signal |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                self?.instance.completeRequest(id: id, outcome: .answered(result))
            }, error: { [weak self] error in
                let outcome: MessageWidgetRequestOutcome
                switch error {
                case .timeout:
                    outcome = .timeout
                case .rateLimited:
                    outcome = .rateLimited
                case .failed:
                    outcome = .failed
                }
                self?.instance.completeRequest(id: id, outcome: outcome)
            }), forKey: id)
        case let .wallet(id, call):
            // sdk-v1 §2.18 on a page: the bubble's wallet window over the profile, then the bot's query with the
            // outcome, held by the shared coordinator so a payment that went out reaches the bot after the page goes.
            let context = self.context
            let botId = self.botId
            let bot = self.bot
            let present: (ViewController) -> Bool = { [weak self] controller in
                return self?.present?(controller) ?? false
            }
            MessageWidgetWalletCalls.shared.handle(call: call, hasBot: true, perform: { done in
                MessageWidgetWallet.perform(MessageWidgetWallet.Request(context: context, bot: bot, call: call, present: present), done)
            }, query: { queryType, data in
                return ProfileWidgetPage.requestAnswer(context, botId, queryType, data)
            }, completion: { [weak instance = self.instance] outcome in
                instance?.completeRequest(id: id, outcome: outcome)
            })
        case let .openLink(url):
            self.onOpenUrl?(url, true)
        case let .openTelegramLink(url):
            self.onOpenUrl?(url, false)
        case let .copyText(text):
            self.onCopyText?(text)
        case let .haptic(kind, value):
            switch (kind, value) {
            case ("impact", "light"), ("impact", "soft"):
                self.hapticFeedback.impact(.light)
            case ("impact", "medium"):
                self.hapticFeedback.impact(.medium)
            case ("impact", "heavy"), ("impact", "rigid"):
                self.hapticFeedback.impact(.heavy)
            case ("notification", "success"):
                self.hapticFeedback.success()
            case ("notification", "error"):
                self.hapticFeedback.error()
            case ("notification", "warning"):
                self.hapticFeedback.warning()
            default:
                self.hapticFeedback.tap()
            }
        default:
            break
        }
    }

}

/// The widget's theme on a profile page: the bubble's keys, in the page's colours (design §6.2), so `bg_color` is the
/// page behind the header and the button.
/// Where a page's widget runs: the placement (`MessageWidgetIsolation`) and the engine there (`MessageWidgetEngine`). A
/// change of either remakes the page (the availability notice reports both), as the bubbles' registry keys by both.
struct ProfileWidgetPageHost: Hashable {
    let placement: MessageWidgetIsolation.Placement
    let engine: MessageWidgetEngineKind

    static var current: ProfileWidgetPageHost {
        let placement = MessageWidgetIsolation.placement
        return ProfileWidgetPageHost(placement: placement, engine: MessageWidgetEngine.engine(for: placement))
    }
}

func profileWidgetTheme(_ theme: PresentationTheme) -> MessageWidgetInstance.Theme {
    func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0.0, g: CGFloat = 0.0, b: CGFloat = 0.0, a: CGFloat = 0.0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(round(r * 255.0)), Int(round(g * 255.0)), Int(round(b * 255.0)))
    }
    let list = theme.list
    let background = hex(list.plainBackgroundColor)
    let params: [String: String] = [
        "bg_color": background,
        "text_color": hex(list.itemPrimaryTextColor),
        "hint_color": hex(list.itemSecondaryTextColor),
        "link_color": hex(list.itemAccentColor),
        "button_color": hex(list.itemCheckColors.fillColor),
        "button_text_color": hex(list.itemCheckColors.foregroundColor),
        "secondary_bg_color": hex(list.blocksBackgroundColor),
        "accent_text_color": hex(list.itemAccentColor),
        "subtitle_text_color": hex(list.itemSecondaryTextColor),
        "destructive_text_color": hex(list.itemDestructiveColor),
        "section_bg_color": hex(list.itemBlocksBackgroundColor),
        "section_header_text_color": hex(list.sectionHeaderTextColor),
        "section_separator_color": hex(list.itemBlocksSeparatorColor),
        "header_bg_color": background,
        "bottom_bar_bg_color": background,
    ]
    return MessageWidgetInstance.Theme(colorScheme: theme.overallDarkAppearance ? .dark : .light, params: params, button: MessageWidgetInstance.Theme.ButtonTokens(bg: params["button_color"], text: params["button_text_color"]))
}

/// The page's scroll view: its pan does not begin on a mostly sideways move (`dx >= dy`, the widget recognizer's own
/// test) whose press the widget takes as a horizontal drag, which a fast swipe can deliver past both thresholds at once
/// (the chat list's `touchTakesHorizontalDrag` for the bubble).
final class ProfileWidgetPageScrollView: UIScrollView {
    weak var widgetView: MessageWidgetView?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.panGestureRecognizer, let widgetView = self.widgetView {
            let translation = self.panGestureRecognizer.translation(in: self)
            if translation != .zero, abs(translation.x) >= abs(translation.y) {
                let location = self.panGestureRecognizer.location(in: self)
                let down = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                if widgetView.takesHorizontalDrag(at: self.convert(down, to: widgetView)) {
                    return false
                }
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}
