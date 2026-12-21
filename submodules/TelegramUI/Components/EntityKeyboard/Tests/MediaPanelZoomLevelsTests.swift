import XCTest
@testable import EntityKeyboard

final class MediaPanelZoomLevelsTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "MediaPanelZoomLevelsTests." + UUID().uuidString
        return (UserDefaults(suiteName: name)!, name)
    }

    func testEmojiLaddersByWidth() {
        XCTAssertEqual(MediaPanelZoomLevels.ladder(kind: .emoji, stockColumns: 8).columns, [5, 8, 12])
        XCTAssertEqual(MediaPanelZoomLevels.ladder(kind: .emoji, stockColumns: 9).columns, [6, 9, 13])
        XCTAssertEqual(MediaPanelZoomLevels.ladder(kind: .emoji, stockColumns: 10).columns, [6, 10, 15])
    }

    func testStickerAndGifLadders() {
        XCTAssertEqual(MediaPanelZoomLevels.ladder(kind: .stickers, stockColumns: 5).columns, [3, 5, 8])
        XCTAssertEqual(MediaPanelZoomLevels.ladder(kind: .gifs, stockColumns: 3).columns, [2, 3, 5])
    }

    func testStepRoundTrip() {
        for (kind, stock) in [(MediaPanelZoomKind.emoji, 8), (.emoji, 10), (.stickers, 5), (.gifs, 3), (.gifs, 1)] {
            let ladder = MediaPanelZoomLevels.ladder(kind: kind, stockColumns: stock)
            XCTAssertEqual(ladder.columns[ladder.stockIndex], stock)
            for step in -1 ... 1 {
                XCTAssertEqual(ladder.step(forColumns: ladder.columns(forStep: step)), step)
            }
        }
    }

    func testSavedStepDefaultsAndClamps() {
        let (defaults, name) = self.makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .emoji, defaults: defaults), 0)
        MediaPanelZoomLevels.saveStep(1, kind: .emoji, defaults: defaults)
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .emoji, defaults: defaults), 1)
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .gifs, defaults: defaults), 0)
        defaults.set(7, forKey: "MediaPanelZoomStep.emoji")
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .emoji, defaults: defaults), 0)
    }

    func testKillSwitchRestoresStock() {
        let (defaults, name) = self.makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        MediaPanelZoomLevels.saveStep(1, kind: .stickers, defaults: defaults)
        XCTAssertEqual(MediaPanelZoomLevels.restingColumns(kind: .stickers, stockColumns: 5, allowsPinchZoom: true, killSwitch: true, defaults: defaults), 5)
        XCTAssertEqual(MediaPanelZoomLevels.restingColumns(kind: .stickers, stockColumns: 5, allowsPinchZoom: false, killSwitch: false, defaults: defaults), 5)
        XCTAssertEqual(MediaPanelZoomLevels.restingColumns(kind: .stickers, stockColumns: 5, allowsPinchZoom: true, killSwitch: false, defaults: defaults), 8)
        XCTAssertTrue(MediaPanelZoomLevels.isEnabled(allowsPinchZoom: true, killSwitch: false))
        XCTAssertFalse(MediaPanelZoomLevels.isEnabled(allowsPinchZoom: true, killSwitch: true))
        XCTAssertFalse(MediaPanelZoomLevels.isEnabled(allowsPinchZoom: false, killSwitch: false))
    }

    func testWidthChangeKeepsStepRecomputesColumns() {
        let (defaults, name) = self.makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        MediaPanelZoomLevels.saveStep(-1, kind: .emoji, defaults: defaults)
        XCTAssertEqual(MediaPanelZoomLevels.restingColumns(kind: .emoji, stockColumns: 8, allowsPinchZoom: true, killSwitch: false, defaults: defaults), 5)
        XCTAssertEqual(MediaPanelZoomLevels.restingColumns(kind: .emoji, stockColumns: 10, allowsPinchZoom: true, killSwitch: false, defaults: defaults), 6)
    }
}
