import Foundation
import UIKit
import Display
import ComponentFlow
import GlassBackgroundComponent
import UniversalMediaPlayer
import ProfileModel
import ProfileMusicAnalysis

/// The music island (slice 8b, F §2.7): a 24 pt glass capsule under the status with the three bars, "Title - Artist" and
/// the progress filling the whole island. Tap plays or pauses, a horizontal drag seeks, a long press opens the track menu
/// (spec §2.8). The page sizes and places it; the island lays its content out in its bounds.
final class ProfileMusicIslandView: UIView, UIGestureRecognizerDelegate {
    struct Style: Equatable {
        var ink: UIColor
        /// The glass's tint (the header's colour at 0.55 on a coloured profile).
        var tint: UIColor?
        var isDark: Bool
        /// The progress's light.
        var fill: UIColor
    }

    struct Content: Equatable {
        var title: String
        var artist: String
    }

    private let container = GlassBackgroundContainerView()
    private let glass = GlassBackgroundView()
    private let fillLayer = SimpleLayer()
    /// The fill's clip: the capsule itself, so the light never shows square corners past the island's rounded ends.
    private let fillClipLayer = SimpleLayer()
    private let barLayers: [SimpleLayer] = [SimpleLayer(), SimpleLayer(), SimpleLayer()]
    private let label = ProfileTintText()

    var onTap: ((Bool) -> Void)?
    var onSeek: ((Double) -> Void)?
    var onMenu: ((UIView) -> Void)?
    /// VoiceOver's way to the track menu's "Show Playlist" (a long press is out of its reach).
    var onShowPlaylist: (() -> Void)?
    /// The page's VoiceOver strings: the actions play and pause (the hint), "Show Playlist".
    var playLabel = ""
    var pauseLabel = ""
    var showPlaylistLabel = ""

    private var content: Content?
    private var style: Style?
    private var session: ProfileMusicSession?
    private var status: MediaPlayerStatus?
    private var scrubFraction: Double?
    private var scrubStart: Double = 0.0
    /// Where the finger came down: the seek follows it from there (the prototype's drag translation), not from where the
    /// pan was recognised.
    private var touchDownX: CGFloat = 0.0
    private var justScrubbed = false
    private let hapticFeedback = HapticFeedback()

    /// This peer's analysed music this frame (slice 8c); nil without an analysis.
    var pulseProvider: (() -> ProfileMusicPulse?)?

    // The bars' springs (`Music.swift:687-718`): k 380, c 30, towards `profileMusicBarTargets`.
    private var barHeights: [CGFloat] = [12.0, 8.0, 4.0]
    private var barVelocities: [CGFloat] = [0.0, 0.0, 0.0]
    private var barsLink: SharedDisplayLinkDriver.Link?
    private var barsTime: Double = 0.0

    /// The long press's menu morphs out of the island's glass, which holds its bars, label and fill
    /// (`docs/context-menu-liquid-morph.md`): the menu's reference view.
    var menuSourceView: UIView {
        return self.glass
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.container)
        self.container.contentView.addSubview(self.glass)
        self.glass.morphsIntoContextMenu = true
        self.fillLayer.anchorPoint = CGPoint()
        self.fillClipLayer.masksToBounds = true
        self.fillClipLayer.addSublayer(self.fillLayer)
        self.glass.contentView.layer.addSublayer(self.fillClipLayer)
        self.glass.contentView.clipsToBounds = true
        for layer in self.barLayers {
            layer.cornerRadius = 1.0
            self.glass.contentView.layer.addSublayer(layer)
        }
        self.glass.contentView.addSubview(self.label)

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.tapped))
        self.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(self.panned(_:)))
        pan.delegate = self
        self.addGestureRecognizer(pan)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.longPressed(_:)))
        longPress.minimumPressDuration = 0.4
        self.addGestureRecognizer(longPress)
        // A horizontal drag here seeks: the navigation's swipe-back keeps only its edge over the island.
        self.disablesInteractiveTransitionGestureRecognizer = true

        self.isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.barsLink?.invalidate()
    }

    /// The text's attributes: title semibold 12, " - artist" regular 12 at 65 % (system font, standard kerning).
    private static func text(_ content: Content, ink: UIColor) -> NSAttributedString {
        let string = NSMutableAttributedString(string: content.title, attributes: [.font: UIFont.systemFont(ofSize: ProfileMusicIslandMetrics.fontSize, weight: .semibold), .foregroundColor: ink])
        string.append(NSAttributedString(string: " - " + content.artist, attributes: [.font: UIFont.systemFont(ofSize: ProfileMusicIslandMetrics.fontSize), .foregroundColor: ink.withAlphaComponent(0.65)]))
        return string
    }

    /// The island's width for its content: the insets, the bars, their gap and the text (`Music.swift:539-542`).
    static func measure(_ content: Content) -> CGFloat {
        let width = ProfileMusicIslandView.text(content, ink: .white).boundingRect(with: CGSize(width: 10000.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil).width
        return ProfileMusicIslandMetrics.inset * 2.0 + ProfileMusicIslandMetrics.barsWidth + ProfileMusicIslandMetrics.barsGap + ceil(width)
    }

    func update(size: CGSize, content: Content, style: Style, session: ProfileMusicSession?, status: MediaPlayerStatus?, transition: ComponentTransition) {
        self.content = content
        self.style = style
        self.session = session
        self.status = status

        let bounds = CGRect(origin: CGPoint(), size: size)
        transition.setFrame(view: self.container, frame: bounds)
        self.container.update(size: size, isDark: style.isDark, transition: transition)
        transition.setFrame(view: self.glass, frame: bounds)
        let tintColor: GlassBackgroundView.TintColor
        if let tint = style.tint {
            tintColor = GlassBackgroundView.TintColor(kind: .custom(style: .default, color: tint))
        } else {
            tintColor = GlassBackgroundView.TintColor(kind: .untinted)
        }
        self.glass.update(size: size, cornerRadius: size.height / 2.0, isDark: style.isDark, tintColor: tintColor, isInteractive: true, transition: transition)

        // The colours animate as properties through `transition` (the look switch); a first one applies at once.
        let colorTransition: ComponentTransition = self.fillLayer.backgroundColor == nil ? .immediate : transition
        let textX = ProfileMusicIslandMetrics.inset + ProfileMusicIslandMetrics.barsWidth + ProfileMusicIslandMetrics.barsGap
        let labelWidth = max(0.0, size.width - textX - ProfileMusicIslandMetrics.inset)
        // Every pass (the width truncates the text; unchanged colours return early). The artist is the ink at 0.65: its
        // run's alpha, under the one tint.
        // 1 pt of slack: the island is as wide as TextKit measured the text, and TextNode truncates a text not strictly
        // narrower than its room, so a title that fits could otherwise gain an ellipsis.
        self.label.update(text: ProfileMusicIslandView.text(content, ink: style.ink), color: style.ink, transition: colorTransition, maxWidth: max(1.0, labelWidth + 1.0))
        colorTransition.setBackgroundColor(layer: self.fillLayer, color: style.fill)
        for layer in self.barLayers {
            colorTransition.setBackgroundColor(layer: layer, color: style.ink)
        }
        self.label.frame = CGRect(x: textX, y: 0.0, width: labelWidth, height: size.height)
        self.layoutBars()
        self.updateBarsLink()
        self.layoutFill(animated: true)

        self.applyAccessibility()
    }

    /// The player moved on (a tick, a seek) without the island's look changing: the fill and VoiceOver only.
    func updateStatus(session: ProfileMusicSession?, status: MediaPlayerStatus?) {
        self.session = session
        self.status = status
        if self.scrubFraction == nil {
            self.layoutFill(animated: true)
        }
        self.updateBarsLink()
        self.applyAccessibility()
    }

    /// One element: the track's title and artist, the action a double tap does as its hint (a state's value would need
    /// strings today's has not), adjustable for a ±15 s seek on this peer's music, "Show Playlist" as a custom action
    /// (8b review I5).
    private func applyAccessibility() {
        guard let content = self.content else {
            return
        }
        self.accessibilityLabel = content.title + " " + content.artist
        self.accessibilityHint = self.isPlaying ? self.pauseLabel : self.playLabel
        var traits: UIAccessibilityTraits = .button
        if self.session?.isThisPeer == true {
            traits.insert(.adjustable)
        }
        self.accessibilityTraits = traits
        // Built once: a new action at every tick could reset VoiceOver's actions rotor.
        if !self.showPlaylistLabel.isEmpty, self.accessibilityCustomActions?.first?.name != self.showPlaylistLabel {
            self.accessibilityCustomActions = [UIAccessibilityCustomAction(name: self.showPlaylistLabel, actionHandler: { [weak self] _ in
                self?.onShowPlaylist?()
                return true
            })]
        }
    }

    // MARK: - The progress

    /// The position on this peer's music, so a ±15 s seek is heard ("1:23"): read when VoiceOver asks, so it moves on while
    /// playing (8b review: it was the last status's).
    override var accessibilityValue: String? {
        get {
            guard self.session?.isThisPeer == true, let status = self.status else {
                return nil
            }
            return profileMusicPositionText(fraction: self.currentFraction, duration: status.duration)
        }
        set {
        }
    }

    /// The position now: the status's timestamp moved on by its rate while playing.
    private var currentFraction: Double {
        if let scrubFraction = self.scrubFraction {
            return scrubFraction
        }
        guard let session = self.session, session.isThisPeer, let status = self.status else {
            return 0.0
        }
        var isPlaying = false
        if case .playing = status.status {
            isPlaying = true
        }
        return profileMusicFraction(timestamp: status.timestamp, isPlaying: isPlaying, generationTimestamp: status.generationTimestamp, baseRate: status.baseRate, duration: status.duration, now: CACurrentMediaTime())
    }

    /// The island fills with light left to right as the track plays; while playing, one linear animation to the end.
    private func layoutFill(animated: Bool) {
        let size = self.bounds.size
        let fraction = self.currentFraction
        self.fillClipLayer.frame = CGRect(origin: CGPoint(), size: size)
        self.fillClipLayer.cornerRadius = size.height / 2.0
        self.fillLayer.removeAnimation(forKey: "progress")
        self.fillLayer.frame = CGRect(x: 0.0, y: 0.0, width: size.width * CGFloat(fraction), height: size.height)
        guard animated, self.scrubFraction == nil, let status = self.status, case .playing = status.status, status.duration > 0.0, status.baseRate > 0.0, fraction < 1.0 else {
            return
        }
        let remaining = (1.0 - fraction) * status.duration / status.baseRate
        let animation = CABasicAnimation(keyPath: "bounds.size.width")
        animation.fromValue = size.width * CGFloat(fraction)
        animation.toValue = size.width
        animation.duration = remaining
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.isRemovedOnCompletion = true
        self.fillLayer.bounds = CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height)
        self.fillLayer.add(animation, forKey: "progress")
    }

    // MARK: - The bars

    private var isPlaying: Bool {
        return self.session.map { $0.isThisPeer && $0.isPlaying } ?? false
    }

    private func layoutBars() {
        let originX = ProfileMusicIslandMetrics.inset
        let midY = self.bounds.height / 2.0
        for (index, layer) in self.barLayers.enumerated() {
            let height = max(2.0, min(12.0, self.barHeights[index]))
            layer.frame = CGRect(x: originX + CGFloat(index) * 3.0, y: midY - height / 2.0, width: 2.0, height: height)
        }
    }

    /// The bars move while playing and settle back into the ▶ glyph after; a 30 Hz clock only then.
    private func updateBarsLink() {
        let needsLink = !self.isHidden && self.window != nil && (self.isPlaying || zip(self.barHeights, [12.0, 8.0, 4.0]).contains(where: { abs($0 - $1) > 0.05 }) || self.barVelocities.contains(where: { abs($0) > 0.05 }))
        if needsLink && self.barsLink == nil {
            self.barsLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .fps(30), { [weak self] dt in
                self?.stepBars(dt)
            })
        } else if !needsLink, let link = self.barsLink {
            link.invalidate()
            self.barsLink = nil
        }
    }

    private func stepBars(_ dt: Double) {
        let dt = min(max(dt, 0.0), 1.0 / 30.0)
        self.barsTime += dt
        let targets: [CGFloat]
        if UIAccessibility.isReduceMotionEnabled {
            // Still under Reduce Motion (spec §7): a steady playing pose, apart from the ▶ glyph.
            targets = profileMusicBarTargets(isPlaying: self.isPlaying, bass: 0.5, beat: 0.5, energy: 0.5, step: 0.5)
        } else if let pulse = self.pulseProvider?() {
            // The analysed music (slice 8c, `Music.swift:705-715`).
            targets = profileMusicBarTargets(isPlaying: self.isPlaying, bass: pulse.bass, beat: pulse.beat, energy: pulse.energy, step: pulse.step)
        } else {
            // No analysis (a format the decoder cannot read, the file still loading): 8b's placeholder (its ruling 7).
            let t = self.barsTime
            let bass = 0.5 + 0.5 * sin(t * 2.0 * .pi * 1.7)
            let beat = max(0.0, sin(t * 2.0 * .pi * 2.0))
            let energy = 0.55 + 0.35 * sin(t * 2.0 * .pi * 0.9 + 1.0)
            targets = profileMusicBarTargets(isPlaying: self.isPlaying, bass: bass, beat: beat, energy: energy, step: t * 2.0)
        }
        for index in 0 ..< 3 {
            self.barVelocities[index] += (380.0 * (targets[index] - self.barHeights[index]) - 30.0 * self.barVelocities[index]) * CGFloat(dt)
            self.barHeights[index] += self.barVelocities[index] * CGFloat(dt)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layoutBars()
        CATransaction.commit()
        self.updateBarsLink()
    }

    override var isHidden: Bool {
        didSet {
            if self.isHidden != oldValue {
                self.updateBarsLink()
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.barsLink?.invalidate()
            self.barsLink = nil
        } else {
            self.updateBarsLink()
            self.layoutFill(animated: true)
        }
    }

    // MARK: - Touches

    @objc private func tapped() {
        if !self.justScrubbed {
            self.hapticFeedback.impact(.light, intensity: 0.5)
        }
        self.onTap?(self.justScrubbed)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            // A seek on this peer's music only, and only sideways: a vertical drag scrolls the page.
            guard self.session?.isThisPeer == true else {
                return false
            }
            // The movement so far decides (the velocity can still be zero with few samples).
            let translation = pan.translation(in: self)
            if translation.x != 0.0 || translation.y != 0.0 {
                return abs(translation.x) > abs(translation.y)
            }
            let velocity = pan.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// The page's pan (`ProfilePageScroller.panGestureRecognizer`), set by the page.
    weak var pagePanGestureRecognizer: UIGestureRecognizer?

    /// The page's scroll waits for the seek to fail (it fails at once on a vertical drag): otherwise the page's own pan
    /// takes a sideways drag too. (CoreList's engine allows this: its pan is the one made to wait.)
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIPanGestureRecognizer, let pagePan = self.pagePanGestureRecognizer, otherGestureRecognizer === pagePan {
            return true
        }
        return false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            self.touchDownX = touch.location(in: self).x
        }
        super.touchesBegan(touches, with: event)
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        let width = max(self.bounds.width, 1.0)
        let translation = recognizer.location(in: self).x - self.touchDownX
        switch recognizer.state {
        case .began:
            self.scrubStart = self.currentFraction
            self.scrubFraction = min(max(self.scrubStart + Double(translation / width), 0.0), 1.0)
            self.hapticFeedback.impact(.light, intensity: 0.3)
            self.layoutFill(animated: false)
        case .changed:
            self.scrubFraction = min(max(self.scrubStart + Double(translation / width), 0.0), 1.0)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.layoutFill(animated: false)
            CATransaction.commit()
        case .ended, .cancelled:
            let seconds = profileMusicSeek(startFraction: self.scrubStart, translation: translation, islandWidth: width, duration: self.status?.duration ?? 0.0)
            self.scrubFraction = nil
            self.hapticFeedback.impact(.light, intensity: 0.3)
            if recognizer.state == .ended {
                self.onSeek?(seconds)
            } else {
                // Cancelled: the fill goes back to the player's position.
                self.layoutFill(animated: true)
            }
            self.justScrubbed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.justScrubbed = false
            }
        default:
            break
        }
    }

    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began {
            self.onMenu?(self)
        }
    }

    // MARK: - VoiceOver

    override func accessibilityActivate() -> Bool {
        self.onTap?(false)
        return true
    }

    override func accessibilityIncrement() {
        self.seek(by: 15.0)
    }

    override func accessibilityDecrement() {
        self.seek(by: -15.0)
    }

    private func seek(by seconds: Double) {
        // A stream's unknown duration has nowhere to seek to (0·∞ would send NaN).
        guard let status = self.status, self.session?.isThisPeer == true, status.duration.isFinite, status.duration > 0.0 else {
            return
        }
        self.onSeek?(min(max(self.currentFraction * status.duration + seconds, 0.0), status.duration))
    }
}
