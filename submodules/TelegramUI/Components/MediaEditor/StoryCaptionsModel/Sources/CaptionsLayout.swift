import Foundation
import CoreGraphics

private let captionsFadeDuration: Double = 0.15
/// The most wrapped lines in one phrase; the word-highlight animation keeps every phrase on one line.
private let captionsLineCap = 3
private let captionsWordHighlightLineCap = 1

/// Whether `text` reads right to left: its first strong character (a letter) is Hebrew, Arabic or another
/// right-to-left script. Digits, spaces and punctuation are skipped; text without a letter reads left to right.
func captionsIsRightToLeft(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x0590 ... 0x08FF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFF, 0x10800 ... 0x10FFF, 0x1E800 ... 0x1EFFF:
            if scalar.properties.isAlphabetic {
                return true
            }
        default:
            if scalar.properties.isAlphabetic {
                return false
            }
        }
    }
    return false
}

/// The typewriter's block cursor, as a fraction of the font size.
private let captionsCursorWidthFactor: CGFloat = 0.55

/// How long the word-highlight plate takes to move to a new word.
private let captionsPlateSlideDuration: Double = 0.15

/// The plate's flight and arrival, in seconds after the word's start, and its scale: it shrinks to
/// `captionsPlateInFlightScale` by `captionsPlateShrinkDuration`, grows past its size to `captionsPlateOvershootScale` by
/// `captionsPlateOvershootTime`, and settles at 1 by `captionsPlateSettleTime`.
let captionsPlateShrinkDuration: Double = 0.06
let captionsPlateOvershootTime: Double = 0.20
let captionsPlateSettleTime: Double = 0.32
let captionsPlateInFlightScale: CGFloat = 0.82
let captionsPlateOvershootScale: CGFloat = 1.06
/// The overshoot grows the plate by at most this × font size on each side, so a long word's plate stays inside the
/// canvas margin (`CaptionsCanvas.margin`, with the renderer's padding of 0.18 × font size).
let captionsPlateMaxOvershootGrowth: CGFloat = 0.2

private func captionsEaseInOut(_ x: Double) -> Double {
    return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
}

private func captionsEaseOut(_ x: Double) -> Double {
    return 1.0 - pow(1.0 - x, 3.0)
}

/// The plate's scale `elapsed` seconds after a word started: 1 → in-flight (ease-in-out), → overshoot (ease-out), → 1
/// (ease-in-out); quantized to 1/100, exactly 1 outside the flight.
func captionsPlateScale(elapsed: Double) -> CGFloat {
    if elapsed <= 0.0 || elapsed >= captionsPlateSettleTime {
        return 1.0
    }
    let inFlight = Double(captionsPlateInFlightScale)
    let overshoot = Double(captionsPlateOvershootScale)
    let value: Double
    if elapsed < captionsPlateShrinkDuration {
        value = 1.0 + (inFlight - 1.0) * captionsEaseInOut(elapsed / captionsPlateShrinkDuration)
    } else if elapsed < captionsPlateOvershootTime {
        value = inFlight + (overshoot - inFlight) * captionsEaseOut((elapsed - captionsPlateShrinkDuration) / (captionsPlateOvershootTime - captionsPlateShrinkDuration))
    } else {
        value = overshoot + (1.0 - overshoot) * captionsEaseInOut((elapsed - captionsPlateOvershootTime) / (captionsPlateSettleTime - captionsPlateOvershootTime))
    }
    return CGFloat((value * 100.0).rounded() / 100.0)
}

/// The plate's progress towards a word `elapsed` seconds after it started: cubic ease-out, quantized to 1/16 so
/// frames without a visible change compare equal and the settled value is exactly 1.
func captionsPlateProgress(elapsed: Double) -> CGFloat {
    let linear = min(1.0, max(0.0, elapsed / captionsPlateSlideDuration))
    let eased = 1.0 - pow(1.0 - linear, 3.0)
    return (CGFloat(eased) * 16.0).rounded() / 16.0
}

private func captionsIsPunctuationOrSymbol(_ character: Character) -> Bool {
    guard let scalar = character.unicodeScalars.first else {
        return false
    }
    switch scalar.properties.generalCategory {
    case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
        return true
    default:
        return false
    }
}

/// The part of a word the word-highlight plate covers: its text without leading and trailing punctuation and symbols
/// (Unicode P* and S*), with the stripped leading part. Inner ones stay ("по-русски", "don't"). Nil when nothing is
/// stripped or the word is all punctuation: the plate then covers the whole word.
func captionsWordCore(_ text: String) -> (leading: String, core: String)? {
    guard let first = text.firstIndex(where: { !captionsIsPunctuationOrSymbol($0) }), let last = text.lastIndex(where: { !captionsIsPunctuationOrSymbol($0) }) else {
        return nil
    }
    if first == text.startIndex && text.index(after: last) == text.endIndex {
        return nil
    }
    return (String(text[text.startIndex ..< first]), String(text[first ... last]))
}

/// Where the word-highlight plate is at `time`, for the visible words of one phrase (in order; `index` the last one
/// already spoken): from where it was when word `index` started (the same rule one word back, scale included, so a
/// chain of short words is a continuous path) towards that word's frame, scaled around its centre by
/// `captionsPlateScale`. The phrase's first visible word has no "from" and no scale. `frame` is the word's core
/// (`captionsWordCore`), not its run frame.
private func captionsPlateRect(words: [(start: Double, frame: CGRect, fontSize: CGFloat)], index: Int, time: Double) -> CGRect {
    let target = words[index].frame
    let elapsed = time - words[index].start
    if index == 0 || elapsed >= captionsPlateSettleTime {
        return target
    }
    let progress = captionsPlateProgress(elapsed: elapsed)
    let scale = captionsPlateScale(elapsed: elapsed)
    var rect: CGRect
    if progress >= 1.0 {
        rect = target
    } else {
        let from = captionsPlateRect(words: words, index: index - 1, time: words[index].start)
        if progress <= 0.0 {
            rect = from
        } else {
            rect = CGRect(
                x: from.minX + (target.minX - from.minX) * progress,
                y: from.minY + (target.minY - from.minY) * progress,
                width: from.width + (target.width - from.width) * progress,
                height: from.height + (target.height - from.height) * progress
            )
        }
    }
    if scale != 1.0 {
        var dx = rect.width * (scale - 1.0) / 2.0
        var dy = rect.height * (scale - 1.0) / 2.0
        if scale > 1.0 {
            let limit = captionsPlateMaxOvershootGrowth * words[index].fontSize
            dx = min(dx, limit)
            dy = min(dy, limit)
        }
        rect = rect.insetBy(dx: -dx, dy: -dy)
    }
    return rect
}

private func captionsAlpha(elapsed: Double) -> CGFloat {
    let value = min(1.0, max(0.0, elapsed / captionsFadeDuration))
    return (CGFloat(value) * 16.0).rounded() / 16.0
}

public struct CaptionsFrameState: Equatable {
    public struct Run: Equatable {
        public let text: String
        public let frame: CGRect
        public let face: CaptionsFace
        public let fontSize: CGFloat
        public let alpha: CGFloat

        public init(text: String, frame: CGRect, face: CaptionsFace, fontSize: CGFloat, alpha: CGFloat) {
            self.text = text
            self.frame = frame
            self.face = face
            self.fontSize = fontSize
            self.alpha = alpha
        }
    }

    /// The word-highlight animation's plate: the spoken word's core, its run frame without leading and trailing
    /// punctuation (the renderer adds its padding and radius), and that run's alpha.
    public struct Highlight: Equatable {
        public let rect: CGRect
        public let alpha: CGFloat

        public init(rect: CGRect, alpha: CGFloat) {
            self.rect = rect
            self.alpha = alpha
        }
    }

    public var runs: [Run]
    public var cursor: CGRect?
    public var backgroundRects: [CGRect]
    /// Parallel to `backgroundRects`: the max alpha of that line's visible runs.
    public var backgroundAlphas: [CGFloat]
    public var highlight: Highlight?
    public var isEmpty: Bool {
        return self.runs.isEmpty
    }

    public init(runs: [Run] = [], cursor: CGRect? = nil, backgroundRects: [CGRect] = [], backgroundAlphas: [CGFloat]? = nil, highlight: Highlight? = nil) {
        self.runs = runs
        self.cursor = cursor
        self.backgroundRects = backgroundRects
        self.backgroundAlphas = backgroundAlphas ?? backgroundRects.map { _ in 1.0 }
        self.highlight = highlight
    }
}

public final class CaptionsLayout {
    private struct Placement {
        let phrase: Int
        let word: Int
        let line: Int
        let text: String
        let frame: CGRect
        /// The word-highlight plate's target: `frame` without the word's leading and trailing punctuation.
        let coreFrame: CGRect
        let fontSize: CGFloat
        let isRightToLeft: Bool
    }

    private struct Group {
        let phrases: Range<Int>
        let start: Double
        let end: Double
        let placements: [Placement]
        let lineRects: [CGRect]
    }

    public let words: [CaptionWord]
    public let phrases: [CaptionsPhrase]
    public let boxSize: CGSize

    private let style: CaptionsStyle
    private let face: CaptionsFace
    private let groups: [Group]

    public init(words: [CaptionWord], style: CaptionsStyle, width: CGFloat, measurer: CaptionsTextMeasurer, phrasing: CaptionsPhrasing = .object) {
        let sanitized = captionsSanitizedWords(words)
        self.words = sanitized
        self.style = style

        let face: CaptionsFace
        switch style.animation {
        case .words:
            face = .heavy
        case .typewriter:
            face = .monospaced
        case .phrases, .highlight, .wordHighlight:
            if let fontName = style.fontName {
                face = .named(fontName)
            } else {
                face = .system(bold: true)
            }
        }
        self.face = face

        let displayTexts: [String] = sanitized.map { style.animation == .words ? $0.text.uppercased() : $0.text }
        let baseSize = style.fontSize

        let phrases: [CaptionsPhrase]
        switch phrasing {
        case .object:
            phrases = captionsPhrases(words: sanitized, fits: { range in
                let lines = captionsWrap(words: Array(displayTexts[range]), face: face, fontSize: baseSize, width: width, measurer: measurer)
                return lines.count <= (style.animation == .wordHighlight ? captionsWordHighlightLineCap : captionsLineCap)
            })
        case .line:
            phrases = captionsLinePhrases(words: sanitized, widths: displayTexts.map { measurer.width(of: $0, face: face, fontSize: baseSize) }, spaceWidth: measurer.width(of: " ", face: face, fontSize: baseSize), maxWidth: width)
        }
        self.phrases = phrases

        // Per phrase: lines of (word index, x offset, width) at their own font size, relative to the line origin.
        struct LineLayout {
            var items: [(word: Int, x: CGFloat, width: CGFloat, coreX: CGFloat, coreWidth: CGFloat)]
            var fontSize: CGFloat
            var width: CGFloat
            var height: CGFloat
            var isRightToLeft: Bool
        }
        var phraseLines: [[LineLayout]] = []
        for phrase in phrases {
            let indices = Array(phrase.words)
            let wrapped: [[Int]]
            switch phrasing {
            case .object:
                wrapped = captionsWrap(words: indices.map { displayTexts[$0] }, face: face, fontSize: baseSize, width: width, measurer: measurer)
            case .line:
                // One line whatever its exact width (the phrasing adds the words' widths); wider, it is scaled down.
                wrapped = [Array(indices.indices)]
            }
            var lines: [LineLayout] = []
            for line in wrapped {
                let lineWords = line.map { indices[$0] }
                let joined = lineWords.map { displayTexts[$0] }.joined(separator: " ")
                let baseWidth = measurer.width(of: joined, face: face, fontSize: baseSize)
                var scale: CGFloat = 1.0
                if baseWidth > 0 {
                    if style.animation == .words {
                        scale = min(2.5, max(0.6, width / baseWidth))
                    }
                    if baseWidth * scale > width {
                        scale = width / baseWidth
                    }
                }
                let size = baseSize * scale
                let lineWidth = measurer.width(of: joined, face: face, fontSize: size)
                // A right-to-left line (by its first strong character) runs from the right edge: the offsets mirror.
                let isRightToLeft = captionsIsRightToLeft(joined)
                var items: [(word: Int, x: CGFloat, width: CGFloat, coreX: CGFloat, coreWidth: CGFloat)] = []
                var prefix = ""
                for wordIndex in lineWords {
                    let x = prefix.isEmpty ? 0.0 : measurer.width(of: prefix, face: face, fontSize: size)
                    let w = measurer.width(of: displayTexts[wordIndex], face: face, fontSize: size)
                    let wordX = isRightToLeft ? lineWidth - x - w : x
                    // The plate's target, only measured where there is a plate. The leading part is drawn first:
                    // left of the core on a left-to-right line, right of it on a right-to-left one.
                    var coreX = wordX
                    var coreWidth = w
                    if style.animation == .wordHighlight, let core = captionsWordCore(displayTexts[wordIndex]) {
                        let leadingWidth = core.leading.isEmpty ? 0.0 : measurer.width(of: core.leading, face: face, fontSize: size)
                        coreWidth = measurer.width(of: core.core, face: face, fontSize: size)
                        coreX = isRightToLeft ? wordX + w - leadingWidth - coreWidth : wordX + leadingWidth
                    }
                    items.append((wordIndex, wordX, w, coreX, coreWidth))
                    prefix += displayTexts[wordIndex] + " "
                }
                lines.append(LineLayout(
                    items: items,
                    fontSize: size,
                    width: lineWidth,
                    height: measurer.lineHeight(face: face, fontSize: size),
                    isRightToLeft: isRightToLeft
                ))
            }
            phraseLines.append(lines)
        }

        func phraseHeight(_ index: Int) -> CGFloat {
            return phraseLines[index].reduce(0.0) { $0 + $1.height }
        }

        // Groups: one phrase each, or stacked pairs for highlight.
        var phraseRanges: [Range<Int>] = []
        if style.animation == .highlight {
            var index = 0
            while index < phrases.count {
                phraseRanges.append(index ..< min(index + 2, phrases.count))
                index += 2
            }
        } else {
            for index in 0 ..< phrases.count {
                phraseRanges.append(index ..< (index + 1))
            }
        }

        func groupHeight(_ range: Range<Int>) -> CGFloat {
            var height: CGFloat = 0.0
            for index in range {
                if index != range.lowerBound, let firstLine = phraseLines[index].first {
                    height += firstLine.height * 0.5
                }
                height += phraseHeight(index)
            }
            return height
        }

        let boxHeight = phraseRanges.map { groupHeight($0) }.max() ?? 0.0
        self.boxSize = CGSize(width: width, height: boxHeight)

        var groups: [Group] = []
        for range in phraseRanges {
            var placements: [Placement] = []
            var lineRects: [CGRect] = []
            var y = (boxHeight - groupHeight(range)) / 2.0
            for phraseIndex in range {
                if phraseIndex != range.lowerBound, let firstLine = phraseLines[phraseIndex].first {
                    y += firstLine.height * 0.5
                }
                for line in phraseLines[phraseIndex] {
                    let originX: CGFloat
                    switch style.alignment {
                    case .left:
                        originX = 0.0
                    case .center:
                        originX = (width - line.width) / 2.0
                    case .right:
                        originX = width - line.width
                    }
                    let lineIndex = lineRects.count
                    lineRects.append(CGRect(x: originX, y: y, width: line.width, height: line.height))
                    for item in line.items {
                        placements.append(Placement(
                            phrase: phraseIndex,
                            word: item.word,
                            line: lineIndex,
                            text: displayTexts[item.word],
                            frame: CGRect(x: originX + item.x, y: y, width: item.width, height: line.height),
                            coreFrame: CGRect(x: originX + item.coreX, y: y, width: item.coreWidth, height: line.height),
                            fontSize: line.fontSize,
                            isRightToLeft: line.isRightToLeft
                        ))
                    }
                    y += line.height
                }
            }
            groups.append(Group(
                phrases: range,
                start: phrases[range.lowerBound].start,
                end: phrases[range.upperBound - 1].end,
                placements: placements,
                lineRects: lineRects
            ))
        }
        self.groups = groups
        self.measurer = measurer
    }

    private let measurer: CaptionsTextMeasurer

    public func state(at time: Double, trimRange: Range<Double>?) -> CaptionsFrameState {
        guard let group = self.groups.last(where: { $0.start <= time && time < $0.end }) else {
            return CaptionsFrameState()
        }
        return self.build(group: group, time: time, trimRange: trimRange, primary: self.primaryPhrase(in: group, time: time), scale: 1.0, placeholder: false)
    }

    public func placeholderState(near time: Double) -> CaptionsFrameState {
        var best: (group: Group, distance: Double)?
        for group in self.groups {
            let distance: Double
            if time < group.start {
                distance = group.start - time
            } else if time >= group.end {
                distance = time - group.end
            } else {
                distance = 0.0
            }
            if best == nil || distance < best!.distance {
                best = (group, distance)
            }
        }
        guard let group = best?.group else {
            return CaptionsFrameState()
        }
        let primary = self.primaryPhrase(in: group, time: time) ?? (time < group.start ? group.phrases.lowerBound : group.phrases.upperBound - 1)
        return self.build(group: group, time: time, trimRange: nil, primary: primary, scale: 0.5, placeholder: true)
    }

    private func primaryPhrase(in group: Group, time: Double) -> Int? {
        return group.phrases.first(where: { self.phrases[$0].start <= time && time < self.phrases[$0].end })
    }

    private func build(group: Group, time: Double, trimRange: Range<Double>?, primary: Int?, scale: CGFloat, placeholder: Bool) -> CaptionsFrameState {
        var runs: [CaptionsFrameState.Run] = []
        var lineExtents: [Int: (minX: CGFloat, maxX: CGFloat, alpha: CGFloat)] = [:]
        var cursor: CGRect?
        var highlight: CaptionsFrameState.Highlight?
        // The word-highlight animation's visible words so far, and the last one already spoken with its alpha.
        var plateWords: [(start: Double, frame: CGRect, fontSize: CGFloat)] = []
        var plateTarget: (index: Int, alpha: CGFloat)?

        for placement in group.placements {
            let word = self.words[placement.word]
            if let trimRange = trimRange, word.start >= trimRange.upperBound || word.end <= trimRange.lowerBound {
                continue
            }

            var text = placement.text
            var frame = placement.frame
            var alpha: CGFloat = 1.0
            switch self.style.animation {
            case .words:
                if !placeholder {
                    if time < word.start {
                        continue
                    }
                    alpha = captionsAlpha(elapsed: time - word.start)
                }
            case .phrases:
                if !placeholder {
                    alpha = captionsAlpha(elapsed: time - self.phrases[placement.phrase].start)
                }
            case .wordHighlight:
                if !placeholder {
                    alpha = captionsAlpha(elapsed: time - self.phrases[placement.phrase].start)
                    // Placements run in word order: the last visible word already spoken is the plate's target,
                    // through a gap and the phrase's linger.
                    plateWords.append((word.start, placement.coreFrame, placement.fontSize))
                    if word.start <= time {
                        plateTarget = (plateWords.count - 1, alpha * scale)
                    }
                }
            case .highlight:
                alpha = placement.phrase == primary ? 1.0 : 0.45
            case .typewriter:
                if !placeholder {
                    let characters = Array(placement.text)
                    var count = characters.count
                    if time < word.start {
                        count = 0
                    } else if word.end > word.start && time < word.end {
                        let fraction = (time - word.start) / (word.end - word.start)
                        count = min(characters.count, max(0, Int((fraction * Double(characters.count)).rounded(.down))))
                    }
                    if count == 0 {
                        continue
                    }
                    if count < characters.count {
                        text = String(characters[0 ..< count])
                        let typedWidth = self.measurer.width(of: text, face: self.face, fontSize: placement.fontSize)
                        if placement.isRightToLeft {
                            // Typed text grows from the word's right edge.
                            frame.origin.x = frame.maxX - typedWidth
                        }
                        frame.size.width = typedWidth
                    }
                    let cursorWidth = placement.fontSize * captionsCursorWidthFactor
                    cursor = CGRect(x: placement.isRightToLeft ? frame.minX - cursorWidth : frame.maxX, y: frame.minY, width: cursorWidth, height: frame.height)
                }
            }

            if let extent = lineExtents[placement.line] {
                lineExtents[placement.line] = (min(extent.minX, frame.minX), max(extent.maxX, frame.maxX), max(extent.alpha, alpha * scale))
            } else {
                lineExtents[placement.line] = (frame.minX, frame.maxX, alpha * scale)
            }
            runs.append(CaptionsFrameState.Run(text: text, frame: frame, face: self.face, fontSize: placement.fontSize, alpha: alpha * scale))
        }

        if let plateTarget {
            highlight = CaptionsFrameState.Highlight(rect: captionsPlateRect(words: plateWords, index: plateTarget.index, time: time), alpha: plateTarget.alpha)
        }

        var backgroundRects: [CGRect] = []
        var backgroundAlphas: [CGFloat] = []
        if self.style.background == .filled || self.style.background == .semi {
            for (index, rect) in group.lineRects.enumerated() {
                if let extent = lineExtents[index] {
                    backgroundRects.append(CGRect(x: extent.minX, y: rect.minY, width: extent.maxX - extent.minX, height: rect.height))
                    backgroundAlphas.append(extent.alpha)
                }
            }
        }
        return CaptionsFrameState(runs: runs, cursor: cursor, backgroundRects: backgroundRects, backgroundAlphas: backgroundAlphas, highlight: highlight)
    }
}

/// What a captions object shows while its transcription runs (`DrawingCaptionsEntity.isPending`): `text` on one line
/// in the system bold face at the style's font size, with the style's pill when it has one, and a box exactly that
/// line's size. It is drawn with `CaptionsCanvas` like every other state, so margins and backgrounds match the
/// captions that replace it. Not `CaptionsLayout.placeholderState`, which is the dimmed nearest phrase of real words.
public func captionsPendingPlaceholderState(text: String, style: CaptionsStyle, measurer: CaptionsTextMeasurer) -> (state: CaptionsFrameState, boxSize: CGSize) {
    let face: CaptionsFace = .system(bold: true)
    let frame = CGRect(x: 0.0, y: 0.0, width: measurer.width(of: text, face: face, fontSize: style.fontSize), height: measurer.lineHeight(face: face, fontSize: style.fontSize))
    let hasPill = style.background == .filled || style.background == .semi
    let state = CaptionsFrameState(
        runs: [CaptionsFrameState.Run(text: text, frame: frame, face: face, fontSize: style.fontSize, alpha: 1.0)],
        backgroundRects: hasPill ? [frame] : []
    )
    return (state, frame.size)
}
