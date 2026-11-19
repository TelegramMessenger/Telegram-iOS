import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import WallpaperBackgroundNode

/// The profile chat's look as its chat screen shows it (`resolveChatLook`), without the chat screen's previews: the
/// peer's chat theme and own wallpaper (or the one uploading), the app's theme settings and chat themes.
func profileChatLook(context: AccountContext, peerId: EnginePeer.Id, cache: ChatLookCache) -> Signal<ChatLookResolution, NoError> {
    let themeSettings = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.presentationThemeSettings])
    |> map { sharedData -> PresentationThemeSettings in
        return sharedData.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
    }
    // Every change of the peer's cached data emits here: only a new theme or wallpaper may re-theme the tabs (a chat
    // theme makes a new theme object each time; the chat screen de-duplicates its inputs as well; the final review's I3).
    let peerLook = context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Peer.ChatTheme(id: peerId),
        TelegramEngine.EngineData.Item.Peer.Wallpaper(id: peerId)
    )
    |> distinctUntilChanged(isEqual: { lhs, rhs in
        return lhs.0 == rhs.0 && lhs.1 == rhs.1
    })
    let uploadingWallpaper: Signal<TelegramWallpaper?, NoError> = context.account.pendingPeerMediaUploadManager.uploadingPeerMedia
    |> map { uploadingPeerMedia -> TelegramWallpaper? in
        if let item = uploadingPeerMedia[peerId], case let .wallpaper(wallpaper, _) = item.content {
            return wallpaper
        } else {
            return nil
        }
    }
    |> distinctUntilChanged
    let resources = ChatLookThemeResources(mediaBox: context.sharedContext.accountManager.mediaBox)
    let isAccountPeer = peerId == context.account.peerId
    let forcesBubbleFreeMode = chatForcesBubbleFreeMode(peerId: peerId)
    return combineLatest(
        queue: Queue.mainQueue(),
        context.sharedContext.presentationData,
        themeSettings,
        context.engine.themes.getChatThemes(accountManager: context.sharedContext.accountManager, onlyCached: true),
        peerLook,
        uploadingWallpaper
    )
    |> map { presentationData, themeSettings, chatThemes, peerLook, uploadingWallpaper -> ChatLookResolution in
        let (chatTheme, wallpaper) = peerLook
        return resolveChatLook(ChatLookInputs(
            base: ChatLook(theme: presentationData.theme, wallpaper: presentationData.chatWallpaper, bubbleCorners: presentationData.chatBubbleCorners),
            autoNightModeTriggered: presentationData.autoNightModeTriggered,
            themeSettings: themeSettings,
            chatThemes: chatThemes,
            chatTheme: chatTheme,
            chatWallpaper: uploadingWallpaper ?? wallpaper,
            chatThemePreview: nil,
            darkAppearancePreview: nil,
            isAccountPeer: isAccountPeer,
            forcesBubbleFreeMode: forcesBubbleFreeMode,
            forcedTheme: nil,
            forcedWallpaper: nil
        ), resources: resources, cache: cache)
    }
}

/// The chat tabs' wallpaper: the profile chat's own, one for
/// Saved and Polls, owned by the profile under its backdrop. Only the profile lays it out and sets its wallpaper and
/// bubble theme; the chat tabs make their bubble backgrounds from it and take its look (`external`).
final class ProfileChatWallpaper {
    /// What the profile places under its backdrop, fixed to the screen: the wallpaper inside a portal source, so a chat tab
    /// can show the part of it under its own area below the strip (`ChatExternalWallpaper.makeContentPortal`).
    let view: PortalSourceView
    let node: WallpaperBackgroundNode
    /// What the chat tabs are made with: `node` and the look, computed once and shared.
    let external: ChatExternalWallpaper

    /// The wallpaper shown now (nil until the first look): the edge under the bar takes its alpha from its kind.
    private(set) var wallpaper: TelegramWallpaper?

    private var lookDisposable: Disposable?
    private var hasLook = false

    init(context: AccountContext, peerId: EnginePeer.Id) {
        let node = createWallpaperBackgroundNode(context: context, forChatDisplay: true)
        node.isUserInteractionEnabled = false
        node.accessibilityElementsHidden = true
        self.node = node
        let view = PortalSourceView()
        view.isUserInteractionEnabled = false
        view.addSubview(node.view)
        self.view = view

        let look = Promise<ChatLookResolution>()
        look.set(profileChatLook(context: context, peerId: peerId, cache: ChatLookCache()))
        self.external = ChatExternalWallpaper(backgroundNode: node, look: look.get() |> map { $0.look }, makeContentPortal: { [weak view] in
            // At the wallpaper's own position: a tab shows the part of this one under it, wherever the tab is, so there
            // is one wallpaper fixed to the profile (the user, 2026-11-18: a copy that moved with the tab, while the
            // pinned tabs revealed this one, read as two wallpapers).
            guard let view, let portal = PortalView(matchPosition: true) else {
                return nil
            }
            view.addPortal(view: portal)
            return portal
        })

        self.lookDisposable = (look.get()
        |> deliverOnMainQueue).startStrict(next: { [weak self] resolution in
            guard let self else {
                return
            }
            self.wallpaper = resolution.look.wallpaper
            self.node.update(wallpaper: resolution.look.wallpaper, starGift: resolution.look.theme.starGift, animated: self.hasLook)
            self.node.updateBubbleTheme(bubbleTheme: resolution.look.theme, bubbleCorners: resolution.look.bubbleCorners)
            self.hasLook = true
        })
    }

    deinit {
        self.lookDisposable?.dispose()
    }

    /// The edge under the bar on a pinned chat tab, from the wallpaper as the chat screen's is: its alpha by the
    /// wallpaper's kind (`ChatControllerNode`'s `edgeEffectAlpha`).
    var edgeEffectAlpha: CGFloat {
        guard let wallpaper = self.wallpaper else {
            return 0.75
        }
        if case .image = wallpaper {
            return 0.7
        }
        return wallpaper.singleColor != nil ? 0.85 : 0.75
    }

    /// Lays the wallpaper out at `size` (the screen's). A message's context menu lifts its preview out of the tab: the
    /// bubbles' portal sources reach over the whole screen around the wallpaper, as an embedded chat's own did.
    func update(size: CGSize, transition: ContainedViewLayoutTransition) {
        let screenExtent = max(mainWindowScreenBounds.width, mainWindowScreenBounds.height)
        self.node.updateBubbleBackgroundSourceOutsets(UIEdgeInsets(top: screenExtent, left: screenExtent, bottom: screenExtent, right: screenExtent), transition: transition)
        transition.updateFrame(node: self.node, frame: CGRect(origin: CGPoint(), size: size))
        self.node.updateLayout(size: size, displayMode: .aspectFill, transition: transition)
    }
}
