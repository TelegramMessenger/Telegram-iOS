import Foundation
import TelegramCore

/// Whether the ••• menu of a channel's or group's story offers "Live Settings". Only a live stream has settings to
/// edit (`displayLiveStreamSettings` opens them for the story's stream call, which a photo or video story has none
/// of), and only an admin who can post stories may change them.
func storyContextMenuOffersLiveSettings(media: EngineMedia, canPostStories: Bool) -> Bool {
    guard case .liveStream = media else {
        return false
    }
    return canPostStories
}
