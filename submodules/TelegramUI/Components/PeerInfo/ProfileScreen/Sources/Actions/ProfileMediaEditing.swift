import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import LegacyMediaPickerUI
import MediaPickerUI
import ChatScheduleTimeController
import ChatMediaEditorScreen

/// The gallery's edit (report K §1.1, today's `editMedia` in `PeerInfoScreenOpenMessage`): a photo or video opened from
/// the tabs is drawn over in today's editor (the V2 one or the legacy one, as the account's routing chooses) and sent
/// to the profile's chat as a reply to it. The schedule picker reads the peer from the engine (K §10.7), not a
/// `PeerView`.
final class ProfileMediaEditing {
    private let environment: ProfileActionEnvironment
    /// Today's `enqueueMediaMessageDisposable`: the latest edited media being prepared for sending.
    private let enqueueMediaMessageDisposable = MetaDisposable()

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    deinit {
        self.enqueueMediaMessageDisposable.dispose()
    }

    private var context: AccountContext {
        return self.environment.context
    }

    func editMedia(messageId: EngineMessage.Id, snapshots: [UIView], transitionCompletion: @escaping () -> Void) {
        let context = self.context
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] message in
            guard let self, let message else {
                return
            }
            var mediaReference: AnyMediaReference?
            for media in message.engineMedia {
                if case let .image(image) = media {
                    mediaReference = AnyMediaReference.standalone(media: image)
                } else if case let .file(file) = media {
                    mediaReference = AnyMediaReference.standalone(media: file)
                }
            }
            guard let mediaReference, let rawPeer = message.peers[message.id.peerId] else {
                return
            }
            let peer = EnginePeer(rawPeer)
            let hasSilentPosting = peer.id != context.account.peerId
            let hasSchedule = peer.id.namespace != Namespaces.Peer.SecretChat
            let isReminder = peer.id == context.account.peerId
            let isAnimated = (mediaReference.media as? TelegramMediaFile)?.isAnimated ?? false
            let threadTitle = message.associatedThreadInfo?.title

            if context.routesToChatMediaEditorV2(isAnimated ? .animatedFileEditor : .messageMediaEditor), let initialTool = chatMediaEditorInitialTool(.draw) {
                presentChatMediaEditor(context: context, media: mediaReference, initialTool: initialTool, initialCaption: NSAttributedString(), recipientName: chatMediaEditorRecipientName(context: context, peer: peer, threadTitle: threadTitle), getCaptionPanelView: {
                    return nil
                }, hasSilentPosting: hasSilentPosting, hasSchedule: hasSchedule, reminder: isReminder, presentSchedulePicker: { [weak self] done in
                    self?.presentScheduleTimePicker(completion: { time, silentPosting in
                        done(time, silentPosting)
                    })
                }, isAnimation: chatMediaEditorIsAnimation(mode: .draw, mediaIsAnimated: isAnimated), originalMediaReference: nil, sendMessages: { [weak self] preparedMessages, silentPosting, scheduleTime, _ in
                    guard let self else {
                        return
                    }
                    self.enqueueMediaMessageDisposable.set((preparedMessages
                    |> deliverOnMainQueue).startStrict(next: { [weak self] messages in
                        self?.enqueue(messages.map(\.message), replyTo: message.id, silentPosting: silentPosting, scheduleTime: scheduleTime)
                    }))
                }, present: { [weak self] c, a in
                    self?.environment.controller?.present(c, in: .window(.root), with: a)
                    Queue.mainQueue().after(0.35) {
                        transitionCompletion()
                    }
                })
                return
            }
            legacyMediaEditor(context: context, peer: peer, threadTitle: threadTitle, media: mediaReference, mode: .draw, initialCaption: NSAttributedString(), snapshots: snapshots, transitionCompletion: {
                transitionCompletion()
            }, getCaptionPanelView: {
                return nil
            }, photoToolbarView: { backButton, doneButton, solidBackground, hasSendStarsButton in
                return makeMediaPickerPhotoToolbarView(context: context, backButton: backButton, doneButton: doneButton, solidBackground: solidBackground, hasSendStarsButton: hasSendStarsButton)
            }, hasSilentPosting: hasSilentPosting, hasSchedule: hasSchedule, reminder: isReminder, presentSchedulePicker: { [weak self] _, done in
                self?.presentScheduleTimePicker(completion: { time, silentPosting in
                    done(time, silentPosting)
                })
            }, sendMessagesWithSignals: { [weak self] signals, silentPosting, scheduleTime, _ in
                guard let self, let signals else {
                    return
                }
                self.enqueueMediaMessageDisposable.set((legacyAssetPickerEnqueueMessages(context: context, account: context.account, signals: signals)
                |> deliverOnMainQueue).startStrict(next: { [weak self] messages in
                    self?.enqueue(messages.map(\.message), replyTo: message.id, silentPosting: silentPosting, scheduleTime: scheduleTime)
                }))
            }, present: { [weak self] c, a in
                self?.environment.controller?.present(c, in: .window(.root), with: a)
            })
        })
    }

    /// Sends the edited media to the profile's chat as a reply; a scheduled send opens the scheduled messages (not a
    /// send-when-online one).
    private func enqueue(_ messages: [EnqueueMessage], replyTo messageId: EngineMessage.Id, silentPosting: Bool, scheduleTime: Int32) {
        let effectiveScheduleTime = scheduleTime == 0 ? nil : scheduleTime
        let mappedMessages = self.transformEditedMediaMessages(messages, replyToMessageId: messageId, silentPosting: silentPosting, scheduleTime: effectiveScheduleTime)
        let _ = (enqueueMessages(account: self.context.account, peerId: self.environment.chatPeerId, messages: mappedMessages)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            guard let self, let effectiveScheduleTime, effectiveScheduleTime != scheduleWhenOnlineTimestamp else {
                return
            }
            self.openScheduledMessages()
        })
    }

    /// Today's `transformEditedMediaMessages` for a profile's own chat (never a thread): a reply to the edited message,
    /// with the send's silence and schedule replacing the editor's.
    private func transformEditedMediaMessages(_ messages: [EnqueueMessage], replyToMessageId: EngineMessage.Id, silentPosting: Bool, scheduleTime: Int32?) -> [EnqueueMessage] {
        let replySubject = EngineMessageReplySubject(messageId: replyToMessageId, quote: nil, innerSubject: nil)
        return messages.map { message in
            return message.withUpdatedReplyToMessageId(replySubject).withUpdatedAttributes { attributes in
                var attributes = attributes
                for i in (0 ..< attributes.count).reversed() {
                    if attributes[i] is NotificationInfoMessageAttribute || attributes[i] is OutgoingScheduleInfoMessageAttribute {
                        attributes.remove(at: i)
                    }
                }
                if silentPosting {
                    attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                }
                if let scheduleTime {
                    attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: nil))
                }
                return attributes
            }
        }
    }

    /// Today's `presentMediaScheduleTimePicker`, on the engine's data: send-when-online is offered while the user is
    /// online (never for the service account); Saved Messages schedules reminders.
    private func presentScheduleTimePicker(completion: @escaping (Int32, Bool) -> Void) {
        let context = self.context
        let chatPeerId = self.environment.chatPeerId
        let _ = (self.environment.fetchUserPeer()
        |> mapToSignal { peer -> Signal<(EnginePeer, EnginePeer.Presence?)?, NoError> in
            guard let peer else {
                return .single(nil)
            }
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Presence(id: peer.id))
            |> map { presence in
                return (peer, presence)
            }
        }
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
            guard let self, let controller = self.environment.controller, let (peer, presence) = result else {
                return
            }
            var sendWhenOnlineAvailable = false
            if let presence, case .present = presence.status {
                sendWhenOnlineAvailable = true
            }
            if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id.id._internalGetInt64Value() == 777000 {
                sendWhenOnlineAvailable = false
            }
            let mode: ChatScheduleTimeScreen.Mode
            if chatPeerId == context.account.peerId {
                mode = .reminders
            } else {
                mode = .scheduledMessages(peerId: peer.id, sendWhenOnlineAvailable: sendWhenOnlineAvailable)
            }
            let scheduleController = ChatScheduleTimeScreen(context: context, mode: mode, currentTime: nil, currentRepeatPeriod: nil, minimalTime: nil, silentPosting: false, isDark: true, completion: { result in
                completion(result.time, result.silentPosting)
            })
            controller.view.endEditing(true)
            controller.present(scheduleController, in: .window(.root))
        })
    }

    /// Today's `openScheduledMessages`: the chat's scheduled messages, modal.
    private func openScheduledMessages() {
        guard let navigationController = self.environment.navigationController else {
            return
        }
        let scheduledController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .peer(id: self.environment.chatPeerId), subject: .scheduledMessages, botStart: nil, mode: .standard(.default), params: nil)
        scheduledController.navigationPresentation = .modal
        navigationController.pushViewController(scheduledController)
    }
}
