import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

private final class ManagedChatListHolesState {
    private var currentHole: (ChatListHolesEntry, Disposable)?
    
    func clearDisposables() -> [Disposable] {
        if let (_, disposable) = self.currentHole {
            self.currentHole = nil
            return [disposable]
        } else {
            return []
        }
    }
    
    /// `last` is filled when no other hole is left, and makes way for one that comes.
    func update(entries: [ChatListHolesEntry], last: ChatListHolesEntry?) -> (removed: [Disposable], added: [ChatListHolesEntry: MetaDisposable]) {
        var removed: [Disposable] = []
        var added: [ChatListHolesEntry: MetaDisposable] = [:]
        
        if let (entry, disposable) = self.currentHole {
            if !entries.contains(entry) || (entry == last && entries.count > 1) {
                removed.append(disposable)
                self.currentHole = nil
            }
        }
        
        if self.currentHole == nil, let entry = entries.first(where: { $0 != last }) ?? entries.first {
            let disposable = MetaDisposable()
            self.currentHole = (entry, disposable)
            added[entry] = disposable
        }
        
        return (removed, added)
    }
}

/// The chat list's holes the views show, filled one at a time, the highest first. With `stateManager` on the core path
/// (`usesLeanSyncCore`) the holes go to its chat-list machine, which fills them (M4); otherwise they are filled here. An
/// archive that was left out is filled without a view once the server answers (`LeftOutArchive`).
func managedChatListHoles(network: Network, postbox: Postbox, accountPeerId: PeerId, stateManager: AccountStateManager? = nil, leftOutArchivePause: Double = 30.0) -> Signal<Void, NoError> {
    return Signal { _ in
        let core = stateManager.flatMap { $0.usesLeanSyncCore ? $0 : nil }
        let state = Atomic(value: ManagedChatListHolesState())
        
        let topRootHoleKey: PostboxViewKey = .allChatListHoles(.root)
        let topArchiveHoleKey: PostboxViewKey = .allChatListHoles(Namespaces.PeerGroup.archive)
        let filtersKey: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.chatListFilters]))
        let combinedView = postbox.combinedView(keys: [topRootHoleKey, topArchiveHoleKey, filtersKey])
        
        let archiveSignal = leftOutArchive(postbox: postbox, network: network, pause: leftOutArchivePause)
        let archiveEntry = ChatListHolesEntry(groupId: Namespaces.PeerGroup.archive, hole: topChatListHole)
        let disposable = combineLatest(postbox.chatListHolesView(), combinedView, archiveSignal).start(next: { view, combinedView, archive in
            var entries = Array(view.entries).sorted(by: { lhs, rhs in
                return lhs.hole.index > rhs.hole.index
            })
            
            if let preferencesView = combinedView.views[filtersKey] as? PreferencesView, let filtersState = preferencesView.values[PreferencesKeys.chatListFilters]?.get(ChatListFiltersState.self), !filtersState.filters.isEmpty {
                if let topRootHole = combinedView.views[topRootHoleKey] as? AllChatListHolesView, let hole = topRootHole.latestHole {
                    let entry = ChatListHolesEntry(groupId: .root, hole: hole)
                    if !entries.contains(entry) {
                        entries.append(entry)
                    }
                }
                if let topArchiveHole = combinedView.views[topArchiveHoleKey] as? AllChatListHolesView, let hole = topArchiveHole.latestHole {
                    if !view.entries.contains(ChatListHolesEntry(groupId: Namespaces.PeerGroup.archive, hole: hole)) {
                        let entry = ChatListHolesEntry(groupId: Namespaces.PeerGroup.archive, hole: hole)
                        if !entries.contains(entry) {
                            entries.append(entry)
                        }
                    }
                }
            }
            
            switch archive {
            case .no:
                break
            case .waiting:
                entries.removeAll(where: { $0 == archiveEntry })
            case .answers:
                if !entries.contains(archiveEntry) {
                    entries.append(archiveEntry)
                }
            }
            
            if let core {
                core.showChatListHoles(entries)
                return
            }
            let (removed, added) = state.with { state in
                return state.update(entries: entries, last: archive == .answers ? archiveEntry : nil)
            }
            
            for disposable in removed {
                disposable.dispose()
            }
            
            for (entry, disposable) in added {
                disposable.set(fetchChatListHole(postbox: postbox, network: network, accountPeerId: accountPeerId, groupId: entry.groupId, hole: entry.hole).start())
            }
        })
        
        return ActionDisposable {
            disposable.dispose()
            core?.showChatListHoles([])
            for disposable in state.with({ state -> [Disposable] in
                state.clearDisposables()
            }) {
                disposable.dispose()
            }
        }
    }
}

private final class ManagedForumTopicListHolesState {
    private var currentHoles: [ForumTopicListHolesEntry: Disposable] = [:]
    
    func clearDisposables() -> [Disposable] {
        let disposables = Array(self.currentHoles.values)
        self.currentHoles.removeAll()
        return disposables
    }
    
    func update(entries: [ForumTopicListHolesEntry]) -> (removed: [Disposable], added: [ForumTopicListHolesEntry: MetaDisposable]) {
        var removed: [Disposable] = []
        var added: [ForumTopicListHolesEntry: MetaDisposable] = [:]
        
        for entry in entries {
            if self.currentHoles[entry] == nil {
                let disposable = MetaDisposable()
                added[entry] = disposable
                self.currentHoles[entry] = disposable
            }
        }
        
        var removedKeys: [ForumTopicListHolesEntry] = []
        for (entry, disposable) in self.currentHoles {
            if !entries.contains(entry) {
                removed.append(disposable)
                removedKeys.append(entry)
            }
        }
        for key in removedKeys {
            self.currentHoles.removeValue(forKey: key)
        }
        
        return (removed, added)
    }
}

/// The wait before a topic-list page that failed is asked again, after its `failures`-th failure in a row: 200 ms per
/// failure, at most 5 s (the account machine's `retryDelay`, which the chat list's fills back off with on the core path).
func forumTopicListRetryDelay(failures: Int) -> Double {
    return min(5.0, 0.2 * Double(failures))
}

/// One topic-list page, written; a failed one is asked again after `forumTopicListRetryDelay` while its entry is shown
/// (disposing it ends the retries). A failure ended it for good while the entry stayed tracked, so the list stopped at
/// that page until the view closed (M5c's L-3).
private func fillForumTopicListHole(network: Network, postbox: Postbox, accountPeerId: PeerId, entry: ForumTopicListHolesEntry) -> Signal<Never, NoError> {
    // The counter changes noted before each attempt's request goes out: a topic key changed since takes nothing from the
    // page.
    let counterMark = Atomic<Int64?>(value: nil)
    let page: Signal<Never, LoadMessageHistoryThreadsError> = (postbox.transaction { transaction -> Void in
        let _ = counterMark.swap(transaction.messageCounterChangeMark())
    }
    |> castError(LoadMessageHistoryThreadsError.self)
    |> mapToSignal { _ -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> in
        return _internal_requestMessageHistoryThreads(accountPeerId: accountPeerId, postbox: postbox, network: network, peerId: entry.peerId, query: nil, offsetIndex: entry.index, limit: 100)
    })
    |> mapToSignal { result -> Signal<Never, LoadMessageHistoryThreadsError> in
        // The stories the page's top messages show are resolved before it is written, as a history fill's are: one no
        // longer live (nothing else stores it) stayed unresolved until something else asked (the truth server's stories
        // wait, 2026-11-06; the owner: "This is serious and needs to be resolved").
        return (postbox.transaction { transaction -> AccumulatedPeers in
            return AccumulatedPeers(transaction: transaction, chats: result.chats, users: result.users)
        }
        |> mapToSignal { peers -> Signal<LoadMessageHistoryThreadsResult, NoError> in
            return resolveAssociatedStories(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, messages: result.messages, additionalPeers: peers, result: result)
        }
        |> mapToSignal { result -> Signal<Void, NoError> in
            return postbox.transaction { transaction in
                return applyLoadMessageHistoryThreadsResults(accountPeerId: accountPeerId, transaction: transaction, results: [result], counterWrite: .page, counterMark: counterMark.with { $0 })
            }
        })
        |> castError(LoadMessageHistoryThreadsError.self)
        |> ignoreValues
    }
    return retryingOnError(page, retryDelay: { _, failures in
        return forumTopicListRetryDelay(failures: failures)
    })
    |> `catch` { _ -> Signal<Never, NoError> in
        // Unreachable: every failure is asked again.
        return .complete()
    }
}

/// On the core path (`stateManager` with the Lean sync core on) the shown holes go to the topic lists' machine, which fills
/// them (M5c); otherwise each is filled here.
func managedForumTopicListHoles(network: Network, postbox: Postbox, accountPeerId: PeerId, stateManager: AccountStateManager? = nil) -> Signal<Void, NoError> {
    return Signal { _ in
        let core = stateManager.flatMap { $0.usesLeanSyncCore ? $0 : nil }
        let state = Atomic(value: ManagedForumTopicListHolesState())
        
        let disposable = postbox.forumTopicListHolesView().start(next: { view in
            let entries = Array(view.entries)
            
            if let core {
                core.showTopicListHoles(entries)
                return
            }
            
            let (removed, added) = state.with { state in
                return state.update(entries: entries)
            }
            
            for disposable in removed {
                disposable.dispose()
            }
            
            for (entry, disposable) in added {
                disposable.set(fillForumTopicListHole(network: network, postbox: postbox, accountPeerId: accountPeerId, entry: entry).start())
            }
        })
        
        return ActionDisposable {
            disposable.dispose()
            core?.showTopicListHoles([])
            for disposable in state.with({ state -> [Disposable] in
                state.clearDisposables()
            }) {
                disposable.dispose()
            }
        }
    }
}
