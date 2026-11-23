import Foundation
import UIKit
import CoreText
import Display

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
        let range: NSRange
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

    /// The dictated text changed. Words past the common prefix with the previous text come in.
    public func setText(_ text: String, volatileLength: Int, location: Int) {
        let updated = text as NSString
        let now = CACurrentMediaTime()
        if location != self.location {
            self.location = location
            self.removeOverlays()
        }

        let previous = self.text
        var prefix = 0
        let limit = min(previous.length, updated.length)
        while prefix < limit && previous.character(at: prefix) == updated.character(at: prefix) {
            prefix += 1
        }
        // A word that changed (or grew) comes in again as a whole.
        if prefix < updated.length && !ChatInputDictationTextEffect.isSeparator(updated.character(at: prefix)) {
            while prefix > 0 && !ChatInputDictationTextEffect.isSeparator(updated.character(at: prefix - 1)) {
                prefix -= 1
            }
        }

        var births = Array(self.births.prefix(prefix))
        var volatility = Array(self.volatility.prefix(prefix))
        let added = updated.length - prefix
        if added > 0 {
            let words = ChatInputDictationTextEffect.words(in: updated, from: prefix)
            // A burst (what was said before the recognizer caught up, or while the stop button was on its way) comes
            // in word after word, quicker than anyone speaks, all of it within three quarters of a second.
            var stagger = words.count > 1 ? min(0.06, 0.75 / Double(words.count)) : 0.0
            if let burstDuration = self.burstDuration {
                stagger = burstDuration / Double(max(1, words.count))
            }
            var wordIndex = 0
            var currentBirth = now
            for i in prefix ..< updated.length {
                while wordIndex < words.count && i >= NSMaxRange(words[wordIndex]) {
                    wordIndex += 1
                }
                if wordIndex < words.count && i >= words[wordIndex].location {
                    currentBirth = now + Double(wordIndex) * stagger
                }
                births.append(currentBirth)
                volatility.append(0.0)
            }
            self.overlays.removeAll(where: { overlay in
                if NSMaxRange(overlay.range) > prefix {
                    overlay.layer.removeFromSuperlayer()
                    return true
                }
                return false
            })
            self.pendingWords.removeAll(where: { NSMaxRange($0.range) > prefix })
            for (index, word) in words.enumerated() {
                let birth = now + Double(index) * stagger
                self.pendingWords.append((word, birth, birth))
            }
        } else {
            self.overlays.removeAll(where: { overlay in
                if NSMaxRange(overlay.range) > updated.length {
                    overlay.layer.removeFromSuperlayer()
                    return true
                }
                return false
            })
            self.pendingWords.removeAll(where: { NSMaxRange($0.range) > updated.length })
        }
        self.text = updated
        self.births = births
        self.volatility = volatility
        self.lastAppliedRuns = nil
        self.volatileStart = max(0, updated.length - max(0, volatileLength))
        for i in self.volatileStart ..< updated.length {
            // Words that arrive volatile start dimmed; ones that turn volatile again dim smoothly.
            if i >= prefix {
                self.volatility[i] = 1.0
            }
        }
        self.startIfNeeded()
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
            words.append(contentsOf: ChatInputDictationTextEffect.words(in: updated, from: range.location).filter { NSMaxRange($0) <= NSMaxRange(range) })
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

    private static func isSeparator(_ character: unichar) -> Bool {
        guard let scalar = UnicodeScalar(character) else {
            return false
        }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// The words (runs between whitespace) of `text` from `start` on.
    private static func words(in text: NSString, from start: Int) -> [NSRange] {
        var result: [NSRange] = []
        var wordStart: Int?
        for i in start ..< text.length {
            if ChatInputDictationTextEffect.isSeparator(text.character(at: i)) {
                if let current = wordStart {
                    result.append(NSRange(location: current, length: i - current))
                    wordStart = nil
                }
            } else if wordStart == nil {
                wordStart = i
            }
        }
        if let current = wordStart {
            result.append(NSRange(location: current, length: text.length - current))
        }
        return result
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

        self.processPendingWords(now: now)
        if self.isQuick {
            if self.pendingWords.isEmpty {
                self.displayLink?.invalidate()
                self.displayLink = nil
            }
            return
        }
        self.updateOverlays(now: now)

        let length = self.text.length
        var isAnimating = !self.pendingWords.isEmpty || !self.overlays.isEmpty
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
