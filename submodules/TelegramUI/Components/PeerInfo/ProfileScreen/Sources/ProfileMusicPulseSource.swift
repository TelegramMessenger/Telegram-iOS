import Foundation
import UIKit
import AVFoundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import UniversalMediaPlayer
import AudioFeatureExtraction
import ProfileMotion
import ProfileMusicAnalysis

/// The music's pulse for the page (slice 8c, spec §4.7, F §6.5): the frames of this peer's playing track as the global
/// player decodes it (`MediaManager.filteredMusicPlayerAudioFeatures`, on demand; the user's decision of 2026-11-13: no
/// second decode of the track), analysed as they come (`ProfileMusicLiveAnalysis`), sampled each frame at the player's
/// position less the output latency. Where the analysis knows nothing yet (the first seconds, just after a seek), no pulse:
/// no club, no dance.
final class ProfileMusicPulseSource {
    private let context: AccountContext
    private let live = ProfileMusicLiveAnalysis(framesPerSecond: 44100.0 / Double(AudioFeatureExtractor.hop))
    private let featuresDisposable = MetaDisposable()
    /// This peer's playing item, and the one the frames are subscribed for.
    private var item: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?
    private var subscribedItem: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?
    /// The page is on screen and the app active: only then are the frames subscribed to (the player then extracts nothing
    /// for it; the live beat review's M5: with the screen locked it went on).
    private var isActive = true
    private var isAppActive = UIApplication.shared.applicationState != .background
    /// The club holds while a fresh subscription catches up with the playhead (about 0.44 s): coming back to the page
    /// dipped the backdrop for that long (the live beat fix's review).
    private var holdUntil: Double = 0.0
    private var observers: [NSObjectProtocol] = []
    private var status: MediaPlayerStatus?
    private var isPlaying = false
    /// The analysis covered the position at the last step.
    private var isCovered = false
    /// How much the music is "on" (`Music.pulse`'s `level`): it eases in with a playing, analysed track and out after.
    private(set) var level: Double = 0.0
    /// Frames arrived: the page wakes its clock.
    var onAnalysis: (() -> Void)?
    /// The last frame's pulse (`step`), read by the orbits, the island's bars, the avatar and the club.
    private(set) var current: (orbit: ProfileOrbitPulse, music: ProfileMusicPulse) = (.silence, ProfileMusicPulse())

    init(context: AccountContext) {
        self.context = context
        let center = NotificationCenter.default
        self.observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.setAppActive(false)
        }))
        self.observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.setAppActive(true)
        }))
    }

    deinit {
        self.featuresDisposable.dispose()
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setAppActive(_ isAppActive: Bool) {
        if self.isAppActive != isAppActive {
            self.isAppActive = isAppActive
            self.updateSubscription()
        }
    }

    /// This peer's playing item and the player's status (nil: not this peer's music).
    func update(item: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?, isPlaying: Bool, status: MediaPlayerStatus?) {
        self.item = item
        self.isPlaying = isPlaying && item != nil
        self.status = status
        self.updateSubscription()
    }

    /// The page's visibility: off screen the frames are not asked for.
    func setActive(_ isActive: Bool) {
        if self.isActive != isActive {
            self.isActive = isActive
            self.updateSubscription()
        }
    }

    private func updateSubscription() {
        let wanted = self.isActive && self.isAppActive ? self.item : nil
        if let wanted, let subscribed = self.subscribedItem, wanted.playlistId.isEqual(to: subscribed.playlistId), wanted.itemId.isEqual(to: subscribed.itemId) {
            return
        }
        if wanted == nil && self.subscribedItem == nil {
            return
        }
        let isResuming = self.subscribedItem == nil && wanted != nil
        self.subscribedItem = wanted
        if isResuming && self.isPlaying && self.level > 0.5 {
            self.holdUntil = CACurrentMediaTime() + 1.0
        }
        // Another item, or frames that stopped coming: the analysis starts over with the next ones.
        self.live.reset()
        self.isCovered = false
        guard let wanted else {
            self.featuresDisposable.set(nil)
            return
        }
        self.featuresDisposable.set((self.context.sharedContext.mediaManager.filteredMusicPlayerAudioFeatures(accountId: self.context.account.id, playlistId: wanted.playlistId, itemId: wanted.itemId)
        |> deliverOnMainQueue).startStrict(next: { [weak self] frames in
            guard let self else {
                return
            }
            self.live.append(frames)
            self.onAnalysis?()
        }))
    }

    /// This peer's track has an analysis at the player's position (the last step's).
    var hasAnalysis: Bool {
        return self.isCovered
    }

    /// This peer's track plays and its analysis covers the position (or a fresh subscription is catching up): the club
    /// comes in, or stays.
    var isPlayingAnalysed: Bool {
        return self.isPlaying && (self.isCovered || CACurrentMediaTime() < self.holdUntil)
    }

    /// Whether the clock should keep running for the music: while this peer's track plays with its frames asked for (the
    /// clock is what sees the analysis reach the position: no status comes while it plays), or the level still easing.
    var needsFrames: Bool {
        return (self.isPlaying && self.subscribedItem != nil) || self.level > 0.001
    }

    /// The player's position now (seconds into the track), less the output latency: what the listener hears.
    private func position() -> Double? {
        guard let status = self.status else {
            return nil
        }
        var position = status.timestamp
        if case .playing = status.status {
            position += (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
        }
        return position - AVAudioSession.sharedInstance().outputLatency
    }

    /// The pulse this frame (`Music.pulse(at:)`, `Music.swift:250-275`): the level eases (τ 0.35 s) to 1 while this peer's
    /// analysed track plays, to 0 otherwise; the analysis is sampled at the player's position less the output latency.
    func step(dt: Double) -> (orbit: ProfileOrbitPulse, music: ProfileMusicPulse) {
        let sample = self.position().flatMap { self.live.sample(at: $0) }
        self.isCovered = sample != nil
        let target = self.isPlayingAnalysed ? 1.0 : 0.0
        self.level += (target - self.level) * (1.0 - exp(-min(max(dt, 0.0), 0.1) / 0.35))
        guard self.level > 0.001, let music = sample else {
            self.current = (.silence, ProfileMusicPulse())
            return self.current
        }
        let orbit = ProfileOrbitPulse(on: self.level, beat: music.beat, bass: music.bass, energy: music.energy, recent: music.recent.map { ProfileOrbitPulse.Hit(since: $0.since, accent: $0.accent) })
        self.current = (orbit, music)
        return self.current
    }
}
