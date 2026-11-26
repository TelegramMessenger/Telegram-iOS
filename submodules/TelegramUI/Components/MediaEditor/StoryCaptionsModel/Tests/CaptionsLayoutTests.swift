import XCTest
@testable import StoryCaptionsModel

private func style(_ animation: CaptionsAnimation, alignment: CaptionsAlignment = .center, background: CaptionsBackground = .regular) -> CaptionsStyle {
    return CaptionsStyle(animation: animation, alignment: alignment, background: background, fontName: nil, fontSize: 20, color: CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1))
}

private func layout(_ animation: CaptionsAnimation, alignment: CaptionsAlignment = .center, background: CaptionsBackground = .regular, dStart: Double = 3.0, width: CGFloat = 100, extra: [(String, Double, Double)]? = nil) -> CaptionsLayout {
    let items = extra ?? [("a", 0, 0.5), ("b", 0.5, 1.0), ("c.", 1.0, 1.5), ("d", dStart, dStart + 0.4)]
    return CaptionsLayout(words: words(items), style: style(animation, alignment: alignment, background: background), width: width, measurer: FakeMeasurer())
}

final class CaptionsLayoutTests: XCTestCase {
    func testPhrasesWholePhraseVisible() {
        let l = layout(.phrases)
        XCTAssertEqual(l.state(at: 0.2, trimRange: nil).runs.count, 3)
        XCTAssertEqual(l.state(at: 0.0, trimRange: nil).runs.first?.alpha, 0)
        XCTAssertEqual(l.state(at: 0.075, trimRange: nil).runs.first?.alpha ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(l.state(at: 0.15, trimRange: nil).runs.first?.alpha, 1)
        XCTAssertEqual(l.state(at: 1.2, trimRange: nil).runs.first?.alpha, 1)
    }

    func testPhraseReplacedByNext() {
        let l = layout(.phrases)
        XCTAssertEqual(l.state(at: 3.1, trimRange: nil).runs.map { $0.text }, ["d"])
        XCTAssertFalse(l.state(at: 2.99, trimRange: nil).isEmpty)
        XCTAssertEqual(l.state(at: 2.99, trimRange: nil).runs.count, 3)
    }

    func testNothingBetweenPhrases() {
        let l = layout(.phrases, dStart: 4.0)
        XCTAssertFalse(l.state(at: 2.99, trimRange: nil).isEmpty)
        XCTAssertTrue(l.state(at: 3.5, trimRange: nil).isEmpty)
    }

    func testWordsAccumulate() {
        let l = layout(.words)
        let early = l.state(at: 0.6, trimRange: nil)
        XCTAssertEqual(early.runs.map { $0.text }, ["A", "B"])
        XCTAssertLessThan(early.runs[1].alpha, 1)
        XCTAssertEqual(early.runs[0].alpha, 1)
        let late = l.state(at: 1.6, trimRange: nil)
        XCTAssertEqual(late.runs.map { $0.text }, ["A", "B", "C."])
        XCTAssertTrue(late.runs.allSatisfy { $0.alpha == 1 })
        XCTAssertEqual(late.runs[0].face, .heavy)
    }

    func testWordsLineFitting() {
        // "a" alone on a line fills the box: 100 / 10 = 10x, clamped to 2.5x.
        let single = layout(.words, extra: [("a", 0, 1)])
        XCTAssertEqual(single.state(at: 0.5, trimRange: nil).runs[0].fontSize, 50)
        // 10 characters exactly fill the width at the base size.
        let full = layout(.words, extra: [("abcd", 0, 1), ("efghi", 1, 2)])
        let state = full.state(at: 1.5, trimRange: nil)
        XCTAssertEqual(state.runs.map { $0.fontSize }, [20, 20])
    }

    func testTypewriterGraphemePrefix() {
        let l = layout(.typewriter, extra: [("ab", 0, 1.0)])
        let state = l.state(at: 0.5, trimRange: nil)
        XCTAssertEqual(state.runs.map { $0.text }, ["a"])
        XCTAssertEqual(state.cursor?.minX, state.runs[0].frame.maxX)
        XCTAssertEqual(state.runs[0].face, .monospaced)
    }

    func testTypewriterZeroDurationWord() {
        let l = layout(.typewriter, extra: [("ab", 1.0, 1.0)])
        XCTAssertTrue(l.state(at: 0.99, trimRange: nil).isEmpty)
        let state = l.state(at: 1.0, trimRange: nil)
        XCTAssertEqual(state.runs.map { $0.text }, ["ab"])
        for run in state.runs {
            XCTAssertFalse(run.frame.origin.x.isNaN || run.frame.width.isNaN || run.frame.height.isNaN)
        }
    }

    func testTypewriterDoesNotSplitGrapheme() {
        let full = "👨‍👩‍👧é"
        let l = layout(.typewriter, width: 400, extra: [(full, 0, 1.0)])
        var t = 0.0
        while t <= 1.0 {
            for run in l.state(at: t, trimRange: nil).runs {
                XCTAssertTrue(Array(full).starts(with: Array(run.text)), "\(run.text)")
            }
            t += 0.05
        }
        XCTAssertEqual(l.state(at: 0.99, trimRange: nil).runs.map { $0.text }, ["👨‍👩‍👧"])
    }

    func testHighlightPairAlphas() {
        let l = layout(.highlight, extra: [("a.", 0, 0.5), ("b.", 0.6, 1.0)])
        let first = l.state(at: 0.2, trimRange: nil)
        XCTAssertEqual(first.runs.map { $0.text }, ["a.", "b."])
        XCTAssertEqual(first.runs.map { $0.alpha }, [1, 0.45])
        XCTAssertLessThan(first.runs[0].frame.maxY, first.runs[1].frame.minY + 1e-9)
        let second = l.state(at: 0.7, trimRange: nil)
        XCTAssertEqual(second.runs.map { $0.alpha }, [0.45, 1])
    }

    func testHighlightOddLastAlone() {
        let l = layout(.highlight, extra: [("a.", 0, 0.5), ("b.", 0.6, 1.0), ("c.", 2.0, 2.5)])
        XCTAssertEqual(l.state(at: 2.1, trimRange: nil).runs.map { $0.text }, ["c."])
    }

    func testTrimHidesWords() {
        let l = layout(.words)
        XCTAssertFalse(l.state(at: 0.7, trimRange: 0.6 ..< 10).runs.contains { $0.text == "A" })
        XCTAssertFalse(l.state(at: 0.7, trimRange: 0.6 ..< 10).isEmpty)
        let p = layout(.phrases)
        var t = 0.0
        while t < 6 {
            XCTAssertTrue(p.state(at: t, trimRange: 5 ..< 6).isEmpty)
            t += 0.1
        }
    }

    func testPlaceholderNearestPhrase() {
        let l = layout(.phrases)
        let state = l.placeholderState(near: 2.0)
        XCTAssertEqual(state.runs.map { $0.text }, ["a", "b", "c."])
        XCTAssertTrue(state.runs.allSatisfy { $0.alpha == 0.5 })
        XCTAssertFalse(layout(.phrases, dStart: 9).placeholderState(near: 6).isEmpty)
        XCTAssertEqual(l.placeholderState(near: 100).runs.map { $0.text }, ["d"])
        XCTAssertTrue(layout(.typewriter).placeholderState(near: 0).runs.contains { $0.text == "a" })
    }

    func testEqualStatesWhenNothingChanges() {
        let l = layout(.phrases)
        XCTAssertEqual(l.state(at: 0.3, trimRange: nil), l.state(at: 0.4, trimRange: nil))
    }

    func testBoxHeightIsTallestPhrase() {
        // 2 lines in the first phrase (width 100 = 10 chars), 1 line in the second.
        let l = layout(.phrases, extra: [("abcdef", 0, 0.5), ("ghijkl.", 0.5, 1.0), ("m", 5, 5.5)])
        XCTAssertEqual(l.phrases.count, 2)
        XCTAssertEqual(l.boxSize.width, 100)
        XCTAssertEqual(l.boxSize.height, 2 * 24, accuracy: 1e-9)
        for t in [0.2, 5.1] {
            let state = l.state(at: t, trimRange: nil)
            for run in state.runs {
                XCTAssertGreaterThanOrEqual(run.frame.minY, 0)
                XCTAssertLessThanOrEqual(run.frame.maxY, l.boxSize.height + 1e-9)
            }
        }
        // The single-line phrase is vertically centred.
        XCTAssertEqual(l.state(at: 5.1, trimRange: nil).runs[0].frame.minY, 12, accuracy: 1e-9)
    }

    func testOversizedWordShrinks() {
        for animation in CaptionsAnimation.allCases {
            let l = layout(animation, extra: [(String(repeating: "x", count: 30), 0, 1)])
            let state = l.state(at: 1.0, trimRange: nil)
            XCTAssertFalse(state.runs.isEmpty)
            XCTAssertLessThanOrEqual(state.runs[0].frame.maxX, l.boxSize.width + 1e-9)
        }
    }

    func testRightAlignment() {
        let l = layout(.phrases, alignment: .right)
        XCTAssertEqual(l.state(at: 0.5, trimRange: nil).runs.last?.frame.maxX, l.boxSize.width)
        let left = layout(.phrases, alignment: .left)
        XCTAssertEqual(left.state(at: 0.5, trimRange: nil).runs.first?.frame.minX, 0)
    }

    func testBackgroundRectsPerLine() {
        let filled = layout(.phrases, background: .filled)
        XCTAssertEqual(filled.state(at: 0.5, trimRange: nil).backgroundRects.count, 1)
        XCTAssertTrue(layout(.phrases).state(at: 0.5, trimRange: nil).backgroundRects.isEmpty)
    }
}

final class CaptionsBackgroundRectTests: XCTestCase {
    func testBackgroundRectIsUnionOfVisibleRuns() {
        let l = layout(.words, background: .filled, width: 400, extra: [("a", 0, 0.5), ("b", 1.0, 1.5)])
        let early = l.state(at: 0.2, trimRange: nil)
        XCTAssertEqual(early.runs.count, 1)
        XCTAssertEqual(early.backgroundRects.count, 1)
        XCTAssertEqual(early.backgroundRects[0].maxX, early.runs[0].frame.maxX, accuracy: 1e-9)
        XCTAssertEqual(early.backgroundRects[0].minX, early.runs[0].frame.minX, accuracy: 1e-9)
        let late = l.state(at: 1.2, trimRange: nil)
        XCTAssertEqual(late.runs.count, 2)
        XCTAssertEqual(late.backgroundRects[0].maxX, late.runs[1].frame.maxX, accuracy: 1e-9)
        XCTAssertGreaterThan(late.backgroundRects[0].width, early.backgroundRects[0].width)
    }
}

final class CaptionsBackgroundAlphaTests: XCTestCase {
    func testBackgroundAlphaFollowsRuns() {
        let phrases = layout(.phrases, background: .filled, width: 400)
        let fading = phrases.state(at: 0.075, trimRange: nil)
        XCTAssertEqual(fading.backgroundAlphas.count, fading.backgroundRects.count)
        XCTAssertEqual(fading.backgroundAlphas[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(phrases.state(at: 1.2, trimRange: nil).backgroundAlphas[0], 1.0, accuracy: 1e-9)

        let highlight = layout(.highlight, background: .semi, width: 400, extra: [("a", 0, 0.5), ("b.", 0.5, 1.0), ("c", 1.2, 1.5)])
        let state = highlight.state(at: 0.7, trimRange: nil)
        XCTAssertEqual(state.backgroundRects.count, 2)
        XCTAssertEqual(state.backgroundAlphas.sorted(), [0.45, 1.0])
    }
}

final class CaptionsRightToLeftTests: XCTestCase {
    private let persian: [(String, Double, Double)] = [("سلام", 0, 0.5), ("دنیا", 0.5, 1.0), ("خوب", 1.0, 1.5)]

    func testRightToLeftLineRunsRightToLeft() {
        let l = layout(.phrases, width: 400, extra: self.persian)
        let runs = l.state(at: 1.2, trimRange: nil).runs
        XCTAssertEqual(runs.map { $0.text }, ["سلام", "دنیا", "خوب"])
        // The first spoken word is the rightmost run; each next one lies left of the previous.
        XCTAssertEqual(runs[0].frame.maxX, runs.map { $0.frame.maxX }.max())
        XCTAssertLessThan(runs[1].frame.maxX, runs[0].frame.minX)
        XCTAssertLessThan(runs[2].frame.maxX, runs[1].frame.minX)
        // Same line extent as the left-to-right layout: centred in the box.
        XCTAssertEqual(runs.map { $0.frame.minX }.min()! + runs.map { $0.frame.maxX }.max()!, l.boxSize.width, accuracy: 1e-9)
    }

    func testLeftToRightLineUnchanged() {
        let runs = layout(.phrases, width: 400, extra: [("ab", 0, 0.5), ("cd", 0.5, 1.0)]).state(at: 0.7, trimRange: nil).runs
        XCTAssertLessThan(runs[0].frame.maxX, runs[1].frame.minX)
    }

    func testLatinWordInsideRightToLeftLine() {
        // The line's base direction is its first strong character: a Persian line with a Latin word stays right to left.
        let l = layout(.phrases, width: 400, extra: [("سلام", 0, 0.5), ("Telegram", 0.5, 1.0)])
        let runs = l.state(at: 0.7, trimRange: nil).runs
        XCTAssertLessThan(runs[1].frame.maxX, runs[0].frame.minX)
    }

    func testTypewriterRightToLeftGrowsLeftward() {
        let l = layout(.typewriter, width: 400, extra: [("سلام", 0, 1.0), ("دنیا", 1.0, 2.0)])
        let full = l.state(at: 1.5, trimRange: nil).runs[0]
        let state = l.state(at: 0.5, trimRange: nil)
        XCTAssertEqual(state.runs.map { $0.text }, ["سل"])
        let partial = state.runs[0]
        // The typed part keeps the word's right edge; the cursor sits left of it.
        XCTAssertEqual(partial.frame.maxX, full.frame.maxX, accuracy: 1e-9)
        XCTAssertLessThan(partial.frame.width, full.frame.width)
        XCTAssertEqual(state.cursor?.maxX ?? .nan, partial.frame.minX, accuracy: 1e-9)
    }

    func testTypewriterCursorScalesWithFont() {
        let state = layout(.typewriter, extra: [("ab", 0, 1.0)]).state(at: 0.5, trimRange: nil)
        XCTAssertEqual(state.cursor?.width ?? 0, 20 * 0.55, accuracy: 1e-9)
    }
}
