import UIKit
import DualRoundVideoModel

/// What a dial turns through: the zoom (any value, on a log scale, its stops the lenses), or a few items (the
/// masks: a stop each, nothing in between).
@available(iOS 17.0, *)
struct DialScale: Equatable {
    var stops: [CGFloat]
    var range: ClosedRange<CGFloat>
    /// The items' icons (SF Symbols) on the buttons and the scale; nil: the stops' own values show (".5", "1" …).
    var symbols: [String]? = nil
    /// What the middle of the dial says at each item.
    var names: [String]? = nil

    static let none = DialScale(stops: [1.0], range: 1.0 ... 1.0)

    static func zoom(_ zoom: DualCameraZoom) -> DialScale {
        return DialScale(stops: zoom.presets, range: zoom.range)
    }

    static func items(symbols: [String], names: [String]) -> DialScale {
        return DialScale(stops: symbols.indices.map { CGFloat($0) }, range: 0.0 ... CGFloat(max(symbols.count - 1, 0)), symbols: symbols, names: names)
    }

    var isItems: Bool {
        return self.symbols != nil
    }

    var isUsable: Bool {
        return self.range.upperBound > self.range.lowerBound
    }

    /// Where a value lies along the scale, in units: doublings of the zoom, or items.
    func position(_ value: CGFloat) -> CGFloat {
        return self.isItems ? value : log2(value)
    }

    func value(at position: CGFloat) -> CGFloat {
        return self.isItems ? position : pow(2.0, position)
    }

    /// Along the curve: between the buttons, and per unit of the dial's scale (the masks' row itself, which slides
    /// with the finger).
    var spacing: CGFloat {
        return self.isItems ? 42.0 : 40.0
    }

    var unit: CGFloat {
        return self.isItems ? self.spacing : 46.0
    }
}

/// A dial on the big circle — the camera app's zoom control, bent along the inside of the bottom of the message's
/// outline: the back camera's zoom, or the front camera's masks. A tap on the circle shows the stops as the camera
/// app shows its lenses (.5 1× 2 4 8, as the phone has them — or the masks' icons): plain marks along the curve,
/// the current one on a glass disc in the middle — the row slides along the curve to keep it there. Holding them,
/// swiping along them, or holding the circle brings the zoom's dial: a soft shade inside the bottom edge with a scale
/// along the edge (ticks, the lenses, a yellow pointer, the value in the middle) on a drum the finger turns
/// sideways; it needn't follow the curve. The masks only slide: the row follows the finger under the glass disc,
/// the mask's name over it. A pinch on the circle turns the zoom's dial too. All of it is drawn every frame from a
/// few springs, so anything can interrupt anything.
@available(iOS 17.0, *)
final class DialControlView: UIView, UIGestureRecognizerDelegate {
    /// The zoom on every step of the way (a stop's glide, the dial, a pinch); an item's index once it is the one
    /// picked — a tapped one at once (not those the row slides past), on the dial the one under the pointer.
    var onValueChange: ((CGFloat) -> Void)?
    /// The big circle (this view's coordinates) and its outline at a display time (it morphs between shapes).
    var circleFrame: CGRect = .zero
    var outline: ((CFTimeInterval) -> (profile: DualRoundVideoShapeProfile, isMoving: Bool))?
    /// The small circle over the big one at a display time (in the big circle's square, 0…1), and whether it is
    /// moving: the control goes under it, and its taps go to it.
    var occluder: ((CFTimeInterval) -> (circle: CGRect, isMoving: Bool)?)?

    private(set) var value: CGFloat = 1.0
    private var scale = DialScale.none
    private(set) var isShown = false
    /// The item last told (each once, not on every step of the way).
    private var toldItem: Int?

    // Presence, buttons ↔ dial, the stop the row is centred on (a fractional index while it slides), and the
    // value gliding to a picked stop (in the scale's units).
    private var presence = Spring(response: 0.38)
    private var dialAmount = Spring(response: 0.36)
    private var selection = Spring(response: 0.32)
    private var glide: Spring?
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0.0
    private var hideWork: DispatchWorkItem?
    /// Where the buttons (or the dial) are once fully out: touches count from the moment they start to show.
    private var hitRect: CGRect = .null
    /// All but the glass disc, cut out under the small circle when there is one over it (this view's coordinates).
    /// A mask over glass would break it: the disc gives way instead.
    private let content = UIView()
    private let occlusion = CAShapeLayer()
    private var occludedCircle: CGRect?
    /// The lines for the outline last drawn, rebuilt only when it changes (while a shape morphs).
    private var geometry: Geometry?

    /// The dial's shade: a soft darkening along the inside of the outline's bottom (the band's blurred shadow,
    /// kept inside the outline), deepening from the edge inward and fading out towards the scale's ends.
    private let shade = CALayer()
    private let shadeMask = CAShapeLayer()
    private let shadeBand = CALayer()
    /// The scale's ticks, a layer each (each fades on its own as the drum turns it away).
    private let tickContainer = CALayer()
    private var tickPool: [CALayer] = []
    private let pointer = CAShapeLayer()
    /// Under the current stop on the row.
    private let highlight = GlassBackgroundView(tint: DualVideoMessageColors.dialGlass)
    /// Per stop: its button on the row and its mark on the dial's scale (the zoom's numbers are text, the items' icons
    /// pictures).
    private var lenses: [(button: UIView, mark: UIView)] = []
    /// For tests.
    var stopViews: [(button: UIView, mark: UIView)] {
        return self.lenses
    }
    /// The items' icons: white, and yellow (the current one).
    private var icons: [(plain: UIImage?, current: UIImage?)] = []
    private var tickValues: [(value: CGFloat, isLens: Bool)] = []
    private let valueLabel = DualVideoMessageTextView()

    private let tap = UITapGestureRecognizer()
    private let hold = UILongPressGestureRecognizer()
    private let swipe = UIPanGestureRecognizer()
    /// A pinch with a finger on the control (it would miss the circle's own): the zoom's.
    private let zoomPinch = UIPinchGestureRecognizer()
    private var dialStart: (value: CGFloat, x: CGFloat)?
    private var isPinching = false
    private let feedback = UISelectionFeedbackGenerator()
    private let lensFeedback = UIImpactFeedbackGenerator(style: .rigid)
    private var lastTickFeedback: CFTimeInterval = 0.0

    /// Softer than the camera app's, over a picture.
    private static let yellow = DualVideoMessageColors.dialCurrent
    private static let white = DualVideoMessageColors.dialWhite
    // From the outline inward: the lenses' row, the dial's ticks and values, and its shade's depth.
    private static let rowInset: CGFloat = 32.0
    private static let tickInset: CGFloat = 5.0
    private static let markInset: CGFloat = 31.0
    private static let shadeDepth: CGFloat = 62.0
    private static let shadeBlur: CGFloat = 26.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.highlight.bounds = CGRect(x: 0.0, y: 0.0, width: 38.0, height: 38.0)
        self.addSubview(self.highlight)
        self.content.isUserInteractionEnabled = false
        self.addSubview(self.content)
        self.shadeBand.shadowColor = UIColor.black.cgColor
        self.shadeBand.shadowOffset = .zero
        self.shadeBand.shadowRadius = Self.shadeBlur
        self.shadeBand.shadowOpacity = 0.0
        self.shade.addSublayer(self.shadeBand)
        self.shade.mask = self.shadeMask
        self.content.layer.addSublayer(self.shade)
        self.content.layer.addSublayer(self.tickContainer)
        self.pointer.fillColor = Self.yellow.cgColor
        self.content.layer.addSublayer(self.pointer)
        self.valueLabel.font = UIFont.monospacedSystemFont(ofSize: 15.0, weight: .semibold)
        self.valueLabel.textColor = Self.yellow
        Self.addShadow(to: self.valueLabel)
        self.content.addSubview(self.valueLabel)

        self.occlusion.fillRule = .evenOdd
        self.tap.addTarget(self, action: #selector(self.tapped(_:)))
        self.hold.addTarget(self, action: #selector(self.dialed(_:)))
        self.hold.minimumPressDuration = 0.22
        self.swipe.addTarget(self, action: #selector(self.dialed(_:)))
        self.swipe.maximumNumberOfTouches = 1
        self.zoomPinch.addTarget(self, action: #selector(self.pinched(_:)))
        for recognizer in [self.tap, self.hold, self.swipe, self.zoomPinch] {
            recognizer.delegate = self
            self.addGestureRecognizer(recognizer)
        }
        self.tap.require(toFail: self.hold)
        self.isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.link?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.content.frame = self.bounds
    }

    /// Enough to read white over a white picture, not enough to look heavy.
    private static func addShadow(to view: UIView) {
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.45
        view.layer.shadowRadius = 2.5
        view.layer.shadowOffset = .zero
    }

    private static func label(_ font: UIFont, color: UIColor) -> DualVideoMessageTextView {
        let label = DualVideoMessageTextView()
        label.font = font
        label.textColor = color
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        Self.addShadow(to: label)
        return label
    }

    /// An item's icon: an SF Symbol in the screen's one icon weight (lines of ~1.6 pt, as the camera buttons' icons have).
    private static func icon(_ name: String, color: UIColor) -> UIImage? {
        return UIImage(systemName: name, withConfiguration: DualVideoMessageIcons.symbolConfiguration)?.withTintColor(color, renderingMode: .alwaysOriginal)
    }

    private static func iconView(_ image: UIImage?) -> UIImageView {
        let view = UIImageView(image: image)
        view.contentMode = .center
        Self.addShadow(to: view)
        return view
    }

    // MARK: Showing

    /// What it turns through: the buttons, the dial's scale, how far the dial and a pinch go.
    func configure(_ scale: DialScale) {
        guard scale != self.scale else {
            return
        }
        let wasItems = self.scale.isItems
        self.scale = scale
        for lens in self.lenses {
            lens.button.removeFromSuperview()
            lens.mark.removeFromSuperview()
        }
        self.icons = (scale.symbols ?? []).map { (Self.icon($0, color: Self.white), Self.icon($0, color: Self.yellow)) }
        self.lenses = scale.stops.enumerated().map { index, stop in
            let button: UIView
            let mark: UIView
            if scale.isItems {
                button = Self.iconView(self.icons[index].plain)
                mark = Self.iconView(self.icons[index].plain)
            } else {
                button = Self.label(UIFont.systemFont(ofSize: 15.0, weight: .medium), color: Self.white)
                let label = Self.label(UIFont.monospacedSystemFont(ofSize: 15.0, weight: .semibold), color: Self.white)
                label.text = self.text(stop, leadingZero: true)
                mark = label
            }
            mark.sizeToFit()
            for view in [mark, button] {
                self.content.insertSubview(view, belowSubview: self.valueLabel)
            }
            return (button, mark)
        }
        self.tickValues = scale.isItems ? [] : Self.zoomTicks(scale)
        // The zoom in yellow on the dial; a mask's name quietly over the sliding row.
        self.valueLabel.font = scale.isItems ? UIFont.systemFont(ofSize: 13.0, weight: .semibold) : UIFont.monospacedSystemFont(ofSize: 15.0, weight: .semibold)
        self.valueLabel.textColor = scale.isItems ? Self.white : Self.yellow
        if scale.isItems != wasItems {
            // Items start at the first (no mask), the zoom on the main camera.
            self.value = scale.isItems ? scale.range.lowerBound : 1.0
        }
        self.value = min(max(self.value, scale.range.lowerBound), scale.range.upperBound)
        self.toldItem = scale.isItems ? self.lensIndex(at: self.value) : nil
        self.selection.target = CGFloat(self.lensIndex(at: self.value))
        self.selection.value = self.selection.target
        self.updateTexts()
    }

    /// The zoom's ticks: each stretch between neighbouring lenses (and on past the last one) cut into equal steps,
    /// as near a tenth of a doubling as divides it exactly — the spacing is the same all along, and every lens sits
    /// on a tick (with lenses a doubling apart, .5 1 2 4 8, exactly a tenth everywhere).
    private static func zoomTicks(_ scale: DialScale) -> [(value: CGFloat, isLens: Bool)] {
        let low = log2(scale.range.lowerBound)
        let high = log2(scale.range.upperBound)
        let lenses = scale.stops.map { log2($0) }.filter { $0 > low + 0.001 && $0 < high - 0.001 }.sorted()
        let anchors = [low] + lenses + [high]
        var positions: [CGFloat] = []
        for (start, end) in zip(anchors, anchors.dropFirst()) {
            let steps = max(1, Int(((end - start) / 0.1).rounded()))
            for step in 0 ..< steps {
                positions.append(start + (end - start) * CGFloat(step) / CGFloat(steps))
            }
        }
        positions.append(high)
        return positions.map { position in
            (pow(2.0, position), scale.stops.contains { abs(log2($0) - position) < 0.001 })
        }
    }

    /// Shown or hidden (the reactions button in the circle comes and goes with it).
    var onShownChange: ((Bool) -> Void)?

    /// The buttons (a tap on the circle).
    func show() {
        guard self.scale.isUsable else {
            return
        }
        let wasShown = self.isShown
        self.isShown = true
        if !wasShown {
            self.onShownChange?(true)
        }
        self.isHidden = false
        self.presence.target = 1.0
        if !self.isDialing {
            self.dialAmount.target = 0.0
        }
        self.scheduleHide(after: 5.0)
        self.startTicking()
    }

    /// The outline starts morphing, or the small circle moving: follow it.
    func followMotion() {
        if self.isShown {
            self.startTicking()
        }
    }

    func hide() {
        let wasShown = self.isShown
        self.isShown = false
        if wasShown {
            self.onShownChange?(false)
        }
        self.hideWork?.cancel()
        self.presence.target = 0.0
        self.dialStart = nil
        self.isPinching = false
        self.startTicking()
    }

    private var isDialing: Bool {
        return self.dialStart != nil || self.isPinching
    }

    /// Back to the buttons a moment after the dial is let go, and away a while after the last touch.
    private func scheduleHide(after delay: Double) {
        self.hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isDialing else {
                return
            }
            if self.dialAmount.target > 0.5 {
                self.dialAmount.target = 0.0
                self.startTicking()
                self.scheduleHide(after: 4.0)
            } else {
                self.hide()
            }
        }
        self.hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Turning

    /// The value from outside: gliding there (a stop picked) or at once.
    func setValue(_ value: CGFloat, animated: Bool) {
        let value = min(max(value, self.scale.range.lowerBound), self.scale.range.upperBound)
        if animated {
            var glide = self.glide ?? Spring(response: 0.32)
            if self.glide == nil {
                glide.value = self.scale.position(self.value)
            }
            glide.target = self.scale.position(value)
            self.glide = glide
            // The row slides to the stop it is going to at once, as the camera app's does.
            self.selection.target = CGFloat(self.lensIndex(at: value))
            self.updateTexts()
            if self.scale.isItems {
                self.tell()
            }
            self.startTicking()
        } else {
            self.glide = nil
            self.apply(value)
        }
    }

    private func apply(_ value: CGFloat) {
        let old = self.value
        self.value = value
        if self.isDialing {
            self.detentHaptics(from: old, to: value)
        }
        if self.glide == nil {
            if self.scale.isItems, self.dialStart != nil {
                // The masks' row follows the finger as it slides.
                self.selection.value = value
                self.selection.target = value
                self.selection.velocity = 0.0
            } else {
                self.selection.target = CGFloat(self.lensIndex(at: value))
            }
        }
        self.updateTexts()
        self.tell()
        self.startTicking()
    }

    private func tell() {
        guard self.scale.isItems else {
            self.onValueChange?(self.value)
            return
        }
        let value = self.glide.map { self.scale.value(at: $0.target) } ?? self.value
        var item = self.lensIndex(at: value)
        // (Sliding, a finger resting near the line between two masks keeps the one it has until it is a little past
        // it — not flipping between them, and the face with it.)
        if self.dialStart != nil, let told = self.toldItem, item != told, abs(value - CGFloat(told)) < 0.65 {
            item = told
        }
        if item != self.toldItem {
            if self.dialStart != nil, self.toldItem != nil {
                self.lensFeedback.impactOccurred(intensity: 0.7)
            }
            self.toldItem = item
            self.onValueChange?(CGFloat(item))
        }
    }

    /// A light click for every division the dial (or a pinch) turns past, a firmer one at a lens — as a wheel with
    /// detents would feel (a quick turn doesn't buzz: the light ones are at most every 30 ms). The masks click once
    /// at each mask they slide to.
    private func detentHaptics(from old: CGFloat, to new: CGFloat) {
        if self.scale.isItems {
            // (Clicked as the mask changes: see `tell`.)
            return
        }
        let crossed = self.tickValues.filter { ($0.value - old) * ($0.value - new) < 0.0 || ($0.value == new && old != new) }
        guard !crossed.isEmpty else {
            return
        }
        let now = CACurrentMediaTime()
        if crossed.contains(where: \.isLens) {
            // (A quick turn over several lenses doesn't rattle either.)
            if now - self.lastTickFeedback > 0.06 {
                self.lensFeedback.impactOccurred(intensity: 0.75)
                self.lastTickFeedback = now
            }
        } else if now - self.lastTickFeedback > 0.03 {
            self.feedback.selectionChanged()
            self.lastTickFeedback = now
        }
    }

    /// The stop a value is on: the nearest item; the last lens at or below the zoom (a hair under counts: 1.97 is
    /// the 2× lens's "2×").
    private func lensIndex(at value: CGFloat) -> Int {
        if self.scale.isItems {
            return min(max(Int(value.rounded()), 0), self.scale.stops.count - 1)
        }
        return self.scale.stops.lastIndex(where: { $0 <= value * 1.025 }) ?? 0
    }

    /// Let go, the dial settles on the nearest item, or on a lens near the zoom (as the camera app's dial clicks
    /// into its lenses).
    private func settleOnLens() {
        let position = self.scale.position(self.value)
        let distance = { (stop: CGFloat) -> CGFloat in
            return abs(self.scale.position(stop) - position)
        }
        guard let stop = self.scale.stops.min(by: { distance($0) < distance($1) }), stop != self.value, self.scale.isItems || distance(stop) < 0.07 else {
            return
        }
        self.setValue(stop, animated: true)
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        self.pinch(recognizer)
    }

    /// A pinch on the circle (the zoom's): the dial shows while it goes on.
    func pinch(_ recognizer: UIPinchGestureRecognizer) {
        guard !self.scale.isItems else {
            return
        }
        switch recognizer.state {
        case .began:
            self.isPinching = true
            self.glide = nil
            self.dialStart = (self.value, 0.0)
            self.show()
            self.dialAmount.target = 1.0
            self.feedback.prepare()
        case .changed:
            if let start = self.dialStart {
                self.setValue(start.value * recognizer.scale, animated: false)
            }
        default:
            self.isPinching = false
            self.dialStart = nil
            self.settleOnLens()
            self.scheduleHide(after: 1.0)
        }
    }

    // MARK: Gestures

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard self.isShown else {
            return false
        }
        if let circle = self.occludedCircle, hypot(point.x - circle.midX, point.y - circle.midY) < circle.width / 2.0 {
            return false
        }
        return self.hitRect.contains(point) && hypot(point.x - self.circleFrame.midX, point.y - self.circleFrame.midY) < self.circleFrame.width / 2.0
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.zoomPinch {
            return !self.scale.isItems
        }
        if gestureRecognizer === self.swipe {
            let velocity = self.swipe.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y)
        }
        return true
    }

    /// A finger holding the record button (the chat's long press) doesn't keep these from working.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return !(otherGestureRecognizer.view?.isDescendant(of: self) ?? false)
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let location = recognizer.location(in: self)
        let distance = { (index: Int) -> CGFloat in
            let center = self.lenses[index].button.center
            return hypot(center.x - location.x, center.y - location.y)
        }
        // (Only on a button: a tap elsewhere on the open dial picks nothing.)
        guard let nearest = self.lenses.indices.min(by: { distance($0) < distance($1) }), distance(nearest) < 30.0 else {
            return
        }
        guard self.scale.isItems else {
            self.feedback.selectionChanged()
            self.setValue(self.scale.stops[nearest], animated: true)
            self.scheduleHide(after: 5.0)
            return
        }
        // A mask clicks in, and its name shows over it for a moment.
        self.lensFeedback.impactOccurred(intensity: 0.7)
        self.dialAmount.target = 1.0
        self.setValue(self.scale.stops[nearest], animated: true)
        self.scheduleHide(after: 1.2)
    }

    /// Held, or swiped along: the dial (the masks' row) moved by the finger sideways — leftwards up the scale, which
    /// moves with it.
    @objc private func dialed(_ recognizer: UIGestureRecognizer) {
        let x = recognizer.location(in: self).x
        switch recognizer.state {
        case .began:
            self.beginDial(atX: x)
        case .changed:
            self.moveDial(toX: x)
        default:
            self.endDial()
        }
    }

    /// The dial under a finger at `x` (this view's coordinates) — from the buttons, or straight from a hold on the
    /// circle with nothing showing yet: it comes out and works at once.
    func beginDial(atX x: CGFloat) {
        guard self.scale.isUsable else {
            return
        }
        self.glide = nil
        self.dialStart = (self.value, x)
        self.show()
        self.dialAmount.target = 1.0
        self.hideWork?.cancel()
        self.feedback.selectionChanged()
        self.feedback.prepare()
        self.lensFeedback.prepare()
        self.startTicking()
    }

    func moveDial(toX x: CGFloat) {
        guard let start = self.dialStart else {
            return
        }
        self.setValue(self.scale.value(at: self.scale.position(start.value) - (x - start.x) / self.scale.unit), animated: false)
    }

    func endDial() {
        guard self.dialStart != nil else {
            return
        }
        self.dialStart = nil
        self.settleOnLens()
        self.scheduleHide(after: 1.0)
    }

    // MARK: Drawing

    private func startTicking() {
        guard self.link == nil else {
            return
        }
        self.lastTick = CACurrentMediaTime()
        let link = CADisplayLink(target: DialControlTarget(self), selector: #selector(DialControlTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let dt = CGFloat(min(max(link.targetTimestamp - self.lastTick, 0.0), 0.05))
        self.lastTick = link.targetTimestamp
        self.presence.step(dt)
        self.dialAmount.step(dt)
        self.selection.step(dt)
        if var glide = self.glide {
            glide.step(dt)
            self.glide = glide.isSettled ? nil : glide
            self.apply(self.scale.value(at: glide.isSettled ? glide.target : glide.value))
        }
        let isMorphing = self.draw(at: link.targetTimestamp)
        if self.presence.isSettled, self.dialAmount.isSettled, self.selection.isSettled, self.glide == nil, !isMorphing {
            // Nothing moves: no need to draw until something changes.
            link.invalidate()
            self.link = nil
            if !self.isShown {
                self.isHidden = true
            }
        }
    }

    /// The zoom: "0.5" on the dial, ".5" on the buttons; "2.4", "12".
    private func text(_ value: CGFloat, leadingZero: Bool) -> String {
        // (A hair from a lens reads as the lens, as `lensIndex` counts it.)
        let value = self.scale.stops.first(where: { abs(value / $0 - 1.0) < 0.025 }) ?? value
        var text: String
        if abs(value - value.rounded()) < 0.05 || value >= 10.0 {
            text = String(format: "%.0f", value)
        } else {
            text = String(format: "%.1f", value)
        }
        if !leadingZero, text.hasPrefix("0.") {
            text.removeFirst()
        }
        return text
    }

    private func updateTexts() {
        // The lens the row is going to shows where the zoom really is (2.4×), the others their own value; picked,
        // it shows where it goes at once (no 1.3×, 1.6× on the way to 2×). An item: its icon, yellow when current.
        let value = self.glide.map { self.scale.value(at: $0.target) } ?? self.value
        let selected = Int(self.selection.target.rounded())
        for (index, lens) in self.lenses.enumerated() {
            let isSelected = index == selected
            if let button = lens.button as? UIImageView {
                button.image = isSelected ? self.icons[index].current : self.icons[index].plain
            } else if let button = lens.button as? DualVideoMessageTextView {
                button.text = isSelected ? self.text(value, leadingZero: false) + "×" : self.text(self.scale.stops[index], leadingZero: false)
                button.textColor = isSelected ? Self.yellow : Self.white
                button.font = UIFont.systemFont(ofSize: 15.0, weight: isSelected ? .semibold : .medium)
            }
            lens.button.sizeToFit()
        }
        if let names = self.scale.names {
            self.valueLabel.text = names[self.lensIndex(at: value)]
        } else {
            self.valueLabel.text = self.text(value, leadingZero: true) + "×"
        }
        self.valueLabel.sizeToFit()
    }

    /// Returns whether the outline is still morphing.
    private func draw(at time: CFTimeInterval) -> Bool {
        let outline = self.outline?(time) ?? (.circle, false)
        guard self.circleFrame.width > 0.0, !self.lenses.isEmpty else {
            return outline.isMoving
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var isMoving = outline.isMoving
        // Under the small circle (a hair wider than it, past its antialiased edge).
        if let occluder = self.occluder?(time) {
            let square = self.circleFrame
            let circle = CGRect(x: square.minX + occluder.circle.minX * square.width, y: square.minY + occluder.circle.minY * square.height, width: occluder.circle.width * square.width, height: occluder.circle.height * square.height).insetBy(dx: -1.0, dy: -1.0)
            let path = CGMutablePath()
            path.addRect(self.bounds)
            path.addEllipse(in: circle)
            self.occlusion.frame = self.bounds
            self.occlusion.path = path
            self.content.layer.mask = self.occlusion
            self.occludedCircle = circle
            isMoving = isMoving || occluder.isMoving
        } else if self.occludedCircle != nil {
            self.content.layer.mask = nil
            self.occludedCircle = nil
        }
        // Exactly the outline: every line keeps its own distance from the edge all the way.
        let profile = outline.profile
        let shown = Self.ease(self.presence.value)
        // The zoom's dial takes over from its buttons; the masks only slide, their name over the row.
        let dial = self.scale.isItems ? 0.0 : Self.ease(self.dialAmount.value)
        let naming = self.scale.isItems ? Self.ease(self.dialAmount.value) : 0.0
        let geometry = self.geometry(for: profile)
        let row = geometry.row
        let tickLine = geometry.edge
        let center = self.scale.position(self.value)
        // The scale is a drum seen from the front, as the camera app's: a value `offset` along it lies R·sin(offset
        // / R) from the middle, turned away by offset / R. Ticks and values alike, as they turn away: foreshortened
        // along the curve, smaller with distance (perspective: 60 % at the side), drawn in towards the edge (the
        // drum's rim runs along it) and fading the same way — the whole scale sinks into the edge as one.
        let wheel = self.circleFrame.width / 2.0 * 0.92
        let project = { (offset: CGFloat) -> DrumPlace in
            return DrumPlace(offset: offset, wheel: wheel)
        }
        // The buttons' row is a drum too, a smaller one (the far buttons turn away sooner): sliding off the middle
        // they foreshorten, shrink, sink towards the edge and fade into it as the dial's marks do.
        let rowWheel = self.circleFrame.width / 2.0 * 0.72
        let rowPlace = { (drum: DrumPlace) -> (point: CGPoint, angle: CGFloat) in
            let place = row.place(drum.position)
            let sink = (Self.rowInset - Self.tickInset) * (1.0 - drum.depth)
            return (CGPoint(x: place.point.x - sin(place.angle) * sink, y: place.point.y + cos(place.angle) * sink), place.angle)
        }
        // A value's mark stands over its tick: along the normal from the tick's foot on the edge line.
        let markPlace = { (drum: DrumPlace) -> (point: CGPoint, angle: CGFloat) in
            let foot = tickLine.place(drum.position)
            let height = (Self.markInset - Self.tickInset) * drum.depth
            return (CGPoint(x: foot.point.x + sin(foot.angle) * height, y: foot.point.y - cos(foot.angle) * height), foot.angle)
        }

        // The shade: deepening from the edge as the dial comes, soft all round, never past the outline.
        for layer in [self.shade, self.shadeMask, self.shadeBand, self.tickContainer] {
            layer.frame = self.bounds
        }
        if dial > 0.001 {
            let shade = self.shadeGeometry(for: profile)
            self.shadeMask.path = shade.outline
            // It lies where the scale is and scrolls with it: from a little before its first tick to a little past
            // its last (at 0.5× nothing to the left, at 20× nothing to the right), fading with the ticks at the
            // edges of what the scale shows.
            let lowest = project((self.scale.position(self.scale.range.lowerBound) - center) * self.scale.unit).position
            let highest = project((self.scale.position(self.scale.range.upperBound) - center) * self.scale.unit).position
            self.shadeBand.shadowPath = shade.band.path(depth: Self.shadeDepth * dial) { position in
                return Self.ease((wheel + 12.0 - abs(position)) / 80.0) * Self.ease((position - lowest + 40.0) / 56.0) * Self.ease((highest + 40.0 - position) / 56.0)
            }
        }
        self.shadeBand.shadowOpacity = Float(0.36 * shown * dial)

        // The stops: on the row (sliding to keep the current one in the middle), or on the dial's scale.
        var hit = CGRect.null
        for (index, lens) in self.lenses.enumerated() {
            let stop = self.scale.stops[index]
            let offset = (CGFloat(index) - self.selection.value) * self.scale.spacing
            let delay = min(abs(offset) / (self.scale.spacing * 4.0), 1.0) * 0.35
            let own = Self.ease((self.presence.value - delay) / (1.0 - delay))
            let onRow = DrumPlace(offset: offset * (0.6 + 0.4 * own), wheel: rowWheel)
            let buttonPlace = rowPlace(onRow)
            let restingPoint = rowPlace(DrumPlace(offset: offset, wheel: rowWheel)).point
            hit = hit.union(CGRect(x: restingPoint.x - 26.0, y: restingPoint.y - 26.0, width: 52.0, height: 52.0))
            let appear = 0.6 + 0.4 * own
            guard !self.scale.isItems else {
                lens.button.center = buttonPlace.point
                lens.button.layer.transform = Self.drumTransform(onRow, angle: buttonPlace.angle, scale: appear)
                lens.button.alpha = own * onRow.alpha
                lens.mark.alpha = 0.0
                continue
            }
            let drum = project((self.scale.position(stop) - center) * self.scale.unit)
            let onDrum = markPlace(drum)
            let place = Self.mix(buttonPlace, onDrum, dial)
            lens.button.center = place.point
            lens.button.layer.transform = Self.drumTransform(onRow, angle: place.angle, scale: appear)
            lens.button.alpha = own * onRow.alpha * (1.0 - dial)
            // (A lens's mark gives way to the value in the middle as it nears it: it shows only well clear of it.)
            let clearance = (self.valueLabel.bounds.width + lens.mark.bounds.width) / 2.0 + 10.0
            lens.mark.center = onDrum.point
            lens.mark.layer.transform = Self.drumTransform(drum, angle: onDrum.angle)
            lens.mark.alpha = shown * dial * drum.alpha * Self.ease((abs(drum.position) - clearance) / 12.0)
        }
        let middle = row.place(0.0)
        let highlightScale = 0.5 + 0.5 * shown
        self.highlight.center = middle.point
        self.highlight.transform = CGAffineTransform(scaleX: highlightScale, y: highlightScale)
        // (Glass can't be cut out under the small circle: it gives way to it.)
        var clearOfPip: CGFloat = 1.0
        if let circle = self.occludedCircle {
            let gap = hypot(middle.point.x - circle.midX, middle.point.y - circle.midY) - circle.width / 2.0 - 19.0 * highlightScale
            clearOfPip = Self.ease((gap + 4.0) / 8.0)
        }
        self.highlight.alpha = shown * (1.0 - dial) * clearOfPip
        if self.scale.isItems {
            // The mask's name, just over the glass disc.
            let lift: CGFloat = 33.0 - 4.0 * (1.0 - naming)
            self.valueLabel.center = CGPoint(x: middle.point.x + sin(middle.angle) * lift, y: middle.point.y - cos(middle.angle) * lift)
            self.valueLabel.transform = CGAffineTransform(rotationAngle: middle.angle)
            self.valueLabel.alpha = shown * naming
        } else {
            let valuePlace = Self.mix(middle, markPlace(project(0.0)), dial)
            self.valueLabel.center = valuePlace.point
            self.valueLabel.transform = CGAffineTransform(rotationAngle: valuePlace.angle)
            self.valueLabel.alpha = shown * dial
        }

        // The scale along the edge, under the pointer: every tick stands on the edge line, as long and as clear as
        // its place on the drum says (and grows out of the edge as the dial opens).
        var used = 0
        if dial > 0.01 {
            for tick in self.tickValues {
                let drum = project((self.scale.position(tick.value) - center) * self.scale.unit)
                guard drum.alpha > 0.005 else {
                    continue
                }
                let foot = tickLine.place(drum.position)
                let layer = self.tickLayer(used)
                used += 1
                let length = (tick.isLens ? 13.0 : 8.0) * drum.depth * dial
                let width = (tick.isLens ? 1.5 : 1.0) * (0.35 + 0.65 * drum.facing)
                layer.bounds = CGRect(x: 0.0, y: 0.0, width: width, height: length)
                layer.position = foot.point
                layer.transform = CATransform3DMakeRotation(foot.angle, 0.0, 0.0, 1.0)
                layer.opacity = Float(shown * dial * drum.alpha * (tick.isLens ? 0.9 : 0.45))
            }
        }
        for layer in self.tickPool[used...] {
            layer.isHidden = true
        }
        // A small yellow triangle on the edge, pointing in.
        let tip = tickLine.place(0.0)
        let inward = CGPoint(x: sin(tip.angle), y: -cos(tip.angle))
        let along = CGPoint(x: cos(tip.angle), y: sin(tip.angle))
        let base = CGPoint(x: tip.point.x - inward.x * 1.5, y: tip.point.y - inward.y * 1.5)
        let triangle = CGMutablePath()
        triangle.move(to: CGPoint(x: base.x - along.x * 4.0, y: base.y - along.y * 4.0))
        triangle.addLine(to: CGPoint(x: base.x + along.x * 4.0, y: base.y + along.y * 4.0))
        triangle.addLine(to: CGPoint(x: base.x + inward.x * 7.0, y: base.y + inward.y * 7.0))
        triangle.closeSubpath()
        self.pointer.path = triangle
        self.pointer.opacity = Float(shown * dial)

        if dial > 0.5, let shade = self.shadeBand.shadowPath {
            hit = hit.union(shade.boundingBoxOfPath)
        }
        self.hitRect = hit.insetBy(dx: -6.0, dy: -6.0)
        return isMoving
    }

    /// The `index`th tick's layer: a white bar standing on its foot (the anchor), pointing in once turned along the
    /// curve.
    private func tickLayer(_ index: Int) -> CALayer {
        if index < self.tickPool.count {
            let layer = self.tickPool[index]
            layer.isHidden = false
            return layer
        }
        let layer = CALayer()
        layer.backgroundColor = UIColor.white.cgColor
        layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
        layer.allowsEdgeAntialiasing = true
        self.tickContainer.addSublayer(layer)
        self.tickPool.append(layer)
        return layer
    }

    /// A label on a drum: turned away with it (a hint of perspective: its far side a little smaller), smaller with
    /// distance (and `scale`), then along the curve.
    private static func drumTransform(_ drum: DrumPlace, angle: CGFloat, scale: CGFloat = 1.0) -> CATransform3D {
        var turn = CATransform3DIdentity
        turn.m34 = -1.0 / 200.0
        turn = CATransform3DRotate(turn, drum.angle, 0.0, 1.0, 0.0)
        let size = drum.depth * scale
        let along = CATransform3DConcat(CATransform3DMakeScale(size, size, 1.0), CATransform3DMakeRotation(angle, 0.0, 0.0, 1.0))
        return CATransform3DConcat(turn, along)
    }

    private struct Geometry {
        let profile: DualRoundVideoShapeProfile
        let circle: CGRect
        let row: Curve
        let edge: Curve
        /// Only once the dial needs it.
        var shade: (outline: CGPath, band: ShadeBand)?
    }

    private func geometry(for profile: DualRoundVideoShapeProfile) -> Geometry {
        if let geometry = self.geometry, geometry.circle == self.circleFrame, geometry.profile == profile {
            return geometry
        }
        let geometry = Geometry(profile: profile, circle: self.circleFrame, row: Curve(profile: profile, circle: self.circleFrame, inset: Self.rowInset), edge: Curve(profile: profile, circle: self.circleFrame, inset: Self.tickInset), shade: nil)
        self.geometry = geometry
        return geometry
    }

    private func shadeGeometry(for profile: DualRoundVideoShapeProfile) -> (outline: CGPath, band: ShadeBand) {
        var geometry = self.geometry(for: profile)
        if let shade = geometry.shade {
            return shade
        }
        let outline = profile.isCircle ? CGPath(ellipseIn: self.circleFrame, transform: nil) : profile.path(center: CGPoint(x: self.circleFrame.midX, y: self.circleFrame.midY), radius: self.circleFrame.width / 2.0)
        let shade = (outline, ShadeBand(profile: profile, circle: self.circleFrame, maxDepth: Self.shadeDepth, alongInset: Self.tickInset))
        geometry.shade = shade
        self.geometry = geometry
        return shade
    }

    private static func mix(_ a: (point: CGPoint, angle: CGFloat), _ b: (point: CGPoint, angle: CGFloat), _ t: CGFloat) -> (point: CGPoint, angle: CGFloat) {
        return (CGPoint(x: a.point.x + (b.point.x - a.point.x) * t, y: a.point.y + (b.point.y - a.point.y) * t), a.angle + (b.angle - a.angle) * t)
    }

    private static func ease(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }
}

/// A place on the dial's drum: how far along the edge from the middle, how far turned away, and what that does to
/// whatever stands there — foreshortened (`facing`), smaller with distance (`depth`), fading (`alpha`).
@available(iOS 17.0, *)
private struct DrumPlace {
    var position: CGFloat
    var angle: CGFloat
    var facing: CGFloat
    var depth: CGFloat
    var alpha: CGFloat

    /// What lies `offset` along a drum of radius `wheel` from its front: R·sin(offset / R) from the middle, turned
    /// away by offset / R; perspective leaves 60 % of it at the side, and it fades as it turns edge-on.
    init(offset: CGFloat, wheel: CGFloat) {
        let angle = min(max(offset / max(wheel, 1.0), -.pi / 2.0), .pi / 2.0)
        let facing = cos(angle)
        let fade = min(max((facing - 0.05) / 0.5, 0.0), 1.0)
        self.position = wheel * sin(angle)
        self.angle = angle
        self.facing = facing
        self.depth = 1.5 / (2.5 - facing)
        self.alpha = fade * fade * (3.0 - 2.0 * fade)
    }
}

/// A curve `inset` inside the bottom of an outline, left to right, measured along itself from the very bottom.
@available(iOS 17.0, *)
private struct Curve {
    private static let span = 1.3
    private static let steps = 260
    private var points: [CGPoint] = []
    private var lengths: [CGFloat] = []

    init(profile: DualRoundVideoShapeProfile, circle: CGRect, inset: CGFloat) {
        self.points = Self.points(profile: profile, circle: circle, inset: inset, angles: Self.angles(Self.steps))
        var total: CGFloat = 0.0
        self.lengths = [0.0]
        for i in 1 ..< self.points.count {
            total += hypot(self.points[i].x - self.points[i - 1].x, self.points[i].y - self.points[i - 1].y)
            self.lengths.append(total)
        }
        // Zero at the bottom (the shapes are all symmetric: the middle sample).
        let middle = self.lengths[Self.steps / 2]
        self.lengths = self.lengths.map { $0 - middle }
    }

    fileprivate static func points(profile: DualRoundVideoShapeProfile, circle: CGRect, inset: CGFloat, angles: [Double]) -> [CGPoint] {
        let radius = circle.width / 2.0
        let center = CGPoint(x: circle.midX, y: circle.midY)
        if profile.isCircle {
            let r = Double(max(radius - inset, 1.0))
            return angles.map { CGPoint(x: center.x + CGFloat(r * cos($0)), y: center.y + CGFloat(r * sin($0))) }
        }
        return profile.outlinePoints(center: center, radius: radius, offset: -inset, angles: angles)
    }

    fileprivate static func angles(_ count: Int) -> [Double] {
        return (0 ... count).map { Double.pi / 2.0 + Self.span - 2.0 * Self.span * Double($0) / Double(count) }
    }

    /// The point `s` along the curve from the bottom (negative: left) and the curve's direction there.
    func place(_ s: CGFloat) -> (point: CGPoint, angle: CGFloat) {
        guard self.points.count > 1 else {
            return (.zero, 0.0)
        }
        // The segment it lies on (or the first or last, past the ends).
        var low = 0
        var high = self.lengths.count - 2
        while low < high {
            let middle = (low + high + 1) / 2
            if self.lengths[middle] < s {
                low = middle
            } else {
                high = middle - 1
            }
        }
        let i = low
        let a = self.points[i]
        let b = self.points[i + 1]
        let span = self.lengths[i + 1] - self.lengths[i]
        let t = span > 0.0 ? (s - self.lengths[i]) / span : 0.0
        return (CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), atan2(b.y - a.y, b.x - a.x))
    }
}

/// The band the dial's shade is the blurred shadow of, for one outline: from a little outside it (so once blurred
/// the edge itself stays fully dark) to some depth inside — as much of that as `presence` (0…1) says at each place
/// along the scale's line (measured as the scale is, from the bottom), tapering to nothing where it says 0. The
/// points are worked out once per outline: a shallower band lies on the same normals, part of the way in.
@available(iOS 17.0, *)
private struct ShadeBand {
    private static let count = 160
    private static let outside: CGFloat = 24.0
    private let outer: [CGPoint]
    private let inner: [CGPoint]
    private let lengths: [CGFloat]
    private let maxDepth: CGFloat

    init(profile: DualRoundVideoShapeProfile, circle: CGRect, maxDepth: CGFloat, alongInset: CGFloat) {
        let angles = Curve.angles(Self.count)
        self.maxDepth = maxDepth
        self.outer = Curve.points(profile: profile, circle: circle, inset: -Self.outside, angles: angles)
        self.inner = Curve.points(profile: profile, circle: circle, inset: maxDepth, angles: angles)
        let along = Curve.points(profile: profile, circle: circle, inset: alongInset, angles: angles)
        var lengths: [CGFloat] = [0.0]
        for i in 1 ..< along.count {
            lengths.append(lengths[i - 1] + hypot(along[i].x - along[i - 1].x, along[i].y - along[i - 1].y))
        }
        let middle = lengths[Self.count / 2]
        self.lengths = lengths.map { $0 - middle }
    }

    func path(depth: CGFloat, presence: (CGFloat) -> CGFloat) -> CGPath {
        let reach = (min(depth, self.maxDepth) + Self.outside) / (self.maxDepth + Self.outside)
        var tapered: [CGPoint] = []
        tapered.reserveCapacity(self.outer.count)
        for i in 0 ..< self.outer.count {
            let t = reach * presence(self.lengths[i])
            tapered.append(CGPoint(x: self.outer[i].x + (self.inner[i].x - self.outer[i].x) * t, y: self.outer[i].y + (self.inner[i].y - self.outer[i].y) * t))
        }
        let path = CGMutablePath()
        path.addLines(between: self.outer + tapered.reversed())
        path.closeSubpath()
        return path
    }
}

/// Critically damped: it keeps its speed when retargeted, and never overshoots.
@available(iOS 17.0, *)
private struct Spring {
    var value: CGFloat = 0.0
    var velocity: CGFloat = 0.0
    var target: CGFloat = 0.0
    private let omega: CGFloat

    init(response: CGFloat) {
        self.omega = 2.0 * .pi / response
    }

    mutating func step(_ dt: CGFloat) {
        let error = self.value - self.target
        let decay = exp(-self.omega * dt)
        let c = self.velocity + self.omega * error
        self.value = self.target + (error + c * dt) * decay
        self.velocity = (self.velocity - self.omega * c * dt) * decay
    }

    var isSettled: Bool {
        return abs(self.value - self.target) < 0.0005 && abs(self.velocity) < 0.005
    }
}

@available(iOS 17.0, *)
private final class DialControlTarget {
    weak var view: DialControlView?

    init(_ view: DialControlView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        if let view = self.view {
            view.tick(link)
        } else {
            link.invalidate()
        }
    }
}
