import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import StoryContainerScreen
import PeerAvatarGalleryUI
import GalleryUI
import PeerInfoAvatarListNode

/// What the round avatar and the expanded photo present (slice 2c): the peer's stories, from the avatar or the photo's
/// story-set indicator, and the full-screen gallery. The screen view owns one and hands it the views each needs.
final class ProfileAvatarActions {
    private final class LoadingState {
        var isLoading = true
    }

    private let context: AccountContext
    weak var controller: ViewController?
    /// A story viewer is preloading: another request does nothing until it is pushed or found nothing to show.
    private var isOpeningStories = false
    private let storyProgressDisposable = MetaDisposable()
    private let galleryHiddenDisposable = MetaDisposable()

    init(context: AccountContext) {
        self.context = context
    }

    deinit {
        self.storyProgressDisposable.dispose()
        self.galleryHiddenDisposable.dispose()
    }

    /// Today's `openAvatarGallery` (`PeerInfoScreen.swift:6563-6596`) with slice 2c's Decision 4. From the expanded photo
    /// it opens on the shown page and closes onto it while the photo still shows that entry, else it fades; from the
    /// round avatar (where the photo does not fit) it fades. The photo stays as it is under it.
    /// `allPhotosRemoved`: the gallery's Delete removed the last photo (the list is empty), so the page closes the photo.
    func openGallery(peer: EnginePeer, list: PeerInfoAvatarListContainerNode?, fromExpandedPhoto: Bool, isPhotoExpanded: @escaping () -> Bool, allPhotosRemoved: @escaping () -> Void) {
        guard let controller = self.controller, let list, !list.galleryEntries.isEmpty else {
            return
        }
        let entries = list.galleryEntries
        let centralEntry = fromExpandedPhoto ? list.currentEntry : entries.first
        let gallery = AvatarGalleryController(context: self.context, peer: peer, sourceCorners: fromExpandedPhoto ? .none : .round, remoteEntries: Promise<[AvatarGalleryEntry]>(entries), skipInitial: true, centralEntryIndex: centralEntry.flatMap { entries.firstIndex(of: $0) }, replaceRootController: { _, _ in
        })
        if peer.id == self.context.account.peerId {
            // My Profile's gallery (slice 7b): a photo added from it, a removed one leaves the list.
            gallery.openAvatarSetup = { [weak controller] completion in
                if let profile = controller as? ProfileScreen {
                    profile.avatarSetup?.openFromGallery()
                } else if let settings = controller as? SettingsScreen {
                    // Settings v2's photo setup (today's Settings: `openAvatarForEditing(fromGallery: true)`).
                    settings.profileAvatarSetup?.openFromGallery()
                }
                completion()
            }
            gallery.removedEntry = { [weak list] entry in
                if let item = PeerInfoAvatarListItem(entry: entry), list?.deleteItem(item) == true {
                    // The last photo left: nothing remains to show expanded.
                    allPhotosRemoved()
                }
            }
        }
        if fromExpandedPhoto {
            // The page the gallery shows is hidden under it, as today's.
            self.galleryHiddenDisposable.set((gallery.hiddenMedia
            |> deliverOnMainQueue).startStrict(next: { [weak list] entry in
                list?.updateEntryIsHidden(entry: entry)
            }))
        }
        let arguments = AvatarGalleryControllerPresentationArguments(transitionArguments: { [weak list] entry in
            // By id: the gallery's own entries carry its index data and peer, so they are never `==` the list's.
            guard fromExpandedPhoto, isPhotoExpanded(), let list, list.currentEntry?.id == entry.id, let imageNode = list.currentItemNode?.imageNode else {
                return nil
            }
            return GalleryTransitionArguments(transitionNode: (imageNode, imageNode.bounds, { [weak imageNode] in
                return (imageNode?.view.snapshotContentTree(unhide: true), nil)
            }), addToTransitionSurface: { [weak list] view in
                list?.view.addSubview(view)
            })
        })
        controller.view.endEditing(true)
        if controller.navigationController != nil {
            controller.present(gallery, in: .window(.root), with: arguments)
        } else {
            // Off the screen (Settings v2 while another tab shows, the chat list's photo toast): the main window, as
            // today's (`PeerInfoScreen.swift:6594-6599`).
            gallery.presentationArguments = arguments
            self.context.sharedContext.mainWindow?.present(gallery, on: .root)
        }
    }

    /// Stories from the expanded photo's story-set indicator (today's `PeerInfoScreenOpenStories.swift:19-133`): the
    /// viewer flies from and back to the indicator, hidden meanwhile.
    func openStories(peerId: EnginePeer.Id, fromIndicatorOf list: PeerInfoAvatarListContainerNode) {
        self.openStories(peerId: peerId, source: { [weak list] in
            guard let (view, rect) = list?.expandedStorySetIndicatorTransitionView else {
                return nil
            }
            return (view, rect, view.bounds.height * 0.5)
        }, isAnchoredAtOrigin: true, setSourceHidden: { [weak list] hidden in
            list?.expandedStorySetIndicatorTransitionView?.0.isHidden = hidden
        }, setLoading: { _ in
        })
    }

    /// Today's `StoryContainerScreen.openPeerStories` (`OpenStories.swift:90-160`) on a view: the viewer flies from and
    /// back to `avatarView`, which is hidden meanwhile; `setLoading` spins the ring when the preload takes over 0.2 s
    /// (`AvatarNode.pushLoadingStatus`'s delay).
    func openStories(peerId: EnginePeer.Id, avatarView: UIView, setAvatarHidden: @escaping (Bool) -> Void, setLoading: @escaping (Bool) -> Void) {
        self.openStories(peerId: peerId, source: { [weak avatarView] in
            guard let avatarView else {
                return nil
            }
            return (avatarView, avatarView.bounds, avatarView.bounds.width * 0.5)
        }, isAnchoredAtOrigin: false, setSourceHidden: setAvatarHidden, setLoading: setLoading)
    }

    /// `source`: the view the viewer flies from and back to, the rect in it, and its corner radius.
    /// `isAnchoredAtOrigin`: the closing copy is anchored at its top left, not its centre. The story-set indicator's view
    /// is wider than its rect (room for three stories), so a centred copy would land left of it (today's indicator
    /// variant, `PeerInfoScreenOpenStories.swift:62-77`).
    private func openStories(peerId: EnginePeer.Id, source: @escaping () -> (UIView, CGRect, CGFloat)?, isAnchoredAtOrigin: Bool, setSourceHidden: @escaping (Bool) -> Void, setLoading: @escaping (Bool) -> Void) {
        guard !self.isOpeningStories, let controller = self.controller else {
            return
        }
        self.isOpeningStories = true
        StoryContainerScreen.openPeerStoriesCustom(
            context: self.context,
            peerId: peerId,
            isHidden: false,
            singlePeer: true,
            parentController: controller,
            transitionIn: {
                guard let (view, rect, cornerRadius) = source() else {
                    return nil
                }
                let transitionIn = StoryContainerScreen.TransitionIn(
                    sourceView: view,
                    sourceRect: rect,
                    sourceCornerRadius: cornerRadius,
                    sourceIsAvatar: false
                )
                setSourceHidden(true)
                return transitionIn
            },
            transitionOut: { _ in
                guard let (destinationView, rect, cornerRadius) = source() else {
                    // Nothing to fly back to: the source comes back at once.
                    setSourceHidden(false)
                    return nil
                }
                return StoryContainerScreen.TransitionOut(
                    destinationView: destinationView,
                    transitionView: StoryContainerScreen.TransitionView(
                        makeView: { [weak destinationView] in
                            let parentView = UIView()
                            if let copyView = destinationView?.snapshotContentTree(unhide: true) {
                                if isAnchoredAtOrigin {
                                    copyView.layer.anchorPoint = CGPoint()
                                }
                                parentView.addSubview(copyView)
                            }
                            return parentView
                        },
                        updateView: { copyView, state, transition in
                            guard let view = copyView.subviews.first else {
                                return
                            }
                            let size = state.sourceSize.interpolate(to: state.destinationSize, amount: state.progress)
                            transition.setPosition(view: view, position: isAnchoredAtOrigin ? CGPoint() : CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                            transition.setScale(view: view, scale: size.width / state.destinationSize.width)
                        },
                        insertCloneTransitionView: nil
                    ),
                    destinationRect: rect,
                    destinationCornerRadius: cornerRadius,
                    destinationIsAvatar: false,
                    completed: {
                        setSourceHidden(false)
                    }
                )
            },
            setFocusedItem: { _ in
            },
            setProgress: { [weak self] signal in
                guard let self else {
                    return
                }
                let loadingState = LoadingState()
                DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.2, execute: {
                    if loadingState.isLoading {
                        setLoading(true)
                    }
                })
                // The signal does the work (it preloads, then pushes the viewer) and completes either way.
                self.storyProgressDisposable.set(signal.start(completed: { [weak self] in
                    Queue.mainQueue().async {
                        loadingState.isLoading = false
                        setLoading(false)
                        self?.isOpeningStories = false
                    }
                }))
            }
        )
    }
}
