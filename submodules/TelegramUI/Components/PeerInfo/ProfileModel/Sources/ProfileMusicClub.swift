import Foundation
import CoreGraphics

// The music's dance and the night club (slice 8c, F §2.7, §6.5): while this peer's analysed music plays, the club channel
// goes to 1 (in over 0.9 s, out over 0.6 s); the page's say turns it into the groove (every profile: the avatar's pulse,
// the drops' dance) and the night (a coloured profile only: the dim, the light pools, the dark glass, the neon).

/// How long the club channel takes to come in or leave, no bounce (`ProfileApp.swift:319`).
public func profileMusicClubDuration(isOn: Bool) -> Double {
    return isOn ? 0.9 : 0.6
}

/// How much the music is "in force" (`ProfileMorph.groove`, `ProfileMorph.swift:953-958`): the club channel, times the
/// drops' `shown` (edit mode, search, selection, the push), less as the photo expands (gone between 5 % and 60 %), and
/// less as the page scrolls the drops in (gone at their gone scroll, from half of it).
public func profileMusicGroove(club: CGFloat, shown: CGFloat, expand: CGFloat, scroll: CGFloat) -> CGFloat {
    typealias C = ProfileCurve
    let photo = C.smooth(C.ramp(min(max(expand, 0.0), 1.0), 0.05, 0.6))
    let gone = profileGiftOrbitsGoneScroll
    let scrolled = C.smooth(C.ramp(scroll, gone * 0.5, gone))
    return max(0.0, club) * min(max(shown, 0.0), 1.0) * (1.0 - photo) * (1.0 - scrolled)
}

/// How much the profile is in the night club (`ProfileMorph.night`): the groove on a coloured profile; a standard one is
/// never dimmed (ruling 1).
public func profileMusicNight(groove: CGFloat, look: ProfileLook) -> CGFloat {
    if case .colorful = look {
        return groove
    }
    return 0.0
}

/// A drop's inner light in the club: neon, `glow·(1 + 1.3·club) + 0.25·club` (F §2.7).
public func profileClubNeonGlow(glow: CGFloat, night: CGFloat) -> CGFloat {
    return glow * (1.0 + 1.3 * night) + 0.25 * night
}

/// The avatar's scale on the beat (`AvatarPulse.scale`, `Club.swift:101-104`): 5 % of the ripple at the avatar,
/// times the groove; still under Reduce Motion (spec §7).
public func profileAvatarPulseScale(ripple: Double, groove: CGFloat, reduceMotion: Bool) -> CGFloat {
    if reduceMotion || groove <= 0.001 {
        return 1.0
    }
    return 1.0 + CGFloat(0.05 * ripple) * groove
}

/// The music the club's light takes: the beat's flash and the bass's breathing; a steady dim under Reduce Motion
/// (spec §7).
public func profileClubMusic(beat: Double, bass: Double, reduceMotion: Bool) -> (beat: Double, bass: Double) {
    if reduceMotion {
        return (0.0, 0.0)
    }
    return (beat, bass)
}

/// The beat's flash without gifts: the backdrop's centre, 30 % towards white (`Club.swift:46`).
public func profileClubFlashFallback(look: ProfileLook) -> ProfileRGB {
    if case let .colorful(colors) = look {
        return ProfileRGB.mix(colors.center, ProfileRGB.white, 0.3)
    }
    return ProfileRGB.white
}

/// The backdrop under the cards and the tabs' islands in the club: as the club dims it, half at full night, without the
/// bass's breathing (their colours are re-sampled when the night moves, not every frame).
public func profileClubDimmed(_ color: ProfileRGB, night: CGFloat) -> ProfileRGB {
    if night <= 0.0 {
        return color
    }
    return ProfileRGB.mix(color, ProfileRGB(r: 0.0, g: 0.0, b: 0.0), 0.5 * min(night, 1.0))
}
