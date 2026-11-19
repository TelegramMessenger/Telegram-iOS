import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import ChatListUI
import ListViewItemCoreListHost

/// The two-finger selection drag, copied from `ChatListNode.selectionPanGesture` (CLN:3396-3403, 4180-4398): a drag with
/// two fingers selects (or deselects, by the first row's state) the chats or topics it passes, undoing rows it comes back
/// over, and scrolls the list when it nears an edge. On the list's scroll host view, where CoreList's pan defers to a
/// two-touch pan (`PhysicsScrollEngine`), as the chat history's selection drag is.
final class ChatListV2SelectionPan: NSObject {
    private weak var page: ChatListV2PageView?
    private var recognizer: ChatHistoryListSelectionRecognizer?

    private var peerState: (selecting: Bool, initialPeerId: EnginePeer.Id, toggledPeerIds: [[EnginePeer.Id]])?
    private var threadState: (selecting: Bool, initialThreadId: Int64, toggledThreadIds: [[Int64]])?
    private var scrollActivationTimer: SwiftSignalKit.Timer?
    private var scrollDisplayLink: ConstantDisplayLinkAnimator?
    private var scrollDelta: CGFloat?
    private var lastLocation: CGPoint?
    private var skipUpdate = false

    init(page: ChatListV2PageView) {
        self.page = page
        super.init()
        let recognizer = ChatHistoryListSelectionRecognizer(target: self, action: #selector(self.gesture(_:)))
        recognizer.shouldBegin = {
            return true
        }
        self.recognizer = recognizer
        page.listView.coreList.scrollGestureHostView.addGestureRecognizer(recognizer)
    }

    deinit {
        self.scrollActivationTimer?.invalidate()
        self.scrollDisplayLink?.invalidate()
    }

    /// The row under `point` (page coordinates): its chat and its topic.
    private func row(at point: CGPoint) -> (peer: EnginePeer, threadId: Int64?)? {
        guard let coreList = self.page?.listView.coreList else {
            return nil
        }
        for view in coreList.loadedItemViews {
            guard let row = view as? ListViewItemCoreListView, coreList.presentedFrame(of: row).contains(point) else {
                continue
            }
            if let item = (row.itemNode as? ChatListItemNode)?.item, case let .peer(peerData) = item.content, let peer = peerData.peer.peer {
                return (peer, peerData.threadInfo?.id)
            }
            return nil
        }
        return nil
    }

    @objc private func gesture(_ recognizer: UIGestureRecognizer) {
        guard let page = self.page else {
            return
        }
        let host = page.data.interactionHost
        let location = recognizer.location(in: page)
        switch recognizer.state {
        case .began:
            switch host.location {
            case .chatList:
                if let (peer, _) = self.row(at: location) {
                    let selecting = !host.currentState.selectedPeerIds.contains(peer.id)
                    self.peerState = (selecting, peer.id, [])
                    host.togglePeersSelection([.peer(peer)], selected: selecting)
                }
            case .forum:
                if let (_, threadId) = self.row(at: location), let threadId {
                    let selecting = !host.currentState.selectedThreadIds.contains(threadId)
                    self.threadState = (selecting, threadId, [])
                    host.toggleThreadsSelection([threadId], selected: selecting)
                }
            case .savedMessagesChats:
                break
            }
        case .changed:
            self.handle(location: location)
            self.lastLocation = location
        case .ended, .failed, .cancelled:
            self.threadState = nil
            self.peerState = nil
            self.scrollDisplayLink?.invalidate()
            self.scrollDisplayLink = nil
            self.scrollActivationTimer?.invalidate()
            self.scrollActivationTimer = nil
            self.scrollDelta = nil
            self.lastLocation = nil
            self.skipUpdate = false
        default:
            break
        }
    }

    private func handle(location: CGPoint) {
        guard let page = self.page, let insets = page.layoutInsets else {
            return
        }
        let host = page.data.interactionHost
        let height = page.bounds.height
        var location = location
        if location.y < insets.top {
            location.y = insets.top + 5.0
        } else if location.y > height - insets.bottom {
            location.y = height - insets.bottom - 5.0
        }

        var hasState = false
        switch host.location {
        case .chatList:
            if let state = self.peerState {
                hasState = true
                if let (peer, _) = self.row(at: location) {
                    if peer.id == state.initialPeerId {
                        if !state.toggledPeerIds.isEmpty {
                            host.togglePeersSelection(state.toggledPeerIds.flatMap { $0.map { ChatListNodeInteraction.PeerEntry.peerId($0) } }, selected: !state.selecting)
                            self.peerState = (state.selecting, state.initialPeerId, [])
                        }
                    } else if state.toggledPeerIds.last?.first != peer.id {
                        var updatedToggledPeerIds: [[EnginePeer.Id]] = []
                        var previouslyToggled = false
                        for i in 0 ..< state.toggledPeerIds.count {
                            if let peerId = state.toggledPeerIds[i].first, peerId == peer.id {
                                previouslyToggled = true
                                updatedToggledPeerIds = Array(state.toggledPeerIds.prefix(i + 1))
                                let peerIdsToToggle = Array(state.toggledPeerIds.suffix(state.toggledPeerIds.count - i - 1)).flatMap { $0 }
                                host.togglePeersSelection(peerIdsToToggle.map { ChatListNodeInteraction.PeerEntry.peerId($0) }, selected: !state.selecting)
                                break
                            }
                        }
                        if !previouslyToggled {
                            updatedToggledPeerIds = state.toggledPeerIds
                            let isSelected = host.currentState.selectedPeerIds.contains(peer.id)
                            if state.selecting != isSelected {
                                updatedToggledPeerIds.append([peer.id])
                                host.togglePeersSelection([.peer(peer)], selected: state.selecting)
                            }
                        }
                        self.peerState = (state.selecting, state.initialPeerId, updatedToggledPeerIds)
                    }
                }
            }
        case .forum:
            if let state = self.threadState {
                hasState = true
                if let (_, threadId) = self.row(at: location), let threadId {
                    if threadId == state.initialThreadId {
                        if !state.toggledThreadIds.isEmpty {
                            host.toggleThreadsSelection(Array(state.toggledThreadIds.joined()), selected: !state.selecting)
                            self.threadState = (state.selecting, state.initialThreadId, [])
                        }
                    } else if state.toggledThreadIds.last?.first != threadId {
                        var updatedToggledThreadIds: [[Int64]] = []
                        var previouslyToggled = false
                        for i in 0 ..< state.toggledThreadIds.count {
                            if let toggledThreadId = state.toggledThreadIds[i].first, toggledThreadId == threadId {
                                previouslyToggled = true
                                updatedToggledThreadIds = Array(state.toggledThreadIds.prefix(i + 1))
                                let threadIdsToToggle = Array(state.toggledThreadIds.suffix(state.toggledThreadIds.count - i - 1)).flatMap { $0 }
                                host.toggleThreadsSelection(threadIdsToToggle, selected: !state.selecting)
                                break
                            }
                        }
                        if !previouslyToggled {
                            updatedToggledThreadIds = state.toggledThreadIds
                            let isSelected = host.currentState.selectedThreadIds.contains(threadId)
                            if state.selecting != isSelected {
                                updatedToggledThreadIds.append([threadId])
                                host.toggleThreadsSelection([threadId], selected: state.selecting)
                            }
                        }
                        self.threadState = (state.selecting, state.initialThreadId, updatedToggledThreadIds)
                    }
                }
            }
        case .savedMessagesChats:
            break
        }
        guard hasState else {
            return
        }
        // Near an edge the list scrolls under the fingers, after 0.45 s, faster the closer (CLN:4334-4398).
        let scrollingAreaHeight: CGFloat = 50.0
        if location.y < scrollingAreaHeight + insets.top || location.y > height - scrollingAreaHeight - insets.bottom {
            if location.y < height / 2.0 {
                self.scrollDelta = (scrollingAreaHeight - (location.y - insets.top)) / scrollingAreaHeight
            } else {
                self.scrollDelta = -(scrollingAreaHeight - min(scrollingAreaHeight, max(0.0, (height - insets.bottom - location.y)))) / scrollingAreaHeight
            }
            if let displayLink = self.scrollDisplayLink {
                displayLink.isPaused = false
            } else if self.scrollActivationTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 0.45, repeat: false, completion: { [weak self] in
                    self?.setupScrolling()
                }, queue: .mainQueue())
                timer.start()
                self.scrollActivationTimer = timer
            }
        } else {
            self.scrollDisplayLink?.isPaused = true
            self.scrollActivationTimer?.invalidate()
            self.scrollActivationTimer = nil
        }
    }

    private func setupScrolling() {
        self.scrollDisplayLink = ConstantDisplayLinkAnimator(update: { [weak self] in
            guard let self else {
                return
            }
            self.scrollActivationTimer = nil
            guard let delta = self.scrollDelta, let page = self.page else {
                return
            }
            let distance: CGFloat = 15.0 * min(1.0, 0.15 + abs(delta * delta))
            // Towards the top (`delta > 0`) the content moves down.
            let _ = page.listView.coreList.scroll(by: delta > 0.0 ? distance : -distance)
            if let location = self.lastLocation {
                if !self.skipUpdate {
                    self.handle(location: location)
                }
                self.skipUpdate = !self.skipUpdate
            }
        })
        self.scrollDisplayLink?.isPaused = false
    }
}
