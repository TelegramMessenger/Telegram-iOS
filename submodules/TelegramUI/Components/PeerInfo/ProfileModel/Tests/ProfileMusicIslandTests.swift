import XCTest
import CoreGraphics
@testable import ProfileModel

/// The music island's decisions (slice 8b, F §2.7, spec §2.8, P §2).
final class ProfileMusicIslandTests: XCTestCase {
    private func session(thisPeer: Bool, playing: Bool = true) -> ProfileMusicSession {
        return ProfileMusicSession(isThisPeer: thisPeer, isPlaying: playing, position: 30.0, duration: 120.0, playingId: 7)
    }

    /// On this peer's saved-music session a tap plays or pauses.
    func test_tap_toggleOnThisPeer() {
        XCTAssertEqual(profileMusicTapAction(session: self.session(thisPeer: true), justScrubbed: false), .toggle)
        XCTAssertEqual(profileMusicTapAction(session: self.session(thisPeer: true, playing: false), justScrubbed: false), .toggle)
    }

    /// Otherwise (nothing playing, another peer's music, a voice note) it starts this peer's music from its first track.
    func test_tap_startOtherwise() {
        XCTAssertEqual(profileMusicTapAction(session: nil, justScrubbed: false), .start)
        XCTAssertEqual(profileMusicTapAction(session: self.session(thisPeer: false), justScrubbed: false), .start)
    }

    /// A tap right after a scrub was the scrub's end.
    func test_tap_noneAfterScrub() {
        XCTAssertEqual(profileMusicTapAction(session: self.session(thisPeer: true), justScrubbed: true), .none)
    }

    /// The island is the whole track: a drag across its width moves through the whole duration, clamped.
    func test_seek_clamped() {
        XCTAssertEqual(profileMusicSeek(startFraction: 0.25, translation: 50.0, islandWidth: 200.0, duration: 120.0), 60.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicSeek(startFraction: 0.9, translation: 100.0, islandWidth: 200.0, duration: 120.0), 120.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicSeek(startFraction: 0.1, translation: -100.0, islandWidth: 200.0, duration: 120.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicSeek(startFraction: 0.5, translation: 10.0, islandWidth: 0.0, duration: 120.0), 60.0, accuracy: 1e-9)
    }

    /// Paused, the ▶ glyph (12, 8, 4); playing, bass, beat and energy (`Music.swift:705-715`), within 2…12.
    func test_bars_rest_and_playing() {
        XCTAssertEqual(profileMusicBarTargets(isPlaying: false, bass: 1.0, beat: 1.0, energy: 1.0, step: 0.0), [12.0, 8.0, 4.0])
        let quiet = profileMusicBarTargets(isPlaying: true, bass: 0.0, beat: 0.0, energy: 0.0, step: 0.0)
        XCTAssertEqual(quiet, [4.0, 4.0, 4.0])
        let loud = profileMusicBarTargets(isPlaying: true, bass: 1.0, beat: 1.0, energy: 1.0, step: 0.5)
        XCTAssertEqual(loud[0], 12.0, accuracy: 1e-9)
        XCTAssertEqual(loud[1], 12.0, accuracy: 1e-9)
        XCTAssertEqual(loud[2], 12.0, accuracy: 1e-9)
    }

    private func layoutInput(island: CGFloat) -> ProfileHeaderLayoutInput {
        var input = ProfileHeaderLayoutInput(width: 402.0, rowCenterY: 86.0, sideInsetLeft: 0.0, sideInsetRight: 0.0, nameLineCount: 1, hasLevel: true, buttonCount: 4, cardRowHeights: [64.0])
        input.musicIslandWidth = island
        return input
    }

    /// The island sits 27 pt under the status's centre, centred; the buttons and the card move down 40 (F §2.7).
    func test_layout_islandPushes40() {
        let without = profileHeaderLayout(self.layoutInput(island: 0.0))
        let with = profileHeaderLayout(self.layoutInput(island: 180.0))
        XCTAssertNil(without.musicIslandFrame)
        guard let island = with.musicIslandFrame else {
            return XCTFail("no island")
        }
        XCTAssertEqual(island.minY, with.statusCenterY + 27.0, accuracy: 1e-9)
        XCTAssertEqual(island.height, 24.0)
        XCTAssertEqual(island.width, 180.0)
        XCTAssertEqual(island.midX, 201.0, accuracy: 1e-9)
        XCTAssertEqual(with.buttonFrames[0].minY - without.buttonFrames[0].minY, 40.0, accuracy: 1e-9)
        XCTAssertEqual(with.cardFrame!.minY - without.cardFrame!.minY, 40.0, accuracy: 1e-9)
        XCTAssertEqual(with.contentBottom - without.contentBottom, 40.0, accuracy: 1e-9)
    }

    /// Never wider than the band less the cards' margins.
    func test_layout_islandClampedToBand() {
        let layout = profileHeaderLayout(self.layoutInput(island: 900.0))
        XCTAssertEqual(layout.musicIslandFrame?.width, 402.0 - 32.0)
    }

    /// The page relayouts only when the island's look changes (this peer's or not, playing or not, which track); a tick of
    /// the position or another peer's music does not (8b review I2).
    func test_needsRelayout_onlyOnLook() {
        let a = ProfileMusicSession(isThisPeer: true, isPlaying: true, position: 10.0, duration: 120.0, playingId: 7)
        var tick = a
        tick.position = 11.0
        XCTAssertFalse(profileMusicNeedsRelayout(from: a, to: tick))
        var paused = a
        paused.isPlaying = false
        XCTAssertTrue(profileMusicNeedsRelayout(from: a, to: paused))
        var other = a
        other.playingId = 8
        XCTAssertTrue(profileMusicNeedsRelayout(from: a, to: other))
        XCTAssertTrue(profileMusicNeedsRelayout(from: nil, to: a))
        XCTAssertTrue(profileMusicNeedsRelayout(from: a, to: nil))
        let elsewhere = ProfileMusicSession(isThisPeer: false, isPlaying: true, position: 1.0, duration: 50.0, playingId: 3)
        var elsewhereTick = elsewhere
        elsewhereTick.position = 2.0
        elsewhereTick.playingId = 4
        XCTAssertFalse(profileMusicNeedsRelayout(from: elsewhere, to: elsewhereTick))
        XCTAssertFalse(profileMusicNeedsRelayout(from: nil, to: elsewhere))
    }

    /// The position now: the status's timestamp, moved on by its rate since the status while playing (8b review: the
    /// VoiceOver value is read live, not kept from the last status).
    func test_fraction_advancesWhilePlaying() {
        let fraction = profileMusicFraction(timestamp: 30.0, isPlaying: true, generationTimestamp: 100.0, baseRate: 1.0, duration: 120.0, now: 110.0)
        XCTAssertEqual(fraction, 40.0 / 120.0, accuracy: 0.0001)
        let faster = profileMusicFraction(timestamp: 30.0, isPlaying: true, generationTimestamp: 100.0, baseRate: 2.0, duration: 120.0, now: 110.0)
        XCTAssertEqual(faster, 50.0 / 120.0, accuracy: 0.0001)
    }

    func test_fraction_holdsWhilePaused() {
        let fraction = profileMusicFraction(timestamp: 30.0, isPlaying: false, generationTimestamp: 100.0, baseRate: 1.0, duration: 120.0, now: 110.0)
        XCTAssertEqual(fraction, 30.0 / 120.0, accuracy: 0.0001)
    }

    func test_fraction_clamped() {
        XCTAssertEqual(profileMusicFraction(timestamp: 115.0, isPlaying: true, generationTimestamp: 0.0, baseRate: 1.0, duration: 120.0, now: 60.0), 1.0)
        XCTAssertEqual(profileMusicFraction(timestamp: -5.0, isPlaying: false, generationTimestamp: 0.0, baseRate: 1.0, duration: 120.0, now: 0.0), 0.0)
        XCTAssertEqual(profileMusicFraction(timestamp: 10.0, isPlaying: true, generationTimestamp: 0.0, baseRate: 1.0, duration: 0.0, now: 5.0), 0.0)
    }

    /// The value VoiceOver reads: the position as "m:ss"; none without a duration.
    func test_positionText() {
        XCTAssertEqual(profileMusicPositionText(fraction: 0.5, duration: 125.0), "1:02")
        XCTAssertEqual(profileMusicPositionText(fraction: 0.0, duration: 125.0), "0:00")
        XCTAssertEqual(profileMusicPositionText(fraction: 1.0, duration: 3600.0), "60:00")
        XCTAssertNil(profileMusicPositionText(fraction: 0.5, duration: 0.0))
    }

    /// A stream's unknown duration (infinite or NaN) has no position to read, and must not trap.
    func test_positionText_nonFiniteDuration() {
        XCTAssertNil(profileMusicPositionText(fraction: 0.5, duration: .infinity))
        XCTAssertNil(profileMusicPositionText(fraction: 0.5, duration: .nan))
        XCTAssertEqual(profileMusicFraction(timestamp: 10.0, isPlaying: true, generationTimestamp: 0.0, baseRate: 1.0, duration: .infinity, now: 5.0), 0.0)
        // A NaN position (a status without one) is no position: the start, never NaN into a seek or a frame.
        XCTAssertEqual(profileMusicFraction(timestamp: .nan, isPlaying: false, generationTimestamp: 0.0, baseRate: 1.0, duration: 120.0, now: 5.0), 0.0)
    }
}
