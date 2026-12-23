import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import UndoUI
import PremiumUI
import TextFormat
import PresentationDataUtils
import OverlayStatusController
import ChatFolderLinkPreviewScreen
import ChatListUI
import ChatListFilterTabContainerNode
import ChatListV2Model

// A folder tab's menu and the folder actions it opens, copied from `ChatListControllerImpl` (`tabContextGesture`
// CLC:818-1134, `shareFolder` CLC:4111-4164, `askForFilterRemoval` CLC:4441-4574).
extension ChatListV2Screen {
    func tabContextGesture(id: Int32?, sourceView: ContextExtractedContentContainingView?, gesture: ContextGesture?, keepInPlace: Bool, isDisabled: Bool) {
        let context = self.context
        let filterPeersAreMuted: Signal<(areMuted: Bool, peerIds: [EnginePeer.Id])?, NoError> = chatListFolderPeersMuteState(context: context, filterId: id)
        let _ = combineLatest(
            queue: Queue.mainQueue(),
            self.context.engine.peers.currentChatListFilters(),
            self.context.engine.data.get(
                TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
            ),
            filterPeersAreMuted
        ).startStandalone(next: { [weak self] filters, premiumLimits, filterPeersAreMuted in
            guard let self else {
                return
            }
            var items: [ContextMenuItem] = []
            if let id = id {
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_EditFolder, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, f in
                    c?.dismiss(completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        if isDisabled {
                            let context = self.context
                            var replaceImpl: ((ViewController) -> Void)?
                            let controller = PremiumLimitScreen(context: context, subject: .folders, count: self.foldersCount, action: {
                                let controller = PremiumIntroScreen(context: context, source: .folders)
                                replaceImpl?(controller)
                                return true
                            })
                            replaceImpl = { [weak controller] c in
                                controller?.replace(with: c)
                            }
                            self.push(controller)
                        } else {
                            let _ = (self.context.engine.peers.currentChatListFilters()
                            |> deliverOnMainQueue).startStandalone(next: { [weak self] presetList in
                                guard let self else {
                                    return
                                }
                                var found = false
                                for filter in presetList {
                                    if filter.id == id {
                                        self.push(chatListFilterPresetController(context: self.context, currentPreset: filter, updated: { _ in }))
                                        f(.dismissWithoutContent)
                                        found = true
                                        break
                                    }
                                }
                                if !found {
                                    f(.default)
                                }
                            })
                        }
                    })
                })))
                
                if let _ = filters.first(where: { $0.id == id }) {
                    items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_AddChatsToFolder, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, f in
                        c?.dismiss(completion: {
                            guard let self else {
                                return
                            }
                            
                            if isDisabled {
                                let context = self.context
                                var replaceImpl: ((ViewController) -> Void)?
                                let controller = PremiumLimitScreen(context: context, subject: .folders, count: self.foldersCount, action: {
                                    let controller = PremiumIntroScreen(context: context, source: .folders)
                                    replaceImpl?(controller)
                                    return true
                                })
                                replaceImpl = { [weak controller] c in
                                    controller?.replace(with: c)
                                }
                                self.push(controller)
                            } else {
                                let _ = combineLatest(
                                    queue: Queue.mainQueue(),
                                    self.context.engine.data.get(
                                        TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId),
                                        TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
                                        TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
                                    ),
                                    self.context.engine.peers.currentChatListFilters()
                                ).startStandalone(next: { [weak self] result, presetList in
                                    guard let self else {
                                        return
                                    }
                                    var found = false
                                    for filter in presetList {
                                        if filter.id == id, case let .filter(_, _, _, data) = filter {
                                            let (accountPeer, limits, premiumLimits) = result
                                            let isPremium = accountPeer?.isPremium ?? false
                                            
                                            let limit = limits.maxFolderChatsCount
                                            let premiumLimit = premiumLimits.maxFolderChatsCount
                                            
                                            if data.includePeers.peers.count >= premiumLimit {
                                                let controller = PremiumLimitScreen(context: self.context, subject: .chatsPerFolder, count: Int32(data.includePeers.peers.count), action: {
                                                    return true
                                                })
                                                self.push(controller)
                                                f(.dismissWithoutContent)
                                                return
                                            } else if data.includePeers.peers.count >= limit && !isPremium {
                                                var replaceImpl: ((ViewController) -> Void)?
                                                let controller = PremiumLimitScreen(context: self.context, subject: .chatsPerFolder, count: Int32(data.includePeers.peers.count), action: {
                                                    let controller = PremiumIntroScreen(context: self.context, source: .chatsPerFolder)
                                                    replaceImpl?(controller)
                                                    return true
                                                })
                                                replaceImpl = { [weak controller] c in
                                                    controller?.replace(with: c)
                                                }
                                                self.push(controller)
                                                f(.dismissWithoutContent)
                                                return
                                            }
                                            
                                            let _ = (self.context.engine.peers.currentChatListFilters()
                                            |> deliverOnMainQueue).startStandalone(next: { [weak self] filters in
                                                guard let self else {
                                                    return
                                                }
                                                self.push(chatListFilterAddChatsController(context: self.context, filter: filter, allFilters: filters, limit: limits.maxFolderChatsCount, premiumLimit: premiumLimits.maxFolderChatsCount, isPremium: isPremium, presentUndo: { [weak self] content in
                                                    guard let self else {
                                                        return
                                                    }
                                                    self.present(UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                                                }))
                                                f(.dismissWithoutContent)
                                            })
                                            found = true
                                            break
                                        }
                                    }
                                    if !found {
                                        f(.default)
                                    }
                                })
                            }
                        })
                    })))
                    
                    if let filterEntries = self.shared.folders?.tabEntries {
                        for filterEntry in filterEntries {
                            if case let .filter(filterId, _, unread) = filterEntry, filterId == id {
                                if unread.value > 0 {
                                    items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ReadAll, textColor: .primary, icon: { theme in
                                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadAll"), color: theme.contextMenu.primaryColor)
                                    }, action: { [weak self] c, f in
                                        c?.dismiss(completion: {
                                            guard let self else {
                                                return
                                            }
                                            self.readAllInFolder(id: id)
                                        })
                                    })))
                                }
                                
                                for filter in filters {
                                    if filter.id == filterId, case let .filter(_, title, _, data) = filter {
                                        if let filterPeersAreMuted, filterPeersAreMuted.peerIds.count <= 200 {
                                            items.append(.action(ContextMenuActionItem(text: filterPeersAreMuted.areMuted ? self.presentationData.strings.ChatList_ContextUnmuteAll : self.presentationData.strings.ChatList_ContextMuteAll, textColor: .primary, badge: nil, icon: { theme in
                                                return generateTintedImage(image: UIImage(bundleImageName: filterPeersAreMuted.areMuted ? "Chat/Context Menu/Unmute" : "Chat/Context Menu/Muted"), color: theme.contextMenu.primaryColor)
                                            }, action: { [weak self] c, f in
                                                c?.dismiss(completion: {
                                                })
                                                
                                                guard let self else {
                                                    return
                                                }
                                                
                                                let _ = (self.context.engine.peers.updateMultiplePeerMuteSettings(peerIds: filterPeersAreMuted.peerIds, muted: !filterPeersAreMuted.areMuted)
                                                |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                                                    guard let self else {
                                                        return
                                                    }
                                                    
                                                    let iconColor: UIColor = .white
                                                    let overlayController: UndoOverlayController
                                                    if !filterPeersAreMuted.areMuted {
                                                        let text = NSMutableAttributedString(string: self.presentationData.strings.ChatList_ToastFolderMutedV2)
                                                        let folderNameRange = (text.string as NSString).range(of: "{folder}")
                                                        if folderNameRange.location != NSNotFound {
                                                            text.replaceCharacters(in: folderNameRange, with: "")
                                                            text.insert(title.attributedString(attributes: [
                                                                ChatTextInputAttributes.bold: true
                                                            ]), at: folderNameRange.location)
                                                        }
                                                        
                                                        overlayController = UndoOverlayController(presentationData: self.presentationData, content: .universalWithEntities(context: self.context, animation: "anim_profilemute", scale: 0.075, colors: [
                                                            "Middle.Group 1.Fill 1": iconColor,
                                                            "Top.Group 1.Fill 1": iconColor,
                                                            "Bottom.Group 1.Fill 1": iconColor,
                                                            "EXAMPLE.Group 1.Fill 1": iconColor,
                                                            "Line.Group 1.Stroke 1": iconColor
                                                        ], title: nil, text: text, animateEntities: title.enableAnimations, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false })
                                                    } else {
                                                        let text = NSMutableAttributedString(string: self.presentationData.strings.ChatList_ToastFolderUnmutedV2)
                                                        let folderNameRange = (text.string as NSString).range(of: "{folder}")
                                                        if folderNameRange.location != NSNotFound {
                                                            text.replaceCharacters(in: folderNameRange, with: "")
                                                            text.insert(title.attributedString(attributes: [
                                                                ChatTextInputAttributes.bold: true
                                                            ]), at: folderNameRange.location)
                                                        }
                                                        
                                                        overlayController = UndoOverlayController(presentationData: self.presentationData, content: .universalWithEntities(context: self.context, animation: "anim_profileunmute", scale: 0.075, colors: [
                                                            "Middle.Group 1.Fill 1": iconColor,
                                                            "Top.Group 1.Fill 1": iconColor,
                                                            "Bottom.Group 1.Fill 1": iconColor,
                                                            "EXAMPLE.Group 1.Fill 1": iconColor,
                                                            "Line.Group 1.Stroke 1": iconColor
                                                        ], title: nil, text: text, animateEntities: title.enableAnimations, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false })
                                                    }
                                                    self.present(overlayController, in: .current)
                                                })
                                            })))
                                        }
                                        
                                        if !isDisabled && unread.value > 0 && !data.excludeRead && !self.isUnreadOnly {
                                            items.append(self.showUnreadContextMenuItem(id: filterEntry.id))
                                        }
                                        
                                        if !data.includePeers.peers.isEmpty && data.categories.isEmpty && !data.excludeRead && !data.excludeMuted && !data.excludeArchived && data.excludePeers.isEmpty {
                                            items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ContextMenuShare, textColor: .primary, badge: nil, icon: { theme in
                                                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor)
                                            }, action: { [weak self] c, f in
                                                c?.dismiss(completion: {
                                                    guard let self else {
                                                        return
                                                    }
                                                    self.shareFolder(filterId: filterId, data: data, title: title)
                                                })
                                            })))
                                        }
                                        
                                        break
                                    }
                                }
                                
                                break
                            }
                        }
                    }
                    
                    items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_RemoveFolder, textColor: .destructive, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
                    }, action: { [weak self] c, f in
                        c?.dismiss(completion: {
                            guard let self else {
                                return
                            }
                            self.askForFolderRemoval(id: id)
                        })
                    })))
                }
            } else {
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_EditFolders, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/EditFolder"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, f in
                    c?.dismiss(completion: {
                        guard let self else {
                            return
                        }
                        self.openFilterSettings()
                    })
                })))
                
                if !self.isUnreadOnly {
                    items.append(self.showUnreadContextMenuItem(id: .all))
                }
            }
            
            if filters.count > 1 {
                if id != nil {
                    items.append(.separator)
                }
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ReorderTabs, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReorderItems"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, f in
                    c?.dismiss(completion: {
                        guard let self else {
                            return
                        }
                        
                        self.beginReorderingFolders()
                    })
                })))
            }
            if id == nil {
                items.append(.separator)
                
                items.append(.custom(ChatListFoldersTipContextItem(text: self.presentationData.strings.ChatList_FoldersTip), false))
            }
            
            if let sourceView {
                let controller = makeContextController(presentationData: self.presentationData, source: .reference(ChatListV2HeaderBarContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
                self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
            }
        })
    }

    func showUnreadContextMenuItem(id: ChatListFilterTabEntryId) -> ContextMenuItem {
        return .action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ContextShowUnread, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ShowUnread"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] c, _ in
            c?.dismiss(completion: {
                self?.setIsUnreadOnly(true, switchingTo: id)
            })
        }))
    }

    func shareFolder(filterId: Int32, data: ChatListFilterData, title: ChatFolderTitle) {
        let presentationData = self.presentationData
        let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            self?.present(controller, in: .window(.root))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.8, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        
        let signal: Signal<[ExportedChatFolderLink]?, NoError> = self.context.engine.peers.getExportedChatFolderLinks(id: filterId)
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        let _ = (signal
        |> deliverOnMainQueue).start(next: { [weak self] links in
            guard let self else {
                return
            }
            
            if links == nil || links?.count == 0 {
                openCreateChatListFolderLink(context: self.context, folderId: filterId, checkIfExists: false, title: title, peerIds: data.includePeers.peers, pushController: { [weak self] c in
                    self?.push(c)
                }, presentController: { [weak self] c in
                    self?.present(c, in: .window(.root))
                }, pushPremiumController: { [weak self] c in
                    self?.push(c)
                }, completed: {
                }, linkUpdated: { _ in
                })
            } else {
                let previewScreen = ChatFolderLinkPreviewScreen(
                    context: self.context,
                    subject: .linkList(folderId: filterId, initialLinks: links ?? []),
                    contents: ChatFolderLinkContents(
                        localFilterId: filterId,
                        title: title,
                        peers: [],
                        alreadyMemberPeerIds: Set(),
                        memberCounts: [:]
                    ),
                    completion: nil
                )
                self.push(previewScreen)
            }
        })
    }

    func askForFolderRemoval(id: Int32) {
        let apply: () -> Void = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            
            let commit: () -> Void = {
                guard let strongSelf = self else {
                    return
                }
                
                if strongSelf.shared.currentPageData.filter?.id == id {
                    if strongSelf.shared.currentPageData.interactionHost.currentState.editing {
                        strongSelf.donePressed()
                    }
                }
                
                let _ = (strongSelf.context.engine.peers.updateChatListFiltersInteractively { filters in
                    return filters.filter({ $0.id != id })
                }).startStandalone()
            }
            
            if strongSelf.shared.currentPageData.filter?.id == id {
                strongSelf.switchToFolder(.all, completion: {
                    commit()
                })
            } else {
                commit()
            }
        }
        
        let _ = (self.context.engine.peers.currentChatListFilters()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] filters in
            guard let self else {
                return
            }
            guard let filter = filters.first(where: { $0.id == id }), case let .filter(_, title, _, data) = filter else {
                return
            }
            
            if data.isShared {
                let _ = (combineLatest(
                    self.context.engine.data.get(
                        EngineDataList(data.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))),
                        EngineDataMap(data.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init(id:)))
                    ),
                    self.context.engine.peers.getExportedChatFolderLinks(id: id),
                    self.context.engine.peers.requestLeaveChatFolderSuggestions(folderId: id)
                )
                |> deliverOnMainQueue).startStandalone(next: { [weak self] peerData, links, defaultSelectedPeerIds in
                    guard let self else {
                        return
                    }
                    
                    let presentationData = self.presentationData
                    
                    let peers = peerData.0
                    
                    var memberCounts: [EnginePeer.Id: Int] = [:]
                    for (id, count) in peerData.1 {
                        if let count {
                            memberCounts[id] = count
                        }
                    }
                    
                    var hasLinks = false
                    if let links, !links.isEmpty {
                        hasLinks = true
                    }
                    
                    let confirmDeleteFolder: () -> Void = { [weak self] in
                        guard let self else {
                            return
                        }
                        
                        let filteredPeers = peers.compactMap { $0 }.filter { peer in
                            if case .channel = peer {
                                return true
                            } else {
                                return false
                            }
                        }
                        if filteredPeers.isEmpty {
                            apply()
                        } else {
                            let previewScreen = ChatFolderLinkPreviewScreen(
                                context: self.context,
                                subject: .remove(folderId: id, defaultSelectedPeerIds: defaultSelectedPeerIds),
                                contents: ChatFolderLinkContents(
                                    localFilterId: id,
                                    title: title,
                                    peers: filteredPeers,
                                    alreadyMemberPeerIds: Set(),
                                    memberCounts: memberCounts
                                ),
                                completion: { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    if self.shared.currentPageData.filter?.id == id {
                                        self.switchToFolder(.all, completion: {
                                        })
                                    }
                                }
                            )
                            self.push(previewScreen)
                        }
                    }
                    
                    if hasLinks {
                        self.present(textAlertController(context: self.context, title: presentationData.strings.ChatList_AlertDeleteFolderTitle, text: presentationData.strings.ChatList_AlertDeleteFolderText, actions: [
                            TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: {
                                confirmDeleteFolder()
                            }),
                            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                            })
                        ]), in: .window(.root))
                    } else {
                        confirmDeleteFolder()
                    }
                })
            } else {
                let alertController = textAlertController(context: context, title: self.presentationData.strings.ChatList_RemoveFolderConfirmationTitle(title.text).string, text: self.presentationData.strings.ChatList_RemoveFolderConfirmation, actions: [
                    TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {
                    }),
                    TextAlertAction(type: .destructiveAction, title: self.presentationData.strings.ChatList_RemoveFolderAction, action: {
                        apply()
                    })
                ])
                self.present(alertController, in: .window(.root))
            }
        })
    }

    var foldersCount: Int32 {
        guard let folders = self.shared.folders else {
            return 0
        }
        return Int32(folders.tabEntries.count(where: { entry in
            if case .all = entry {
                return false
            } else {
                return true
            }
        }))
    }

    /// Read All in a folder's menu (CLC: `readAllInFilter`).
    func readAllInFolder(id: Int32) {
        guard let filter = self.shared.folders?.filters[id] else {
            return
        }
        let _ = chatListMarkAllChatsRead(context: self.context, groupId: .root, filter: filter).startStandalone()
    }

    /// Edit Folders (CLC: `openFilterSettings`).
    func openFilterSettings() {
        if let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController {
            let controller = self.context.sharedContext.makeFilterSettingsController(context: self.context, modal: true, scrollToTags: false, dismissed: nil)
            navigationController.pushViewController(controller)
        }
    }

    /// Switches to a folder and calls `completion` once it is current (`ChatListContainerNode.switchToFilter`'s).
    func switchToFolder(_ id: ChatListV2FolderId, completion: @escaping () -> Void) {
        if let switchToFolder = self.shared.switchToFolder {
            switchToFolder(id, completion)
        } else {
            completion()
        }
    }
}

/// The tab menu's anchor (CLC: `ChatListHeaderBarContextReferenceContentSource`).
final class ChatListV2HeaderBarContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .center

    private let controller: ViewController
    private let sourceView: ContextExtractedContentContainingView

    init(controller: ViewController, sourceView: ContextExtractedContentContainingView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView.contentView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .bottom
        )
    }
}
