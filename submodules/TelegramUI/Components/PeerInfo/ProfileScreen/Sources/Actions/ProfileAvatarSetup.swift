import Foundation
import UIKit
import AVFoundation
import Photos
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import AlertComponent
import MediaEditor
import MediaEditorScreen
import CameraScreen
import AvatarEditorScreen
import MapResourceToAvatarSizes
import UndoUI
import PeerAvatarGalleryUI
import PeerInfoData
import ProfileModel
import SSignalKit
import LegacyComponents
import LegacyMediaPickerUI

/// The avatar flows in edit mode: today's `openAvatarForEditing` for a contact's `.custom` and `.suggest` (slice 3b)
/// and an own bot's `.generic` (slice 4b) (`PeerInfoScreenAvatarSetup.swift:505-756`), its uploads (:830-1159), the
/// picker's removal (:758-828) and the Reset row (`PeerInfoScreen.swift:5552-5580`), ported (Decision 1). The page hears
/// an upload through the callbacks and draws it; the uploads outlive edit mode (Decision 4).
final class ProfileAvatarSetup: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    /// An upload began: the picked image and the flow (the page shows a custom one on the avatar).
    var onUploadStarted: ((_ image: UIImage, _ mode: ProfileAvatarEditMode) -> Void)?
    var onUploadProgress: ((ProfileAvatarUploadProgress) -> Void)?
    /// The upload, a removal or a reset ended, done or failed.
    var onUploadEnded: (() -> Void)?
    /// The picker's Delete confirmed: the page drops the shown photo from its list at once.
    var onPhotoRemoved: (() -> Void)?
    /// The emoji markup of the photo the page shows now (its photo list's current item), for an own bot's emoji editor.
    var currentEmojiMarkup: (() -> TelegramMediaImage.EmojiMarkup?)?

    private let updateAvatarDisposable = MetaDisposable()
    private var avatarPickerHolder: Any?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    deinit {
        self.updateAvatarDisposable.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .setCustomPhoto:
            self.openAvatarForEditing(mode: .custom)
        case .suggestPhoto:
            self.openAvatarForEditing(mode: .suggest)
        case .resetCustomPhoto:
            self.requestResetCustomPhoto()
        case .setPeerPhoto:
            self.openAvatarForEditing(mode: .generic)
        default:
            return false
        }
        return true
    }

    // MARK: - The picker and the editor

    /// The gallery's Set New Photo (today's `openAvatarForEditing(fromGallery: true)`): the picker without Delete.
    func openFromGallery() {
        self.openAvatarForEditing(mode: .generic, fromGallery: true)
    }

    /// Settings' public photo (today's `openAvatarForEditing(mode: .fallback)`, the Privacy screen's Set Public Photo).
    func openPublicPhotoSetup() {
        self.openAvatarForEditing(mode: .fallback)
    }

    /// Settings' public photo removed (today's `openAvatarRemoval(mode: .fallback)`): the alert, then `completion` and
    /// the removal.
    func openPublicPhotoRemoval(completion: @escaping () -> Void) {
        guard let peer = self.environment.userPeer else {
            return
        }
        self.openAvatarRemoval(peer: peer, mode: .fallback, completion: completion)
    }

    /// A photo another user suggested, accepted from the chat (today's `updateProfilePhoto(_:mode: .accept, ...)`).
    func acceptSuggestedPhoto(_ image: UIImage, uploadStatus: Promise<PeerInfoAvatarUploadStatus>?) {
        self.uploadPhoto(image, mode: .accept, uploadStatus: uploadStatus)
    }

    /// A suggested video (or emoji avatar's markup) accepted from the chat (today's `updateProfileVideo(... mode: .accept)`).
    func acceptSuggestedVideo(_ image: UIImage, video: MediaEditorScreenImpl.MediaResult.VideoResult?, values: MediaEditorValues?, markup: UploadPeerPhotoMarkup?, uploadStatus: Promise<PeerInfoAvatarUploadStatus>?) {
        self.uploadVideo(image, video: video, values: values, markup: markup, mode: .accept, uploadStatus: uploadStatus)
    }

    /// An accepted suggested photo or video opens the account's Settings from its toast (today's `parentController
    /// .openSettings(edit: false)`).
    var onAcceptedInfo: (() -> Void)?

    /// Today's `openAvatarForEditing(completedWithUploadingImage:)` for the account (the root controller's
    /// `openPhotoSetup`: the chat list's upload toast, the profile-photo link): the picker, then, once the editor finishes,
    /// `completedWithUploadingImage` with the picked image and its upload's status; the editor flies into the view it
    /// returns (the toast's avatar), else leaves without a fly-in.
    func openAccountPhotoSetup(completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?) {
        self.openAvatarForEditing(mode: .generic, completedWithUploadingImage: completedWithUploadingImage)
    }

    /// The peer's own photo uploaded without the picker (today's `updateProfilePhoto(_:)`, `.generic`).
    func uploadAccountPhoto(_ image: UIImage) {
        self.uploadPhoto(image, mode: .generic)
    }

    /// The peer's own video or emoji avatar uploaded without the picker (today's `updateProfileVideo(...)`, `.generic`).
    func uploadAccountVideo(_ image: UIImage, video: MediaEditorScreenImpl.MediaResult.VideoResult?, values: MediaEditorValues?, markup: UploadPeerPhotoMarkup?) {
        self.uploadVideo(image, video: video, values: values, markup: markup, mode: .generic)
    }

    private func openAvatarForEditing(mode: ProfileAvatarEditMode, fromGallery: Bool = false, completedWithUploadingImage: ((UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?)? = nil) {
        let environment = self.environment
        let context = environment.context
        guard !environment.presentAccountFrozenInfoIfNeeded(), let userPeer = environment.userPeer, let controller = environment.viewController else {
            return
        }
        // Today's guard (`canEditPeerInfo`): the peer's own photo for a bot the account owns, or a group whose info the
        // account may edit (slice 5c).
        if case .generic = mode {
            switch userPeer {
            case let .user(user):
                // The account's own photo (My Profile, slice 7b) or an own bot's.
                guard user.id == context.account.peerId || user.botInfo?.flags.contains(.canEdit) == true else {
                    return
                }
            case .legacyGroup, .channel:
                guard canEditPeerInfo(context: context, peer: userPeer, chatLocation: .peer(id: userPeer.id), threadData: environment.data?.threadData) else {
                    return
                }
            default:
                return
            }
        } else if mode == .fallback || mode == .accept {
            // The account's own (Settings v2): its public photo, an accepted suggestion.
            guard userPeer.id == context.account.peerId else {
                return
            }
        } else {
            // A contact's custom photo and a suggestion are a user's flows only (slice 5c review I1).
            guard case .user = userPeer else {
                return
            }
        }
        controller.view.endEditing(true)

        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: userPeer.id))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.presentPicker(peer: peer, mode: mode, fromGallery: fromGallery, completedWithUploadingImage: completedWithUploadingImage)
        })
    }

    private func presentPicker(peer: EnginePeer, mode: ProfileAvatarEditMode, fromGallery: Bool, completedWithUploadingImage: ((UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?)?) {
        let environment = self.environment
        let context = environment.context
        guard environment.viewController != nil else {
            return
        }
        let strings = environment.presentationData.strings

        let keyboardInputData = Promise<AvatarKeyboardInputData>()
        // Today's: a group's emoji set for any peer but a user.
        keyboardInputData.set(AvatarEditorScreen.inputData(context: context, isGroup: peer.id.namespace != Namespaces.Peer.CloudUser))

        let hasDeleteButton: Bool
        switch mode {
        case .custom:
            hasDeleteButton = profileAvatarPickerCanDelete(hasPersonalPhoto: peer.profileImageRepresentations.first?.isPersonal == true)
        case .suggest:
            hasDeleteButton = false
        case .generic:
            // Today's: with photos, and not from the gallery (`hasPhotos && !fromGallery`).
            hasDeleteButton = !peer.profileImageRepresentations.isEmpty && !fromGallery
        case .fallback:
            // Today's: while the account has a public photo.
            if let cachedData = environment.data?.cachedData as? CachedUserData, case let .known(photo) = cachedData.fallbackPhoto {
                hasDeleteButton = photo != nil
            } else {
                hasDeleteButton = false
            }
        case .accept:
            hasDeleteButton = false
        }

        // A contact's flows confirm the photo first (today's alert); an own bot's photo does not.
        let confirmation: (photoText: String, videoText: String, action: String)?
        switch mode {
        case .suggest:
            confirmation = (strings.UserInfo_SuggestPhoto_AlertPhotoText(peer.compactDisplayTitle).string, strings.UserInfo_SuggestPhoto_AlertVideoText(peer.compactDisplayTitle).string, strings.UserInfo_SuggestPhoto_AlertSuggest)
        case .custom:
            confirmation = (strings.UserInfo_SetCustomPhoto_AlertPhotoText(peer.compactDisplayTitle, peer.compactDisplayTitle).string, strings.UserInfo_SetCustomPhoto_AlertVideoText(peer.compactDisplayTitle, peer.compactDisplayTitle).string, strings.UserInfo_SetCustomPhoto_AlertSet)
        case .generic, .fallback, .accept:
            confirmation = nil
        }

        let parentController = (context.sharedContext.mainWindow?.viewController as? NavigationController)?.topViewController as? ViewController

        var dismissImpl: (() -> Void)?
        let (mainController, pickerHolder) = context.sharedContext.makeAvatarMediaPickerScreen(context: context, peerType: PeerType.getType(for: peer), getSourceRect: { return nil }, canDelete: hasDeleteButton, performDelete: { [weak self] in
            self?.openAvatarRemoval(peer: peer, mode: mode)
        }, completion: { [weak self, weak parentController] result, transitionView, transitionRect, transitionImage, fromCamera, transitionOut, cancelled in
            guard let self else {
                return
            }
            self.avatarPickerHolder = nil

            let subject: Signal<MediaEditorScreenImpl.Subject?, NoError>
            if let asset = result as? PHAsset {
                subject = .single(.asset(asset))
            } else if let image = result as? UIImage {
                subject = .single(.image(image: image, dimensions: PixelDimensions(image.size), additionalImage: nil, additionalImagePosition: .bottomRight, fromCamera: false))
            } else if let result = result as? Signal<CameraScreenImpl.Result, NoError> {
                subject = result
                |> map { value -> MediaEditorScreenImpl.Subject? in
                    switch value {
                    case .pendingImage:
                        return nil
                    case let .image(image):
                        return .image(image: image.image, dimensions: PixelDimensions(image.image.size), additionalImage: nil, additionalImagePosition: .topLeft, fromCamera: false)
                    case let .video(video):
                        return .video(videoPath: video.videoPath, thumbnail: video.coverImage, mirror: video.mirror, additionalVideoPath: nil, additionalThumbnail: nil, dimensions: video.dimensions, duration: video.duration, videoPositionChanges: [], additionalVideoPosition: .topLeft, fromCamera: false)
                    default:
                        return nil
                    }
                }
            } else {
                // The emoji avatar (today's: `.suggest` for a suggestion, else `.user`, a bot's too); an own bot's starts
                // from the emoji markup of the photo the page shows, as today's reads the header's current item (the
                // cached full photo is not updated after a change in this session).
                let markup = profileEmojiEditorStartsFromCurrentPhoto(mode: mode) ? self.currentEmojiMarkup?() : nil
                let editor = AvatarEditorScreen(context: context, inputData: keyboardInputData.get(), peerType: profileAvatarEditorPeerType(peer: peer, mode: mode), markup: markup)
                editor.imageCompletion = { [weak self] image, commit in
                    self?.uploadPhoto(image, mode: mode)
                    commit()
                }
                editor.videoCompletion = { [weak self] image, _, _, markup, commit in
                    self?.uploadVideo(image, video: nil, values: nil, markup: markup, mode: mode)
                    commit()
                }
                parentController?.push(editor)
                return
            }

            // The upload's status and the picked image, for `completedWithUploadingImage` (today's `uploadStatusPromise`,
            // `resultImage`).
            let uploadStatusPromise = Promise<PeerInfoAvatarUploadStatus>()
            var resultImage: UIImage?
            let clipStyle = profileAvatarClipStyle(peer: peer)
            let editorController = MediaEditorScreenImpl(
                context: context,
                mode: .avatarEditor(clipStyle: profileAvatarClipStyle(peer: peer)),
                subject: subject,
                transitionIn: fromCamera ? .camera : transitionView.flatMap({ .gallery(
                    MediaEditorScreenImpl.TransitionIn.GalleryTransitionIn(
                        sourceView: $0,
                        sourceRect: transitionRect,
                        sourceImage: transitionImage
                    )
                ) }),
                transitionOut: { finished, _ in
                    // No fly-in onto the avatar (Decision 3): a cancelled edit returns to the picker; a finished one flies
                    // only into the view `completedWithUploadingImage` gives (today's: the chat list's upload toast).
                    if !finished, let transitionView {
                        return MediaEditorScreenImpl.TransitionOut(
                            destinationView: transitionView,
                            destinationRect: transitionView.bounds,
                            destinationCornerRadius: 0.0
                        )
                    } else if finished, let completedWithUploadingImage, let resultImage, let transitionOutView = completedWithUploadingImage(resultImage, uploadStatusPromise.get()) {
                        transitionOutView.isHidden = true
                        let size = transitionOutView.bounds.size
                        return MediaEditorScreenImpl.TransitionOut(
                            destinationView: transitionOutView,
                            destinationRect: transitionOutView.bounds,
                            destinationCornerRadius: clipStyle == .round ? min(size.width, size.height) * 0.5 : min(size.width, size.height) * 0.25,
                            completion: { [weak transitionOutView] in
                                transitionOutView?.isHidden = false
                            }
                        )
                    }
                    return nil
                },
                willComplete: { [weak parentController] image, isVideo, commit, cancel in
                    if let image, let confirmation {
                        let alert = profilePhotoUpdateConfirmationController(context: context, peer: peer, image: image, text: isVideo ? confirmation.videoText : confirmation.photoText, doneTitle: confirmation.action, commit: {
                            commit()
                        }, onCancel: {
                            cancel()
                        })
                        parentController?.presentInGlobalOverlay(alert)
                    } else {
                        commit()
                    }
                },
                completion: { [weak self] results, commit in
                    guard let result = results.first else {
                        return
                    }
                    switch result.media {
                    case let .image(image, _):
                        resultImage = image
                        self?.uploadPhoto(image, mode: mode, uploadStatus: uploadStatusPromise)
                        commit({})
                    case let .video(video, coverImage, values, _, _):
                        if let coverImage {
                            resultImage = coverImage
                            self?.uploadVideo(coverImage, video: video, values: values, markup: nil, mode: mode, uploadStatus: uploadStatusPromise)
                        }
                        commit({})
                    default:
                        break
                    }
                    dismissImpl?()
                } as ([MediaEditorScreenImpl.Result], @escaping (@escaping () -> Void) -> Void) -> Void
            )
            editorController.cancelled = { _ in
                cancelled()
            }
            self.environment.push(editorController)
        }, dismissed: {
        })
        self.avatarPickerHolder = pickerHolder
        guard let mainController else {
            return
        }
        dismissImpl = { [weak mainController] in
            if let mainController, let navigationController = mainController.navigationController {
                let viewControllers = navigationController.viewControllers.filter { c in
                    return !(c is CameraScreen) && c !== mainController
                }
                navigationController.setViewControllers(viewControllers, animated: false)
            }
        }
        // The picker's alert (iPad, master's ad784c6ff0) is presented; the picker itself is pushed.
        if mainController is AlertScreen {
            if let topController = environment.navigationController?.topViewController as? ViewController {
                topController.present(mainController, in: .window(.root))
            } else {
                environment.present(mainController, in: .window(.root))
            }
        } else {
            mainController.navigationPresentation = .flatModal
            mainController.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
            // Through the environment: Settings v2 off the screen (the chat list's suggestion) pushes on the root.
            environment.push(mainController)
        }
    }

    /// The avatar's tap during an upload shown on it (today's): the upload stops and the avatar shows the photo it had.
    func cancelUpload() {
        self.updateAvatarDisposable.set(nil)
        self.onUploadEnded?()
    }

    /// An own bot's photo button during its upload (today's `requestOpenAvatarForEditing(confirm: true)`): an alert that
    /// cancels the upload (master's ad784c6ff0).
    func confirmCancelUpload() {
        let environment = self.environment
        let presentationData = environment.presentationData
        let alertController = AlertScreen(
            title: presentationData.strings.Avatar_CancelUploadConfirmation_Title,
            text: "",
            actions: [
                .init(title: presentationData.strings.Common_Cancel),
                .init(title: presentationData.strings.Settings_CancelUpload, type: .defaultDestructive, action: { [weak self] in
                    self?.cancelUpload()
                })
            ],
            updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
        )
        environment.viewController?.present(alertController, in: .window(.root), with: nil)
    }

    // MARK: - Removal and reset

    /// The picker's delete (today's `openAvatarRemoval`): a confirming alert (master's ad784c6ff0), then a contact's
    /// custom photo or an own bot's photo removed.
    private func openAvatarRemoval(peer: EnginePeer, mode: ProfileAvatarEditMode, completion: @escaping () -> Void = {}) {
        let environment = self.environment
        let presentationData = environment.presentationData
        let alertController = AlertScreen(
            title: presentationData.strings.Avatar_RemovePhotoConfirmation_Title,
            text: "",
            actions: [
                .init(title: presentationData.strings.Common_Cancel),
                .init(title: presentationData.strings.Settings_RemoveConfirmation, type: .defaultDestructive, action: { [weak self] in
                    completion()
                    if case .fallback = mode {
                        // The public photo: the shown photo stays (today's).
                        self?.removePublicPhoto()
                        return
                    }
                    // The shown photo leaves the list at once, as today's (`deleteProfilePhoto(item)`).
                    self?.onPhotoRemoved?()
                    if case .generic = mode {
                        self?.removePeerPhoto(peerId: peer.id)
                    } else {
                        self?.removeCustomPhoto(peerId: peer.id)
                    }
                })
            ],
            updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
        )
        (environment.viewController?.navigationController?.topViewController as? ViewController)?.present(alertController, in: .window(.root))
    }

    /// The Reset row (today's `resetCustomPhoto`): an alert, then the custom photo removed.
    private func requestResetCustomPhoto() {
        let environment = self.environment
        guard let peer = environment.userPeer else {
            return
        }
        let strings = environment.presentationData.strings
        environment.present(textAlertController(context: environment.context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: strings.UserInfo_ResetToOriginalAlertText(peer.compactDisplayTitle).string, actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.UserInfo_ResetToOriginalAlertReset, action: { [weak self] in
                self?.removeCustomPhoto(peerId: peer.id)
            })
        ]))
    }

    private func removeCustomPhoto(peerId: EnginePeer.Id) {
        let context = self.environment.context
        self.onUploadEnded?()
        self.updateAvatarDisposable.set((context.engine.contacts.updateContactPhoto(peerId: peerId, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom, mapResourceToAvatarSizes: { resource, representations in
            return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
        })
        |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
            self?.onUploadEnded?()
        }, error: { [weak self] _ in
            self?.onUploadEnded?()
        }))
    }

    /// The account's public photo removed (today's `removeFallbackPhoto(reference: nil)`).
    private func removePublicPhoto() {
        let context = self.environment.context
        self.updateAvatarDisposable.set(context.engine.accountData.removeFallbackPhoto(reference: nil).startStrict())
    }

    /// An own bot's photo removed (today's generic removal): the peer's photo set to none.
    private func removePeerPhoto(peerId: EnginePeer.Id) {
        let context = self.environment.context
        self.onUploadEnded?()
        self.updateAvatarDisposable.set((context.engine.peers.updatePeerPhoto(peerId: peerId, photo: nil, mapResourceToAvatarSizes: { resource, representations in
            return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
        })
        |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
            self?.onUploadEnded?()
        }, error: { [weak self] _ in
            self?.onUploadEnded?()
        }))
    }

    // MARK: - Uploads

    /// Today's `setupProfilePhotoUpload`: the JPEG stored as a local resource; the page is told (it collapses an expanded
    /// photo and scrolls to the top for both flows, and shows a custom upload on the avatar).
    private func setupUpload(image: UIImage, mode: ProfileAvatarEditMode, indefiniteProgress: Bool) -> LocalFileMediaResource? {
        guard let data = image.jpegData(compressionQuality: 0.6) else {
            return nil
        }
        let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
        self.environment.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
        self.onUploadStarted?(image, mode)
        if indefiniteProgress {
            self.onUploadProgress?(.indefinite)
        }
        return resource
    }

    /// The flow's upload: a contact's custom photo or suggestion (`updateContactPhoto`), or an own bot's photo
    /// (`updatePeerPhoto`, today's generic).
    private func photoUpdate(mode: ProfileAvatarEditMode, peerId: EnginePeer.Id, photo: LocalFileMediaResource, video: TelegramMediaResource?, videoStartTimestamp: Double?, markup: UploadPeerPhotoMarkup?) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
        let context = self.environment.context
        let mapSizes: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { resource, representations in
            return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
        }
        switch mode {
        case .fallback:
            // The account's public photo (today's `updateFallbackPhoto`).
            return context.engine.accountData.updateFallbackPhoto(resource: EngineMediaResource(photo), videoResource: video.flatMap(EngineMediaResource.init), videoStartTimestamp: videoStartTimestamp, markup: markup, mapResourceToAvatarSizes: mapSizes)
        case .accept:
            // An accepted suggestion is the account's photo (today's `updateAccountPhoto`).
            return context.engine.accountData.updateAccountPhoto(resource: EngineMediaResource(photo), videoResource: video.flatMap(EngineMediaResource.init), videoStartTimestamp: videoStartTimestamp, markup: markup, mapResourceToAvatarSizes: mapSizes)
        case .custom, .suggest:
            return context.engine.contacts.updateContactPhoto(peerId: peerId, resource: EngineMediaResource(photo), videoResource: video.flatMap(EngineMediaResource.init), videoStartTimestamp: videoStartTimestamp, markup: markup, mode: mode == .custom ? .custom : .suggest, mapResourceToAvatarSizes: mapSizes)
        case .generic:
            if peerId == context.account.peerId {
                // The account's (today's `updateAccountPhoto`, AS:867-876, :1082-1095).
                return context.engine.accountData.updateAccountPhoto(resource: EngineMediaResource(photo), videoResource: video.flatMap(EngineMediaResource.init), videoStartTimestamp: videoStartTimestamp, markup: markup, mapResourceToAvatarSizes: mapSizes)
            }
            var videoUpload: Signal<UploadedPeerPhotoData?, NoError>?
            if let video {
                videoUpload = context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(video)) |> map(Optional.init)
            }
            return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(photo)), video: videoUpload, videoStartTimestamp: videoStartTimestamp, markup: markup, mapResourceToAvatarSizes: mapSizes)
        }
    }

    /// A suggestion's, the public photo's and an accepted suggestion's cancellable overlay in the global overlay (today's
    /// `[.suggest, .fallback, .accept]`); `.custom` shows its progress on the avatar.
    private func presentStatusIfNeeded(mode: ProfileAvatarEditMode) -> (() -> Void)? {
        guard mode == .suggest || mode == .fallback || mode == .accept, self.environment.viewController != nil else {
            return nil
        }
        var dismissStatus: (() -> Void)?
        let statusController = OverlayStatusController(theme: self.environment.presentationData.theme, type: .loading(cancelled: { [weak self] in
            self?.updateAvatarDisposable.set(nil)
            self?.onUploadEnded?()
            dismissStatus?()
        }))
        dismissStatus = { [weak statusController] in
            statusController?.dismiss()
        }
        // Over the screen on top: the chat a suggestion was accepted in, while Settings v2 is off the screen.
        self.environment.presentInGlobalOverlay(statusController)
        return dismissStatus
    }

    private func uploadPhoto(_ image: UIImage, mode: ProfileAvatarEditMode, uploadStatus: Promise<PeerInfoAvatarUploadStatus>? = nil) {
        guard let peerId = (mode == .fallback || mode == .accept) ? self.environment.context.account.peerId : self.environment.userPeer?.id, let resource = self.setupUpload(image: image, mode: mode, indefiniteProgress: false) else {
            uploadStatus?.set(.single(.done))
            return
        }
        let signal = self.photoUpdate(mode: mode, peerId: peerId, photo: resource, video: nil, videoStartTimestamp: nil, markup: nil)
        let dismissStatus = self.presentStatusIfNeeded(mode: mode)
        self.updateAvatarDisposable.set((signal
        |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case .complete:
                uploadStatus?.set(.single(.done))
                dismissStatus?()
                self.onUploadEnded?()
                self.uploadCompleted(peerId: peerId, mode: mode, isVideo: false, image: image)
            case let .progress(value):
                uploadStatus?.set(.single(.progress(value)))
                self.onUploadProgress?(.value(CGFloat(value)))
            }
        }, error: { [weak self] _ in
            uploadStatus?.set(.single(.done))
            dismissStatus?()
            self?.onUploadEnded?()
        }))
    }

    private func uploadVideo(_ image: UIImage, video: MediaEditorScreenImpl.MediaResult.VideoResult?, values: MediaEditorValues?, markup: UploadPeerPhotoMarkup?, mode: ProfileAvatarEditMode, uploadStatus: Promise<PeerInfoAvatarUploadStatus>? = nil) {
        let context = self.environment.context
        let account = context.account
        var uploadVideo = true
        if markup != nil {
            if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["upload_markup_video"] as? Bool, value {
                uploadVideo = true
            } else {
                uploadVideo = false
            }
        }
        guard let peerId = (mode == .fallback || mode == .accept) ? context.account.peerId : self.environment.userPeer?.id, let photoResource = self.setupUpload(image: image, mode: mode, indefiniteProgress: !uploadVideo) else {
            uploadStatus?.set(.single(.done))
            return
        }
        var videoStartTimestamp: Double?
        if let values, let coverImageTimestamp = values.coverImageTimestamp, coverImageTimestamp > 0.0 {
            videoStartTimestamp = coverImageTimestamp - (values.videoTrimRange?.lowerBound ?? 0.0)
        }

        let videoResource: Signal<TelegramMediaResource?, UploadPeerPhotoError>
        if uploadVideo, let video, let values {
            var exportSubject: Signal<(MediaEditorVideoExport.Subject, Double), NoError>?
            switch video {
            case let .imageFile(path):
                if let image = UIImage(contentsOfFile: path) {
                    exportSubject = .single((.image(image: image), 3.0))
                }
            case let .videoFile(path):
                let asset = AVURLAsset(url: NSURL(fileURLWithPath: path) as URL)
                exportSubject = .single((.video(asset: asset, isStory: false), asset.duration.seconds))
            case let .asset(localIdentifier):
                exportSubject = Signal { subscriber in
                    let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                    if fetchResult.count == 0 {
                        subscriber.putCompletion()
                    } else {
                        let asset = fetchResult.object(at: 0)
                        if asset.mediaType == .video {
                            PHImageManager.default().requestAVAsset(forVideo: asset, options: nil) { avAsset, _, _ in
                                if let avAsset {
                                    subscriber.putNext((.video(asset: avAsset, isStory: true), avAsset.duration.seconds))
                                }
                                subscriber.putCompletion()
                            }
                        } else {
                            let options = PHImageRequestOptions()
                            options.deliveryMode = .highQualityFormat
                            PHImageManager.default().requestImage(for: asset, targetSize: PHImageManagerMaximumSize, contentMode: .default, options: options) { image, _ in
                                if let image {
                                    subscriber.putNext((.image(image: image), 3.0))
                                }
                                subscriber.putCompletion()
                            }
                        }
                    }
                    return EmptyDisposable
                }
            }
            if let exportSubject {
                videoResource = exportSubject
                |> castError(UploadPeerPhotoError.self)
                |> mapToSignal { [weak self] exportSubject, duration in
                    return Signal<TelegramMediaResource?, UploadPeerPhotoError> { [weak self] subscriber in
                        let configuration = recommendedVideoExportConfiguration(values: values, duration: duration, forceFullHd: true, frameRate: 60.0, isAvatar: true)
                        let tempFile = EngineTempBox.shared.tempFile(fileName: "video.mp4")
                        let videoExport = MediaEditorVideoExport(account: account, subject: exportSubject, configuration: configuration, outputPath: tempFile.path, textScale: 2.0)
                        let _ = (videoExport.status
                        |> deliverOnMainQueue).startStandalone(next: { [weak self] status in
                            switch status {
                            case .completed:
                                if let data = try? Data(contentsOf: URL(fileURLWithPath: tempFile.path), options: .mappedIfSafe) {
                                    let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                                    TelegramEngine(account: account).resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data, synchronous: true)
                                    subscriber.putNext(resource)
                                    subscriber.putCompletion()
                                } else {
                                    subscriber.putError(.generic)
                                }
                                EngineTempBox.shared.dispose(tempFile)
                            case let .progress(progress):
                                // Today's: the export is the first 45 % of the ring.
                                self?.onUploadProgress?(.value(CGFloat(progress * 0.45)))
                            case .failed:
                                // Final review: a failed export ends the upload (today's left its ring up).
                                EngineTempBox.shared.dispose(tempFile)
                                subscriber.putError(.generic)
                            default:
                                break
                            }
                        })
                        return EmptyDisposable
                    }
                }
            } else {
                videoResource = .single(nil)
            }
        } else {
            videoResource = .single(nil)
        }

        let dismissStatus = self.presentStatusIfNeeded(mode: mode)
        self.updateAvatarDisposable.set((videoResource
        |> mapToSignal { [weak self] videoResource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
            guard let self else {
                return .complete()
            }
            return self.photoUpdate(mode: mode, peerId: peerId, photo: photoResource, video: videoResource, videoStartTimestamp: videoStartTimestamp, markup: markup)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case .complete:
                uploadStatus?.set(.single(.done))
                dismissStatus?()
                self.onUploadEnded?()
                self.uploadCompleted(peerId: peerId, mode: mode, isVideo: true, image: image)
            case let .progress(value):
                uploadStatus?.set(.single(.progress(value)))
                self.onUploadProgress?(.value(CGFloat(0.45 + value * 0.55)))
            }
        }, error: { [weak self] _ in
            uploadStatus?.set(.single(.done))
            dismissStatus?()
            self?.onUploadEnded?()
        }, completed: { [weak self] in
            // An export that found nothing completes without uploading: the upload ends here too.
            uploadStatus?.set(.single(.done))
            dismissStatus?()
            self?.onUploadEnded?()
        }))
    }

    /// Today's completion: a custom photo's toast and the photo list refreshed; a suggestion opens the chat with the user
    /// (pushed over a secret chat's profile, whose chat is usually not on the stack); an own bot's photo, nothing.
    private func uploadCompleted(peerId: EnginePeer.Id, mode: ProfileAvatarEditMode, isVideo: Bool, image: UIImage) {
        let environment = self.environment
        let context = environment.context
        let onAcceptedInfo = self.onAcceptedInfo
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] peer in
            guard let environment, let peer else {
                return
            }
            let presentationData = environment.presentationData
            switch mode {
            case .custom:
                let text = isVideo ? presentationData.strings.UserInfo_SetCustomPhoto_SuccessVideoText(peer.compactDisplayTitle).string : presentationData.strings.UserInfo_SetCustomPhoto_SuccessPhotoText(peer.compactDisplayTitle).string
                environment.viewController?.present(UndoOverlayController(presentationData: presentationData, content: .invitedToVoiceChat(context: context, peer: peer, title: nil, text: text, action: nil, duration: 5), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
                let _ = (peerInfoProfilePhotosWithCache(context: context, peerId: peerId)
                |> ignoreValues).startStandalone()
            case .suggest:
                guard let navigationController = environment.navigationController else {
                    return
                }
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: peer.id == environment.chatPeerId ? .default : .always, completion: { _ in
                }))
            case .generic:
                break
            case .fallback:
                // Today's toast over the screen on top (the Privacy screen's).
                let top = (environment.navigationController?.topViewController as? ViewController) ?? environment.viewController
                let text = isVideo ? presentationData.strings.Privacy_ProfilePhoto_PublicVideoSuccess : presentationData.strings.Privacy_ProfilePhoto_PublicPhotoSuccess
                top?.present(UndoOverlayController(presentationData: presentationData, content: .image(image: image, title: nil, text: text, round: true, undoText: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
            case .accept:
                // Today's toast over the chat it was accepted from; its info opens Settings.
                let top = (environment.navigationController?.topViewController as? ViewController) ?? environment.viewController
                let title = isVideo ? presentationData.strings.Conversation_SuggestedVideoSuccess : presentationData.strings.Conversation_SuggestedPhotoSuccess
                let text = isVideo ? presentationData.strings.Conversation_SuggestedVideoSuccessText : presentationData.strings.Conversation_SuggestedPhotoSuccessText
                top?.present(UndoOverlayController(presentationData: presentationData, content: .image(image: image, title: title, text: text, round: true, undoText: nil), elevatedLayout: false, animateInAsReplacement: true, action: { action in
                    if case .info = action {
                        onAcceptedInfo?()
                    }
                    return false
                }), in: .current)
            }
        })
    }
}

/// Today's emoji editor's peer type (`PeerInfoScreenAvatarSetup.swift:614-626`): a suggestion's, a legacy group's, a
/// supergroup's or a forum's, a channel's, else a user's (an own bot's too).
private func profileAvatarEditorPeerType(peer: EnginePeer, mode: ProfileAvatarEditMode) -> AvatarEditorScreen.PeerType {
    if mode == .suggest {
        return .suggest
    }
    switch peer {
    case .legacyGroup:
        return .group
    case let .channel(channel):
        if case .group = channel.info {
            return channel.isForumOrMonoForum ? .forum : .group
        }
        return .channel
    default:
        return .user
    }
}

/// Today's editor clip (`mediaEditorAvatarClipStyle`, `:39-47`): a forum's photo is a rounded rect.
private func profileAvatarClipStyle(peer: EnginePeer) -> MediaEditorScreenImpl.AvatarClipStyle {
    if case let .channel(channel) = peer, channel.isForumOrMonoForum {
        return .roundedRect
    }
    return .round
}

// MARK: - The legacy editor's accepted video

extension ProfileAvatarSetup {
    /// A suggested video accepted through the legacy editor (today's `oldUpdateProfileVideo(_:asset:adjustments:mode:
    /// .accept)`, used while the v2 media editor is switched off): its emoji markup, the legacy conversion of the asset
    /// (or a still with animated painting rendered to a video), the cover as the photo, then the account's photo update.
    func acceptSuggestedLegacyVideo(_ image: UIImage, asset: Any?, adjustments: TGVideoEditAdjustments?) {
        let mode: ProfileAvatarEditMode = .accept
        let context = self.environment.context
        let account = context.account
        var markup: UploadPeerPhotoMarkup?
        if let fileId = adjustments?.documentId, let backgroundColors = adjustments?.colors as? [Int32], fileId != 0 {
            if let packId = adjustments?.stickerPackId, let accessHash = adjustments?.stickerPackAccessHash, packId != 0 {
                markup = .sticker(packReference: .id(id: packId, accessHash: accessHash), fileId: fileId, backgroundColors: backgroundColors)
            } else {
                markup = .emoji(fileId: fileId, backgroundColors: backgroundColors)
            }
        }
        var uploadVideo = true
        if markup != nil {
            if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["upload_markup_video"] as? Bool, value {
                uploadVideo = true
            } else {
                uploadVideo = false
            }
        }
        let peerId = context.account.peerId
        guard let photoResource = self.setupUpload(image: image, mode: mode, indefiniteProgress: !uploadVideo) else {
            return
        }
        var videoStartTimestamp: Double?
        if let adjustments, adjustments.videoStartValue > 0.0 {
            videoStartTimestamp = adjustments.videoStartValue - adjustments.trimStartValue
        }

        let videoResource: Signal<TelegramMediaResource?, UploadPeerPhotoError>
        if uploadVideo {
            videoResource = Signal<TelegramMediaResource?, UploadPeerPhotoError> { [weak self] subscriber in
                let entityRenderer: LegacyPaintEntityRenderer? = adjustments.flatMap { adjustments in
                    if let paintingData = adjustments.paintingData, paintingData.hasAnimation {
                        return LegacyPaintEntityRenderer(account: account, adjustments: adjustments)
                    } else {
                        return nil
                    }
                }
                let tempFile = EngineTempBox.shared.tempFile(fileName: "video.mp4")
                let uploadInterface = LegacyLiveUploadInterface(context: context)
                let signal: SSignal
                if let url = asset as? URL, url.absoluteString.hasSuffix(".jpg"), let data = try? Data(contentsOf: url, options: [.mappedRead]), let image = UIImage(data: data), let entityRenderer {
                    let durationSignal: SSignal = SSignal(generator: { subscriber in
                        let disposable = (entityRenderer.duration()).start(next: { duration in
                            subscriber.putNext(duration)
                            subscriber.putCompletion()
                        })
                        return SBlockDisposable(block: {
                            disposable.dispose()
                        })
                    })
                    signal = durationSignal.map(toSignal: { duration -> SSignal in
                        if let duration = duration as? Double {
                            return TGMediaVideoConverter.renderUIImage(image, duration: duration, adjustments: adjustments, path: tempFile.path, watcher: nil, entityRenderer: entityRenderer)!
                        } else {
                            return SSignal.single(nil)
                        }
                    })
                } else if let asset = asset as? AVAsset {
                    signal = TGMediaVideoConverter.convert(asset, adjustments: adjustments, path: tempFile.path, watcher: uploadInterface, entityRenderer: entityRenderer)!
                } else {
                    signal = SSignal.complete()
                }
                let signalDisposable = signal.start(next: { next in
                    if let result = next as? TGMediaVideoConversionResult {
                        if let image = result.coverImage, let data = image.jpegData(compressionQuality: 0.7) {
                            TelegramEngine(account: account).resources.storeResourceData(id: EngineMediaResource.Id(photoResource.id), data: data)
                        }
                        if let timestamp = videoStartTimestamp {
                            videoStartTimestamp = max(0.0, min(timestamp, result.duration - 0.05))
                        }
                        var value = stat()
                        if stat(result.fileURL.path, &value) == 0 {
                            if let data = try? Data(contentsOf: result.fileURL) {
                                let resource: TelegramMediaResource
                                if let liveUploadData = result.liveUploadData as? LegacyLiveUploadInterfaceResult {
                                    resource = LocalFileMediaResource(fileId: liveUploadData.id)
                                } else {
                                    resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                                }
                                TelegramEngine(account: account).resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data, synchronous: true)
                                subscriber.putNext(resource)
                                EngineTempBox.shared.dispose(tempFile)
                            }
                        }
                        subscriber.putCompletion()
                    } else if let progress = next as? NSNumber {
                        Queue.mainQueue().async {
                            // Today's: the conversion is the first 45 % of the ring.
                            self?.onUploadProgress?(.value(CGFloat(progress.floatValue * 0.45)))
                        }
                    }
                }, error: { _ in
                }, completed: nil)
                return ActionDisposable {
                    signalDisposable?.dispose()
                }
            }
        } else {
            videoResource = .single(nil)
        }

        let dismissStatus = self.presentStatusIfNeeded(mode: mode)
        self.updateAvatarDisposable.set((videoResource
        |> mapToSignal { [weak self] videoResource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
            guard let self else {
                return .complete()
            }
            return self.photoUpdate(mode: mode, peerId: peerId, photo: photoResource, video: videoResource, videoStartTimestamp: videoStartTimestamp, markup: markup)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case .complete:
                dismissStatus?()
                self.onUploadEnded?()
                self.uploadCompleted(peerId: peerId, mode: mode, isVideo: true, image: image)
            case let .progress(value):
                self.onUploadProgress?(.value(CGFloat(0.45 + value * 0.55)))
            }
        }, error: { [weak self] _ in
            dismissStatus?()
            self?.onUploadEnded?()
        }, completed: { [weak self] in
            dismissStatus?()
            self?.onUploadEnded?()
        }))
    }
}
