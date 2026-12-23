import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatInterfaceState
import PresentationDataUtils
import AlertComponent
import TooltipUI
import PeerInfoPanes
import ProfileModel

/// The tabs' message selection and its panel (report K §5): today's `PeerInfoState.selectedMessageIds` with its toggle,
/// Done, the panel's actions and the discard alert, ported over the environment; and (slice 4b) today's
/// `selectedStoryIds` and `paneIsReordering`, which a Stories or previews tab sets through the screen.
final class ProfileSelection: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private weak var router: ProfileActionRouter?
    /// nil: not selecting. Empty: selecting with nothing picked (a deselect enters it, as today).
    private(set) var selectedIds: Set<EngineMessage.Id>?
    /// A Stories or previews tab's selection (today's `selectedStoryIds`): nil when not selecting.
    private(set) var selectedStoryIds: Set<Int32>?
    /// A tab reorders its items (today's `paneIsReordering`).
    private(set) var isReordering = false
    /// The page lays out again (the panel and the tabs' bottom inset follow the selection).
    var updated: ((ContainedViewLayoutTransition) -> Void)?
    /// Pins the page to the tabs (today's `expandTabs(animated: true)`).
    var pinTabs: (() -> Void)?
    private weak var copyProtectionTooltipController: TooltipController?

    init(environment: ProfileActionEnvironment, router: ProfileActionRouter) {
        self.environment = environment
        self.router = router
    }

    var isSelecting: Bool {
        return self.selectedIds != nil
    }

    /// Messages or stories selected: the bar's Done.
    var isSelectingItems: Bool {
        return self.selectedIds != nil || self.selectedStoryIds != nil
    }

    /// Stories selected or a tab reordering hold the page at the tabs: the page does not scroll and the tabs do not
    /// switch (today's).
    var holdsTabs: Bool {
        return self.selectedStoryIds != nil || self.isReordering
    }

    private var context: AccountContext {
        return self.environment.context
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case let .selectMessage(message):
            self.toggle([message.messageId], value: true)
            self.pinTabs?()
        case .selectionDone:
            self.done()
        case .selectBotPreviews:
            // Today's Select: selecting with nothing picked.
            self.toggleStories(ids: [], isSelected: true)
        case let .shareMessages(messages):
            self.shareMessages(messages.map(\.messageId))
        case let .reportMessages(messages):
            self.reportMessages(messages.map(\.messageId))
        default:
            return false
        }
        return true
    }

    /// Today's `toggleMessagesSelection`: the panes' taps while selecting, and the menus' Select.
    func toggle(_ ids: [EngineMessage.Id], value: Bool) {
        let current = self.selectedIds.map { Set($0.map(ProfileMessageRef.init)) }
        let toggled = profileToggledSelection(current, ids: ids.map(ProfileMessageRef.init), value: value)
        self.apply(Set(toggled.map(\.messageId)))
    }

    /// Done: the selection ends, and with it a story selection and a reordering (today's `.selectionDone`).
    func done() {
        let endsStories = self.selectedStoryIds != nil || self.isReordering
        self.selectedStoryIds = nil
        self.isReordering = false
        self.apply(nil)
        if endsStories {
            self.environment.paneContainer?.updateSelectedStoryIds(nil, animated: true)
            self.environment.paneContainer?.updatePaneIsReordering(isReordering: false, animated: true)
        }
    }

    /// Today's `toggleStorySelection` (`PeerInfoScreen.swift:6525-6544`): the tabs pin, the ids toggle (a first call
    /// starts the selection, empty when deselecting), the page lays out and the tabs take the ids.
    func toggleStories(ids: [Int32], isSelected: Bool) {
        self.pinTabs?()
        if var selectedStoryIds = self.selectedStoryIds {
            for id in ids {
                if isSelected {
                    selectedStoryIds.insert(id)
                } else {
                    selectedStoryIds.remove(id)
                }
            }
            self.selectedStoryIds = selectedStoryIds
        } else {
            self.selectedStoryIds = isSelected ? Set(ids) : Set()
        }
        self.updated?(.animated(duration: 0.4, curve: .spring))
        self.environment.paneContainer?.updateSelectedStoryIds(self.selectedStoryIds, animated: true)
    }

    /// Today's `togglePaneIsReordering` (`PeerInfoScreen.swift:6546-6555`): the tabs pin and the tab reorders until Done
    /// (today's sets it whatever the pane asks).
    func beginReordering() {
        self.pinTabs?()
        self.isReordering = true
        self.updated?(.animated(duration: 0.4, curve: .spring))
        self.environment.paneContainer?.updatePaneIsReordering(isReordering: true, animated: true)
    }

    private func apply(_ selectedIds: Set<EngineMessage.Id>?) {
        self.selectedIds = selectedIds
        self.environment.interaction?.selectionState = selectedIds.flatMap { ChatInterfaceSelectionState(selectedIds: $0) }
        self.updated?(.animated(duration: 0.4, curve: .spring))
        self.environment.paneContainer?.updateSelectedMessageIds(selectedIds, animated: true)
    }

    private var selectedRefs: [ProfileMessageRef] {
        return (self.selectedIds ?? Set()).map(ProfileMessageRef.init)
    }

    // MARK: - Navigating away (K §5.4)

    /// Today's `presentSelectionDiscardAlert`: with something selected, leaving asks first. Returns whether the
    /// navigation may go ahead now.
    func attemptNavigation(_ action: @escaping () -> Void) -> Bool {
        guard let selectedIds = self.selectedIds, !selectedIds.isEmpty else {
            return true
        }
        let strings = self.environment.presentationData.strings
        self.environment.present(textAlertController(context: self.context, updatedPresentationData: self.environment.updatedPresentationData, title: nil, text: strings.PeerInfo_CancelSelectionAlertText, actions: [
            TextAlertAction(type: .genericAction, title: strings.PeerInfo_CancelSelectionAlertNo, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.PeerInfo_CancelSelectionAlertYes, action: {
                action()
            })
        ]))
        return false
    }

    // MARK: - The panel (K §5.2, §5.3)

    /// Today's panel, with its buttons wired to the panel's actions.
    func makePanel() -> PeerInfoSelectionPanelNode {
        return PeerInfoSelectionPanelNode(context: self.context, presentationData: self.environment.presentationData, peerId: self.environment.chatPeerId, deleteMessages: { [weak self] in
            self?.deleteSelectedMessages()
        }, shareMessages: { [weak self] in
            guard let self else {
                return
            }
            self.router?.perform(.shareMessages(self.selectedRefs))
        }, forwardMessages: { [weak self] in
            guard let self, self.environment.chatPeerId.namespace != Namespaces.Peer.SecretChat else {
                return
            }
            self.router?.perform(.forwardMessages(self.selectedRefs))
        }, reportMessages: { [weak self] in
            guard let self else {
                return
            }
            self.router?.perform(.reportMessages(self.selectedRefs))
        }, displayCopyProtectionTip: { [weak self] sourceView, save in
            self?.displayCopyProtectionTip(sourceView: sourceView, save: save)
        })
    }

    /// Today's `deleteMessages(messageIds: nil)`: a vertical alert titled with the count, its options naming the
    /// profile's peer (`profileDeleteSheet`).
    private func deleteSelectedMessages() {
        guard let selectedIds = self.selectedIds, !selectedIds.isEmpty else {
            return
        }
        let context = self.context
        let messages = self.selectedRefs
        self.environment.activeActionDisposable.set((context.sharedContext.chatAvailableMessageActions(engine: context.engine, accountPeerId: context.account.peerId, messageIds: selectedIds, keepUpdated: false)
        |> deliverOnMainQueue).startStrict(next: { [weak self] actions in
            guard let self, let peer = self.environment.data?.peer, !actions.options.isEmpty else {
                return
            }
            let naming: ProfileDeleteNaming
            switch peer {
            case .user:
                naming = .user(name: peer.compactDisplayTitle)
            case let .channel(channel):
                if case .broadcast = channel.info {
                    naming = .broadcastChannel
                } else {
                    naming = .other
                }
            default:
                naming = .other
            }
            let presentationData = self.environment.presentationData
            let items = profileDeleteSheet(messages: messages, naming: naming, canDeleteGlobally: actions.options.contains(.deleteGlobally), canDeleteLocally: actions.options.contains(.deleteLocally))
            // Today's alert (master's ad784c6ff0): the options stacked, titled with the count.
            var alertActions: [AlertScreen.Action] = []
            for item in items {
                let appearance = profileMenuItemAppearance(item, strings: presentationData.strings, peerName: peer.compactDisplayTitle)
                let action = item.action
                alertActions.append(AlertScreen.Action(title: appearance.text, type: .destructive, action: { [weak self] in
                    if let action {
                        self?.router?.perform(action)
                    }
                }))
            }
            alertActions.append(AlertScreen.Action(title: presentationData.strings.Common_Cancel))
            let alertController = AlertScreen(
                configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                title: presentationData.strings.PeerInfo_DeleteMessagesConfirmation_Title(Int32(selectedIds.count)),
                text: "",
                actions: alertActions,
                updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
            )
            self.environment.controller?.view.endEditing(true)
            self.environment.present(alertController)
        }))
    }

    /// Today's panel Share: the messages in date order to the system share.
    private func shareMessages(_ messageIds: [EngineMessage.Id]) {
        guard !messageIds.isEmpty, self.environment.chatPeerId.namespace != Namespaces.Peer.SecretChat else {
            return
        }
        let context = self.context
        let _ = (context.engine.data.get(EngineDataMap(messageIds.map(TelegramEngine.EngineData.Item.Messages.Message.init)))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] messageMap in
            guard let self else {
                return
            }
            let messages = messageMap.values.compactMap { $0 }
            guard !messages.isEmpty else {
                return
            }
            self.router?.perform(.selectionDone)
            self.environment.controller?.view.endEditing(true)
            context.sharedContext.presentExternalShare(context: context, subject: .messages(messages.sorted(by: { lhs, rhs in
                return lhs.index < rhs.index
            }).map({ $0._asMessage() })), shareAsLink: false)
        })
    }

    /// Today's panel Report: the report screen for the messages; the selection stays.
    private func reportMessages(_ messageIds: [EngineMessage.Id]) {
        guard !messageIds.isEmpty else {
            return
        }
        self.environment.controller?.view.endEditing(true)
        self.context.sharedContext.makeContentReportScreen(context: self.context, subject: .messages(messageIds.sorted()), forceDark: false, present: { [weak self] controller in
            self?.environment.push(controller)
        }, completion: {}, requestSelectMessages: nil)
    }

    /// Today's copy-protection tip over a disabled Forward or Share, naming who disabled it.
    private func displayCopyProtectionTip(sourceView: UIView, save: Bool) {
        guard let peer = self.environment.data?.peer, let selectedIds = self.selectedIds, !selectedIds.isEmpty else {
            return
        }
        let context = self.context
        let _ = (context.engine.data.get(EngineDataMap(selectedIds.map(TelegramEngine.EngineData.Item.Messages.Message.init)))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] messageMap in
            guard let self, let controller = self.environment.controller else {
                return
            }
            // The first user author among the messages decides whether a bot is named.
            var firstAuthorIsBot = false
            for message in messageMap.values.compactMap({ $0 }) {
                if let author = message.author, case let .user(user) = author {
                    firstAuthorIsBot = user.botInfo != nil && !user.id.isVerificationCodes
                    break
                }
            }
            var peerIsBot = false
            var isUser = false
            var isBroadcastChannel = false
            switch peer {
            case let .user(user):
                isUser = true
                peerIsBot = user.botInfo != nil
            case let .channel(channel):
                if case .broadcast = channel.info {
                    isBroadcastChannel = true
                }
            default:
                break
            }
            let strings = self.environment.presentationData.strings
            let text: String
            switch profileCopyProtectionTipPeer(firstAuthorIsBot: firstAuthorIsBot, peerIsBot: peerIsBot, isVerificationCodes: peer.id.isVerificationCodes, isUser: isUser, isBroadcastChannel: isBroadcastChannel) {
            case .group:
                text = save ? strings.Conversation_CopyProtectionSavingDisabledGroup : strings.Conversation_CopyProtectionForwardingDisabledGroup
            case .channel:
                text = save ? strings.Conversation_CopyProtectionSavingDisabledChannel : strings.Conversation_CopyProtectionForwardingDisabledChannel
            case .bot:
                text = save ? strings.Conversation_CopyProtectionSavingDisabledBot : strings.Conversation_CopyProtectionForwardingDisabledBot
            case .secret:
                text = save ? strings.Conversation_CopyProtectionSavingDisabledSecret : strings.Conversation_CopyProtectionForwardingDisabledSecret
            }

            self.copyProtectionTooltipController?.dismiss()
            let tooltipController = TooltipController(content: .text(text), baseFontSize: self.environment.presentationData.listsFontSize.baseDisplaySize, dismissByTapOutside: true, dismissImmediatelyOnLayoutUpdate: true)
            self.copyProtectionTooltipController = tooltipController
            controller.present(tooltipController, in: .window(.root), with: TooltipControllerPresentationArguments(sourceNodeAndRect: { [weak controller] in
                guard let controller else {
                    return nil
                }
                let rect = sourceView.convert(sourceView.bounds, to: controller.view).offsetBy(dx: 0.0, dy: 3.0)
                return (controller.displayNode, rect)
            }))
        })
    }
}
