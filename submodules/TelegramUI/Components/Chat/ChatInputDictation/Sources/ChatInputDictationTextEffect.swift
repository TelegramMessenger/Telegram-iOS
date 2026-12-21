import Foundation
import UIKit
import CoreText
import Display
import ChatInputDictationEngine

/// A color painted over part of the composer text without changing the text itself.
public struct ChatInputDictationTextColorRun: Equatable {
    public var range: NSRange
    public var color: UIColor

    public init(range: NSRange, color: UIColor) {
        self.range = range
        self.color = color
    }
}

/// Drives how dictated text shows up in the field (the field never relays out for it):
/// - each new word first appears drawn over the text, out of focus, as a shimmer of stray glyphs that resolve into
///   its letters from left to right while it comes into focus; then the word in the field takes over, glowing in
///   the accent color and cooling down to the text color;
/// - the word the recognizer may still revise stays dimmed until it is finalized;
/// - a revision changes only the words it changed (`DictationWordAlignment`): the old word blurs out where it was while
///   the new one comes in over it, a word whose marks changed crossfades, and the words that stay glide to where the
///   text now lays them out (given `willChangeText` before the text changes);
/// - a sheen of light runs over the text when dictation ends, and sheens keep running through it while an AI style
///   is applied: the letters light up where the light that crosses the field goes through them, in its colors, and
///   cool down after it has passed (`ChatInputDictationSheen`, which the glass draws too);
/// - text that replaced the old one (an AI result) comes in the same way, word after word.
///
/// The words drawn over the text live in `textView` (scrolling with it). Without one only the colors animate.
/// Positions are UTF-16 offsets in the field's text; the dictated text starts at `location`.
public final class ChatInputDictationTextEffect {
    /// The light crossing the field (`ChatInputDictationSheen`): from when, whether it crosses just once, and whether
    /// it is still on (once it is off, what it lit cools down).
    private struct Light {
        var startTime: Double
        var once: Bool
        var isOn: Bool
    }

    private final class WordOverlay {
        /// In the dictated text.
        var range: NSRange
        let birth: Double
        let layer: CALayer
        var origin: CGPoint

        init(range: NSRange, birth: Double, layer: CALayer, origin: CGPoint) {
            self.range = range
            self.birth = birth
            self.layer = layer
            self.origin = origin
        }
    }

    /// A copy of a word drawn over the text while the word moves to where the text now lays it out: its own glyphs
    /// stay hidden under it until it lands. Without a copy (`layer` nil) the glyphs fade in instead, as a copy of the
    /// word as it was leaves.
    private final class WordMotion {
        /// In the dictated text.
        let range: NSRange
        let layer: CALayer?
        let start: Double
        let end: Double

        init(range: NSRange, layer: CALayer?, start: Double, end: Double) {
            self.range = range
            self.layer = layer
            self.start = start
            self.end = end
        }
    }

    /// A word of the text shown, noted before the text changes (`willChangeText`).
    private struct WordSnapshot {
        /// Its glyphs' bounds in the text view.
        var bounds: CGRect
        /// It as drawn now, and where (nil for a word still coming in: its overlay moves instead).
        var copy: (image: CGImage, frame: CGRect)?
        /// Its copy on its way from an earlier change, which moves on from where it is.
        var layer: CALayer?
    }

    /// A change of the text, with how its words looked before it.
    private struct TextChange {
        var previous: NSString
        var updated: NSString
        var location: Int
        var alignment: DictationWordAlignment
        /// What happened to each new word.
        var changes: [DictationWordAlignment.Change]
        /// The old words that may move or go, by their index.
        var words: [Int: WordSnapshot]
    }

    /// Receives the runs to paint (empty clears them). Called once per frame while something moves.
    public var apply: (([ChatInputDictationTextColorRun]) -> Void)?

    /// Called as each word starts coming into the field.
    public var wordAppeared: (() -> Void)?

    /// The view the field's text is laid out in. Set to draw arriving words over it.
    public weak var textView: UITextView? {
        didSet {
            if self.textView !== oldValue {
                self.removeOverlays()
            }
        }
    }

    /// The field's glass, whose bounds the light crosses (as the glow draws it).
    public weak var fieldView: UIView?

    private var baseColor: UIColor = .black
    private var accentColor: UIColor = .systemBlue
    private var glowColor: UIColor = .systemBlue

    private var location: Int = 0
    private var text: NSString = ""
    private var volatileStart: Int = 0
    /// Per UTF-16 unit of `text`: when it started coming in (`-infinity` for characters that never animate).
    private var births: [Double] = []
    /// Per UTF-16 unit: 1 while it belongs to the volatile tail, easing to 0 once finalized.
    private var volatility: [CGFloat] = []
    private var light: Light?
    /// Per UTF-16 unit of `text`: how lit it is, and where in a sheen it was lit (1 ahead of the front, -1 in its wake).
    private var lightGlow: [CGFloat] = []
    private var lightChroma: [CGFloat] = []
    /// Per UTF-16 unit: its middle in the field, measured when the light came on.
    private var lightPositions: [CGPoint] = []
    private var lightFieldSize = CGSize()
    private var sheenLeadColor: UIColor = .systemTeal
    private var sheenWakeColor: UIColor = .systemPurple

    private var overlayContainer: CALayer?
    private var overlays: [WordOverlay] = []
    /// Words waiting for the field to lay them out before they can be drawn, in order: when they come in, and when
    /// they were first due.
    private var pendingWords: [(range: NSRange, birth: Double, due: Double)] = []

    /// Noted by `willChangeText` for the `setText` that follows.
    private var preparedChange: TextChange?
    /// A change waiting for the field to lay its text out, and since when.
    private var pendingChange: (change: TextChange, due: Double)?
    private var motions: [WordMotion] = []
    /// How long the words that stay take to get to their new places (`chatInputDictationLayoutTransition`'s curve).
    private static let glideDuration: Double = 0.4
    private static let glideTimingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.2, 0.15, 1.0)

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastFrameTime: Double = 0.0
    /// Nil forces the next frame to apply (the field's text was rewritten, which may move painted ranges).
    private var lastAppliedRuns: [ChatInputDictationTextColorRun]? = []

    /// How quickly what the light lit cools down once it has passed.
    private static let lightCoolDuration: Double = 0.35
    /// How much of the long wake of a sheen the letters keep (the glass shows all of it).
    private static let lightWakeShare: CGFloat = 0.6

    /// How long a word stays drawn over the text before the field's own takes over.
    private var focusDuration: Double {
        return self.isQuick ? 0.14 : 0.32
    }
    private static let handOverDuration: Double = 0.1
    private var coolDuration: Double {
        return self.isQuick ? 0.1 : 0.8
    }
    /// A whole text is coming in for a message about to be sent (`playQuickReveal`): its glyphs stay hidden and its
    /// words, drawn over them, do everything on the render server, so that nothing is redrawn per frame.
    private var isQuick = false
    /// How long a burst of words takes to come in, however many there are, in place of the speaker's pace.
    private var burstDuration: Double?
    /// The light on the letters drawn on layers instead of by painting them (`startQuickProcessingLight`).
    private var lightLayer: CALayer?
    private static let overlayBlurRadius: CGFloat = 7.0

    public init() {
    }

    deinit {
        self.displayLink?.invalidate()
        self.overlayContainer?.removeFromSuperlayer()
    }

    public func updateColors(baseColor: UIColor, accentColor: UIColor) {
        self.baseColor = baseColor
        self.accentColor = accentColor
        self.glowColor = chatInputDictationPalette(accentColor: accentColor)[1]
        // Light text is a dark theme's.
        var white: CGFloat = 0.0
        baseColor.getWhite(&white, alpha: nil)
        let sheen = chatInputDictationSheenColors(accentColor: accentColor, isDark: white > 0.5, forText: true)
        self.sheenLeadColor = sheen.lead
        self.sheenWakeColor = sheen.wake
    }

    /// The dictated text is about to change to `text` (at `location`), before the owner lays it out: notes where the
    /// words that may move or go are, and how they look, so that `setText` moves them on from there. Without it the
    /// words that stay stand where the new text lays them out, and the words that go just go.
    public func willChangeText(to text: String, location: Int) {
        self.preparedChange = nil
        let updated = text as NSString
        let previous = self.text
        guard !self.isQuick, location == self.location, previous.length > 0, !previous.isEqual(to: text), let textView = self.textView, textView.window != nil else {
            return
        }
        let storage = textView.textStorage
        let fieldRange = NSRange(location: location, length: previous.length)
        guard NSMaxRange(fieldRange) <= storage.length, (storage.string as NSString).substring(with: fieldRange) == previous as String else {
            return
        }
        let now = CACurrentMediaTime()
        let alignment = DictationWordAlignment(old: previous, new: updated)
        // The words before the first change lay out as they did.
        var first = 0
        while first < alignment.words.count, alignment.words[first].change == .kept, alignment.words[first].old == first {
            first += 1
        }
        let visible = textView.bounds.insetBy(dx: 0.0, dy: -textView.bounds.height * 0.5)
        var words: [Int: WordSnapshot] = [:]
        for index in first ..< alignment.oldWords.count {
            let range = alignment.oldWords[index]
            let wordFieldRange = NSRange(location: location + range.location, length: range.length)
            guard let bounds = ChatInputDictationTextEffect.wordBounds(textView: textView, range: wordFieldRange), bounds.intersects(visible) else {
                continue
            }
            if let motion = self.motions.first(where: { $0.range == range }), let layer = motion.layer {
                words[index] = WordSnapshot(bounds: bounds, copy: nil, layer: layer)
            } else if self.isComingIn(range, now: now) {
                words[index] = WordSnapshot(bounds: bounds, copy: nil, layer: nil)
            } else if let copy = ChatInputDictationTextEffect.renderShownWord(textView: textView, range: wordFieldRange, bounds: bounds) {
                words[index] = WordSnapshot(bounds: bounds, copy: copy, layer: nil)
            }
        }
        self.preparedChange = TextChange(previous: previous, updated: updated, location: location, alignment: alignment, changes: alignment.words.map { $0.change }, words: words)
    }

    /// The dictated text changed. Only the words that changed come in (`DictationWordAlignment`); the rest keep how
    /// they are coming in or glowing, and move (given `willChangeText`) to where they now are.
    public func setText(_ text: String, volatileLength: Int, location: Int) {
        let updated = text as NSString
        let now = CACurrentMediaTime()
        if location != self.location {
            self.location = location
            self.removeOverlays()
        }

        let previous = self.text
        var prepared: TextChange?
        if let change = self.preparedChange, change.location == location, change.previous.isEqual(to: previous as String), change.updated.isEqual(to: text) {
            prepared = change
        }
        self.preparedChange = nil
        let alignment = prepared?.alignment ?? DictationWordAlignment(old: previous, new: updated)

        let changes = alignment.words.map { $0.change }
        var newIndexByOld: [Int: Int] = [:]
        for (index, word) in alignment.words.enumerated() {
            if let old = word.old {
                newIndexByOld[old] = index
            }
        }
        /// The new word an old one stays as (the same word, or with other marks).
        func keptIndex(ofOldRange range: NSRange) -> Int? {
            guard let old = alignment.oldWords.firstIndex(of: range), let index = newIndexByOld[old], changes[index] == .kept || changes[index] == .restyled else {
                return nil
            }
            return index
        }

        var births = Array(repeating: -Double.infinity, count: updated.length)
        var volatility = Array(repeating: CGFloat(0.0), count: updated.length)
        var isComing = Array(repeating: false, count: updated.length)
        var coming: [NSRange] = []
        for (index, word) in alignment.words.enumerated() {
            switch changes[index] {
            case .kept, .restyled:
                // As it was, letter for letter. A restyled word's marks go with its last letter: still coming in
                // ("поедем." as "на" follows it), it goes on coming in, and its new marks show as it hands over.
                if let old = word.old {
                    let oldRange = alignment.oldWords[old]
                    for k in 0 ..< word.range.length {
                        let oldIndex = oldRange.location + min(k, oldRange.length - 1)
                        if oldIndex < self.births.count {
                            births[word.range.location + k] = self.births[oldIndex]
                        }
                        if oldIndex < self.volatility.count {
                            volatility[word.range.location + k] = self.volatility[oldIndex]
                        }
                    }
                }
            case .replaced, .inserted:
                coming.append(word.range)
            }
        }
        // A burst (what was said before the recognizer caught up, or while the stop button was on its way) comes in
        // word after word, quicker than anyone speaks, all of it within three quarters of a second.
        var stagger = coming.count > 1 ? min(0.06, 0.75 / Double(coming.count)) : 0.0
        if let burstDuration = self.burstDuration {
            stagger = burstDuration / Double(max(1, coming.count))
        }
        var pending: [(range: NSRange, birth: Double, due: Double)] = []
        for word in self.pendingWords {
            if let index = keptIndex(ofOldRange: word.range) {
                pending.append((alignment.words[index].range, word.birth, word.due))
            }
        }
        for (index, range) in coming.enumerated() {
            let birth = now + Double(index) * stagger
            for i in range.location ..< NSMaxRange(range) {
                births[i] = birth
                isComing[i] = true
            }
            pending.append((range, birth, birth))
        }
        pending.sort(by: { $0.range.location < $1.range.location })
        self.pendingWords = pending

        // Words still coming in that stay go on coming in; those that changed or went leave.
        var overlays: [WordOverlay] = []
        for overlay in self.overlays {
            if let index = keptIndex(ofOldRange: overlay.range) {
                overlay.range = alignment.words[index].range
                overlays.append(overlay)
            } else {
                ChatInputDictationTextEffect.fadeOutOverlay(overlay.layer)
            }
        }
        self.overlays = overlays

        // Copies on their way from an earlier change: the ones this change moves on go on from where they are, the
        // rest land.
        var takenOver = Set<ObjectIdentifier>()
        if let prepared {
            for (_, word) in prepared.words {
                if let layer = word.layer {
                    takenOver.insert(ObjectIdentifier(layer))
                }
            }
        }
        for motion in self.motions {
            if let layer = motion.layer, !takenOver.contains(ObjectIdentifier(layer)) {
                layer.removeFromSuperlayer()
            }
        }
        self.motions = []
        self.dropPendingChange()
        if var prepared {
            prepared.changes = changes
            self.pendingChange = (prepared, now)
        }

        self.text = updated
        self.births = births
        self.volatility = volatility
        self.lastAppliedRuns = nil
        self.volatileStart = max(0, updated.length - max(0, volatileLength))
        for i in self.volatileStart ..< updated.length where isComing[i] {
            // Words that arrive volatile start dimmed; ones that stay and turn volatile again dim smoothly.
            self.volatility[i] = 1.0
        }
        self.startIfNeeded()
    }

    /// Whether the word at `range` of the text shown is still coming in (waiting, drawn over the text, or handing
    /// over to its glyphs).
    private func isComingIn(_ range: NSRange, now: Double) -> Bool {
        if self.overlays.contains(where: { $0.range == range }) || self.pendingWords.contains(where: { $0.range == range }) {
            return true
        }
        guard range.location < self.births.count else {
            return false
        }
        let birth = self.births[range.location]
        return birth.isFinite && now < birth + self.focusDuration + ChatInputDictationTextEffect.handOverDuration
    }

    /// Where a word on one line is drawn in the text view (its glyphs' bounds); nil when it is not laid out or breaks
    /// across lines.
    private static func wordBounds(textView: UITextView, range: NSRange) -> CGRect? {
        let layoutManager = textView.layoutManager
        guard NSMaxRange(range) <= textView.textStorage.length else {
            return nil
        }
        layoutManager.ensureLayout(forCharacterRange: range)
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphRange.length > 0 else {
            return nil
        }
        var lineRange = NSRange()
        _ = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: &lineRange)
        guard NSMaxRange(glyphRange) <= NSMaxRange(lineRange) else {
            return nil
        }
        let inset = textView.textContainerInset
        let bounds = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textView.textContainer).offsetBy(dx: inset.left, dy: inset.top)
        guard bounds.width > 0.5, bounds.height > 0.5, bounds.width < 2000.0 else {
            return nil
        }
        return bounds
    }

    /// The word as the text view draws it now (its colors included), with room for what overhangs its glyphs.
    private static func renderShownWord(textView: UITextView, range: NSRange, bounds: CGRect) -> (image: CGImage, frame: CGRect)? {
        let layoutManager = textView.layoutManager
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphRange.length > 0 else {
            return nil
        }
        let frame = bounds.insetBy(dx: -4.0, dy: -2.0).integral
        let inset = textView.textContainerInset
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreenScale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: frame.size, format: format).image { _ in
            layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: CGPoint(x: inset.left - frame.minX, y: inset.top - frame.minY))
        }
        guard let cgImage = image.cgImage else {
            return nil
        }
        return (cgImage, frame)
    }

    /// A word drawn over the text, coming in, that changed or went: it fades from where it is.
    private static func fadeOutOverlay(_ layer: CALayer) {
        let presentation = layer.presentation() ?? layer
        let opacity = presentation.opacity
        let contents = presentation.contents
        let transform = presentation.transform
        layer.removeAllAnimations()
        layer.filters = nil
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        layer.contents = contents
        layer.transform = transform
        layer.opacity = 0.0
        layer.animateAlpha(from: CGFloat(opacity), to: 0.0, duration: 0.14, removeOnCompletion: false, completion: { [weak layer] _ in
            layer?.removeFromSuperlayer()
        })
    }

    /// A copy of a word, put where `frame` is.
    private func makeCopy(_ image: CGImage, frame: CGRect, in container: CALayer) -> CALayer {
        let layer = SimpleLayer()
        layer.contentsScale = UIScreenScale
        layer.contents = image
        layer.frame = frame
        container.addSublayer(layer)
        return layer
    }

    /// Stops a copy on its way where it is now.
    private static func freeze(_ layer: CALayer) {
        let presentation = layer.presentation() ?? layer
        let position = presentation.position
        let opacity = presentation.opacity
        layer.removeAllAnimations()
        layer.position = position
        layer.opacity = opacity
    }

    /// The old word (its copy) gives way: it goes out of focus and fades where it is, rising a little when nothing
    /// takes its place.
    private static func dissolveCopy(_ layer: CALayer, rises: Bool) {
        let opacity = CGFloat(layer.opacity)
        layer.opacity = 0.0
        layer.animateAlpha(from: opacity, to: 0.0, duration: 0.22, removeOnCompletion: false, completion: { [weak layer] _ in
            layer?.removeFromSuperlayer()
        })
        layer.animateScale(from: 1.0, to: rises ? 0.8 : 0.9, duration: 0.24, removeOnCompletion: false)
        if rises {
            layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: -6.0), duration: 0.24, removeOnCompletion: false, additive: true)
        }
        if let blur = CALayer.blur() {
            blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
            layer.filters = [blur]
            let focus = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
            focus.fromValue = 0.0 as NSNumber
            focus.toValue = 5.0 as NSNumber
            focus.duration = 0.22
            focus.timingFunction = CAMediaTimingFunction(name: .easeOut)
            focus.fillMode = .forwards
            focus.isRemovedOnCompletion = false
            layer.add(focus, forKey: "focus")
        }
    }

    /// The copies of a change that never got laid out go.
    private func dropPendingChange() {
        guard let (change, _) = self.pendingChange else {
            return
        }
        self.pendingChange = nil
        for (_, word) in change.words {
            word.layer?.removeFromSuperlayer()
        }
    }

    /// Once the field shows the changed text: the words that went or changed leave from where they were, and the
    /// words that stay move from there to where they are now.
    private func resolvePendingChange(now: Double) {
        guard let (change, due) = self.pendingChange else {
            return
        }
        guard let textView = self.textView, textView.window != nil else {
            self.dropPendingChange()
            return
        }
        let storage = textView.textStorage
        let fieldRange = NSRange(location: change.location, length: change.updated.length)
        guard NSMaxRange(fieldRange) <= storage.length, (storage.string as NSString).substring(with: fieldRange) == change.updated as String else {
            if now - due > 1.0 {
                self.dropPendingChange()
            }
            return
        }
        self.pendingChange = nil
        let alignment = change.alignment
        var newIndexByOld: [Int: Int] = [:]
        for (index, word) in alignment.words.enumerated() {
            if let old = word.old {
                newIndexByOld[old] = index
            }
        }
        let container = self.ensureOverlayContainer(in: textView)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (old, snapshot) in change.words.sorted(by: { $0.key < $1.key }) {
            // Where the word was in the old layout (a copy on its way was heading there), and the copy, from where it is.
            var copy = snapshot.layer
            var rest = CGPoint()
            if let layer = copy {
                rest = layer.position
                ChatInputDictationTextEffect.freeze(layer)
            } else if let image = snapshot.copy {
                let layer = self.makeCopy(image.image, frame: image.frame, in: container)
                rest = layer.position
                copy = layer
            }
            guard let index = newIndexByOld[old], change.changes[index] == .kept || change.changes[index] == .restyled else {
                // Gone, or another word in its place (which comes in over it).
                if let copy {
                    ChatInputDictationTextEffect.dissolveCopy(copy, rises: newIndexByOld[old] == nil)
                }
                continue
            }
            let range = alignment.words[index].range
            let fieldRange = NSRange(location: change.location + range.location, length: range.length)
            guard let bounds = ChatInputDictationTextEffect.wordBounds(textView: textView, range: fieldRange) else {
                copy?.removeFromSuperlayer()
                continue
            }
            let offset = CGPoint(x: bounds.minX - snapshot.bounds.minX, y: bounds.minY - snapshot.bounds.minY)
            let moved = abs(offset.x) > 0.5 || abs(offset.y) > 0.5
            let changesLine = abs(offset.y) > snapshot.bounds.height * 0.5

            if let overlayIndex = self.overlays.firstIndex(where: { $0.range == range }) {
                copy?.removeFromSuperlayer()
                guard moved else {
                    continue
                }
                // Still coming in: it comes into focus on its way there and lands on the word as a word that stays
                // does. Its glyphs, which the field already shows there, wait for it (they would come in under it
                // halfway, and the word would show twice).
                let overlay = self.overlays.remove(at: overlayIndex)
                let layer = overlay.layer
                let presentation = layer.presentation() ?? layer
                let opacity = CGFloat(presentation.opacity)
                let position = presentation.position
                let blurRadius = (presentation.value(forKeyPath: "filters.gaussianBlur.inputRadius") as? NSNumber)?.doubleValue ?? 0.0
                let target = CGPoint(x: layer.position.x + offset.x, y: layer.position.y + offset.y)
                layer.removeAllAnimations()
                layer.position = target
                layer.opacity = 1.0
                layer.animatePosition(from: position, to: target, duration: ChatInputDictationTextEffect.glideDuration, mediaTimingFunction: ChatInputDictationTextEffect.glideTimingFunction)
                if opacity < 1.0 {
                    layer.animateAlpha(from: opacity, to: 1.0, duration: 0.15)
                }
                if blurRadius > 0.01, layer.filters != nil {
                    let focus = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
                    focus.fromValue = blurRadius as NSNumber
                    focus.toValue = 0.0 as NSNumber
                    focus.duration = 0.2
                    focus.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    layer.add(focus, forKey: "focus")
                }
                let birth = range.location < self.births.count ? self.births[range.location] : now
                let end = max(now + ChatInputDictationTextEffect.glideDuration, birth + self.focusDuration + ChatInputDictationTextEffect.handOverDuration)
                self.motions.append(WordMotion(range: range, layer: layer, start: now, end: end))
                continue
            }
            guard let copy else {
                continue
            }
            if change.changes[index] == .kept && !changesLine {
                guard moved || snapshot.layer != nil else {
                    copy.removeFromSuperlayer()
                    continue
                }
                // Along its line (or with all of it): the copy glides there and lands on the word.
                let from = copy.position
                let to = CGPoint(x: rest.x + offset.x, y: rest.y + offset.y)
                copy.position = to
                if copy.opacity < 1.0 {
                    let opacity = CGFloat(copy.opacity)
                    copy.opacity = 1.0
                    copy.animateAlpha(from: opacity, to: 1.0, duration: 0.15)
                }
                copy.animatePosition(from: from, to: to, duration: ChatInputDictationTextEffect.glideDuration, mediaTimingFunction: ChatInputDictationTextEffect.glideTimingFunction)
                self.motions.append(WordMotion(range: range, layer: copy, start: now, end: now + ChatInputDictationTextEffect.glideDuration))
                continue
            }
            // Its marks changed, or it went to another line: the word as it was leaves (along with it on its line, or
            // the way the words flow off this one) while the word as it is now fades in where it is.
            let opacity = CGFloat(copy.opacity)
            copy.opacity = 0.0
            copy.animateAlpha(from: opacity, to: 0.0, duration: 0.24, removeOnCompletion: false, completion: { [weak copy] _ in
                copy?.removeFromSuperlayer()
            })
            if changesLine {
                let direction: CGFloat = offset.x > 0.0 ? 1.0 : -1.0
                copy.animatePosition(from: CGPoint(), to: CGPoint(x: -direction * 26.0, y: 0.0), duration: 0.3, removeOnCompletion: false, additive: true)
            } else if moved || snapshot.layer != nil {
                let from = copy.position
                let to = CGPoint(x: rest.x + offset.x, y: rest.y + offset.y)
                copy.position = to
                copy.animatePosition(from: from, to: to, duration: ChatInputDictationTextEffect.glideDuration, mediaTimingFunction: ChatInputDictationTextEffect.glideTimingFunction)
            }
            if moved {
                self.motions.append(WordMotion(range: range, layer: nil, start: now, end: now + 0.26))
            }
        }
        CATransaction.commit()
        self.lastAppliedRuns = nil
    }

    /// Lets the words moving land: the text shows them again, and their copies go.
    private func updateMotions(now: Double) {
        self.motions.removeAll(where: { motion in
            guard now >= motion.end else {
                return false
            }
            if let layer = motion.layer {
                // Over the word, in the very place: it fades off it.
                layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.08, removeOnCompletion: false, completion: { [weak layer] _ in
                    layer?.removeFromSuperlayer()
                })
                layer.opacity = 0.0
            }
            return true
        })
    }

    private func removeMotions() {
        for motion in self.motions {
            motion.layer?.removeFromSuperlayer()
        }
        self.motions = []
        self.preparedChange = nil
        self.dropPendingChange()
    }

    /// A sheen of light runs over the whole dictated text, once (dictation finished).
    public func playSweep(delay: Double = 0.0) {
        guard self.text.length > 0 else {
            return
        }
        self.startLight(Light(startTime: CACurrentMediaTime() + delay, once: true, isOn: true))
        self.startIfNeeded()
    }

    /// While an AI style is applied to `text` (at `location` in the field), the sheens running through the field
    /// light it up where they go through it; the glass draws the same light from `startTime` on.
    public func startProcessingLight(text: String, location: Int, startTime: Double) {
        self.resetText(text, location: location)
        self.startLight(Light(startTime: startTime, once: false, isOn: true))
        self.startIfNeeded()
    }

    /// `startProcessingLight` for a rewrite that has to be quick: the same sheens, over a copy of the letters colored by
    /// gradients that the render server moves, so that the text is not redrawn for every frame of them.
    public func startQuickProcessingLight(text: String, location: Int, startTime: Double) {
        self.resetText(text, location: location)
        self.removeLightLayer()
        guard let textView = self.textView, let fieldView = self.fieldView, textView.window != nil, textView.window === fieldView.window, let image = self.renderVisibleText(in: textView) else {
            return
        }
        let fieldOrigin = textView.convert(CGPoint(), from: fieldView)
        let fieldSize = fieldView.bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let container = SimpleLayer()
        container.frame = image.frame
        let mask = SimpleLayer()
        mask.frame = container.bounds
        mask.contents = image.image
        container.mask = mask
        for pass in ChatInputDictationSheen.layerPasses {
            container.addSublayer(self.makeSheenLayer(pass: pass, startTime: startTime, fieldOrigin: CGPoint(x: fieldOrigin.x - image.frame.minX, y: fieldOrigin.y - image.frame.minY), fieldSize: fieldSize))
        }
        self.ensureOverlayContainer(in: textView).addSublayer(container)
        container.animateAlpha(from: 0.0, to: 1.0, duration: 0.12)
        CATransaction.commit()
        self.lightLayer = container
    }

    private func makeSheenLayer(pass: (period: Double, duration: Double, delay: Double, lean: CGFloat, strength: CGFloat), startTime: Double, fieldOrigin: CGPoint, fieldSize: CGSize) -> CALayer {
        // From deep in its wake to just ahead of its front.
        let wake: CGFloat = 220.0
        let ahead: CGFloat = 50.0
        let steps = 18
        var colors: [CGColor] = []
        var locations: [NSNumber] = []
        for i in 0 ... steps {
            let t = CGFloat(i) / CGFloat(steps)
            let distance = -wake + (wake + ahead) * t
            let chroma = max(-1.0, min(1.0, distance / 22.0))
            let color = chroma >= 0.0 ? self.accentColor.mixedWith(self.sheenLeadColor, alpha: chroma) : self.accentColor.mixedWith(self.sheenWakeColor, alpha: -chroma)
            colors.append(color.withAlphaComponent(min(1.0, ChatInputDictationSheen.intensity(distance: distance) * pass.strength) * 0.88).cgColor)
            locations.append(NSNumber(value: Float(t)))
        }
        let layer = CAGradientLayer()
        layer.colors = colors
        layer.locations = locations
        layer.startPoint = CGPoint(x: 0.0, y: 0.5)
        layer.endPoint = CGPoint(x: 1.0, y: 0.5)
        layer.anchorPoint = CGPoint(x: wake / (wake + ahead), y: 0.5)
        layer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: wake + ahead, height: fieldSize.height * 2.0 + 200.0))
        layer.transform = CATransform3DMakeRotation(atan(pass.lean), 0.0, 0.0, 1.0)
        let outside = fieldOrigin.x - 2.0 * wake
        layer.position = CGPoint(x: outside, y: fieldOrigin.y + fieldSize.height * 0.5)

        // Across the field in `duration` of each `period`, and out of the way for the rest of it.
        var values: [NSNumber] = []
        var keyTimes: [NSNumber] = []
        let samples = 24
        for i in 0 ... samples {
            let progress = CGFloat(i) / CGFloat(samples)
            values.append(NSNumber(value: Float(fieldOrigin.x + ChatInputDictationSheen.front(progress: progress, width: fieldSize.width))))
            keyTimes.append(NSNumber(value: Double(progress) * pass.duration / pass.period))
        }
        values.append(NSNumber(value: Float(outside)))
        keyTimes.append(NSNumber(value: min(0.9999, pass.duration / pass.period + 0.0001)))
        values.append(NSNumber(value: Float(outside)))
        keyTimes.append(1.0)
        let animation = CAKeyframeAnimation(keyPath: "position.x")
        animation.values = values
        animation.keyTimes = keyTimes
        animation.calculationMode = .linear
        animation.duration = pass.period
        animation.repeatCount = .infinity
        animation.beginTime = layer.convertTime(startTime + pass.delay, from: nil)
        animation.fillMode = .backwards
        layer.add(animation, forKey: "front")
        return layer
    }

    /// The letters the text view shows now as an image to mask with, in its coordinates (scrolling with it).
    private func renderVisibleText(in textView: UITextView) -> (image: CGImage, frame: CGRect)? {
        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        let inset = textView.textContainerInset
        layoutManager.ensureLayout(for: textContainer)
        let visible = textView.bounds
        let used = layoutManager.usedRect(for: textContainer).offsetBy(dx: inset.left, dy: inset.top)
        let frame = used.insetBy(dx: -2.0, dy: -2.0).intersection(visible).integral
        guard frame.width > 0.5, frame.height > 0.5 else {
            return nil
        }
        let glyphRange = layoutManager.glyphRange(forBoundingRect: frame.offsetBy(dx: -inset.left, dy: -inset.top), in: textContainer)
        guard glyphRange.length > 0 else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreenScale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: frame.size, format: format).image { _ in
            layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: CGPoint(x: inset.left - frame.minX, y: inset.top - frame.minY))
        }
        guard let cgImage = image.cgImage else {
            return nil
        }
        return (cgImage, frame)
    }

    private func removeLightLayer(fadeDuration: Double? = nil) {
        guard let lightLayer = self.lightLayer else {
            return
        }
        self.lightLayer = nil
        if let fadeDuration {
            lightLayer.opacity = 0.0
            lightLayer.animateAlpha(from: 1.0, to: 0.0, duration: fadeDuration, completion: { [weak lightLayer] _ in
                lightLayer?.removeFromSuperlayer()
            })
        } else {
            lightLayer.removeFromSuperlayer()
        }
    }

    /// The style is applied (or failed): no more light comes, and what it lit cools down.
    public func stopProcessingLight() {
        self.removeLightLayer(fadeDuration: 0.25)
        guard let light = self.light, !light.once else {
            return
        }
        self.light?.isOn = false
        self.startIfNeeded()
    }

    private func startLight(_ light: Light) {
        self.light = light
        self.lightGlow = Array(repeating: 0.0, count: self.text.length)
        self.lightChroma = Array(repeating: 0.0, count: self.text.length)
        self.measureLightPositions()
    }

    /// Where the middle of each character is in the field, for the light to find it. Without a text view to measure
    /// them in, the characters are taken to be in a row across the middle of the field.
    private func measureLightPositions() {
        let length = self.text.length
        let fieldSize = self.fieldView?.bounds.size ?? CGSize()
        self.lightFieldSize = fieldSize.width > 1.0 && fieldSize.height > 1.0 ? fieldSize : CGSize(width: 300.0, height: 40.0)
        var positions: [CGPoint] = []
        if let textView = self.textView, let fieldView = self.fieldView, textView.window != nil, textView.window === fieldView.window, NSMaxRange(NSRange(location: self.location, length: length)) <= textView.textStorage.length {
            let layoutManager = textView.layoutManager
            let textContainer = textView.textContainer
            let inset = textView.textContainerInset
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: self.location, length: length))
            var previous: CGPoint?
            for i in 0 ..< length {
                let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: self.location + i, length: 1), actualCharacterRange: nil)
                var center = previous
                if glyphRange.length > 0 {
                    let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                    if rect.width.isFinite && rect.height > 0.0 {
                        center = textView.convert(CGPoint(x: rect.midX + inset.left, y: rect.midY + inset.top), to: fieldView)
                    }
                }
                guard let position = center else {
                    positions = []
                    break
                }
                positions.append(position)
                previous = position
            }
        }
        if positions.count != length {
            positions = (0 ..< length).map { i in
                CGPoint(x: self.lightFieldSize.width * (CGFloat(i) + 0.5) / CGFloat(max(1, length)), y: self.lightFieldSize.height * 0.5)
            }
        }
        self.lightPositions = positions
    }

    /// The whole text was replaced (an AI result): it comes in word after word.
    public func playReveal(text: String, location: Int) {
        self.removeOverlays()
        self.location = location
        self.text = ""
        self.births = []
        self.volatility = []
        self.light = nil
        self.lightGlow = []
        self.lightChroma = []
        self.setText(text, volatileLength: 0, location: location)
    }

    /// When the words coming in now are all in place and have lost their glow, in `CACurrentMediaTime()`'s terms.
    public var settleTime: Double {
        var lastBirth = -Double.infinity
        for birth in self.births where birth.isFinite {
            lastBirth = max(lastBirth, birth)
        }
        guard lastBirth.isFinite else {
            return CACurrentMediaTime()
        }
        // A quick word has lost its glow by the time it is in focus (`addSettledWord`).
        return lastBirth + self.focusDuration + (self.isQuick ? 0.0 : self.coolDuration)
    }

    /// A whole text, already in the field, comes in word after word within `duration` for a message about to be sent.
    /// Its glyphs stay hidden, painted once; the words drawn over them settle on the render server, into exactly what
    /// the glyphs look like, and `clear()` then hands over in one frame. Nothing is redrawn per frame, and only `clear()`
    /// ends it.
    public func playQuickReveal(text: String, location: Int, duration: Double) {
        self.removeLightLayer()
        self.removeOverlays()
        self.location = location
        self.text = ""
        self.births = []
        self.volatility = []
        self.light = nil
        self.lightGlow = []
        self.lightChroma = []
        self.isQuick = true
        self.burstDuration = duration
        self.setText(text, volatileLength: 0, location: location)
        self.burstDuration = nil
        let runs = [ChatInputDictationTextColorRun(range: NSRange(location: location, length: (text as NSString).length), color: .clear)]
        self.lastAppliedRuns = runs
        self.apply?(runs)
    }

    /// Words were put back into the text anywhere in it (`insertedRanges`, in the new text, which is the old one with
    /// them added): they come in, one after another in the text's order; the rest stays as it was.
    public func insertText(_ text: String, insertedRanges: [NSRange], location: Int) {
        let updated = text as NSString
        let now = CACurrentMediaTime()
        self.removeOverlays()
        self.pendingWords.removeAll()
        self.location = location
        let inserted = insertedRanges.sorted(by: { $0.location < $1.location })
        var words: [NSRange] = []
        for range in inserted {
            words.append(contentsOf: DictationWordAlignment.words(in: updated, from: range.location).filter { NSMaxRange($0) <= NSMaxRange(range) })
        }
        // Typed back in quickly.
        let stagger = words.count > 1 ? min(0.035, 0.25 / Double(words.count)) : 0.0
        var births: [Double] = []
        var volatility: [CGFloat] = []
        var oldIndex = 0
        for i in 0 ..< updated.length {
            if let wordIndex = words.firstIndex(where: { NSLocationInRange(i, $0) }) {
                births.append(now + Double(wordIndex) * stagger)
                volatility.append(0.0)
            } else if inserted.contains(where: { NSLocationInRange(i, $0) }) {
                births.append(now)
                volatility.append(0.0)
            } else {
                births.append(oldIndex < self.births.count ? self.births[oldIndex] : -Double.infinity)
                volatility.append(oldIndex < self.volatility.count ? self.volatility[oldIndex] : 0.0)
                oldIndex += 1
            }
        }
        for (index, word) in words.enumerated() {
            let birth = now + Double(index) * stagger
            self.pendingWords.append((word, birth, birth))
        }
        self.text = updated
        self.births = births
        self.volatility = volatility
        self.volatileStart = updated.length
        self.lastAppliedRuns = nil
        self.startIfNeeded()
    }

    /// Adopts the text as already shown (nothing animates for it).
    public func resetText(_ text: String, location: Int) {
        let updated = text as NSString
        self.removeOverlays()
        self.location = location
        self.text = updated
        self.volatileStart = updated.length
        self.births = Array(repeating: -Double.infinity, count: updated.length)
        self.volatility = Array(repeating: 0.0, count: updated.length)
        self.lastAppliedRuns = nil
    }

    /// Removes every painted color and stops.
    public func clear() {
        self.isQuick = false
        self.burstDuration = nil
        self.removeLightLayer()
        self.light = nil
        self.lightGlow = []
        self.lightChroma = []
        self.text = ""
        self.births = []
        self.volatility = []
        self.volatileStart = 0
        self.removeOverlays()
        self.displayLink?.invalidate()
        self.displayLink = nil
        if self.lastAppliedRuns != [] {
            self.lastAppliedRuns = []
            self.apply?([])
        }
    }

    private func startIfNeeded() {
        if self.displayLink == nil {
            self.lastFrameTime = CACurrentMediaTime()
            self.displayLink = SharedDisplayLinkDriver.shared.add { [weak self] _ in
                self?.tick()
            }
        }
        self.tick()
    }

    // MARK: - Words drawn over the text

    private func removeOverlays() {
        for overlay in self.overlays {
            overlay.layer.removeFromSuperlayer()
        }
        self.overlays = []
        self.pendingWords = []
        self.removeMotions()
    }

    private func ensureOverlayContainer(in textView: UITextView) -> CALayer {
        if let overlayContainer = self.overlayContainer, overlayContainer.superlayer === textView.layer {
            return overlayContainer
        }
        self.overlayContainer?.removeFromSuperlayer()
        let container = SimpleLayer()
        container.zPosition = 100.0
        textView.layer.addSublayer(container)
        self.overlayContainer = container
        return container
    }

    /// Draws the words whose turn has come, once the field has laid them out. They come in strictly in order: a word
    /// the field does not show yet holds back every word after it (for a while at most), so that no word ever comes
    /// in past one that has not.
    private func processPendingWords(now: Double) {
        guard !self.pendingWords.isEmpty else {
            return
        }
        guard let textView = self.textView, textView.window != nil else {
            self.pendingWords = []
            return
        }
        let storage = textView.textStorage
        var processed = 0
        while processed < self.pendingWords.count {
            let word = self.pendingWords[processed]
            if word.birth > now + 1.0 / 60.0 {
                break
            }
            guard NSMaxRange(word.range) <= self.text.length else {
                processed += 1
                continue
            }
            let fieldRange = NSRange(location: self.location + word.range.location, length: word.range.length)
            var rendered: (frame: CGRect, images: [CGImage], settled: CGImage?)?
            if NSMaxRange(fieldRange) <= storage.length && (storage.string as NSString).substring(with: fieldRange) == self.text.substring(with: word.range) {
                rendered = self.renderWord(textView: textView, range: fieldRange)
            }
            guard let rendered else {
                if now - word.due < 1.0 {
                    // Not in the field yet: it and the words after it wait for it.
                    self.delayPendingWords(from: processed, by: now + 1.0 / 60.0 - word.birth)
                    break
                }
                // Given up on: its own glyphs still come in at its time.
                processed += 1
                continue
            }
            let container = self.ensureOverlayContainer(in: textView)
            let layer = SimpleLayer()
            layer.contentsScale = UIScreenScale
            layer.frame = rendered.frame
            layer.contents = rendered.images.last
            container.addSublayer(layer)
            self.animateWord(layer: layer, images: rendered.images, birth: word.birth, now: now)
            if let settled = rendered.settled {
                self.addSettledWord(to: layer, image: settled, birth: word.birth, now: now)
            }
            self.overlays.append(WordOverlay(range: word.range, birth: word.birth, layer: layer, origin: rendered.frame.origin))
            self.wordAppeared?()
            processed += 1
        }
        self.pendingWords.removeFirst(processed)
    }

    /// Over a word that stays drawn over the text: the same word in the text color, coming in as its glow cools down,
    /// done as it comes into focus: nothing is left to wait for after that.
    private func addSettledWord(to layer: CALayer, image: CGImage, birth: Double, now: Double) {
        let settled = SimpleLayer()
        settled.contentsScale = UIScreenScale
        settled.frame = layer.bounds
        settled.contents = image
        layer.addSublayer(settled)
        let cool = CABasicAnimation(keyPath: "opacity")
        cool.fromValue = 0.0 as NSNumber
        cool.toValue = 1.0 as NSNumber
        cool.duration = self.coolDuration
        cool.beginTime = settled.convertTime(max(birth, now) + self.focusDuration - self.coolDuration, from: nil)
        cool.fillMode = .both
        cool.isRemovedOnCompletion = false
        settled.add(cool, forKey: "cool")
    }

    /// Moves the pending words from `index` on (and their characters) `delay` later.
    private func delayPendingWords(from index: Int, by delay: Double) {
        guard delay > 0.0 else {
            return
        }
        for i in index ..< self.pendingWords.count {
            self.pendingWords[i].birth += delay
            let range = self.pendingWords[i].range
            for c in range.location ..< min(NSMaxRange(range), self.births.count) {
                self.births[c] += delay
            }
        }
    }

    /// Out of focus and out of place to sharp and settled, stray glyphs resolving into the word's own.
    private func animateWord(layer: CALayer, images: [CGImage], birth: Double, now: Double) {
        let duration = self.focusDuration + ChatInputDictationTextEffect.handOverDuration
        let beginTime = layer.convertTime(max(birth, now), from: nil)

        let contents = CAKeyframeAnimation(keyPath: "contents")
        contents.values = images
        let step = min(0.18, self.focusDuration * 0.7) / Double(max(1, images.count - 1))
        // Discrete: one key time more than there are values, or the last value is never shown.
        contents.keyTimes = (0 ..< images.count).map { NSNumber(value: min(1.0, Double($0) * step / duration)) } + [1.0]
        contents.calculationMode = .discrete
        contents.duration = duration
        contents.beginTime = beginTime
        contents.fillMode = .both
        contents.isRemovedOnCompletion = false
        layer.add(contents, forKey: "contents")

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        // A word that stays over the text does not hand over to its glyphs.
        opacity.values = (self.isQuick ? [0.0, 1.0, 1.0, 1.0] : [0.0, 1.0, 1.0, 0.0]) as [NSNumber]
        opacity.keyTimes = [0.0, 0.1 / duration, self.focusDuration / duration, 1.0] as [NSNumber]
        opacity.duration = duration
        opacity.beginTime = beginTime
        opacity.fillMode = .both
        opacity.isRemovedOnCompletion = false
        layer.add(opacity, forKey: "opacity")

        let offset = CABasicAnimation(keyPath: "transform")
        var from = CATransform3DMakeTranslation(0.0, 3.0, 0.0)
        from = CATransform3DScale(from, 0.96, 0.96, 1.0)
        offset.fromValue = NSValue(caTransform3D: from)
        offset.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        offset.duration = self.focusDuration
        offset.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
        offset.beginTime = beginTime
        offset.fillMode = .backwards
        layer.add(offset, forKey: "transform")

        if let blur = CALayer.blur() {
            blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
            layer.filters = [blur]
            let focus = CAKeyframeAnimation(keyPath: "filters.gaussianBlur.inputRadius")
            focus.values = [ChatInputDictationTextEffect.overlayBlurRadius, ChatInputDictationTextEffect.overlayBlurRadius * 0.45, 0.0] as [NSNumber]
            focus.keyTimes = [0.0, min(0.7, 0.14 / self.focusDuration), 1.0] as [NSNumber]
            focus.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
            focus.duration = self.focusDuration
            focus.beginTime = beginTime
            focus.fillMode = .both
            focus.isRemovedOnCompletion = false
            layer.add(focus, forKey: "focus")
        }
    }

    /// The word's glyphs exactly where the field draws them, in the glow color: first with every glyph swapped for
    /// a stray one, then resolving from left to right, the last image being the word itself.
    private func renderWord(textView: UITextView, range: NSRange) -> (frame: CGRect, images: [CGImage], settled: CGImage?)? {
        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        let storage = textView.textStorage
        layoutManager.ensureLayout(forCharacterRange: range)
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphRange.length > 0 else {
            return nil
        }
        let inset = textView.textContainerInset
        let bounds = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer).offsetBy(dx: inset.left, dy: inset.top)
        guard bounds.width > 0.5, bounds.height > 0.5, bounds.width < 2000.0 else {
            return nil
        }
        let padding = ceil(ChatInputDictationTextEffect.overlayBlurRadius * 1.5)
        let frame = bounds.insetBy(dx: -padding, dy: -padding).integral

        struct Glyph {
            var glyph: CGGlyph
            var stray: [CGGlyph]
            var position: CGPoint
            var font: CTFont
        }
        var glyphs: [Glyph] = []
        let string = storage.string as NSString
        for glyphIndex in glyphRange.location ..< NSMaxRange(glyphRange) {
            let property = layoutManager.propertyForGlyph(at: glyphIndex)
            if property.contains(.null) || property.contains(.controlCharacter) {
                continue
            }
            let glyph = layoutManager.cgGlyph(at: glyphIndex)
            let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            guard characterIndex < string.length, let font = storage.attribute(.font, at: characterIndex, effectiveRange: nil) as? UIFont else {
                continue
            }
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let location = layoutManager.location(forGlyphAt: glyphIndex)
            let position = CGPoint(x: lineRect.minX + location.x + inset.left - frame.minX, y: lineRect.minY + location.y + inset.top - frame.minY)
            let ctFont = font as CTFont
            var stray: [CGGlyph] = []
            let character = string.character(at: characterIndex)
            for _ in 0 ..< 2 {
                if let strayCharacter = ChatInputDictationTextEffect.strayCharacter(for: character) {
                    var characters: [UniChar] = [strayCharacter]
                    var strayGlyph: CGGlyph = 0
                    if CTFontGetGlyphsForCharacters(ctFont, &characters, &strayGlyph, 1), strayGlyph != 0 {
                        stray.append(strayGlyph)
                        continue
                    }
                }
                stray.append(glyph)
            }
            glyphs.append(Glyph(glyph: glyph, stray: stray, position: position, font: ctFont))
        }
        guard !glyphs.isEmpty else {
            return nil
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreenScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: frame.size, format: format)
        let height = frame.height
        let glowColor = self.accentColor.mixedWith(self.glowColor, alpha: 0.5)
        let strayColor = glowColor.withMultipliedAlpha(0.85)

        // Stray, stray again, half resolved, the word.
        // A quick text takes as few of them as will do: they are drawn on the main thread, one word per frame.
        let frames: [(resolved: CGFloat, strayIndex: Int)] = self.isQuick ? [(0.0, 0), (1.0, 0)] : [(0.0, 0), (0.0, 1), (0.5, 0), (1.0, 0)]
        func draw(resolved: CGFloat, strayIndex: Int, color: UIColor) -> CGImage? {
            return renderer.image { rendererContext in
                let context = rendererContext.cgContext
                context.textMatrix = .identity
                context.translateBy(x: 0.0, y: height)
                context.scaleBy(x: 1.0, y: -1.0)
                let resolvedCount = Int((CGFloat(glyphs.count) * resolved).rounded(.up))
                for (index, item) in glyphs.enumerated() {
                    let isResolved = index < resolvedCount
                    var glyph = isResolved ? item.glyph : item.stray[strayIndex]
                    var position = CGPoint(x: item.position.x, y: height - item.position.y)
                    context.setFillColor((isResolved ? color : strayColor).cgColor)
                    CTFontDrawGlyphs(item.font, &glyph, &position, 1, context)
                }
            }.cgImage
        }
        let images = frames.compactMap { draw(resolved: $0.resolved, strayIndex: $0.strayIndex, color: glowColor) }
        guard images.count == frames.count else {
            return nil
        }
        return (frame, images, self.isQuick ? draw(resolved: 1.0, strayIndex: 0, color: self.baseColor) : nil)
    }

    /// A glyph to flicker in place of `character` before it resolves: a letter of the same script or a symbol of
    /// about its size. Spaces and punctuation stay as they are.
    private static func strayCharacter(for character: unichar) -> UniChar? {
        guard let scalar = UnicodeScalar(character), CharacterSet.alphanumerics.contains(scalar) else {
            return nil
        }
        let pool: String
        if (0x0400 ... 0x04FF).contains(scalar.value) {
            pool = "абвгдежзиклмнопрстуфхцчшщыэюяδζθλξπσφψω"
        } else if CharacterSet.decimalDigits.contains(scalar) {
            pool = "0123456789"
        } else {
            pool = "abcdeghkmnopqrsuvwxyzδζθλξπσφψω∂µ"
        }
        let units = Array(pool.utf16)
        return units[Int.random(in: 0 ..< units.count)]
    }

    /// Moves the words still drawn over the text to where the field now lays them out, and drops finished ones.
    private func updateOverlays(now: Double) {
        let lifetime = self.focusDuration + ChatInputDictationTextEffect.handOverDuration + 0.05
        self.overlays.removeAll(where: { overlay in
            if now - overlay.birth > lifetime {
                overlay.layer.removeFromSuperlayer()
                return true
            }
            return false
        })
    }

    /// Lights the characters the light goes through and lets the rest cool down; lets go of the light once it is
    /// off (or has crossed, if it crosses once) and nothing it lit glows any more.
    private func updateLight(now: Double, dt: Double, length: Int) {
        guard let light = self.light else {
            return
        }
        if self.lightGlow.count != length {
            self.lightGlow = Array(self.lightGlow.prefix(length)) + Array(repeating: 0.0, count: max(0, length - self.lightGlow.count))
            self.lightChroma = Array(self.lightChroma.prefix(length)) + Array(repeating: 0.0, count: max(0, length - self.lightChroma.count))
        }
        if self.lightPositions.count != length {
            self.measureLightPositions()
        }
        let elapsed = now - light.startTime
        let isLighting = light.isOn && elapsed >= 0.0 && (!light.once || elapsed <= ChatInputDictationSheen.onceDuration)
        // It comes on as the glass's light does.
        let ramp = light.once ? 1.0 : CGFloat(1.0 - exp(-4.0 * max(0.0, elapsed)))
        let cooling = CGFloat(exp(-dt / ChatInputDictationTextEffect.lightCoolDuration))
        var isGlowing = false
        for i in 0 ..< length {
            var strength: CGFloat = 0.0
            var chroma: CGFloat = 0.0
            if isLighting {
                let sample = ChatInputDictationSheen.sample(at: self.lightPositions[i], size: self.lightFieldSize, time: elapsed, once: light.once)
                chroma = sample.chroma
                strength = sample.strength * ramp
                if chroma < 0.0 {
                    strength *= 1.0 - (1.0 - ChatInputDictationTextEffect.lightWakeShare) * (-chroma)
                }
            }
            if strength >= self.lightGlow[i] {
                self.lightGlow[i] = strength
                self.lightChroma[i] = chroma
            } else {
                self.lightGlow[i] *= cooling
            }
            if self.lightGlow[i] > 0.01 {
                isGlowing = true
            }
        }
        if !isLighting && !isGlowing && (!light.isOn || elapsed > 0.0) {
            self.light = nil
            self.lightGlow = []
            self.lightChroma = []
        }
    }

    // MARK: - Frames

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = max(0.0, min(0.1, now - self.lastFrameTime))
        self.lastFrameTime = now

        self.resolvePendingChange(now: now)
        self.processPendingWords(now: now)
        if self.isQuick {
            if self.pendingWords.isEmpty {
                self.displayLink?.invalidate()
                self.displayLink = nil
            }
            return
        }
        self.updateOverlays(now: now)
        self.updateMotions(now: now)

        let length = self.text.length
        var isAnimating = !self.pendingWords.isEmpty || !self.overlays.isEmpty || !self.motions.isEmpty || self.pendingChange != nil
        // Words moving are drawn by their copies until they land, or fade in as the old ones leave.
        var motionAlpha: [Int: CGFloat] = [:]
        for motion in self.motions {
            let progress = motion.layer == nil ? CGFloat(max(0.0, min(1.0, (now - motion.start) / max(0.01, motion.end - motion.start)))) : 0.0
            for i in motion.range.location ..< min(length, NSMaxRange(motion.range)) {
                motionAlpha[i] = progress * progress * (3.0 - 2.0 * progress)
            }
        }
        self.updateLight(now: now, dt: dt, length: length)
        if self.light != nil {
            isAnimating = true
        }

        // With words drawn over the text, the field's own come in only as those finish; without, right away.
        let hasOverlays = self.textView != nil
        let revealDelay = hasOverlays ? self.focusDuration : 0.0
        let revealDuration = hasOverlays ? ChatInputDictationTextEffect.handOverDuration : 0.22

        let volatilityRate = CGFloat(min(1.0, dt * 9.0))
        var runs: [ChatInputDictationTextColorRun] = []
        var currentKey: Int = -1
        var currentStart = 0
        var currentColor: UIColor?

        func flush(upTo end: Int) {
            if let color = currentColor, end > currentStart {
                runs.append(ChatInputDictationTextColorRun(range: NSRange(location: self.location + currentStart, length: end - currentStart), color: color))
            }
        }

        for i in 0 ..< length {
            var alpha: CGFloat = 1.0
            var glow: CGFloat = 0.0

            let age = now - self.births[i] - revealDelay
            if age < self.coolDuration {
                isAnimating = true
                if age < 0.0 {
                    alpha = 0.0
                    glow = 1.0
                } else {
                    let appear = min(1.0, age / revealDuration)
                    alpha = CGFloat(1.0 - pow(1.0 - appear, 2.0))
                    let cool = min(1.0, age / self.coolDuration)
                    glow = CGFloat(1.0 - cool * cool)
                }
            }

            let target: CGFloat = i >= self.volatileStart ? 1.0 : 0.0
            var v = self.volatility[i]
            if abs(v - target) > 0.01 {
                v += (target - v) * volatilityRate
                isAnimating = true
            } else {
                v = target
            }
            self.volatility[i] = v
            alpha *= 1.0 - 0.45 * v
            if let factor = motionAlpha[i] {
                alpha *= factor
            }

            // The light crossing the field, in the color of where in the sheen it lit the letter.
            let lit = i < self.lightGlow.count ? min(1.0, self.lightGlow[i]) : 0.0
            let litChroma = i < self.lightChroma.count ? self.lightChroma[i] : 0.0

            let key: Int
            if alpha >= 0.995 && glow <= 0.005 && lit <= 0.02 {
                key = -1
            } else {
                let litKey = lit <= 0.02 ? 0 : Int((lit * 20.0).rounded()) * 10 + Int(((litChroma + 1.0) * 4.0).rounded())
                key = (Int((alpha * 24.0).rounded()) * 100 + Int((glow * 24.0).rounded())) * 1000 + litKey
            }
            if key != currentKey {
                flush(upTo: i)
                currentKey = key
                currentStart = i
                if key == -1 {
                    currentColor = nil
                } else {
                    let quantizedAlpha = CGFloat(key / 100_000) / 24.0
                    let quantizedGlow = CGFloat((key / 1000) % 100) / 24.0
                    let quantizedLit = CGFloat((key % 1000) / 10) / 20.0
                    let quantizedChroma = CGFloat(key % 10) / 4.0 - 1.0
                    let glowColor = self.accentColor.mixedWith(self.glowColor, alpha: quantizedGlow * 0.5)
                    var color = self.baseColor.mixedWith(glowColor, alpha: quantizedGlow)
                    if quantizedLit > 0.0 {
                        let sheenColor = quantizedChroma >= 0.0 ? self.accentColor.mixedWith(self.sheenLeadColor, alpha: quantizedChroma) : self.accentColor.mixedWith(self.sheenWakeColor, alpha: -quantizedChroma)
                        color = color.mixedWith(sheenColor, alpha: quantizedLit * 0.88)
                    }
                    currentColor = color.withMultipliedAlpha(quantizedAlpha)
                }
            }
        }
        flush(upTo: length)

        if runs != self.lastAppliedRuns {
            self.lastAppliedRuns = runs
            self.apply?(runs)
        }
        if !isAnimating {
            self.displayLink?.invalidate()
            self.displayLink = nil
        }
    }
}
