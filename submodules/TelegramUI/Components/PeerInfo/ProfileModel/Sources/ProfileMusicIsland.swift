import Foundation
import CoreGraphics

/// The music island's numbers (slice 8b, F §2.7, `Music.swift:506-549`).
public enum ProfileMusicIslandMetrics {
    public static let height: CGFloat = 24.0
    /// Its top below the status's centre.
    public static let belowStatus: CGFloat = 27.0
    /// How far it pushes the buttons and the cards down.
    public static let push: CGFloat = 40.0
    /// Side insets (the design's 24 looked empty, `Music.swift:521-523`).
    public static let inset: CGFloat = 14.0
    /// The bars' frame and the gap after it.
    public static let barsWidth: CGFloat = 8.0
    public static let barsGap: CGFloat = 8.0
    public static let fontSize: CGFloat = 12.0
}

/// The global music player as this page sees it.
public struct ProfileMusicSession: Equatable {
    /// The player plays this peer's saved music (its playlist is `.savedMusic` of this peer).
    public var isThisPeer: Bool
    public var isPlaying: Bool
    /// Seconds.
    public var position: Double
    public var duration: Double
    /// The playing track's file id.
    public var playingId: Int64?

    public init(isThisPeer: Bool, isPlaying: Bool, position: Double, duration: Double, playingId: Int64?) {
        self.isThisPeer = isThisPeer
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.playingId = playingId
    }
}

public enum ProfileMusicTapAction: Equatable {
    /// Play or pause this peer's session.
    case toggle
    /// Start this peer's saved music from its first track.
    case start
    case none
}

/// The island's tap (spec §2.8): play or pause this peer's music; anything else playing (or nothing) starts it; a tap
/// right after a scrub was the scrub's end.
public func profileMusicTapAction(session: ProfileMusicSession?, justScrubbed: Bool) -> ProfileMusicTapAction {
    if justScrubbed {
        return .none
    }
    if let session, session.isThisPeer {
        return .toggle
    }
    return .start
}

/// The position now, as a fraction of the track: the status's timestamp moved on by its rate since the status while
/// playing (`generationTimestamp` and `now` on one clock), within the track.
public func profileMusicFraction(timestamp: Double, isPlaying: Bool, generationTimestamp: Double, baseRate: Double, duration: Double, now: Double) -> Double {
    guard duration > 0.0, duration.isFinite else {
        return 0.0
    }
    var position = timestamp
    if isPlaying {
        position += (now - generationTimestamp) * baseRate
    }
    guard position.isFinite else {
        return 0.0
    }
    return min(max(position / duration, 0.0), 1.0)
}

/// The island's VoiceOver value: the position as "m:ss", so a ±15 s seek is heard; none without a finite duration.
public func profileMusicPositionText(fraction: Double, duration: Double) -> String? {
    guard duration > 0.0, duration.isFinite, fraction.isFinite else {
        return nil
    }
    let seconds = Int(min(max(fraction, 0.0), 1.0) * duration)
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

/// The scrub (F §2.7): the island is the whole track, so a drag across its width runs through the whole duration.
public func profileMusicSeek(startFraction: Double, translation: CGFloat, islandWidth: CGFloat, duration: Double) -> Double {
    let fraction = islandWidth > 0.0 ? startFraction + Double(translation / islandWidth) : startFraction
    return min(max(fraction, 0.0), 1.0) * max(duration, 0.0)
}

/// The three bars' heights (`Music.swift:705-715`): the ▶ glyph (12, 8, 4) while not playing; playing, the bass, the
/// beat with a little energy, and the energy on the beat's step; within 2…12 pt.
public func profileMusicBarTargets(isPlaying: Bool, bass: Double, beat: Double, energy: Double, step: Double) -> [CGFloat] {
    let rest: [Double] = [12.0, 8.0, 4.0]
    guard isPlaying else {
        return rest.map { CGFloat($0) }
    }
    let live = [
        4.0 + 8.0 * bass,
        4.0 + 8.0 * min(0.35 * energy + 0.8 * beat, 1.0),
        4.0 + 8.0 * energy * (0.55 + 0.45 * sin(Double.pi * step))
    ]
    return live.map { CGFloat(min(max($0, 2.0), 12.0)) }
}

/// Whether a new session changes the island's look (8b review I2): this peer's or not, playing or not, which track. The
/// position moves the fill alone; another peer's music shows as none.
public func profileMusicNeedsRelayout(from old: ProfileMusicSession?, to new: ProfileMusicSession?) -> Bool {
    func look(_ session: ProfileMusicSession?) -> ProfileMusicSession? {
        guard let session, session.isThisPeer else {
            return nil
        }
        return ProfileMusicSession(isThisPeer: true, isPlaying: session.isPlaying, position: 0.0, duration: 0.0, playingId: session.playingId)
    }
    return look(old) != look(new)
}
