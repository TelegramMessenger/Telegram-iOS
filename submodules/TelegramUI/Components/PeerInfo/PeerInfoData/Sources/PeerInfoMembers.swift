import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TemporaryCachedPeerDataManager

public enum PeerInfoMemberRole {
    case creator
    case admin
    case member
}

public enum PeerInfoMember: Equatable {
    case channelMember(participant: RenderedChannelParticipant, storyStats: EnginePeerStoryStats?)
    case legacyGroupMember(peer: EngineRenderedPeer, role: PeerInfoMemberRole, invitedBy: EnginePeer.Id?, presence: TelegramUserPresence?, storyStats: EnginePeerStoryStats?, rank: String?)
    case account(peer: EngineRenderedPeer)

    public var id: EnginePeer.Id {
        switch self {
        case let .channelMember(participant, _):
            return participant.peer.id
        case let .legacyGroupMember(peer, _, _, _, _, _):
            return peer.peerId
        case let .account(peer):
            return peer.peerId
        }
    }

    public var peer: EnginePeer {
        switch self {
        case let .channelMember(participant, _):
            return participant.peer
        case let .legacyGroupMember(peer, _, _, _, _, _):
            return peer.peers[peer.peerId]!
        case let .account(peer):
            return peer.peer!
        }
    }
    
    public var presence: TelegramUserPresence? {
        switch self {
        case let .channelMember(participant, _):
            return participant.presences[participant.peer.id] as? TelegramUserPresence
        case let .legacyGroupMember(_, _, _, presence, _, _):
            return presence
        case .account:
            return nil
        }
    }
    
    public var role: PeerInfoMemberRole {
        switch self {
        case let .channelMember(participant, _):
            switch participant.participant {
            case .creator:
                return .creator
            case let .member(_, _, adminInfo, _, _, _):
                if adminInfo != nil {
                    return .admin
                } else {
                    return .member
                }
            }
        case let .legacyGroupMember(_, role, _, _, _, _):
            return role
        case .account:
            return .member
        }
    }
    
    public var rank: String? {
        switch self {
            case let .channelMember(participant, _):
                switch participant.participant {
                case let .creator(_, _, rank):
                    return rank
                case let .member(_, _, _, _, rank, _):
                    return rank
                }
            case let .legacyGroupMember(_, _, _, _, _, rank):
                return rank
            case .account:
                return nil
        }
    }
    
    public var storyStats: EnginePeerStoryStats? {
        switch self {
        case let .channelMember(_, value):
            return value
        case let .legacyGroupMember(_, _, _, _, value, _):
            return value
        case .account:
            return nil
        }
    }
}

public enum PeerInfoMembersDataState: Equatable {
    case loading(isInitial: Bool)
    case ready(canLoadMore: Bool)
}

public struct PeerInfoMembersState: Equatable {
    public var canAddMembers: Bool
    public var members: [PeerInfoMember]
    public var dataState: PeerInfoMembersDataState
}

private func membersSortedByPresence(_ members: [PeerInfoMember], accountPeerId: EnginePeer.Id) -> [PeerInfoMember] {
    return members.sorted(by: { lhs, rhs in
        if lhs.id == accountPeerId {
            return true
        } else if rhs.id == accountPeerId {
            return false
        }
        
        let lhsPresence = lhs.presence
        let rhsPresence = rhs.presence
        if let lhsPresence = lhsPresence, let rhsPresence = rhsPresence {
            if lhsPresence.status < rhsPresence.status {
                return false
            } else if lhsPresence.status > rhsPresence.status {
                return true
            }
        } else if let _ = lhsPresence {
            return true
        } else if let _ = rhsPresence {
            return false
        }
        return lhs.id < rhs.id
    })
}

private final class PeerInfoMembersContextImpl {
    private let queue: Queue
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    
    private var canAddMembers = false
    private var members: [PeerInfoMember] = []
    private var dataState: PeerInfoMembersDataState = .loading(isInitial: true)
    private var removingMemberIds: [EnginePeer.Id: Disposable] = [:]
    private var membersHidden: Bool?
    
    private var participantsVersion: Int32?
    
    private let stateValue = Promise<PeerInfoMembersState>()
    var state: Signal<PeerInfoMembersState, NoError> {
        return self.stateValue.get()
    }
    private let disposable = MetaDisposable()
    private let peerDisposable = MetaDisposable()
    private var channelMembersControl: PeerChannelMemberCategoryControl?
    
    init(queue: Queue, context: AccountContext, peerId: EnginePeer.Id) {
        self.queue = queue
        self.context = context
        self.peerId = peerId
        
        self.pushState()
        
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            let (disposable, control) = context.peerChannelMemberCategoriesContextsManager.recent(engine: context.engine, accountPeerId: context.account.peerId, peerId: peerId, requestUpdate: true, updated: { [weak self] state in
                queue.async {
                    guard let strongSelf = self else {
                        return
                    }
                    let unsortedMembers = state.list.map { item -> PeerInfoMember in
                        return .channelMember(participant: item, storyStats: state.peerStoryStats[item.peer.id])
                    }
                    let members: [PeerInfoMember]
                    if unsortedMembers.count <= 50 {
                        members = membersSortedByPresence(unsortedMembers, accountPeerId: strongSelf.context.account.peerId)
                    } else {
                        members = unsortedMembers
                    }
                    strongSelf.members = members
                    switch state.loadingState {
                    case let .loading(initial):
                        strongSelf.dataState = .loading(isInitial: initial)
                    case let .ready(hasMore):
                        strongSelf.dataState = .ready(canLoadMore: hasMore)
                    }
                    strongSelf.pushState()
                }
            })
            self.disposable.set(disposable)
            self.channelMembersControl = control
            
            self.peerDisposable.set((context.account.postbox.peerView(id: peerId)
            |> deliverOn(self.queue)).startStrict(next: { [weak self] view in
                guard let strongSelf = self else {
                    return
                }
                
                if let channel = peerViewMainPeer(view) as? TelegramChannel {
                    var canAddMembers = false
                    switch channel.info {
                    case .broadcast:
                        break
                    case .group:
                        if channel.flags.contains(.isCreator) || channel.hasPermission(.inviteMembers) {
                            canAddMembers = true
                        }
                    }
                    strongSelf.canAddMembers = canAddMembers
                    strongSelf.pushState()
                }
                
                var membersHidden: Bool?
                if let cachedData = view.cachedData as? CachedChannelData, case let .known(value) = cachedData.membersHidden {
                    membersHidden = value.value
                }
                
                if strongSelf.membersHidden != membersHidden {
                    let shouldResetList = strongSelf.membersHidden != nil
                    strongSelf.membersHidden = membersHidden
                    
                    if shouldResetList, let control = strongSelf.channelMembersControl {
                        context.peerChannelMemberCategoriesContextsManager.reset(peerId: peerId, control: control)
                    }
                }
            }))
        } else if peerId.namespace == Namespaces.Peer.CloudGroup {
            self.disposable.set((context.account.postbox.peerView(id: peerId)
            |> deliverOn(self.queue)).startStrict(next: { [weak self] view in
                guard let strongSelf = self, let cachedData = view.cachedData as? CachedGroupData, let participantsData = cachedData.participants else {
                    return
                }
                
                if let currentVersion = strongSelf.participantsVersion, currentVersion > participantsData.version {
                    return
                }
                
                strongSelf.participantsVersion = participantsData.version
                
                var unsortedMembers: [PeerInfoMember] = []
                for participant in participantsData.participants {
                    if let peer = view.peers[participant.peerId] {
                        let role: PeerInfoMemberRole
                        let invitedBy: EnginePeer.Id?
                        let rank: String?
                        switch participant {
                        case let .creator(_, rankValue):
                            role = .creator
                            invitedBy = nil
                            rank = rankValue
                        case let .admin(_, invitedByValue, _, rankValue):
                            role = .admin
                            invitedBy = invitedByValue
                            rank = rankValue
                        case let .member(_, invitedByValue, _, rankValue):
                            role = .member
                            invitedBy = invitedByValue
                            rank = rankValue
                        }
                        unsortedMembers.append(.legacyGroupMember(peer: EngineRenderedPeer(peer: EnginePeer(peer)), role: role, invitedBy: invitedBy, presence: view.peerPresences[participant.peerId] as? TelegramUserPresence, storyStats: view.memberStoryStats[participant.peerId], rank: rank))
                    }
                }
                
                if let group = peerViewMainPeer(view) as? TelegramGroup {
                    var canAddMembers = false
                    switch group.role {
                        case .admin, .creator:
                            canAddMembers = true
                        case .member:
                            break
                    }
                    if !group.hasBannedPermission(.banAddMembers) {
                        canAddMembers = true
                    }
                    strongSelf.canAddMembers = canAddMembers
                }
                
                strongSelf.members = membersSortedByPresence(unsortedMembers, accountPeerId: strongSelf.context.account.peerId)
                strongSelf.dataState = .ready(canLoadMore: false)
                strongSelf.pushState()
            }))
        } else {
            self.dataState = .ready(canLoadMore: false)
            self.pushState()
        }
    }
    
    deinit {
        self.disposable.dispose()
        self.peerDisposable.dispose()
        for (_, disposable) in self.removingMemberIds {
            disposable.dispose()
        }
    }
    
    private func pushState() {
        if self.removingMemberIds.isEmpty {
            self.stateValue.set(.single(PeerInfoMembersState(canAddMembers: self.canAddMembers, members: self.members, dataState: self.dataState)))
        } else {
            self.stateValue.set(.single(PeerInfoMembersState(canAddMembers: self.canAddMembers, members: self.members.filter { member in
                return self.removingMemberIds[member.id] == nil
            }, dataState: self.dataState)))
        }
    }
    
    func loadMore() {
        if case .ready(true) = self.dataState, let channelMembersControl = self.channelMembersControl {
            self.context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: self.peerId, control: channelMembersControl)
        }
    }
    
    func removeMember(memberId: EnginePeer.Id, failed: @escaping () -> Void) {
        if self.removingMemberIds[memberId] == nil {
            let signal: Signal<Never, RemovePeerMemberError>
            if self.peerId.namespace == Namespaces.Peer.CloudChannel {
                signal = context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(engine: self.context.engine, peerId: self.peerId, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max))
                |> ignoreValues
                |> castError(RemovePeerMemberError.self)
            } else {
                signal = self.context.engine.peers.removePeerMember(peerId: self.peerId, memberId: memberId)
                |> ignoreValues
            }
            let completed: () -> Void = { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                if let disposable = strongSelf.removingMemberIds.removeValue(forKey: memberId) {
                    disposable.dispose()
                    strongSelf.pushState()
                }
            }
            let disposable = MetaDisposable()
            self.removingMemberIds[memberId] = disposable
            
            self.pushState()
            
            // A refused removal brings the row back and says so (issue #266: it came back with nothing said).
            disposable.set((signal
            |> deliverOn(self.queue)).startStrict(error: { _ in
                completed()
                failed()
            }, completed: {
                completed()
            }))
        }
    }
}

public final class PeerInfoMembersContext: Equatable {
    private let queue = Queue.mainQueue()
    private let impl: QueueLocalObject<PeerInfoMembersContextImpl>
    
    public var state: Signal<PeerInfoMembersState, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.state.start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public init(context: AccountContext, peerId: EnginePeer.Id) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return PeerInfoMembersContextImpl(queue: queue, context: context, peerId: peerId)
        })
    }
    
    public func loadMore() {
        self.impl.with { impl in
            impl.loadMore()
        }
    }
    
    /// `failed` runs on the main queue when the removal is refused; the member is back in the state by then.
    public func removeMember(memberId: EnginePeer.Id, failed: @escaping () -> Void) {
        self.impl.with { impl in
            impl.removeMember(memberId: memberId, failed: failed)
        }
    }
    
    public static func ==(lhs: PeerInfoMembersContext, rhs: PeerInfoMembersContext) -> Bool {
        return lhs === rhs
    }
}
