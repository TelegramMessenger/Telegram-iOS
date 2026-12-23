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

/// The round avatar and the expanded photo's taps, the avatar's menu and gallery, the upload overlay and the stories'
/// ring (slices 2c, 3b).
extension ProfilePageCore {
    /// What the round avatar's tap does now (`profileAvatarTap`): stories first, the photo where it fits, the gallery
    /// where it does not.
    func avatarTap(scroll: CGFloat) -> ProfileAvatarTap? {
        // A media-only page's header is always collapsed: no stories, photo or gallery under it (slice 7a review I2).
        if self.snapshot?.isMediaOnly == true {
            return nil
        }
        // A topic's icon (slice 5d): its own tap, no photo, stories or upload.
        if let topic = self.snapshot?.group?.topic {
            return profileTopicAvatarTap(topic.icon)
        }
        let otherwise: ProfileAvatarTap?
        if self.isEditing {
            // Today's editing avatar opens the gallery (slice 3a, Decision 3): no stories, no expanding photo; an own
            // bot without photos opens its photo setup (slice 4b).
            otherwise = profileEditAvatarTap(hasPhotos: self.hasPhoto, canSetPhoto: (self.host?.pageCoreEditSetsOwnPhoto ?? false))
        } else {
            otherwise = profileAvatarTap(hasStories: self.storyRing != nil, hasPhoto: self.hasPhoto, fits: self.photoCanExpand, scroll: scroll)
        }
        return profileAvatarTapDuringUpload(isUploadingCustom: self.avatarUpload?.mode.showsUploadOnAvatar == true, otherwise: otherwise)
    }

    func avatarTapped() {
        guard let peerId = self.peerId else {
            return
        }
        switch self.avatarTap(scroll: self.pageScroller.offset) {
        case .openStories:
            self.avatarActions?.openStories(peerId: peerId, avatarView: self.headerView.avatarContainer, setAvatarHidden: { [weak self] hidden in
                guard let self else {
                    return
                }
                self.headerView.hidesAvatarForStories = hidden
                self.pageMotion.inputsChanged()
            }, setLoading: { [weak self] isLoading in
                guard let self, self.isLoadingStories != isLoading else {
                    return
                }
                self.isLoadingStories = isLoading
                self.host?.pageCoreNeedsUpdate(transition: .immediate)
            })
        case .expandPhoto:
            self.expandPhoto()
        case .openGallery:
            self.openGallery(fromExpandedPhoto: false)
        case .cancelUpload:
            self.controller?.avatarSetup?.cancelUpload()
        case .openPhotoSetup:
            self.controller?.pageCoreRoute(.setPeerPhoto, source: .none)
        case .openTopicIconPack:
            self.controller?.pageCoreRoute(.openTopicIconPack, source: .none)
        case nil:
            break
        }
    }

    /// The emoji markup of the photo the page shows (its photo list's current item, today's
    /// `avatarListNode.listContainerNode.currentItemNode?.item`), nil for a photo that is not an emoji avatar.
    func currentPhotoEmojiMarkup() -> TelegramMediaImage.EmojiMarkup? {
        if let item = self.photoView.listContainer?.currentItemNode?.item, case let .image(_, _, _, _, _, emojiMarkup) = item {
            return emojiMarkup
        }
        return nil
    }

    /// The round avatar's menu (today's `displayAvatarContextMenu`, `PeerInfoScreen.swift:2410-2444`): Report the
    /// profile photo or video, from the list's current item; none for a personal photo.
    func avatarMenuEntries() -> [ProfileMenuEntry] {
        // A topic's icon has no photo menu (slice 5d review I1).
        if self.snapshot?.group?.topic != nil {
            return []
        }
        var isPersonal = false
        var isVideo = false
        if let item = self.photoView.listContainer?.currentItemNode?.item, case let .image(_, representations, videoRepresentations, _, _, _) = item {
            isPersonal = representations.first?.representation.isPersonal == true
            isVideo = !videoRepresentations.isEmpty
        }
        return profileAvatarMenu(hasPhoto: self.hasPhoto, isPersonal: isPersonal, isVideo: isVideo, isOwnPhoto: (self.peer != nil && self.peer?.id == self.context?.account.peerId))
    }

    func updateAvatarHasMenu() {
        // A media-only page's avatar offers nothing, VoiceOver's More included (7a fix review minor 1).
        // A host without menus (Settings v2, as today's Settings: no avatar long press) offers none.
        self.headerView.avatarHasMenu = !self.isEditing && self.snapshot?.isMediaOnly != true && self.controller?.pageMenuPresenter != nil && !self.avatarMenuEntries().isEmpty
    }

    /// Today's `setupProfilePhotoUpload`: an expanded photo collapses at once and the page goes to the top; a custom
    /// photo then shows on the avatar (0.2 s ease-in-out), a suggestion does not (`profileAvatarUploadOverlay`).
    func avatarUploadStarted(image: UIImage, mode: ProfileAvatarEditMode) {
        if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
            self.collapsePhoto(animated: false)
        }
        self.pageScroller.haltMotion()
        self.pageScroller.setOffset(0.0)
        self.avatarUpload = (image, mode, nil)
        self.host?.pageCoreNeedsUpdate(transition: mode == .custom ? ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut)) : .immediate)
    }

    /// The picker's Delete (today's `deleteProfilePhoto(item)`, PIS:4813-4824): the main photo, which the request removes,
    /// leaves the list at once; when that empties the list, the photo closes and the page goes back to the top. (Today's
    /// drops the item shown when the picker opened, always the main one: the picker with Delete opens only collapsed.)
    func removeShownPhoto() {
        guard let list = self.photoView.listContainer, let item = list.galleryEntries.first.flatMap({ PeerInfoAvatarListItem(entry: $0) }) else {
            return
        }
        if list.deleteItem(item) {
            if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
                self.collapsePhoto(animated: false)
            }
            self.pageScroller.setOffset(0.0)
            self.host?.pageCoreNeedsUpdate(transition: .immediate)
        }
    }

    func avatarUploadProgressed(_ progress: ProfileAvatarUploadProgress) {
        guard self.avatarUpload != nil else {
            return
        }
        self.avatarUpload?.progress = progress
        self.applyAvatarUpload()
    }

    func avatarUploadEnded() {
        guard self.avatarUpload != nil else {
            return
        }
        self.avatarUpload = nil
        self.host?.pageCoreNeedsUpdate(transition: .immediate)
    }

    func applyAvatarUpload() {
        let upload = self.avatarUpload
        self.headerView.updateAvatarUpload(image: upload?.image, overlay: upload.flatMap { profileAvatarUploadOverlay(mode: $0.mode, progress: $0.progress, isEnded: false) })
    }

    /// The menu over today's gallery preview (`AvatarGalleryController`, loaded synchronously), from the avatar.
    func openAvatarMenu(sourceView: UIView, gesture: ContextGesture?) {
        let entries = self.avatarMenuEntries()
        guard let controller = self.controller, controller.pageMenuPresenter != nil, let context = self.context, let peer = self.peer, !entries.isEmpty else {
            gesture?.cancel()
            return
        }
        let gallery = AvatarGalleryController(context: context, peer: peer, remoteEntries: nil, replaceRootController: { _, _ in
        }, synchronousLoad: true)
        gallery.setHintWillBePresentedInPreviewingContext(true)
        controller.pageMenuPresenter?.present(.single(entries), tip: nil, anchor: .preview(controller: gallery, sourceView: sourceView, sourceRect: nil, passthroughTouches: false), gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: {
        })
    }

    func openGallery(fromExpandedPhoto: Bool) {
        guard let peer = self.peer else {
            return
        }
        self.avatarActions?.openGallery(peer: peer, list: self.photoView.listContainer, fromExpandedPhoto: fromExpandedPhoto, isPhotoExpanded: { [weak self] in
            return self?.isPhotoExpanded ?? false
        }, allPhotosRemoved: { [weak self] in
            self?.allPhotosRemoved()
        })
    }

    /// The gallery's Delete removed the last photo: an expanded photo closes at once, under the gallery, as the picker's
    /// Delete closes it (`removeShownPhoto`); the gallery then fades out instead of closing onto a photo that is gone.
    func allPhotosRemoved() {
        if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
            self.collapsePhoto(animated: false)
        }
        self.host?.pageCoreNeedsUpdate(transition: .immediate)
    }

    /// The expanded photo's story-set indicator's input (today's `storyParams`): the first three stories, the count,
    /// whether any is unseen; nil without stories.
    func photoStoryParams(peer: EnginePeer?) -> (peer: EnginePeer, items: [EngineStoryItem], count: Int, hasUnseen: Bool, hasUnseenPrivate: Bool)? {
        guard let peer, let state = self.storyListState, !state.items.isEmpty else {
            return nil
        }
        let items = state.items.prefix(3).compactMap { item -> EngineStoryItem? in
            switch item {
            case let .item(item):
                return item
            case .placeholder:
                return nil
            }
        }
        return (peer, items, state.items.count, state.hasUnseen, state.hasUnseenCloseFriends)
    }

    /// The peer's story list, once per screen, from the screen's initial data (users and channels, the peers today's
    /// subscribes for): its first state sets the ring for the first layout, and each later state sets the ring and
    /// relays out the page.
    func subscribeToStoriesIfNeeded(storyListContext listContext: PeerExpiringStoryListContext?, storyState: PeerExpiringStoryListContext.State?, isSelf: Bool) {
        guard self.storyListContext == nil, let storyListContext = listContext else {
            return
        }
        self.storyListContext = storyListContext
        if let storyState = storyState {
            self.applyStoryState(storyState, isSelf: isSelf)
        }
        self.storyListDisposable = (storyListContext.state
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self, state !== self.storyListState else {
                return
            }
            self.applyStoryState(state, isSelf: isSelf)
            // A given list replays its latest state at once, inside this layout, which reads it: a second update from
            // inside the first would trap.
            if self.host?.pageCoreShouldRelayOutNow() ?? true {
                self.host?.pageCoreNeedsUpdate(transition: .immediate)
            }
        })
    }

    func applyStoryState(_ state: PeerExpiringStoryListContext.State, isSelf: Bool) {
        self.storyListState = state
        // A topic's icon has no story ring (slice 5d).
        if self.controller?.pageThread != nil {
            self.storyRing = nil
            return
        }
        self.storyRing = profileStoryRing(itemIds: state.items.map(\.id), maxReadId: state.maxReadId, hasUnseenCloseFriends: state.hasUnseenCloseFriends, hasLiveItems: state.hasLiveItems, isSelf: isSelf)
    }

    /// The story camera returns into the avatar unless the photo is expanded (today's `storyCameraTransitionOut`).
    func avatarViewForStoryCamera() -> UIView? {
        return self.isPhotoExpanded ? nil : self.headerView.avatarContainer
    }
}
