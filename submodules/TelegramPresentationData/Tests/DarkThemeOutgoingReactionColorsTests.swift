import Foundation
import UIKit
import Display
import XCTest
import TelegramPresentationData

// The night themes' outgoing reaction pills follow the outgoing text colour: a light bubble gets black text, and its
// reaction counters must be black too, not white on white (issue #293).
final class DarkThemeOutgoingReactionColorsTests: XCTestCase {
    private func night(bubbleColors: [UInt32]) -> PresentationTheme {
        return customizeDefaultDarkPresentationTheme(theme: defaultDarkPresentationTheme, editing: false, title: nil, accentColor: UIColor(rgb: 0x3e88f7), backgroundColors: [], bubbleColors: bubbleColors, animateBubbleColors: false)
    }

    private func tinted(bubbleColors: [UInt32]) -> PresentationTheme {
        return customizeDefaultDarkTintedPresentationTheme(theme: defaultDarkTintedPresentationTheme, editing: false, title: nil, accentColor: UIColor(rgb: 0x3e88f7), backgroundColors: [], bubbleColors: bubbleColors, animateBubbleColors: false)
    }

    private func assertReactions(_ theme: PresentationTheme, inactiveBackground: UInt32, foreground: UInt32, activeBackground: UInt32, activeForeground: UInt32, file: StaticString = #filePath, line: UInt = #line) {
        let bubble = theme.chat.message.outgoing.bubble
        for components in [bubble.withWallpaper, bubble.withoutWallpaper] {
            XCTAssertEqual(components.reactionInactiveBackground.argb, inactiveBackground, file: file, line: line)
            XCTAssertEqual(components.reactionInactiveForeground.argb, foreground, file: file, line: line)
            XCTAssertEqual(components.reactionActiveBackground.argb, activeBackground, file: file, line: line)
            XCTAssertEqual(components.reactionActiveForeground.argb, activeForeground, file: file, line: line)
        }
    }

    func testNightWhiteBubbleReactionsFollowBlackText() {
        let theme = self.night(bubbleColors: [0xffffff])
        XCTAssertEqual(theme.chat.message.outgoing.primaryTextColor.argb, 0xff000000)
        self.assertReactions(theme, inactiveBackground: 0x1e000000, foreground: 0xff000000, activeBackground: 0xff000000, activeForeground: 0x00000000)
    }

    func testNightDarkAndDefaultBubblesKeepWhiteReactions() {
        for bubbleColors in [[], [0x313131], [0x0771ff, 0x9047ff]] as [[UInt32]] {
            self.assertReactions(self.night(bubbleColors: bubbleColors), inactiveBackground: 0x1effffff, foreground: 0xffffffff, activeBackground: 0xffffffff, activeForeground: 0x00000000)
        }
    }

    func testTintedWhiteBubbleReactionsFollowBlackText() {
        let theme = self.tinted(bubbleColors: [0xffffff])
        XCTAssertEqual(theme.chat.message.outgoing.primaryTextColor.argb, 0xff000000)
        self.assertReactions(theme, inactiveBackground: 0x19000000, foreground: 0xff000000, activeBackground: 0xff000000, activeForeground: 0x00000000)
    }

    func testTintedDarkAndDefaultBubblesKeepWhiteReactions() {
        for bubbleColors in [[], [0x313131], [0x0771ff, 0x9047ff]] as [[UInt32]] {
            self.assertReactions(self.tinted(bubbleColors: bubbleColors), inactiveBackground: 0x19ffffff, foreground: 0xffffffff, activeBackground: 0xffffffff, activeForeground: 0x00000000)
        }
    }
}
