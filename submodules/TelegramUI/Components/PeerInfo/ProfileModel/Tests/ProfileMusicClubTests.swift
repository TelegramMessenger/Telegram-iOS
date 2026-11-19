import XCTest
import CoreGraphics
@testable import ProfileModel

/// The music's dance and the night club (slice 8c, F §2.7, §6.5; the prototype's `ProfileMorph.groove/night`,
/// `Club.swift`).
final class ProfileMusicClubTests: XCTestCase {
    /// The groove is the club channel, times the page's say over the drops.
    func test_groove_followsClubAndShown() {
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.0, scroll: 0.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicGroove(club: 0.5, shown: 1.0, expand: 0.0, scroll: 0.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 0.0, expand: 0.0, scroll: 0.0), 0.0, accuracy: 1e-9)
    }

    /// The expanding photo brings the light back: gone between 5 % and 60 % of the expansion (`ProfileMorph.swift:955`).
    func test_groove_fadesAsPhotoOpens() {
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.05, scroll: 0.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.325, scroll: 0.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.6, scroll: 0.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 1.08, scroll: 0.0), 0.0, accuracy: 1e-9)
    }

    /// Scrolled until the drops are drawn in, the club is gone with them.
    func test_groove_fadesWithScrollToGone() {
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.0, scroll: profileGiftOrbitsGoneScroll * 0.5), 1.0, accuracy: 1e-9)
        XCTAssertEqual(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.0, scroll: profileGiftOrbitsGoneScroll), 0.0, accuracy: 1e-9)
        XCTAssertLessThan(profileMusicGroove(club: 1.0, shown: 1.0, expand: 0.0, scroll: profileGiftOrbitsGoneScroll * 0.8), 1.0)
    }

    /// Only a coloured profile goes night club; a standard one keeps the avatar's pulse only (ruling 1).
    func test_night_onlyColourful() {
        let look = ProfileLook.colorful(ProfileBackdropColors(center: ProfileRGB(r: 0.2, g: 0.4, b: 0.6), edge: ProfileRGB(r: 0.1, g: 0.2, b: 0.3), text: nil))
        XCTAssertEqual(profileMusicNight(groove: 0.7, look: look), 0.7, accuracy: 1e-9)
        XCTAssertEqual(profileMusicNight(groove: 0.7, look: .standard), 0.0, accuracy: 1e-9)
    }

    /// The drops glow neon in the club: `glow·(1 + 1.3·club) + 0.25·club` (F §2.7).
    func test_neonGlow() {
        XCTAssertEqual(profileClubNeonGlow(glow: 0.5, night: 0.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(profileClubNeonGlow(glow: 0.5, night: 1.0), 1.4, accuracy: 1e-9)
        XCTAssertEqual(profileClubNeonGlow(glow: 0.0, night: 1.0), 0.25, accuracy: 1e-9)
    }

    /// The avatar swells 5 % of the beat's ripple (`Club.swift:101-104`); none under Reduce Motion (spec §7).
    func test_avatarPulse() {
        XCTAssertEqual(profileAvatarPulseScale(ripple: 1.0, groove: 1.0, reduceMotion: false), 1.05, accuracy: 1e-9)
        XCTAssertEqual(profileAvatarPulseScale(ripple: -0.4, groove: 0.5, reduceMotion: false), 0.99, accuracy: 1e-9)
        XCTAssertEqual(profileAvatarPulseScale(ripple: 1.0, groove: 1.0, reduceMotion: true), 1.0, accuracy: 1e-9)
        XCTAssertEqual(profileAvatarPulseScale(ripple: 1.0, groove: 0.0, reduceMotion: false), 1.0, accuracy: 1e-9)
    }

    /// Under Reduce Motion the club is a steady dim: no beat's flash, no bass breathing (spec §7).
    func test_clubMusic_steadyUnderReduceMotion() {
        XCTAssertEqual(profileClubMusic(beat: 0.8, bass: 0.6, reduceMotion: false).beat, 0.8, accuracy: 1e-9)
        XCTAssertEqual(profileClubMusic(beat: 0.8, bass: 0.6, reduceMotion: false).bass, 0.6, accuracy: 1e-9)
        XCTAssertEqual(profileClubMusic(beat: 0.8, bass: 0.6, reduceMotion: true).beat, 0.0, accuracy: 1e-9)
        XCTAssertEqual(profileClubMusic(beat: 0.8, bass: 0.6, reduceMotion: true).bass, 0.0, accuracy: 1e-9)
    }

    /// Without gifts the beat flashes the backdrop's centre, mixed 30 % with white (`Club.swift:46`).
    func test_flashFallback() {
        let look = ProfileLook.colorful(ProfileBackdropColors(center: ProfileRGB(r: 0.0, g: 0.5, b: 1.0), edge: ProfileRGB(r: 0.0, g: 0.0, b: 0.0), text: nil))
        let fallback = profileClubFlashFallback(look: look)
        XCTAssertEqual(fallback.r, 0.3, accuracy: 1e-9)
        XCTAssertEqual(fallback.g, 0.65, accuracy: 1e-9)
        XCTAssertEqual(fallback.b, 1.0, accuracy: 1e-9)
        XCTAssertEqual(profileClubFlashFallback(look: .standard), ProfileRGB.white)
    }

    /// The club comes in over 0.9 s and leaves over 0.6 s, without a bounce (`ProfileApp.swift:319`).
    func test_clubSpringDurations() {
        XCTAssertEqual(profileMusicClubDuration(isOn: true), 0.9, accuracy: 1e-9)
        XCTAssertEqual(profileMusicClubDuration(isOn: false), 0.6, accuracy: 1e-9)
    }

    /// The cards and the tabs' islands take their colour from the backdrop under them: in the club, the backdrop as the
    /// club dims it (half at full night, without the bass's breathing), so they darken with it (the user's report of
    /// 2026-11-13: the portal background did not follow the club).
    func test_clubDimmed_backdropUnderTheCards() {
        let color = ProfileRGB(r: 0.6, g: 0.4, b: 0.2)
        XCTAssertEqual(profileClubDimmed(color, night: 0.0), color)
        let full = profileClubDimmed(color, night: 1.0)
        XCTAssertEqual(full.r, 0.3, accuracy: 1e-9)
        XCTAssertEqual(full.g, 0.2, accuracy: 1e-9)
        XCTAssertEqual(full.b, 0.1, accuracy: 1e-9)
        XCTAssertEqual(profileClubDimmed(color, night: 0.5).r, 0.45, accuracy: 1e-9)
    }
}
