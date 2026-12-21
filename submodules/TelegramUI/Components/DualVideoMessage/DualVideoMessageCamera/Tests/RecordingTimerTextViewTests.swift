import UIKit
import XCTest
@testable import DualVideoMessageCamera

/// The recording timer changes 30 times a second during a take. It shows its characters from pictures cut out of whole
/// strings drawn as the text view draws them, so it must show what the text view shows, pixel for pixel, and draw
/// nothing once it has seen each character in each place.
@available(iOS 17.0, *)
final class RecordingTimerTextViewTests: XCTestCase {
    private let font = UIFont.monospacedDigitSystemFont(ofSize: 15.0, weight: .regular)

    /// Every digit beside every digit in the seconds and in the hundredths, both minutes, then values made of characters
    /// seen before (each drawn from cells cut out of other strings' pictures).
    private static let strings: [String] = {
        var result: [String] = []
        for a in 0 ... 9 {
            for b in 0 ... 9 {
                result.append("\(a % 2):\(a)\(b),\(b)\(a)")
            }
        }
        result.append("1:00,00")
        var seed: UInt64 = 0x9e3779b97f4a7c15
        for _ in 0 ..< 30 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let centiseconds = Int((seed >> 33) % 6001)
            result.append(String(format: "%d:%02d,%02d", centiseconds / 6000, (centiseconds / 100) % 60, centiseconds % 100))
        }
        return result
    }()

    @MainActor
    func testItShowsWhatTheTextViewShows() {
        for scale in [2.0, 3.0] as [CGFloat] {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let timer = RecordingTimerTextView()
                timer.font = self.font
                timer.textColor = DualVideoMessageColors.primaryText
                timer.traitOverrides.displayScale = scale
                timer.traitOverrides.userInterfaceStyle = style
                timer.updateTraitsIfNeeded()
                for string in Self.strings {
                    timer.text = string
                    self.assertShowsWhatTheTextViewShows(timer, string: string, scale: scale, style: style)
                }
                // (From its cells: a value drawn whole each time would show the same.)
                XCTAssertLessThan(timer.typesetValues, 30, "at \(scale), \(style == .dark ? "night" : "day")")
            }
        }
    }

    /// Moved by part of a pixel (the lock's spring moves the panel; the panel flies in and out), it still shows what
    /// the text view shows: every pixel beside a place's edge is drawn from that place's own view. (At 2x a digit's ink
    /// can reach the column just before a cut, which a place ending at the cut would sample apart from the next.)
    @MainActor
    func testAShiftByPartOfAPixelShowsWhatTheTextViewShows() {
        for scale in [2.0, 3.0] as [CGFloat] {
            let timer = RecordingTimerTextView()
            timer.font = self.font
            timer.textColor = DualVideoMessageColors.primaryText
            timer.traitOverrides.displayScale = scale
            timer.updateTraitsIfNeeded()
            for string in Self.strings {
                timer.text = string
                for offset in [0.25, 0.5] as [CGFloat] {
                    self.assertShowsWhatTheTextViewShows(timer, string: string, scale: scale, style: .light, offset: offset)
                }
            }
            XCTAssertLessThan(timer.typesetValues, 30, "at \(scale)")
        }
    }

    /// A value of another length (the timer never shows one: a take is at most a minute) is shown as the text view shows
    /// it too, and so is the next one.
    @MainActor
    func testAnotherLengthIsShownAsTheTextViewShowsIt() {
        let timer = RecordingTimerTextView()
        timer.font = self.font
        timer.textColor = DualVideoMessageColors.primaryText
        timer.traitOverrides.displayScale = 3.0
        timer.updateTraitsIfNeeded()
        for string in ["0:00,00", "0:01,23", "12:34,56", "0:01,24", "7", ""] {
            timer.text = string
            self.assertShowsWhatTheTextViewShows(timer, string: string, scale: 3.0, style: .light)
        }
    }

    @MainActor
    private func assertShowsWhatTheTextViewShows(_ timer: RecordingTimerTextView, string: String, scale: CGFloat, style: UIUserInterfaceStyle, offset: CGFloat = 0.0, line: UInt = #line) {
        timer.sizeToFit()
        timer.layoutIfNeeded()

        let text = DualVideoMessageTextView()
        text.font = self.font
        text.textColor = DualVideoMessageColors.primaryText
        text.traitOverrides.userInterfaceStyle = style
        text.updateTraitsIfNeeded()
        text.text = string
        text.sizeToFit()
        text.layoutIfNeeded()

        XCTAssertEqual(timer.bounds.size, text.bounds.size, "\(string) at \(scale)", line: line)
        if string.isEmpty {
            XCTAssertTrue(timer.layer.sublayers?.allSatisfy { $0.isHidden || $0.contents == nil } ?? true, line: line)
            return
        }
        guard let shown = Self.pixels(of: timer, scale: scale, offset: offset), let expected = Self.pixels(of: text, scale: scale, offset: offset) else {
            return XCTFail("no picture of \(string) at \(scale)", line: line)
        }
        XCTAssertGreaterThan(expected.filter { $0 != 0 }.count, 0, "the text view drew nothing for \(string)", line: line)
        if shown != expected {
            let differing = zip(shown, expected).filter { $0 != $1 }
            let largest = differing.map { abs(Int($0) - Int($1)) }.max() ?? 0
            XCTFail("\(string) at \(scale), \(style == .dark ? "night" : "day"), moved by \(offset) px: \(differing.count) of \(expected.count) bytes differ, by up to \(largest)", line: line)
        }
    }

    /// Once each place has shown each of its characters, a new value draws nothing.
    @MainActor
    func testASeenCharacterIsNotDrawnAgain() {
        let timer = RecordingTimerTextView()
        timer.font = self.font
        timer.textColor = DualVideoMessageColors.primaryText
        timer.traitOverrides.displayScale = 3.0
        timer.updateTraitsIfNeeded()
        for string in Self.strings.prefix(101) {
            timer.text = string
        }
        let drawn = timer.typesetValues
        XCTAssertGreaterThan(drawn, 0)
        XCTAssertLessThan(drawn, 30, "a picture for every value")
        for string in Self.strings.suffix(30) {
            timer.text = string
        }
        XCTAssertEqual(timer.typesetValues, drawn)
    }

    /// A theme change draws the timer again in its night colour; so does another scale.
    @MainActor
    func testATraitChangeDrawsItAgain() {
        let timer = RecordingTimerTextView()
        timer.font = self.font
        timer.textColor = DualVideoMessageColors.primaryText
        timer.traitOverrides.displayScale = 3.0
        timer.updateTraitsIfNeeded()
        timer.text = "0:12,34"
        let drawn = timer.typesetValues
        timer.traitOverrides.userInterfaceStyle = .dark
        timer.updateTraitsIfNeeded()
        XCTAssertEqual(timer.typesetValues, drawn + 1)
        timer.traitOverrides.displayScale = 2.0
        timer.updateTraitsIfNeeded()
        XCTAssertEqual(timer.typesetValues, drawn + 2)
    }

    /// A tick shows its places at once, inside an animation or not (the lock's spring lays the panel out), without a
    /// transaction of its own (one opened first in a pass commits apart from the run loop's: a message of its own to the
    /// render server 30 times a second).
    @MainActor
    func testATickIsNotAnimated() {
        let timer = RecordingTimerTextView()
        timer.font = self.font
        timer.textColor = DualVideoMessageColors.primaryText
        timer.traitOverrides.displayScale = 3.0
        timer.updateTraitsIfNeeded()
        timer.text = "0:00,00"
        timer.text = "0:01,07"
        timer.text = "0:01,10"
        timer.sizeToFit()
        timer.layoutIfNeeded()
        let layers = timer.layer.sublayers ?? []
        XCTAssertGreaterThan(layers.count, 7)
        for layer in layers {
            for key in ["hidden", "contents"] {
                XCTAssertTrue(layerChangesAtOnce(layer, forKey: key), "\(key) of \(layer)")
                UIView.animate(withDuration: 0.3) {
                    XCTAssertTrue(layerChangesAtOnce(layer, forKey: key), "\(key) of \(layer), in an animation")
                }
            }
        }
    }

    /// VoiceOver reads the timer as it did the text view: the value shown, as static text.
    @MainActor
    func testVoiceOverReadsTheValue() {
        let timer = RecordingTimerTextView()
        timer.font = self.font
        timer.text = "0:04,87"
        XCTAssertTrue(timer.isAccessibilityElement)
        XCTAssertEqual(timer.accessibilityLabel, "0:04,87")
        XCTAssertEqual(timer.accessibilityTraits, .staticText)
    }

    /// The view's layers as the screen would show them, in RGBA bytes at `scale`. (The text view's own layers get the
    /// scale too: with no window they would draw at the main screen's.)
    @MainActor
    /// The view as the screen shows it at `scale`, moved right by `offset` pixels.
    private static func pixels(of view: UIView, scale: CGFloat, offset: CGFloat = 0.0) -> [UInt8]? {
        func prepare(_ layer: CALayer) {
            if layer.contentsScale != scale {
                layer.contentsScale = scale
                layer.setNeedsDisplay()
            }
            layer.displayIfNeeded()
            for sublayer in layer.sublayers ?? [] {
                prepare(sublayer)
            }
        }
        // A layer that has not chosen a scale takes the test's, as a view in a window takes the screen's (there is no
        // window here); the timer's places keep the scale the timer drew them at.
        prepare(view.layer)
        let width = Int((view.bounds.width * scale).rounded()) + (offset > 0.0 ? 1 : 0)
        let height = Int((view.bounds.height * scale).rounded())
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.translateBy(x: offset, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        view.layer.render(in: context)
        guard let data = context.data else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }
}
