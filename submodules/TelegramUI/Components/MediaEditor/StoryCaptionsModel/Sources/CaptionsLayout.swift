import Foundation
import CoreGraphics

private let captionsFadeDuration: Double = 0.15
private let captionsLineCap = 3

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

    public var runs: [Run]
    public var cursor: CGRect?
    public var backgroundRects: [CGRect]
    /// Parallel to `backgroundRects`: the max alpha of that line's visible runs.
    public var backgroundAlphas: [CGFloat]
    public var isEmpty: Bool {
        return self.runs.isEmpty
    }

    public init(runs: [Run] = [], cursor: CGRect? = nil, backgroundRects: [CGRect] = [], backgroundAlphas: [CGFloat]? = nil) {
        self.runs = runs
        self.cursor = cursor
        self.backgroundRects = backgroundRects
        self.backgroundAlphas = backgroundAlphas ?? backgroundRects.map { _ in 1.0 }
    }
}

public final class CaptionsLayout {
    private struct Placement {
        let phrase: Int
        let word: Int
        let line: Int
        let text: String
        let frame: CGRect
        let fontSize: CGFloat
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

    public init(words: [CaptionWord], style: CaptionsStyle, width: CGFloat, measurer: CaptionsTextMeasurer) {
        let sanitized = captionsSanitizedWords(words)
        self.words = sanitized
        self.style = style

        let face: CaptionsFace
        switch style.animation {
        case .words:
            face = .heavy
        case .typewriter:
            face = .monospaced
        case .phrases, .highlight:
            if let fontName = style.fontName {
                face = .named(fontName)
            } else {
                face = .system(bold: true)
            }
        }
        self.face = face

        let displayTexts: [String] = sanitized.map { style.animation == .words ? $0.text.uppercased() : $0.text }
        let baseSize = style.fontSize

        let phrases = captionsPhrases(words: sanitized, fits: { range in
            let lines = captionsWrap(words: Array(displayTexts[range]), face: face, fontSize: baseSize, width: width, measurer: measurer)
            return lines.count <= captionsLineCap
        })
        self.phrases = phrases

        // Per phrase: lines of (word index, x offset, width) at their own font size, relative to the line origin.
        struct LineLayout {
            var items: [(word: Int, x: CGFloat, width: CGFloat)]
            var fontSize: CGFloat
            var width: CGFloat
            var height: CGFloat
        }
        var phraseLines: [[LineLayout]] = []
        for phrase in phrases {
            let indices = Array(phrase.words)
            let wrapped = captionsWrap(words: indices.map { displayTexts[$0] }, face: face, fontSize: baseSize, width: width, measurer: measurer)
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
                var items: [(word: Int, x: CGFloat, width: CGFloat)] = []
                var prefix = ""
                for wordIndex in lineWords {
                    let x = prefix.isEmpty ? 0.0 : measurer.width(of: prefix, face: face, fontSize: size)
                    let w = measurer.width(of: displayTexts[wordIndex], face: face, fontSize: size)
                    items.append((wordIndex, x, w))
                    prefix += displayTexts[wordIndex] + " "
                }
                lines.append(LineLayout(
                    items: items,
                    fontSize: size,
                    width: measurer.width(of: joined, face: face, fontSize: size),
                    height: measurer.lineHeight(face: face, fontSize: size)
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
                            fontSize: line.fontSize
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
                        frame.size.width = self.measurer.width(of: text, face: self.face, fontSize: placement.fontSize)
                    }
                    cursor = CGRect(x: frame.maxX, y: frame.minY, width: 2.0, height: frame.height)
                }
            }

            if let extent = lineExtents[placement.line] {
                lineExtents[placement.line] = (min(extent.minX, frame.minX), max(extent.maxX, frame.maxX), max(extent.alpha, alpha * scale))
            } else {
                lineExtents[placement.line] = (frame.minX, frame.maxX, alpha * scale)
            }
            runs.append(CaptionsFrameState.Run(text: text, frame: frame, face: self.face, fontSize: placement.fontSize, alpha: alpha * scale))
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
        return CaptionsFrameState(runs: runs, cursor: cursor, backgroundRects: backgroundRects, backgroundAlphas: backgroundAlphas)
    }
}
