import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TooltipUI
import ShareWithPeersScreen
import StatisticsUI
import ProfileModel

/// The bar's Post Story (slice 5b, M §2): today's `openPostStory` for a group (`PeerInfoScreen.swift:4952-5103`, the
/// non-bot branch): the frozen check, then the upload availability: available opens the story camera for the group from
/// the key, returning to the avatar unless the photo is expanded; a boost requirement opens the boost levels; a posting
/// limit shows today's Premium tooltip under the key.
final class ProfileStoryPostHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let availabilityDisposable = MetaDisposable()
    private var hapticFeedback: HapticFeedback?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    deinit {
        self.availabilityDisposable.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        guard case .postStory = action else {
            return false
        }
        var sourceView: UIView?
        if case let .barKey(view, _) = source {
            sourceView = view
        }
        self.openPostStory(sourceView: sourceView ?? self.environment.controller?.barKeys.view(for: .postStory))
        return true
    }

    private func openPostStory(sourceView: UIView?) {
        let environment = self.environment
        let context = environment.context
        guard !environment.presentAccountFrozenInfoIfNeeded(), let peerId = environment.data?.peer?.id else {
            return
        }
        self.availabilityDisposable.set((context.engine.messages.checkStoriesUploadAvailability(target: .peer(peerId))
        |> deliverOnMainQueue).startStrict(next: { [weak self] status in
            guard let self else {
                return
            }
            switch status {
            case .available:
                self.openCamera(peerId: peerId)
            case .channelBoostRequired:
                self.openBoostLevels(peerId: peerId)
            case .premiumRequired, .monthlyLimit, .weeklyLimit, .expiringLimit:
                self.showLimitTooltip(sourceView: sourceView)
            default:
                break
            }
        }))
    }

    private func openCamera(peerId: EnginePeer.Id) {
        let context = self.environment.context
        var cameraTransitionIn: StoryCameraTransitionIn?
        if let keyView = self.environment.controller?.barKeys.view(for: .postStory) {
            cameraTransitionIn = StoryCameraTransitionIn(
                sourceView: keyView,
                sourceRect: keyView.bounds,
                sourceCornerRadius: keyView.bounds.height * 0.5,
                useFillAnimation: false
            )
        }
        guard let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface else {
            return
        }
        let coordinator = rootController.openStoryCamera(mode: .photo, customTarget: peerId == context.account.peerId ? nil : .peer(peerId), resumeLiveStream: false, transitionIn: cameraTransitionIn, transitionedIn: {}, transitionOut: { [weak controller = self.environment.controller] _, _ in
            // Today's: back into the avatar unless the photo is expanded.
            guard let avatarView = controller?.avatarViewForStoryCamera() else {
                return nil
            }
            return StoryCameraTransitionOut(
                destinationView: avatarView,
                destinationRect: avatarView.bounds,
                destinationCornerRadius: avatarView.bounds.height * 0.5
            )
        })
        coordinator?.animateIn()
    }

    private func openBoostLevels(peerId: EnginePeer.Id) {
        let context = self.environment.context
        self.availabilityDisposable.set(combineLatest(
            queue: Queue.mainQueue(),
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),
            context.engine.peers.getChannelBoostStatus(peerId: peerId),
            context.engine.peers.getMyBoostStatus()
        ).startStrict(next: { [weak self] peer, boostStatus, myBoostStatus in
            guard let self, let peer, let boostStatus, let myBoostStatus else {
                return
            }
            let environment = self.environment
            if let navigationController = environment.navigationController {
                if let previousController = navigationController.viewControllers.last as? ShareWithPeersScreen {
                    previousController.dismiss()
                }
                let controller = context.sharedContext.makePremiumBoostLevelsController(context: context, peerId: peer.id, subject: .stories, boostStatus: boostStatus, myBoostStatus: myBoostStatus, forceDark: false, openStats: { [weak environment] in
                    // Today's `openStats(section: .boosts, boostStatus:)`.
                    guard let environment else {
                        return
                    }
                    environment.push(channelStatsController(context: context, updatedPresentationData: environment.updatedPresentationData, peerId: peer.id, section: .boosts, boostStatus: boostStatus))
                })
                navigationController.pushViewController(controller)
            }
            if self.hapticFeedback == nil {
                self.hapticFeedback = HapticFeedback()
            }
            self.hapticFeedback?.impact(.light)
        }))
    }

    /// Today's tooltip under the key; a tap on it opens the Premium intro for stories.
    private func showLimitTooltip(sourceView: UIView?) {
        let environment = self.environment
        guard let controller = environment.controller, let sourceView else {
            return
        }
        let context = environment.context
        let sourceFrame = sourceView.convert(sourceView.bounds, to: controller.view)
        let location = CGRect(origin: CGPoint(x: sourceFrame.midX, y: sourceFrame.maxY), size: CGSize())
        let tooltipController = TooltipScreen(
            context: context,
            account: context.account,
            sharedContext: context.sharedContext,
            text: .markdown(text: environment.presentationData.strings.StoryFeed_TooltipPremiumPostingLimited),
            style: .customBlur(UIColor(rgb: 0x2a2a2a), 2.0),
            icon: .none,
            location: .point(location, .top),
            shouldDismissOnTouch: { [weak environment] point, containerFrame in
                if containerFrame.contains(point) {
                    environment?.push(context.sharedContext.makePremiumIntroController(context: context, source: .stories, forceDark: false, dismissed: nil))
                    return .dismiss(consume: true)
                } else {
                    return .dismiss(consume: false)
                }
            }
        )
        controller.present(tooltipController, in: .current)
    }
}
