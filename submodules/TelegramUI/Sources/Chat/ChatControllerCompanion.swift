import Foundation
import SwiftSignalKit
import TelegramCore
import ChatCompanion

extension ChatControllerImpl {
    /// Feeds the chat's live events to the companion. The node drops them while the chat has no companion.
    func startCompanionEvents() {
        let events = DisposableSet()
        events.add((self.typingActivityPromise.get()
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            self?.chatDisplayNode.companionHandle(.userTyping(value))
        }))
        events.add((self.peerInputActivitiesPromise.get()
        |> map { activities -> Bool in
            return !activities.isEmpty
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            self?.chatDisplayNode.companionHandle(.peerTyping(value))
        }))
        self.companionEventsDisposable = events

        self.chatDisplayNode.historyNode.onFreshIncomingMessages = { [weak self] hasSticker in
            self?.chatDisplayNode.companionHandle(.incomingMessage(isSticker: hasSticker))
        }
        self.chatDisplayNode.historyNode.onEdgeBump = { [weak self] velocity in
            self?.chatDisplayNode.companionView?.bump(velocity: velocity)
        }
        self.chatDisplayNode.historyNode.onFreshIncomingReactions = { [weak self] reactions in
            for reaction in reactions {
                if case let .builtin(value) = reaction {
                    self?.chatDisplayNode.companionHandle(.reaction(value))
                    break
                }
            }
        }
    }

    func companionNoteOutgoing(_ messages: [EnqueueMessage]) {
        var isAny = false
        var isSticker = false
        for message in messages {
            guard case let .message(_, _, _, mediaReference, _, _, _, _, _, _) = message else { continue }
            isAny = true
            if let file = mediaReference?.media as? TelegramMediaFile, file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                isSticker = true
            }
        }
        if isAny {
            self.chatDisplayNode.companionHandle(.outgoingMessage(isSticker: isSticker))
        }
    }
}
