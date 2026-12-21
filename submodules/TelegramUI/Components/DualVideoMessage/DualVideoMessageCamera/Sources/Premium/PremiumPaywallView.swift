import UIKit
import Display
import DualRoundVideoModel

/// Telegram Premium's paywall for the round video features, laid out as Telegram's own on iOS 26 (Telegram-iOS master:
/// `PremiumDemoScreen` in a glass `SheetComponent`; the pages and their dots as `PremiumLimitsListScreen` has them): a
/// card floating 6 pt in from the screen's edges over a dimmed screen, its top 38 round, its bottom following the
/// screen's corners; up top a square of Premium's breathing colours and Telegram's phone in it, cut off by the square's
/// bottom edge, the page's feature drifting out from behind it (`PaywallDecorationView`); under it the feature's name (semibold 17) and a line about it (17), the
/// dots, and the subscribe button — a 52 pt glass capsule 30 pt in from the sides, 30 pt over the card's bottom; the
/// violet glass cross at the top left. It rises on the keyboard's curve (0.4 s, the dimming over 0.3 s), and goes
/// with the cross, a tap outside or a swipe down (past a tenth of its height, or flung).
///
/// Paywall 2.0: the phone's screen is our camera screen in miniature, and the circle on it is ours, live from the
/// cameras. The recording pauses as the paywall opens, and the circle jumps out of its place into the phone as the card
/// rises (`PaywallHop`). There, the camera screen's controls under it in miniature, it shows the page's feature on a
/// loop — a finger on the feature's control (bigger, ringed in Premium's colours), the live circle answering: the
/// second camera, the swaps, the shapes, the signs, whose effects burst out past the phone and the card. There is one
/// live circle: as the pages turn it is thrown up out of its phone, hangs over them as the phones slide on under it,
/// and drops into the phone they come to rest on (`PaywallCarry`), turning on its way into that page's start. A locked
/// shape tapped opens the shapes' page from it: the island open on it, as the camera's was, the circle turning into it
/// as it flies in, the demo going round from it. However it is closed, the circle jumps out of the phone back into its
/// place on the camera screen as the card goes, and the paused recording is there again — subscribed, in the shape that
/// opened the paywall, chosen now. "Recording paused" pops out of the card's top edge and rides on it.
///
/// It is a view of the recording screen's, over its controls, and takes every touch until it has gone.
@available(iOS 17.0, *)
final class PremiumPaywallView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    /// The camera's side of paywall 2.0.
    struct Live {
        /// The camera's circle, live, as it is now: it flies into the phone of the page the paywall opens on.
        let flying: PaywallLiveCircle
        /// The circle's canvas on the camera screen (the circle and the margin round it), in that screen's view: where it flies
        /// out of, and back into.
        let home: () -> CGRect
        /// The shape it flies home in: the camera's (once subscribed, the one that opened the paywall).
        let homeShape: () -> DualRoundVideoShape
        /// The flying circle is on the screen over the camera's: that one can go (it waits unseen).
        let departed: () -> Void
        /// The paywall starts to go (however it was closed): the camera turns to what the circle comes back to.
        let closing: () -> Void
        /// The circle is back over its place: the camera's — or the message's picture, stopped — comes back under it,
        /// and the camera takes it (to go at once, or to dissolve into that picture).
        let landed: (PaywallLiveCircle) -> Void
        /// It touched down in its place, back (the first touch, before it is still).
        let arrived: () -> Void
        /// Signs shown to the cameras, for the effects' page: what to do with each (its kind, where in the live circle's
        /// square) — nil: no more looked for.
        let listen: (((DualRoundVideoReaction.Kind, CGPoint) -> Void)?) -> Void
    }

    /// "Subscribe": the app's Premium screen opens over it; it stays as it is until it is told (`unlocked`).
    var onSubscribe: (() -> Void)?
    /// It has gone, whichever way (closed, swiped away, subscribed).
    var onDismissed: (() -> Void)?
    /// The toast that pops out of the card's top edge as it comes up (`**bold**` words): the recording is paused.
    var toast: String?

    private let strings: DualVideoMessageStrings
    /// The page it opens on.
    private let initialPage: Int
    /// The locked shape tapped on the camera (the shapes' page starts from it).
    private let focusShape: DualRoundVideoShape?
    private let live: Live?

    private let dimView = UIView()
    private let host = PaywallPassThroughView()
    private let cardFrame = UIView()
    private let card = UIView()
    private let cardBackground = UIView()
    private let gradient = PaywallGradientView()
    private let pager = UIScrollView()
    private var pages: [PaywallPageView] = []
    private let indicator: PaywallPageIndicator
    private let closeButton: PaywallCloseButton
    private let subscribeButton: PremiumGlassButton
    private weak var toastView: GlassToastView?
    /// Over the card, one for each page, going aside with it: the signs' effects burst here, out past the phone and the
    /// card.
    private var effectsViews: [UIView] = []

    /// The live circle (there is one): flying in or home (`hop`), still in the phone of `restingPage`, or carried from
    /// phone to phone (`carry`).
    private var circle: PaywallLiveCircle?
    private var restingPage: Int?
    private var carry: PaywallCarry?
    /// The page whose phone the carried circle has come down on, still bouncing (under that phone's controls).
    private var landingPage: Int?
    /// The page whose start the carried circle has turned into (the nearest one, as the pages turn).
    private var heading: Int?
    /// The pages on their way to a page by themselves (a tap): the circle hangs on until they are there.
    private var isTurning = false
    private var turnCount = 0
    /// The carried circle wears the start of the page it is headed for (not the look of the demo it left).
    private var wearsHeading = false
    /// The card springing back up after a swipe down short of closing: on a display link — where the phones are is
    /// where they are seen, should the circle leave them or come down meanwhile.
    private var settleLink: CADisplayLink?
    private var settleVelocity: CGFloat = 0.0
    private var settleTime: CFTimeInterval?
    /// Where the card was as a finger caught it (on its way back up).
    private var panStart: CGFloat = 0.0
    /// Where they are on their way to: the carried circle takes that page's start at once, not that of each page it
    /// passes over.
    private var turnTarget: Int?
    /// Where the pages stop, let go of (the finger off them, on their way there by themselves): the carried circle comes
    /// down with them.
    private var pagingTarget: Int?
    private var hop: PaywallHop?
    private var flyingIn: PaywallLiveCircle?
    private var screen: PaywallCardLayout.Screen?
    private var layout: PaywallCardLayout?
    private var hasAppeared = false
    /// Premium has arrived: it says so, and goes.
    private var isUnlocked = false
    private var isClosing = false
    private var isCardGone = false
    private var isCircleHome = true
    private var isFinished = false

    /// `features`: its pages, the locked ones, in order; `opening`: the one it opens on. `focus`: a locked shape tapped on
    /// the camera — the shapes' page starts from it.
    init(features: [DualVideoMessageFeature], opening feature: DualVideoMessageFeature, focus: DualRoundVideoShape?, strings: DualVideoMessageStrings, live: Live?) {
        self.strings = strings
        self.initialPage = features.firstIndex(of: feature) ?? 0
        self.focusShape = focus
        self.live = live
        self.indicator = PaywallPageIndicator(count: features.count)
        self.closeButton = PaywallCloseButton(title: strings.close)
        self.subscribeButton = PremiumGlassButton(title: strings.premiumSubscribe)
        super.init(frame: .zero)
        self.build(features)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    // MARK: Lifecycle

    private func build(_ features: [DualVideoMessageFeature]) {
        // (Everything on the recording screen under it is out of VoiceOver's reach.)
        self.accessibilityViewIsModal = true

        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.4)
        self.dimView.alpha = 0.0
        self.dimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimTapped)))
        self.addSubview(self.dimView)
        self.addSubview(self.host)

        self.cardFrame.clipsToBounds = true
        self.cardFrame.layer.cornerCurve = .continuous
        self.cardFrame.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        self.host.addSubview(self.cardFrame)
        self.card.clipsToBounds = true
        self.card.layer.cornerCurve = .continuous
        self.card.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        self.cardFrame.addSubview(self.card)
        self.cardBackground.backgroundColor = UIColor { traits in
            return traits.userInterfaceStyle == .dark ? UIColor(rgb: 0x1c1c1d) : .white
        }
        self.card.addSubview(self.cardBackground)
        self.card.addSubview(self.gradient)

        self.pager.isPagingEnabled = true
        self.pager.bounces = false
        self.pager.alwaysBounceVertical = false
        self.pager.showsHorizontalScrollIndicator = false
        self.pager.showsVerticalScrollIndicator = false
        self.pager.contentInsetAdjustmentBehavior = .never
        self.pager.delegate = self
        self.pager.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.mediaTapped(_:))))
        self.card.addSubview(self.pager)
        for feature in features {
            let page = PaywallPageView(feature: feature, focusShape: feature == .shapes ? self.focusShape : nil, strings: self.strings)
            self.pager.addSubview(page)
            self.pages.append(page)
        }
        self.card.addSubview(self.indicator)

        self.subscribeButton.addTarget(self, action: #selector(self.subscribePressed), for: .touchUpInside)
        self.card.addSubview(self.subscribeButton)
        self.closeButton.onTap = { [weak self] in
            self?.close()
        }
        self.card.addSubview(self.closeButton)

        for page in self.pages {
            let effects = UIView()
            effects.isUserInteractionEnabled = false
            self.host.addSubview(effects)
            self.effectsViews.append(effects)
            page.phone.effectsContainer = effects
            page.phone.listen = { [weak self] handler in
                self?.live?.listen(handler)
            }
        }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(self.cardPanned(_:)))
        pan.delegate = self
        self.cardFrame.addGestureRecognizer(pan)

        // (One live circle: no phone has it until it comes down on one.)
        if self.live != nil {
            for page in self.pages {
                page.phone.mock.awaitCircle()
            }
        }
    }

    /// Lays it out for `screen`; its frame is its owner's to set (all of that screen).
    func update(screen: PaywallCardLayout.Screen) {
        let bounds = CGRect(origin: .zero, size: screen.size)
        self.dimView.frame = bounds
        self.host.bounds = bounds
        self.host.center = CGPoint(x: bounds.midX, y: bounds.midY)
        for effects in self.effectsViews {
            effects.bounds = bounds
            effects.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        guard screen != self.screen else {
            return
        }
        self.screen = screen
        let textWidth = PaywallCardLayout.width(screen)
        let textHeight = self.pages.map { $0.textHeight(width: textWidth) }.max() ?? 0.0
        let layout = PaywallCardLayout.compute(screen, textHeight: textHeight)
        // (A longer description than the designer's three lines: what is under it goes down by as much.)
        let overflow = PaywallCardLayout.textOverflow(textHeight)
        let isFirst = self.layout == nil
        self.layout = layout
        let width = layout.card.width
        let media = layout.media
        self.cardFrame.frame = layout.card
        if !self.cardFrame.layer.applyCornerRadiiIfNeeded(layout.bottomLeftRadius == layout.bottomRightRadius ? nil : CornerRadii(topLeft: 0.0, topRight: 0.0, bottomLeft: layout.bottomLeftRadius, bottomRight: layout.bottomRightRadius)) {
            self.cardFrame.layer.cornerRadius = max(layout.bottomLeftRadius, layout.bottomRightRadius)
        }
        self.card.frame = self.cardFrame.bounds
        self.card.layer.cornerRadius = layout.topRadius
        // (The card's colour only under the square: no light seam round the colours' corners.)
        self.cardBackground.frame = CGRect(x: 0.0, y: media - 1.0, width: width, height: layout.card.height - media + 1.0)
        self.gradient.frame = CGRect(x: 0.0, y: 0.0, width: width, height: media)
        let pagerHeight = media + 126.0 + overflow
        self.pager.frame = CGRect(x: 0.0, y: 0.0, width: width, height: pagerHeight)
        self.pager.contentSize = CGSize(width: width * CGFloat(self.pages.count), height: pagerHeight)
        for (index, page) in self.pages.enumerated() {
            page.frame = CGRect(x: width * CGFloat(index), y: 0.0, width: width, height: pagerHeight)
            page.layout(media: media, phoneScale: layout.phoneScale)
        }
        self.indicator.frame = CGRect(x: 0.0, y: media + 135.0 - 9.0 + overflow, width: width, height: 18.0)
        self.subscribeButton.bounds = CGRect(x: 0.0, y: 0.0, width: width - 60.0, height: 52.0)
        self.subscribeButton.center = CGPoint(x: width / 2.0, y: media + 154.0 + 26.0 + overflow)
        self.closeButton.frame = CGRect(x: 16.0, y: 16.0, width: 44.0, height: 44.0)
        // (Opened on the feature tapped; turned or resized, on the page it was on — or on its way to by a tap, which stops
        // there: not animated.)
        let index = isFirst ? self.initialPage : (self.turnTarget ?? self.indicator.current)
        self.isTurning = false
        self.turnTarget = nil
        self.turnCount += 1
        self.pager.setContentOffset(CGPoint(x: width * CGFloat(index), y: 0.0), animated: false)
        self.indicator.setCurrent(index, animated: false)
        if let circle = self.circle, self.restingPage != nil {
            circle.preview.resolutionScale = layout.phoneScale
        }
        self.updatePages()
        self.layoutToast()
    }

    /// Comes up (laid out, and where it is to be).
    func appear() {
        guard !self.hasAppeared, let layout = self.layout else {
            return
        }
        self.hasAppeared = true
        self.layoutIfNeeded()
        // Up from under the screen's bottom edge on the keyboard's curve, the screen dimming meanwhile; the circle flies
        // into its phone as it comes.
        self.host.transform = CGAffineTransform(translationX: 0.0, y: self.bounds.height - layout.card.minY)
        if let live = self.live {
            self.flyIn(live)
        }
        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.dimView.alpha = 1.0
        }
        UIView.animate(withDuration: 0.4, delay: 0.0, options: [UIView.AnimationOptions(rawValue: 7 << 16), .allowUserInteraction]) {
            self.host.transform = .identity
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.showToast()
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        self.close()
        return true
    }

    // MARK: Pages

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        self.updatePages()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        self.isTurning = false
        self.turnTarget = nil
        self.pagingTarget = nil
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let layout = self.layout, layout.card.width > 0.0 else {
            return
        }
        // (Paging: the page they stop on.)
        let page = Int((targetContentOffset.pointee.x / layout.card.width).rounded())
        self.pagingTarget = min(max(page, 0), self.pages.count - 1)
        self.followTurn()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        self.pagingTarget = nil
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        self.isTurning = false
        self.turnTarget = nil
    }

    /// Each page's place in the swipe (Telegram's: 0 in the middle, ±1 three quarters of a width away, squared with its
    /// sign): its phone slides, sinks and turns away with it, its effects go aside with it; what is behind the phone
    /// shows only by the page in the middle; the phone with the circle plays the feature once its page is in the middle;
    /// the others are put back as they were once out of sight. The pages moving, the circle is thrown up out of its phone.
    private func updatePages() {
        guard let layout = self.layout, layout.card.width > 0.0 else {
            return
        }
        let width = layout.card.width
        let offset = self.pager.contentOffset.x
        for (index, page) in self.pages.enumerated() {
            let distance = CGFloat(index) * width - offset
            let position = distance / (0.75 * width)
            let mapped = position * abs(position)
            page.setPosition(mapped)
            self.effectsViews[index].transform = CGAffineTransform(translationX: distance, y: 0.0)
            let isVisible = abs(distance) < width - 0.5
            page.decorations.setVisible(isVisible && abs(mapped) < 0.4 && !self.isClosing)
            if index == self.restingPage {
                if abs(mapped) < 0.0001, !self.isClosing {
                    page.phone.play()
                }
            } else if !isVisible {
                page.phone.reset()
            }
        }
        self.indicator.setCurrent(Int(round(offset / width)), animated: true)
        self.followTurn()
    }

    /// A tap on the demo turns to the next page (round to the first after the last) — on the pager's own way, not at once
    /// as Telegram's: the circle flies over to it.
    @objc private func mediaTapped(_ tap: UITapGestureRecognizer) {
        guard let layout = self.layout, !self.isClosing, self.flyingIn == nil, tap.location(in: self.card).y < layout.media else {
            return
        }
        self.turn(to: (self.indicator.current + 1) % self.pages.count)
    }

    private func turn(to index: Int) {
        guard let layout = self.layout else {
            return
        }
        self.isTurning = true
        self.turnTarget = index
        self.turnCount += 1
        let count = self.turnCount
        self.pager.setContentOffset(CGPoint(x: layout.card.width * CGFloat(index), y: 0.0), animated: true)
        // (Cut short without a word — a finger on it —: not on its way any more.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            if let self, self.turnCount == count {
                self.isTurning = false
                self.turnTarget = nil
            }
        }
    }

    // MARK: From phone to phone

    /// The pages moving: the circle is thrown up out of its phone; carried, it turns into the start of the page nearest
    /// under it — or of the one they are on their way to by themselves — (one camera; on the shapes' page, its start
    /// shape).
    private func followTurn() {
        guard let layout = self.layout, let circle = self.circle, !self.isClosing, self.flyingIn == nil, layout.card.width > 0.0 else {
            return
        }
        let page = self.pager.contentOffset.x / layout.card.width
        if let resting = self.restingPage, abs(page - CGFloat(resting)) > 0.004 {
            self.lift(circle, outOf: resting)
        }
        guard self.carry != nil else {
            return
        }
        var nearest = min(max(Int(page.rounded()), 0), self.pages.count - 1)
        if let heading = self.heading, abs(page - CGFloat(heading)) < 0.62 {
            // (A little past the middle before it turns into the next page's: no flicker back and forth as a finger
            // hangs about there.)
            nearest = heading
        }
        if let target = self.turnTarget ?? self.pagingTarget {
            // (Where they stop is known: that page's start at once.)
            nearest = target
        }
        if nearest != self.heading {
            self.heading = nearest
            self.wearsHeading = true
            circle.reset(animated: true, shape: self.pages[nearest].phone.startShape)
        }
    }

    /// The pages starting to move: the circle rises off its phone where it is — smoothly, nothing pushed or thrown — and
    /// hangs over the pages, the phones sliding on under it, until it is known where they stop; then it comes down into
    /// the phone there as that comes in. The phone it leaves has its controls settle back as its page starts.
    private func lift(_ circle: PaywallLiveCircle, outOf index: Int) {
        let phone = self.pages[index].phone
        self.restingPage = nil
        self.heading = index
        self.wearsHeading = false
        phone.release()
        let start = self.takeOut(circle)
        let carry = PaywallCarry(view: circle, reference: self, from: start, target: { [weak self] in
            return self?.carryPlane() ?? start
        }, landing: { [weak self] in
            guard let self else {
                return 0.0
            }
            return self.carryLanding
        })
        carry.onImpact = { [weak self] strength in
            self?.carryLanded(strength)
        }
        carry.onDrop = { [weak self] in
            self?.carryDropping()
        }
        carry.onRelift = { [weak self] in
            self?.carryRelifted()
        }
        carry.onRest = { [weak self] in
            self?.carryRested()
        }
        self.carry = carry
        carry.run()
    }

    /// Off its phone's screen onto the paywall's own view, where it is (its canvas at its size on the camera screen, as it
    /// flies in and home): where that is, and how big.
    @discardableResult
    private func takeOut(_ circle: PaywallLiveCircle) -> PaywallHop.Plane {
        var unit = self.pages[0].phone.slot.size
        if let live = self.live {
            let home = self.convert(live.home(), from: self.superview)
            if home.width > 1.0 {
                unit = home.size
            }
        }
        circle.transform = .identity
        let onScreen = circle.convert(circle.bounds, to: self)
        circle.removeFromSuperview()
        circle.bounds = CGRect(origin: .zero, size: unit)
        let scale = onScreen.height / max(unit.height, 1.0)
        circle.center = CGPoint(x: onScreen.midX, y: onScreen.midY)
        circle.transform = CGAffineTransform(scaleX: scale, y: scale)
        circle.preview.resolutionScale = 1.0
        Self.prepareShadow(circle)
        self.addSubview(circle)
        return PaywallHop.Plane(center: circle.center, scale: scale)
    }

    /// Where the carried circle's place is on the phones under it now — between the two pages by how far the turn has
    /// gone — and its size there, in the paywall's view.
    private func carryPlane() -> PaywallHop.Plane? {
        guard let layout = self.layout, let circle = self.circle, layout.card.width > 0.0 else {
            return nil
        }
        let last = self.pages.count - 1
        let page = min(max(self.pager.contentOffset.x / layout.card.width, 0.0), CGFloat(last))
        let lower = Int(page.rounded(.down))
        let upper = min(lower + 1, last)
        let t = page - CGFloat(lower)
        let a = self.slotPlane(lower, unit: circle.bounds.height)
        let b = self.slotPlane(upper, unit: circle.bounds.height)
        return PaywallHop.Plane(center: CGPoint(x: a.center.x + (b.center.x - a.center.x) * t, y: a.center.y + (b.center.y - a.center.y) * t), scale: a.scale + (b.scale - a.scale) * t)
    }

    /// The circle's place on a page's phone as it is now (slid, sunk, turned with its page), in the paywall's view, and
    /// its size there for a canvas `unit` high.
    private func slotPlane(_ index: Int, unit: CGFloat) -> PaywallHop.Plane {
        let phone = self.pages[index].phone
        let slot = phone.slot
        let center = self.convert(CGPoint(x: slot.midX, y: slot.midY), from: phone.screen)
        // (Measured up and down: the phone's turn doesn't narrow that.)
        let top = self.convert(CGPoint(x: slot.midX, y: slot.minY), from: phone.screen)
        let bottom = self.convert(CGPoint(x: slot.midX, y: slot.maxY), from: phone.screen)
        return PaywallHop.Plane(center: center, scale: hypot(bottom.x - top.x, bottom.y - top.y) / max(unit, 1.0))
    }

    /// How far the pages still have to go to the page they stop on (of a page; 0: there) — nil while a finger has them
    /// (or it isn't known yet where they stop).
    private var carryLanding: CGFloat? {
        guard let layout = self.layout, layout.card.width > 0.0 else {
            return 0.0
        }
        if self.pager.isTracking || self.pager.isDragging {
            return nil
        }
        let page = self.pager.contentOffset.x / layout.card.width
        let destination: CGFloat
        if self.isTurning {
            // (On their way to a page by themselves — or, in the debug flows, a finger on them: no page yet.)
            guard let target = self.turnTarget else {
                return nil
            }
            destination = CGFloat(target)
        } else if self.pager.isDecelerating {
            guard let target = self.pagingTarget else {
                return nil
            }
            destination = CGFloat(target)
        } else {
            destination = page.rounded()
        }
        return abs(page - destination)
    }

    /// Down on the phone the pages came to rest on: under its controls from the first touch (the phone carries it), the
    /// phone giving under it each time.
    private func carryLanded(_ strength: CGFloat) {
        guard let circle = self.circle, let layout = self.layout else {
            return
        }
        let index = self.landingPage ?? min(max(Int((self.pager.contentOffset.x / layout.card.width).rounded()), 0), self.pages.count - 1)
        self.landingPage = index
        let phone = self.pages[index].phone
        if circle.superview !== phone.screen {
            phone.receive(circle)
            phone.mock.circleArrived()
            // (A light touch.)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.3)
        }
        phone.feelLanding(strength)
    }

    /// Coming down where it left (the pages back on its page): in the page's start as it falls, under the controls
    /// that settled back meanwhile — not in the demo's look it left with, until it is still.
    private func carryDropping() {
        guard let circle = self.circle, let heading = self.heading, !self.wearsHeading else {
            return
        }
        self.wearsHeading = true
        circle.reset(animated: true, shape: self.pages[heading].phone.startShape)
    }

    /// The pages moved again before it was still: off that phone's screen again, over them.
    private func carryRelifted() {
        guard let circle = self.circle, let index = self.landingPage else {
            return
        }
        self.landingPage = nil
        if circle.superview !== self {
            circle.removeFromSuperview()
            self.addSubview(circle)
        }
        self.pages[index].phone.release()
    }

    /// Still in its place: the phone's from now on — as its page starts, if it hadn't turned into that on its way — and
    /// its page's demo starts.
    private func carryRested() {
        guard let circle = self.circle, let layout = self.layout else {
            return
        }
        self.carry = nil
        let index = self.landingPage ?? min(max(Int((self.pager.contentOffset.x / layout.card.width).rounded()), 0), self.pages.count - 1)
        self.landingPage = nil
        self.heading = nil
        let phone = self.pages[index].phone
        phone.adopt(circle, resolution: layout.phoneScale)
        phone.mock.circleArrived()
        circle.reset(animated: true, shape: phone.startShape)
        self.restingPage = index
        self.updatePages()
    }

    // MARK: Flight

    /// The card's way up or down at the moment (on its animation, or under a finger).
    private var hostOffset: CGFloat {
        return self.host.layer.presentation()?.affineTransform().ty ?? self.host.transform.ty
    }

    /// Its shadow: in its shape (the hop sets how strong and how far).
    private static func prepareShadow(_ circle: PaywallLiveCircle) {
        circle.updateShadowShape()
        circle.layer.shadowColor = UIColor.black.cgColor
        circle.layer.shadowOpacity = 0.0
    }

    /// Out of its place on the camera screen into the phone of the page it opens on, in one motion: down into the phone
    /// as the card comes up under it, shrinking all the way — straight for where the phone will be, never under it and
    /// back up with it —, the phone giving a little as it touches down, once the card is up; it turns into the page's
    /// start on the way (the shape that opened it). The pages stay where they are meanwhile.
    private func flyIn(_ live: Live) {
        guard let layout = self.layout else {
            return
        }
        let circle = live.flying
        let index = self.initialPage
        let page = self.pages[index]
        let home = self.convert(live.home(), from: self.superview)
        self.circle = circle
        guard home.width > 1.0 else {
            page.phone.adopt(circle, resolution: layout.phoneScale)
            page.phone.mock.circleArrived()
            circle.reset(animated: false, shape: page.phone.startShape)
            self.restingPage = index
            self.updatePages()
            return
        }
        self.pager.isScrollEnabled = false
        circle.removeFromSuperview()
        circle.transform = .identity
        circle.bounds = CGRect(origin: .zero, size: home.size)
        circle.center = CGPoint(x: home.midX, y: home.midY)
        circle.preview.resolutionScale = 1.0
        Self.prepareShadow(circle)
        self.addSubview(circle)
        page.phone.mock.awaitCircle()
        // The camera's own goes once this one is on the screen (until its first picture is drawn, it is empty).
        var hasDeparted = false
        let depart = { [weak self] in
            guard !hasDeparted else {
                return
            }
            hasDeparted = true
            self?.live?.departed()
        }
        circle.preview.onNextFramePresented = depart
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: depart)
        circle.reset(animated: true, shape: page.phone.startShape)

        let unit = home.height
        let first = self.slotPlane(index, unit: unit)
        self.flyingIn = circle
        let hop = PaywallHop(view: circle, reference: self, from: PaywallHop.Plane(center: circle.center, scale: 1.0), target: { [weak self] in
            // (The phone's place up there: where it will be once the card is up — or under a finger, or laid out anew.)
            return self?.slotPlane(index, unit: unit) ?? first
        }, completion: { [weak self] in
            self?.landInPhone(circle, page: index)
        })
        hop.canTouchDown = { [weak self] in
            guard let self else {
                return true
            }
            return abs(self.hostOffset - self.host.transform.ty) < 0.75
        }
        hop.onImpact = { [weak self, weak page] strength in
            guard let self, let page, !self.isClosing else {
                return
            }
            if circle.superview !== page.phone.screen {
                // Down on the screen: under its controls from now on, carried by the phone.
                page.phone.receive(circle)
                page.phone.mock.circleArrived()
                // (Lighter than it was.)
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
            }
            page.phone.feelLanding(strength)
        }
        self.hop = hop
        hop.run()
    }

    private func landInPhone(_ circle: PaywallLiveCircle, page index: Int) {
        self.hop = nil
        self.flyingIn = nil
        self.pager.isScrollEnabled = true
        guard let layout = self.layout, !self.isClosing else {
            return
        }
        let phone = self.pages[index].phone
        phone.adopt(circle, resolution: layout.phoneScale)
        phone.mock.circleArrived()
        self.restingPage = index
        self.updatePages()
    }

    /// Out of the phone (or from wherever it is on its way, carrying on from there, as it moves) back into its place on
    /// the camera screen, in one motion: up out of it, growing all the way, the phone giving a little as it goes; back on
    /// the way to one camera, in the camera's shape (subscribed: the one that opened the paywall).
    private func flyHome(_ circle: PaywallLiveCircle, carrying: PaywallHop.State?, pushingOff phone: PaywallPhoneView?) {
        guard let live = self.live else {
            circle.removeFromSuperview()
            return
        }
        let home = self.convert(live.home(), from: self.superview)
        guard home.width > 1.0 else {
            circle.removeFromSuperview()
            return
        }
        self.isCircleHome = false
        var start = PaywallHop.Plane(center: circle.center, scale: circle.transform.a)
        var carrying = carrying
        if circle.superview === self, circle.bounds.height > 1.0, abs(circle.bounds.height - home.height) > 0.5 {
            // (Laid out anew on its way — turned —: its canvas, its size on the camera screen as that is now.)
            let ratio = circle.bounds.height / home.height
            circle.bounds = CGRect(origin: .zero, size: home.size)
            start.scale *= ratio
            if var state = carrying {
                state.height *= ratio
                state.heightVelocity *= ratio
                carrying = state
            }
        }
        if circle.superview !== self {
            // (Onto the paywall's own view, where it is on the screen.)
            let onScreen = circle.convert(circle.bounds, to: self)
            circle.removeFromSuperview()
            circle.bounds = CGRect(origin: .zero, size: home.size)
            let scale = onScreen.width / home.width
            start = PaywallHop.Plane(center: CGPoint(x: onScreen.midX, y: onScreen.midY), scale: scale)
            circle.center = start.center
            circle.transform = CGAffineTransform(scaleX: scale, y: scale)
            circle.preview.resolutionScale = 1.0
            self.addSubview(circle)
        }
        Self.prepareShadow(circle)
        circle.isRenderingPaused = false
        circle.reset(animated: true, shape: live.homeShape())
        let hop = PaywallHop(view: circle, reference: self, from: start, carrying: carrying, target: { [weak self] in
            guard let self, let live = self.live else {
                return PaywallHop.Plane(center: CGPoint(x: home.midX, y: home.midY), scale: 1.0)
            }
            let now = self.convert(live.home(), from: self.superview)
            return PaywallHop.Plane(center: CGPoint(x: now.midX, y: now.midY), scale: now.width > 1.0 ? now.width / home.width : 1.0)
        }, completion: { [weak self] in
            self?.landHome(circle)
        })
        // (Off its phone: it gives a little under it, a few sparks puff out from under it.)
        phone?.feelPushOff()
        phone?.mock.feelLeap()
        var hasLanded = false
        hop.onImpact = { [weak self] _ in
            guard !hasLanded else {
                return
            }
            hasLanded = true
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
            self?.live?.arrived()
        }
        self.hop = hop
        hop.run()
    }

    /// Back in its place: the camera takes it — swapped for its own live circle at once (the same cameras, in the same
    /// shape, in the same place), or, stopped, dissolving into the message's picture.
    private func landHome(_ circle: PaywallLiveCircle) {
        self.hop = nil
        if let live = self.live {
            live.landed(circle)
        } else {
            circle.removeFromSuperview()
        }
        self.isCircleHome = true
        self.finishIfDone()
    }

    // MARK: Toast

    private func showToast() {
        guard let toast = self.toast, !self.isClosing, self.toastView == nil else {
            return
        }
        let view = GlassToastView(icon: .recordingPaused, text: toast, edge: .bottom)
        self.host.addSubview(view)
        self.toastView = view
        self.layoutToast()
        view.show(for: nil)
    }

    /// Over the card's top edge, riding on it.
    private func layoutToast() {
        guard let toastView = self.toastView, let layout = self.layout, let screen = self.screen else {
            return
        }
        let limits = layout.toastLimits(screen)
        let frame = GlassToastView.frame(size: toastView.size(within: limits), centerX: layout.card.midX, edgeY: layout.card.minY - PaywallCardLayout.toastGap, edge: toastView.edge, within: limits)
        // (Bounds and centre: it may be scaled, coming or going.)
        toastView.bounds = CGRect(origin: .zero, size: frame.size)
        toastView.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    // MARK: Closing

    @objc private func dimTapped() {
        self.close()
    }

    /// Goes: the card down and the dimming off, the circle back to its place.
    func close(velocity: CGFloat = 0.0) {
        guard !self.isClosing else {
            return
        }
        self.isClosing = true
        self.stopSettlingCard()
        self.live?.closing()
        guard self.hasAppeared, let layout = self.layout else {
            self.isCardGone = true
            self.finishIfDone()
            return
        }
        self.toastView?.hide()
        for page in self.pages {
            page.decorations.setVisible(false)
        }
        // (The demos stop where they are: the card goes with them as they were.)
        for page in self.pages {
            page.phone.stop()
        }
        if let circle = self.flyingIn {
            // Turned back on its way in: from where it is, as it moves.
            let state = self.hop?.state
            self.hop?.cancel()
            self.flyingIn = nil
            self.pages[self.initialPage].phone.letGo()
            self.flyHome(circle, carrying: state, pushingOff: nil)
        } else if let carry = self.carry, let circle = self.circle {
            // Between phones: home from where it is, as it moves.
            let state = carry.state
            carry.cancel()
            self.carry = nil
            if let index = self.landingPage {
                self.landingPage = nil
                self.pages[index].phone.letGo()
            }
            self.flyHome(circle, carrying: state, pushingOff: nil)
        } else if let circle = self.circle, let index = self.restingPage {
            self.restingPage = nil
            let phone = self.pages[index].phone
            phone.letGo()
            self.flyHome(circle, carrying: nil, pushingOff: phone)
        }

        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.dimView.alpha = 0.0
        }
        let drop = self.bounds.height - layout.card.minY + 6.0
        let down = {
            self.host.transform = CGAffineTransform(translationX: 0.0, y: drop)
        }
        let gone: (Bool) -> Void = { [weak self] _ in
            self?.isCardGone = true
            self?.finishIfDone()
        }
        if velocity > 0.0 {
            // Flung: on with the throw.
            let left = max(drop - self.hostOffset, 1.0)
            UIView.animate(springDuration: 0.35, bounce: 0.0, initialSpringVelocity: velocity / left, delay: 0.0, options: [.beginFromCurrentState], animations: down, completion: gone)
        } else {
            UIView.animate(withDuration: 0.25, delay: 0.0, options: [.curveEaseInOut, .beginFromCurrentState], animations: down, completion: gone)
        }
    }

    private func finishIfDone() {
        guard self.isClosing, self.isCardGone, self.isCircleHome, !self.isFinished else {
            return
        }
        self.isFinished = true
        for page in self.pages {
            page.phone.stop()
        }
        let onDismissed = self.onDismissed
        self.onDismissed = nil
        self.removeFromSuperview()
        onDismissed?()
    }

    /// On its way out it still takes the touches, and does nothing with them: they were not meant for what is under it.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.isClosing {
            return self.bounds.contains(point) ? self : nil
        }
        return super.hitTest(point, with: event)
    }

    // MARK: Swipe down

    /// Back up (UIKit's spring of 0.4 s with a bounce of 0.12, on with the finger's speed), set each frame.
    private func settleCard(velocity: CGFloat) {
        self.settleVelocity = velocity
        self.settleTime = nil
        guard self.settleLink == nil else {
            return
        }
        let link = CADisplayLink(target: PaywallSettleTarget(self), selector: #selector(PaywallSettleTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.settleLink = link
    }

    private func stopSettlingCard() {
        self.settleLink?.invalidate()
        self.settleLink = nil
    }

    fileprivate func settleTick(_ link: CADisplayLink) {
        let time = link.targetTimestamp
        let dt = min(max(time - (self.settleTime ?? time - 1.0 / 120.0), 0.0), 1.0 / 30.0)
        self.settleTime = time
        let omega = 2.0 * CGFloat.pi / 0.4
        let damping: CGFloat = 0.88
        var offset = self.host.transform.ty
        let steps = 4
        let h = CGFloat(dt) / CGFloat(steps)
        for _ in 0 ..< steps {
            self.settleVelocity += (-omega * omega * offset - 2.0 * damping * omega * self.settleVelocity) * h
            offset += self.settleVelocity * h
        }
        if abs(offset) < 0.05, abs(self.settleVelocity) < 2.0 {
            offset = 0.0
            self.stopSettlingCard()
        }
        self.host.transform = CGAffineTransform(translationX: 0.0, y: offset)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan.view === self.cardFrame else {
            return true
        }
        let velocity = pan.velocity(in: self)
        return abs(velocity.y) > abs(velocity.x)
    }

    @objc private func cardPanned(_ pan: UIPanGestureRecognizer) {
        guard !self.isClosing, let layout = self.layout else {
            return
        }
        let translation = pan.translation(in: self).y
        switch pan.state {
        case .began, .changed:
            if pan.state == .began {
                // (Caught on its way back up: on from where it is.)
                self.stopSettlingCard()
                let ty = self.host.transform.ty
                self.panStart = ty >= 0.0 ? ty : 60.0 * log(max(1.0 + ty / 24.0, 0.01))
            }
            // (Up, only a little, and harder the further.)
            let moved = self.panStart + translation
            let offset = moved >= 0.0 ? moved : -24.0 * (1.0 - exp(moved / 60.0))
            self.host.transform = CGAffineTransform(translationX: 0.0, y: offset)
        case .ended, .cancelled, .failed:
            let velocity = pan.velocity(in: self).y
            if pan.state == .ended, velocity > 300.0 || translation > layout.card.height * 0.1 {
                self.close(velocity: max(velocity, 0.0))
            } else {
                // (On with the finger's way down, if it was still going down; never thrown up past its place.)
                self.settleCard(velocity: pan.state == .ended ? min(max(velocity, 0.0), 300.0) : 0.0)
            }
        default:
            break
        }
    }

    // MARK: Subscribe

    @objc private func subscribePressed() {
        guard !self.isUnlocked, !self.isClosing else {
            return
        }
        self.onSubscribe?()
    }

    /// Premium arrived: the button says so, and it goes a moment later. Not congratulating (the features opened for
    /// another reason): it goes at once.
    func unlocked(congratulating: Bool) {
        guard !self.isUnlocked, !self.isClosing else {
            return
        }
        self.isUnlocked = true
        guard congratulating else {
            self.close()
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        self.subscribeButton.setDone(title: self.strings.premiumSubscribed)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            self?.close()
        }
    }
}

// MARK: - Page

/// One feature's page: its demo in the square (the phone cut off by the square's bottom edge, the feature drifting out
/// from behind it), its name and a line about it.
@available(iOS 17.0, *)
private final class PaywallPageView: UIView {
    let feature: DualVideoMessageFeature
    private let mediaClip = UIView()
    let decorations: PaywallDecorationView
    let phone: PaywallPhoneView
    private let titleLabel = DualVideoMessageTextView()
    private let textLabel = DualVideoMessageTextView()
    private var media: CGFloat = 0.0
    private var phoneScale: CGFloat = 1.0
    private var position: CGFloat = 0.0

    init(feature: DualVideoMessageFeature, focusShape: DualRoundVideoShape?, strings: DualVideoMessageStrings) {
        self.feature = feature
        self.decorations = PaywallDecorationView(feature: feature, seed: UInt64(7 + feature.rawValue * 13))
        self.phone = PaywallPhoneView(feature: feature, focusShape: focusShape, strings: strings)
        super.init(frame: .zero)
        if let focus = self.phone.focusShape {
            // (What drifts out from behind the phone starts in it too.)
            self.decorations.baseShape = focus
        }
        self.mediaClip.clipsToBounds = true
        self.mediaClip.addSubview(self.decorations)
        self.mediaClip.addSubview(self.phone)
        // (Turned a little in 3D, half of it would sink behind the flat things behind it.)
        self.phone.layer.zPosition = 100.0
        self.phone.onDemo = { [weak self] event in
            self?.decorations.demo(event)
        }
        self.phone.onGive = { [weak self] in
            guard let self else {
                return
            }
            self.setPosition(self.position)
        }
        self.addSubview(self.mediaClip)

        let texts = strings.premiumTexts[feature]
        self.titleLabel.text = texts?.title
        self.titleLabel.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        self.titleLabel.textColor = .label
        self.titleLabel.textAlignment = .center
        // (A long translation goes on to more lines, pushing what is under it down: `PaywallCardLayout.textHeight`.)
        self.titleLabel.numberOfLines = 0
        self.addSubview(self.titleLabel)

        self.textLabel.text = texts?.text
        self.textLabel.font = UIFont.systemFont(ofSize: 17.0)
        self.textLabel.textColor = .label
        self.textLabel.textAlignment = .center
        self.textLabel.numberOfLines = 0
        self.addSubview(self.textLabel)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// How high its description, and its title's lines past the first, are on a page this wide.
    func textHeight(width: CGFloat) -> CGFloat {
        return PaywallCardLayout.textHeight(title: self.titleHeight(width: width), titleLine: self.titleLineHeight, description: self.descriptionHeight(width: width))
    }

    private func titleHeight(width: CGFloat) -> CGFloat {
        return ceil(self.titleLabel.sizeThatFits(CGSize(width: width - 32.0, height: 10000.0)).height)
    }

    /// The title on one line.
    private var titleLineHeight: CGFloat {
        return ceil(self.titleLabel.sizeThatFits(CGSize(width: 10000.0, height: 10000.0)).height)
    }

    private func descriptionHeight(width: CGFloat) -> CGFloat {
        return self.textLabel.sizeThatFits(CGSize(width: width - 48.0, height: 10000.0)).height
    }

    func layout(media: CGFloat, phoneScale: CGFloat) {
        let width = self.bounds.width
        self.media = media
        self.phoneScale = phoneScale
        self.mediaClip.frame = CGRect(x: 0.0, y: 0.0, width: width, height: media)
        self.decorations.frame = self.mediaClip.bounds
        // (The phone at rest, as `setPosition(0)` places it.)
        let size = PaywallPhoneView.size
        let phoneFrame = CGRect(x: width / 2.0 - size.width * phoneScale / 2.0, y: media - PaywallPhoneView.visibleHeight * phoneScale, width: size.width * phoneScale, height: size.height * phoneScale)
        let circle = PaywallPhoneView.circleCenter(for: self.feature)
        self.decorations.layout(phoneFrame: phoneFrame, circleCenter: CGPoint(x: phoneFrame.minX + circle.x * phoneScale, y: phoneFrame.minY + circle.y * phoneScale), scale: phoneScale)
        // (The first line's middle 40 pt under the square, as the designer's; more lines go on under it.)
        let titleLine = self.titleLineHeight
        let titleHeight = self.titleHeight(width: width)
        self.titleLabel.frame = CGRect(x: 16.0, y: round(media + 40.0 - titleLine / 2.0), width: width - 32.0, height: titleHeight)
        let textWidth = width - 48.0
        self.textLabel.frame = CGRect(x: 24.0, y: media + 60.0 + max(0.0, titleHeight - titleLine), width: textWidth, height: self.descriptionHeight(width: width))
        self.setPosition(self.position)
    }

    /// Telegram's phone at its page's place in the swipe (`PhoneDemoComponent`): 50 pt aside and 24 down at a page's
    /// distance, turned in perspective, lit or shaded.
    func setPosition(_ position: CGFloat) {
        self.position = position
        let scale = self.phoneScale
        let size = PaywallPhoneView.size
        self.phone.bounds = CGRect(origin: .zero, size: size)
        self.phone.center = CGPoint(x: self.bounds.width / 2.0 + position * 50.0 * scale, y: self.media + (size.height / 2.0 - PaywallPhoneView.visibleHeight + abs(position) * 24.0) * scale)
        // (Giving under the circle as it lands, springing back.)
        let given = scale * (1.0 + self.phone.giving)
        var transform = CATransform3DMakeScale(given, given, 1.0)
        transform.m34 = position / 50.0
        self.phone.layer.transform = CATransform3DRotate(transform, 0.1, 0.0, 1.0, 0.0)
        self.phone.screenRotation = position * -0.7
    }
}

@available(iOS 17.0, *)
private final class PaywallSettleTarget {
    private weak var controller: PremiumPaywallView?

    init(_ controller: PremiumPaywallView) {
        self.controller = controller
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let controller = self.controller else {
            link.invalidate()
            return
        }
        controller.settleTick(link)
    }
}

/// Lets touches through where nothing of its own is (the dimming under it takes them).
@available(iOS 17.0, *)
private final class PaywallPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}
