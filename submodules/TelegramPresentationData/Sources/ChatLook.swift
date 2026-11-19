import Foundation
import UIKit
import SwiftSignalKit

import TelegramCore
import TelegramUIPreferences
import Emoji

/// How a chat looks: its theme, its wallpaper and its bubbles' corners (whose `bubbleMode` a chat forced into the
/// bubble-free mode turns off).
public struct ChatLook {
    public var theme: PresentationTheme
    public var wallpaper: TelegramWallpaper
    public var bubbleCorners: PresentationChatBubbleCorners

    public init(theme: PresentationTheme, wallpaper: TelegramWallpaper, bubbleCorners: PresentationChatBubbleCorners) {
        self.theme = theme
        self.wallpaper = wallpaper
        self.bubbleCorners = bubbleCorners
    }
}

/// What a chat's look is worked out from (`resolveChatLook`).
public struct ChatLookInputs {
    /// The app's look: the presentation data's theme, chat wallpaper and bubble corners.
    public var base: ChatLook
    public var autoNightModeTriggered: Bool
    public var themeSettings: PresentationThemeSettings
    public var chatThemes: [TelegramTheme]
    /// The peer's chat theme (its cached data).
    public var chatTheme: ChatTheme?
    /// The peer's own wallpaper (its cached data), or the one uploading for it.
    public var chatWallpaper: TelegramWallpaper?
    /// The chat screen's theme picker previewing a theme; nil elsewhere.
    public var chatThemePreview: ChatTheme?
    /// The chat screen's theme picker previewing the other appearance; nil elsewhere.
    public var darkAppearancePreview: Bool?
    /// The account's own chat (Saved Messages) has no chat theme.
    public var isAccountPeer: Bool
    /// `chatForcesBubbleFreeMode`.
    public var forcesBubbleFreeMode: Bool
    public var forcedTheme: PresentationTheme?
    public var forcedWallpaper: TelegramWallpaper?

    public init(base: ChatLook, autoNightModeTriggered: Bool, themeSettings: PresentationThemeSettings, chatThemes: [TelegramTheme], chatTheme: ChatTheme?, chatWallpaper: TelegramWallpaper?, chatThemePreview: ChatTheme?, darkAppearancePreview: Bool?, isAccountPeer: Bool, forcesBubbleFreeMode: Bool, forcedTheme: PresentationTheme?, forcedWallpaper: TelegramWallpaper?) {
        self.base = base
        self.autoNightModeTriggered = autoNightModeTriggered
        self.themeSettings = themeSettings
        self.chatThemes = chatThemes
        self.chatTheme = chatTheme
        self.chatWallpaper = chatWallpaper
        self.chatThemePreview = chatThemePreview
        self.darkAppearancePreview = darkAppearancePreview
        self.isAccountPeer = isAccountPeer
        self.forcesBubbleFreeMode = forcesBubbleFreeMode
        self.forcedTheme = forcedTheme
        self.forcedWallpaper = forcedWallpaper
    }
}

/// A chat's look, with the chat theme it applied (after a preview; nil for the account's own chat) and the appearance
/// it was made for.
public struct ChatLookResolution {
    public var look: ChatLook
    public var chatTheme: ChatTheme?
    public var useDarkAppearance: Bool

    public init(look: ChatLook, chatTheme: ChatTheme?, useDarkAppearance: Bool) {
        self.look = look
        self.chatTheme = chatTheme
        self.useDarkAppearance = useDarkAppearance
    }
}

/// A chat forced into the bubble-free mode builds the mode's theme once per settings and appearance, so an update that
/// changes neither keeps the same theme object (a new one re-themes the whole chat). One per chat (or per profile).
public final class ChatLookCache {
    fileprivate let forcedBubbleFreeModeTheme = Atomic<(settings: PresentationThemeSettings, autoNightModeTriggered: Bool, theme: PresentationTheme)?>(value: nil)

    public init() {
    }
}

/// Chats always shown in the bubble-free mode, whatever Appearance ▸ Bubble Mode says: the bot 8597026276.
private let chatsForcedIntoBubbleFreeMode: Set<EnginePeer.Id> = [
    EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(8597026276))
]

/// Whether the chat with `peerId` is shown in the bubble-free mode even with Bubble Mode on.
public func chatForcesBubbleFreeMode(peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return false
    }
    return chatsForcedIntoBubbleFreeMode.contains(peerId)
}

/// `look` (Bubble Mode on) as the bubble-free mode shows a chat: in `theme`, with bubble-free corners, on the plain page.
private func bubbleFreeModeLook(_ look: ChatLook, theme: PresentationTheme) -> ChatLook {
    var corners = look.bubbleCorners
    corners.bubbleMode = false
    return ChatLook(theme: theme, wallpaper: bubblelessChatWallpaper(theme: theme), bubbleCorners: corners)
}

/// The chat screen's rule for a chat's theme and wallpaper: a chat theme (by emoji or a gift's), the chat's own
/// wallpaper, the bubble-free mode, forced values and the theme picker's previews. The chat screen and the profile's chat
/// tabs (`ProfileChatWallpaper`) both use it, so they cannot drift apart. Runs on the main queue: a theme it makes syncs
/// its resources for a second (`forceSync`).
public func resolveChatLook(_ inputs: ChatLookInputs, resources: ChatLookThemeResources, cache: ChatLookCache) -> ChatLookResolution {
    let mediaBox = resources.mediaBox
    let chatThemes = inputs.chatThemes
    let chatThemePreview = inputs.chatThemePreview
    let darkAppearancePreview = inputs.darkAppearancePreview

    var chatWallpaper = inputs.chatWallpaper

    var chatTheme = inputs.chatTheme
    if let chatThemePreview {
        if !chatThemePreview.isEmpty {
            if chatTheme?.id != chatThemePreview.id {
                chatWallpaper = nil
                chatTheme = chatThemePreview
            }
        } else {
            chatTheme = nil
        }
    }
    if inputs.isAccountPeer {
        chatTheme = nil
    }

    var look = inputs.base
    var themeSettings = inputs.themeSettings
    if inputs.forcesBubbleFreeMode && look.bubbleCorners.bubbleMode {
        // As with Bubble Mode off: the mode's own theme choice, the same auto-night trigger.
        themeSettings.chatBubbleSettings.bubbleMode = false
        let autoNightModeTriggered = inputs.autoNightModeTriggered
        let theme: PresentationTheme
        if let cached = cache.forcedBubbleFreeModeTheme.with({ $0 }), cached.settings == themeSettings, cached.autoNightModeTriggered == autoNightModeTriggered {
            theme = cached.theme
        } else {
            theme = makeBubblelessPresentationTheme(mediaBox: mediaBox, themeSettings: themeSettings, autoNightModeTriggered: autoNightModeTriggered)
            let _ = cache.forcedBubbleFreeModeTheme.swap((settings: themeSettings, autoNightModeTriggered: autoNightModeTriggered, theme: theme))
        }
        look = bubbleFreeModeLook(look, theme: theme)
    }
    let modeTheme = look.theme
    var useDarkAppearance = look.theme.overallDarkAppearance

    if let forcedTheme = inputs.forcedTheme {
        look.theme = forcedTheme
    } else {
        if let wallpaper = chatWallpaper, case let .emoticon(wallpaperEmoticon) = wallpaper, let theme = chatThemes.first(where: { $0.emoticon?.strippedEmoji == wallpaperEmoticon.strippedEmoji }) {
            let themeSettings: TelegramThemeSettings?
            if let matching = theme.settings?.first(where: { $0.baseTheme == look.theme.referenceTheme.baseTheme }) {
                themeSettings = matching
            } else {
                themeSettings = theme.settings?.first
            }
            if let themeWallpaper = themeSettings?.wallpaper {
                chatWallpaper = themeWallpaper
            }
        }
        if let chatTheme {
            switch chatTheme {
            case let .emoticon(emoticon):
                if let theme = chatThemes.first(where: { $0.emoticon?.strippedEmoji == emoticon.strippedEmoji }) {
                    if let darkAppearancePreview = darkAppearancePreview {
                        useDarkAppearance = darkAppearancePreview
                    }
                    if let theme = makePresentationTheme(cloudTheme: theme, dark: useDarkAppearance) {
                        theme.forceSync = true
                        look.theme = theme
                        look.wallpaper = theme.chat.defaultWallpaper

                        Queue.mainQueue().after(1.0, {
                            theme.forceSync = false
                        })
                    }
                }
            case .gift:
                if let darkAppearancePreview = darkAppearancePreview {
                    useDarkAppearance = darkAppearancePreview
                }
                if let theme = makePresentationTheme(chatTheme: chatTheme, dark: useDarkAppearance) {
                    theme.forceSync = true
                    look.theme = theme
                    look.wallpaper = theme.chat.defaultWallpaper

                    Queue.mainQueue().after(1.0, {
                        theme.forceSync = false
                    })
                }
            }
        } else if let darkAppearancePreview = darkAppearancePreview, !look.bubbleCorners.bubbleMode {
            // Without bubbles the preview is the bubble-free theme of the other appearance, already
            // recoloured; its page is set below.
            useDarkAppearance = darkAppearancePreview
            let previewTheme = makeBubblelessPresentationTheme(mediaBox: mediaBox, themeSettings: themeSettings, autoNightModeTriggered: darkAppearancePreview)
            previewTheme.forceSync = true
            Queue.mainQueue().after(1.0, {
                previewTheme.forceSync = false
            })
            look.theme = previewTheme
        } else if let darkAppearancePreview = darkAppearancePreview {
            useDarkAppearance = darkAppearancePreview
            let lightTheme: PresentationTheme
            let lightWallpaper: TelegramWallpaper

            let darkTheme: PresentationTheme
            let darkWallpaper: TelegramWallpaper

            if inputs.autoNightModeTriggered {
                darkTheme = look.theme
                darkWallpaper = look.wallpaper

                var currentColors = themeSettings.themeSpecificAccentColors[themeSettings.theme.index]
                if let colors = currentColors, colors.baseColor == .theme {
                    currentColors = nil
                }

                let themeSpecificWallpaper = (themeSettings.themeSpecificChatWallpapers[coloredThemeIndex(reference: themeSettings.theme, accentColor: currentColors)] ?? themeSettings.themeSpecificChatWallpapers[themeSettings.theme.index])

                if let themeSpecificWallpaper = themeSpecificWallpaper {
                    lightWallpaper = themeSpecificWallpaper
                } else {
                    let theme = makePresentationTheme(mediaBox: mediaBox, themeReference: themeSettings.theme, accentColor: currentColors?.color, bubbleColors: currentColors?.customBubbleColors ?? [], wallpaper: currentColors?.wallpaper, baseColor: currentColors?.baseColor, preview: true) ?? defaultPresentationTheme
                    lightWallpaper = theme.chat.defaultWallpaper
                }

                var preferredBaseTheme: TelegramBaseTheme?
                if let baseTheme = themeSettings.themePreferredBaseTheme[themeSettings.theme.index], [.classic, .day].contains(baseTheme) {
                    preferredBaseTheme = baseTheme
                }

                lightTheme = makePresentationTheme(mediaBox: mediaBox, themeReference: themeSettings.theme, baseTheme: preferredBaseTheme, accentColor: currentColors?.color, bubbleColors: currentColors?.customBubbleColors ?? [], wallpaper: currentColors?.wallpaper, baseColor: currentColors?.baseColor, serviceBackgroundColor: defaultServiceBackgroundColor) ?? defaultPresentationTheme
            } else {
                lightTheme = look.theme
                lightWallpaper = look.wallpaper

                let automaticTheme = themeSettings.automaticThemeSwitchSetting.theme
                let effectiveColors = themeSettings.themeSpecificAccentColors[automaticTheme.index]
                let themeSpecificWallpaper = (themeSettings.themeSpecificChatWallpapers[coloredThemeIndex(reference: automaticTheme, accentColor: effectiveColors)] ?? themeSettings.themeSpecificChatWallpapers[automaticTheme.index])

                var preferredBaseTheme: TelegramBaseTheme?
                if let baseTheme = themeSettings.themePreferredBaseTheme[automaticTheme.index], [.night, .tinted].contains(baseTheme) {
                    preferredBaseTheme = baseTheme
                } else {
                    preferredBaseTheme = .night
                }

                darkTheme = makePresentationTheme(mediaBox: mediaBox, themeReference: automaticTheme, baseTheme: preferredBaseTheme, accentColor: effectiveColors?.color, bubbleColors: effectiveColors?.customBubbleColors ?? [], wallpaper: effectiveColors?.wallpaper, baseColor: effectiveColors?.baseColor, serviceBackgroundColor: defaultServiceBackgroundColor) ?? defaultPresentationTheme

                if let themeSpecificWallpaper = themeSpecificWallpaper {
                    darkWallpaper = themeSpecificWallpaper
                } else {
                    switch lightWallpaper {
                    case .builtin, .color, .gradient:
                        darkWallpaper = darkTheme.chat.defaultWallpaper
                    case .file:
                        if lightWallpaper.isPattern {
                            darkWallpaper = darkTheme.chat.defaultWallpaper
                        } else {
                            darkWallpaper = lightWallpaper
                        }
                    default:
                        darkWallpaper = lightWallpaper
                    }
                }
            }

            if darkAppearancePreview {
                darkTheme.forceSync = true
                Queue.mainQueue().after(1.0, {
                    darkTheme.forceSync = false
                })
                look.theme = darkTheme
                look.wallpaper = darkWallpaper
            } else {
                lightTheme.forceSync = true
                Queue.mainQueue().after(1.0, {
                    lightTheme.forceSync = false
                })
                look.theme = lightTheme
                look.wallpaper = lightWallpaper
            }
        }
    }

    if let forcedWallpaper = inputs.forcedWallpaper {
        look.wallpaper = forcedWallpaper
    } else if !look.bubbleCorners.bubbleMode {
        // Without bubbles a chat's own wallpaper gives way to the plain page, and a chat theme is
        // recoloured for it (the mode's own theme already is; recolouring twice would shift its accent).
        if chatTheme != nil && look.theme !== modeTheme {
            look.theme = bubblelessPresentationTheme(look.theme)
        }
        look.wallpaper = bubblelessChatWallpaper(theme: look.theme)
    } else if let chatWallpaper {
        look.wallpaper = chatWallpaper
    }

    return ChatLookResolution(look: look, chatTheme: chatTheme, useDarkAppearance: useDarkAppearance)
}
