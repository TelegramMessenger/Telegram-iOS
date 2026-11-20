import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ContextUI
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import CoreList
import PeerAvatarGalleryUI
import PeerInfoAvatarListNode
import ProfileModel
import ProfileMotion
import ProfileMusicAnalysis

/// The music island, the balance pill, the club and the dance (slices 8b, 8c): one ticker on the page's clock steps the
/// pulse and the club channel and writes the dance's views; it never relayouts the page.
extension ProfilePageCore {
    /// The island and the pill go in the page's content above the host's anchor (the profile's action buttons), at the
    /// bottom without one.
    /// The host view's bounds: the club's light covers it, over the backdrop.
    var hostBounds: CGRect {
        return CGRect(origin: CGPoint(), size: self.host?.pageCoreBoundsSize ?? CGSize())
    }

    func insertIntoPageContent(_ view: UIView) {
        if let anchor = self.host?.pageCoreIslandAnchorView, anchor.superview === self.pageContentView {
            self.pageContentView.insertSubview(view, aboveSubview: anchor)
        } else {
            self.pageContentView.insertSubview(view, at: 0)
        }
    }

    /// The pulse source follows this peer's player: on every status and every page pass (the data's re-read
    /// notifies neither callback, 8c's advisor).
    func updateMusicPulse() {
        guard let context = self.context, let handler = self.controller?.musicHandler else {
            return
        }
        let pulse: ProfileMusicPulseSource
        if let current = self.musicPulse {
            pulse = current
        } else {
            if handler.playingItem == nil {
                return
            }
            pulse = ProfileMusicPulseSource(context: context)
            pulse.onAnalysis = { [weak self] in
                self?.wakeMusicTicker()
            }
            self.musicPulse = pulse
        }
        pulse.setActive(self.giftOrbitsVisible)
        pulse.update(item: handler.playingItem, isPlaying: handler.session?.isPlaying ?? false, status: handler.status)
        self.wakeMusicTicker()
    }

    var musicNeedsFrames: Bool {
        guard let pulse = self.musicPulse, self.giftOrbitsVisible else {
            return false
        }
        let target: CGFloat = pulse.isPlayingAnalysed ? 1.0 : 0.0
        return pulse.needsFrames || abs(self.club.value - target) > 0.001 || abs(self.club.velocity) > 0.001
    }

    func wakeMusicTicker() {
        guard self.musicNeedsFrames else {
            return
        }
        self.giftOrbits?.wakeForMusic()
        if let ticker = self.musicTicker {
            ticker.wake()
        } else {
            self.musicTicker = self.motion.addTicker { [weak self] dt in
                guard let self else {
                    return false
                }
                return self.stepMusic(dt)
            }
        }
    }

    func stepMusic(_ dt: Double) -> Bool {
        guard let pulse = self.musicPulse else {
            return false
        }
        let _ = pulse.step(dt: dt)
        let isOn = pulse.isPlayingAnalysed
        let target: CGFloat = isOn ? 1.0 : 0.0
        let omega = 2.0 * CGFloat.pi / CGFloat(profileMusicClubDuration(isOn: isOn))
        let step = CGFloat(min(max(dt, 0.0), ProfileMotion.maximumStep))
        self.club.velocity += (omega * omega * (target - self.club.value) - 2.0 * omega * self.club.velocity) * step
        self.club.value += self.club.velocity * step
        if abs(self.club.value - target) < 0.001 && abs(self.club.velocity) < 0.001 {
            self.club = (target, 0.0)
        }
        self.applyMusicDance(dt: dt)
        return self.musicNeedsFrames
    }

    /// The dance this frame (F §2.7, §6.5): the avatar's beat, the drops' neon, the club's light, the dark glass.
    func applyMusicDance(dt: Double) {
        guard let pulse = self.musicPulse else {
            return
        }
        let isSearching = self.isSearching
        let isHidden = self.isEditing || isSearching || self.isSelecting
        // Edit mode, search, selection and a loan fade the club over 0.2 s (a loan on closing would otherwise cut the
        // dim in one frame, 8c review M6); the avatar, which the loan takes, stops beating at once.
        let target: CGFloat = (isHidden || self.isLentToExpansion) ? 0.0 : 1.0
        let fade = CGFloat(min(max(dt, 0.0), 0.1) / 0.2)
        self.musicShown = self.musicShown < target ? min(target, self.musicShown + fade) : max(target, self.musicShown - fade)
        let expand = self.motion.value(.expand)
        let scroll = self.isEditing ? 0.0 : self.pageScroller.offset
        let groove = profileMusicGroove(club: self.club.value, shown: self.musicShown, expand: expand, scroll: scroll)
        self.musicGroove = groove
        let look = self.snapshot?.look ?? .standard
        let night = profileMusicNight(groove: groove, look: look)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let frame = pulse.current

        self.headerView.setAvatarBeat(self.isLentToExpansion ? 1.0 : profileAvatarPulseScale(ripple: frame.orbit.ripple(delay: 0.0), groove: groove, reduceMotion: reduceMotion))
        self.giftOrbits?.night = night

        if night > 0.001 && self.clubLightView == nil {
            let clubLightView = ProfileClubLightView(frame: self.hostBounds)
            self.backdropView.superview?.insertSubview(clubLightView, aboveSubview: self.backdropView)
            self.clubLightView = clubLightView
        }
        if let clubLightView = self.clubLightView {
            if clubLightView.frame != self.hostBounds {
                clubLightView.frame = self.hostBounds
            }
            // The drops' lights, from the orbits' screen-fixed containers to this view.
            var drops: [Float] = []
            if let orbits = self.giftOrbits {
                // The containers are screen-fixed at the page's origin (read without their model, which a baked
                // motion parks at its destination).
                let origin = self.pageScroller.convert(CGPoint(), to: clubLightView)
                drops = orbits.clubLights
                var index = 0
                while index + 6 < drops.count {
                    drops[index] += Float(origin.x)
                    drops[index + 1] += Float(origin.y)
                    index += 7
                }
            }
            if !self.isLentToExpansion, var input = self.headerView.restGeometry {
                // The avatar on screen at the page's state, from the collapse (a baked motion parks the avatar's
                // model at its destination): in content coordinates at the header's scroll, less the page's offset.
                let pageScroll = self.pageScroller.offset
                input.scroll = self.isEditing ? 0.0 : pageScroll
                let collapse = profileCollapse(input)
                self.clubAvatarCenter = self.pageScroller.convert(CGPoint(x: collapse.avatarCenter.x, y: collapse.avatarCenter.y + input.scroll - pageScroll), to: clubLightView)
                self.clubAvatarRadius = max(0.0, collapse.avatarRadius)
            }
            let center = self.clubAvatarCenter
            // `pulse.on` scales the beat and the bass (`Club.swift:52-53`): the flash eases in with the music.
            let music = profileClubMusic(beat: frame.orbit.on * frame.orbit.beat, bass: frame.orbit.on * frame.orbit.bass, reduceMotion: reduceMotion)
            let parameters = ProfileClubLightView.Parameters(
                avatarCenter: center,
                avatarRadius: self.clubAvatarRadius,
                club: night,
                beat: CGFloat(music.beat),
                bass: CGFloat(music.bass),
                fallback: UIColor(profileClubFlashFallback(look: look)),
                drops: drops
            )
            clubLightView.update(parameters)
        }

        // The cards and the tabs' islands (their portal's source) take their colour from the backdrop under them: as the
        // club dims it, re-sampled when the night moves (the user's report of 2026-11-13).
        if abs(night - self.clubCardNight.value) >= 0.01 || (night == 0.0 && self.clubCardNight.value != 0.0) {
            self.clubCardNight.value = night
            self.resampleCardBackgrounds(scroll: self.lastCardResampleScroll, force: true)
            if let colorAtScreenY = self.cardColorAtScreenY, case .colorful = look {
                let steps = 24
                let locations = (0 ... steps).map { ProfileGradient.edgeY * CGFloat($0) / CGFloat(steps) }
                self.host?.pageCoreUpdateIslandSource(look: look, colors: locations.map(colorAtScreenY), locations: locations)
            }
        }

        // The glass (the buttons, the island, the bar's keys) stays as it is: the club changes the lighting too little
        // for the glass to follow it (the user's decision of 2026-11-13).
    }

    /// This peer's player moved on without the island's look changing (a tick, a seek): the island alone.
    func musicStatusChanged() {
        self.updateMusicPulse()
        guard let island = self.musicIslandView, let handler = self.controller?.musicHandler else {
            return
        }
        island.updateStatus(session: handler.session, status: handler.status)
    }

    /// A track's island text (P §2.1, today's): the title or the file's name or "Unknown Track"; the performer or
    /// "Unknown Artist".
    static func musicContent(_ file: TelegramMediaFile, strings: PresentationStrings) -> ProfileMusicIslandView.Content {
        var title: String?
        var artist = strings.MediaPlayer_UnknownArtist
        for attribute in file.attributes {
            if case let .Audio(_, _, audioTitle, performer, _) = attribute {
                title = audioTitle
                if let performer, !performer.isEmpty {
                    artist = performer
                }
                break
            }
        }
        if title?.isEmpty ?? true {
            title = file.fileName ?? strings.MediaPlayer_UnknownTrack
        }
        return ProfileMusicIslandView.Content(title: title ?? strings.MediaPlayer_UnknownTrack, artist: artist)
    }

    /// The balance pill (a wallet's): the page's, beside the music island in its row and on its glass, tinted by the header's colour
    /// at its height on a coloured profile. It rides the page as the island does, not the status (the user,
    /// 2026-11-16: they are independent).
    func updateBalancePill(frame: CGRect?, balance: (content: ProfileHeaderPillView.Content, accessibilityLabel: String)?, gradient: ProfileGradient?, isDark: Bool, transition: ComponentTransition) {
        guard let frame, let balance else {
            if let view = self.balancePillView {
                self.balancePillView = nil
                view.removeFromSuperview()
            }
            return
        }
        let view: ProfileHeaderPillView
        var pillTransition = transition
        if let current = self.balancePillView {
            view = current
        } else {
            view = ProfileHeaderPillView(frame: frame)
            view.action = { [weak self, weak view] in
                guard let self, let view else {
                    return
                }
                self.controller?.pageCoreRoute(.openWallet, source: .row("balance", view))
            }
            if let island = self.musicIslandView, island.superview === self.pageContentView {
                self.pageContentView.insertSubview(view, aboveSubview: island)
            } else {
                self.insertIntoPageContent(view)
            }
            self.balancePillView = view
            pillTransition = .immediate
        }
        let tint = gradient.map { UIColor($0.color(atY: frame.midY)).withAlphaComponent(0.55) }
        view.update(content: balance.content, style: ProfileHeaderPillView.balanceStyle, background: .glass(tint: tint, isDark: isDark), accessibilityLabel: balance.accessibilityLabel, transition: pillTransition)
        pillTransition.setFrame(view: view, frame: frame)
    }

    /// The music island (slice 8b, F §2.7): its glass tinted by the header's colour at its height on a coloured
    /// profile, the buttons' ink, the progress's light (`Music.swift:525-536`).
    func updateMusicIsland(frame: CGRect?, content: ProfileMusicIslandView.Content?, gradient: ProfileGradient?, ink: UIColor, theme: PresentationTheme, strings: PresentationStrings, transition: ComponentTransition) {
        self.updateMusicPulse()
        guard let frame, let content, let handler = self.controller?.musicHandler else {
            if let island = self.musicIslandView {
                self.musicIslandView = nil
                // Today's strip leaves with a 0.2 s fade (P §2.2).
                island.isUserInteractionEnabled = false
                self.departingMusicIslandView = island
                // Each fade has its own generation: an interrupted fade's completion that arrives late cannot end a
                // later one (the wave's review).
                self.musicIslandFadeGeneration += 1
                let generation = self.musicIslandFadeGeneration
                UIView.animate(withDuration: 0.2, animations: {
                    island.alpha = 0.0
                }, completion: { [weak self, weak island] _ in
                    // Removed only while still leaving: one that came back meanwhile is the page's island again.
                    guard let self, let island, self.departingMusicIslandView === island, self.musicIslandFadeGeneration == generation else {
                        return
                    }
                    self.departingMusicIslandView = nil
                    island.removeFromSuperview()
                })
            }
            return
        }
        var islandTransition = transition
        let island: ProfileMusicIslandView
        if let current = self.musicIslandView {
            island = current
        } else if let departing = self.departingMusicIslandView {
            // An island coming back during the previous one's fade-out is that one, fading back in from where its fade
            // stands: two islands showed for that moment (8b review).
            self.departingMusicIslandView = nil
            self.musicIslandFadeGeneration += 1
            island = departing
            self.musicIslandView = island
            island.isUserInteractionEnabled = true
            islandTransition = .immediate
            UIView.animate(withDuration: 0.2, delay: 0.0, options: [.beginFromCurrentState], animations: {
                island.alpha = 1.0
            })
        } else {
            island = ProfileMusicIslandView(frame: frame)
            island.pagePanGestureRecognizer = self.pageScroller.panGestureRecognizer
            island.onTap = { [weak handler] justScrubbed in
                handler?.tap(justScrubbed: justScrubbed)
            }
            island.onSeek = { [weak handler] seconds in
                handler?.seek(to: seconds)
            }
            island.onMenu = { [weak self, weak handler, weak island] view in
                guard let self, let presentationData = self.presentationData else {
                    return
                }
                // The island's glass: the menu morphs out of it.
                handler?.openMenu(sourceView: island?.menuSourceView ?? view, presentationData: presentationData)
            }
            island.onShowPlaylist = { [weak handler] in
                handler?.openPlaylist()
            }
            // The bars follow the analysed music (slice 8c); 8b's placeholder without an analysis.
            island.pulseProvider = { [weak self] in
                guard let pulse = self?.musicPulse, pulse.hasAnalysis else {
                    return nil
                }
                return pulse.current.music
            }
            self.insertIntoPageContent(island)
            self.musicIslandView = island
            islandTransition = .immediate
            // Today's strip arrives with a 0.2 s fade at its place (P §2.2), by a data update too.
            if !transition.animation.isImmediate || self.contentShiftSnapshot != nil {
                island.alpha = 0.0
                UIView.animate(withDuration: 0.2, animations: {
                    island.alpha = 1.0
                })
            }
        }
        island.showPlaylistLabel = strings.Profile_Music_ShowPlaylist
        island.playLabel = strings.VoiceOver_Media_PlaybackPlay
        island.pauseLabel = strings.VoiceOver_Media_PlaybackPause
        let fill: UIColor
        var tint: UIColor?
        if let gradient {
            let color = UIColor(gradient.color(atY: frame.midY))
            tint = color.withAlphaComponent(0.55)
            var hue: CGFloat = 0.0
            var saturation: CGFloat = 0.0
            var brightness: CGFloat = 0.0
            var alpha: CGFloat = 0.0
            color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            fill = UIColor(hue: hue, saturation: min(saturation * 1.15, 1.0), brightness: 1.0, alpha: 0.4)
        } else {
            fill = theme.list.itemAccentColor.withAlphaComponent(theme.overallDarkAppearance ? 0.4 : 0.22)
        }
        islandTransition.setFrame(view: island, frame: frame)
        island.update(size: frame.size, content: content, style: ProfileMusicIslandView.Style(ink: ink, tint: tint, isDark: theme.overallDarkAppearance, fill: fill), session: handler.session, status: handler.status, transition: islandTransition)
    }

    func setGiftOrbitsVisible(_ visible: Bool) {
        self.giftOrbitsVisible = visible
        self.giftOrbits?.isPageVisible = visible
        // Off screen the player's frames are not asked for.
        self.musicPulse?.setActive(visible)
        if visible {
            self.wakeMusicTicker()
        }
    }
}
