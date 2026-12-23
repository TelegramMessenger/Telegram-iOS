import Foundation
import XCTest
import TelegramApi
@testable import TelegramCore

/// One operation of a differential session: a change the environment makes to the server, or a request.
enum ModelOperation: CustomStringConvertible {
    case receive(TruthPeer, from: Int64?)
    case sendFromOtherDevice(TruthPeer)
    case edit(TruthPeer, id: Int32)
    case delete(TruthPeer, ids: [Int32])
    case clearHistory(TruthPeer)
    case holdsClock(Bool)
    case noteDelivered(channelId: Int64, pts: Int32)
    case request(TruthRequest)
    /// Forums and saved messages (M5c).
    case createTopic(forum: Int64, from: Int64?, closed: Bool, hidden: Bool, pinned: Bool)
    case receiveInTopic(forum: Int64, topic: Int32?, from: Int64?)
    case deleteTopic(forum: Int64, topic: Int32)
    case saveMessage(savedPeer: Int64)
    /// Read state (M6a): a chat read elsewhere (or its outbox read by the other side), a forum topic read elsewhere.
    case readElsewhere(chat: TruthPeer, outbox: Bool, maxId: Int32)
    case readTopicElsewhere(forum: Int64, topic: Int32, maxId: Int32)
    /// The outbox (M6b): the root list's pinned chats set elsewhere, a chat archived or unarchived elsewhere, a draft set
    /// (or cleared) elsewhere.
    case pinnedElsewhere(order: [TruthPeer])
    case archiveElsewhere(chat: TruthPeer, archive: Bool)
    case draftElsewhere(chat: TruthPeer, text: String)

    var description: String {
        switch self {
        case let .receive(chat, from):
            return "receive \(chat) from \(from.map { "\($0)" } ?? "-")"
        case let .sendFromOtherDevice(chat):
            return "sendFromOtherDevice \(chat)"
        case let .edit(chat, id):
            return "edit \(chat) \(id)"
        case let .delete(chat, ids):
            return "delete \(chat) \(ids)"
        case let .clearHistory(chat):
            return "clearHistory \(chat)"
        case let .holdsClock(holds):
            return "holdsClock \(holds)"
        case let .noteDelivered(channelId, pts):
            return "noteDelivered \(channelId) \(pts)"
        case let .request(request):
            return "request \(request)"
        case let .createTopic(forum, from, closed, hidden, pinned):
            return "createTopic \(forum) from \(from.map { "\($0)" } ?? "-") closed=\(closed) hidden=\(hidden) pinned=\(pinned)"
        case let .receiveInTopic(forum, topic, from):
            return "receiveInTopic \(forum) \(topic.map { "\($0)" } ?? "General") from \(from.map { "\($0)" } ?? "-")"
        case let .deleteTopic(forum, topic):
            return "deleteTopic \(forum) \(topic)"
        case let .saveMessage(savedPeer):
            return "saveMessage \(savedPeer)"
        case let .readElsewhere(chat, outbox, maxId):
            return "readElsewhere \(chat) \(outbox ? "outbox" : "inbox") \(maxId)"
        case let .readTopicElsewhere(forum, topic, maxId):
            return "readTopicElsewhere \(forum) \(topic) \(maxId)"
        case let .pinnedElsewhere(order):
            return "pinnedElsewhere \(order)"
        case let .archiveElsewhere(chat, archive):
            return "archiveElsewhere \(chat) \(archive)"
        case let .draftElsewhere(chat, text):
            return "draftElsewhere \(chat) \"\(text)\""
        }
    }
}

/// The first disagreement of a differential session.
struct ModelMismatch: CustomStringConvertible {
    let seed: UInt64
    let step: Int
    let operation: String
    let truth: String
    let model: String

    var description: String {
        return "seed \(seed), step \(step), \(operation):\n--- truth server\n\(truth)\n--- model\n\(model)"
    }
}

extension TruthLimits {
    /// Small enough that sessions slice differences and make channels too long often.
    static let small = TruthLimits(differenceSlice: 3, channelDifferenceTooLong: 5, channelTooLongMessages: 2)
}

/// Runs a seed's operations on the truth server (`TruthWorld`, `truthAnswer`) and on the Lean model side by side, and
/// compares after every operation (differential test 1, spec section 8).
final class ServerModelDriver {
    static let baseDate: Int32 = 1_700_000_000

    let seed: UInt64
    let world: TruthWorld
    let model: SyncModelServerRef
    let limits: TruthLimits
    private var random: TruthRandom
    /// The last dialog of the previous `getDialogs` answer: the next page's offset.
    private var lastDialog: (date: Int32, id: Int32, peer: TruthPeer)?
    /// Forums and saved messages (M5c): their operations' draws, a stream of their own (none without them, so a shape
    /// without draws what it always drew), and the last topic and saved dialog of the previous page: the next one's offset.
    private var topicRandom: TruthRandom
    private var lastTopic: (date: Int32, id: Int32, topic: Int32)?
    private var lastSaved: (date: Int32, id: Int32)?
    /// Read state (M6a): its operations' and requests' draws, a stream of their own (none without read states).
    private var readRandom: TruthRandom
    /// The outbox (M6b): its operations' and requests' draws, a stream of their own (none without the outbox's copies).
    private var outboxRandom: TruthRandom

    /// `initialMessagesPerChat` 0 ... 0 starts every counter level, so a private chat's and a channel's tops can share
    /// an id (a tie the chat list breaks by `PeerId.toInt64()`).
    init(seed: UInt64, shape: TruthShape, limits: TruthLimits, initialMessagesPerChat: ClosedRange<Int> = 3 ... 8) {
        LeanSyncModel.ensureInitialized()
        self.seed = seed
        self.limits = limits
        self.random = TruthRandom(seed: seed ^ 0x6d6f64656c)
        self.topicRandom = TruthRandom(seed: seed ^ 0x70b1c)
        self.readRandom = TruthRandom(seed: seed ^ 0x2eadc)
        self.outboxRandom = TruthRandom(seed: seed ^ 0x0b0c5c)
        self.world = TruthWorld(seed: seed, initialMessagesPerChat: initialMessagesPerChat, baseDate: ServerModelDriver.baseDate, shape: shape)
        // The model's forums are megagroups it marks (`Shape.forums`), after the others, as `TruthWorld.channels` orders them.
        self.model = syncModelMakeWith(shape: SyncModelShape(users: shape.users.map(UInt64.init), basicGroups: shape.basicGroups.map(UInt64.init), broadcastChannels: shape.broadcastChannels.map(UInt64.init), megagroups: (shape.megagroups + shape.forums).map(UInt64.init), groupMembers: shape.groupMembers.map(UInt64.init), forums: shape.forums.map(UInt64.init), savedMessages: shape.savedMessages, readStates: shape.readStates, outbox: shape.outbox, pinned: [], archived: []), baseDate: UInt64(ServerModelDriver.baseDate))
        // The world's initial messages, in the order it made them: every message advanced the clock, so by date.
        let logs = [self.world.accountLog] + self.world.channels.map { self.world.channelLogs[$0] ?? [] }
        var initial: [TruthMessage] = []
        for entry in logs.joined() {
            if case let .newMessage(message) = entry.event {
                initial.append(message)
            }
        }
        initial.sort(by: { $0.date < $1.date })
        precondition(Set(initial.map { $0.date }).count == initial.count, "initial messages share a date")
        for message in initial {
            if case let .channel(forumId) = message.chat, self.world.isForum(message.chat) {
                if message.createsTopic, let topic = self.world.topics(message.chat).first(where: { $0.id == message.id }) {
                    let _ = syncModelCreateTopic(server: self.model, forum: UInt64(forumId), fromUser: message.fromUserId.map(UInt64.init), closed: topic.closed, hidden: topic.hidden, pinned: topic.pinned)
                } else {
                    let _ = syncModelReceiveInTopic(server: self.model, forum: UInt64(forumId), topic: message.topic.map(UInt64.init), fromUser: message.fromUserId.map(UInt64.init))
                }
            } else if let savedPeer = message.savedPeer {
                let _ = syncModelSaveMessage(server: self.model, savedPeer: UInt64(savedPeer))
            } else if message.outgoing {
                let _ = syncModelSendFromOtherDevice(server: self.model, chat: modelPeer(message.chat))
            } else {
                let _ = syncModelReceive(server: self.model, chat: modelPeer(message.chat), fromUser: message.fromUserId.map(UInt64.init))
            }
        }
        for channelId in self.world.channels {
            syncModelNoteDelivered(server: self.model, channelId: UInt64(channelId), pts: UInt64(self.world.channelPts[channelId] ?? 0))
        }
        if shape.readStates {
            // The world starts with everything read (`TruthWorld.markAllRead`).
            syncModelMarkAllRead(server: self.model)
        }
    }

    private var limitsModel: SyncModelLimits {
        return SyncModelLimits(differenceSlice: UInt64(self.limits.differenceSlice), channelDifferenceTooLong: UInt64(self.limits.channelDifferenceTooLong), channelTooLongMessages: UInt64(self.limits.channelTooLongMessages))
    }

    /// The first mismatch of `steps` operations, after comparing the two initial worlds.
    func run(steps: Int) -> ModelMismatch? {
        if let mismatch = self.compareWorlds(step: 0, operation: "initial world") {
            return mismatch
        }
        for step in 1 ... steps {
            let operation = self.draw()
            let (truth, model) = self.apply(operation)
            if truth != model {
                return ModelMismatch(seed: self.seed, step: step, operation: operation.description, truth: truth, model: model)
            }
            let truthSummary = canonicalTruthSummary(self.world)
            let modelSummary = canonicalModelSummary(syncModelSummary(server: self.model))
            if truthSummary != modelSummary {
                return ModelMismatch(seed: self.seed, step: step, operation: "summary after \(operation)", truth: truthSummary, model: modelSummary)
            }
        }
        return self.compareWorlds(step: steps, operation: "final world")
    }

    private func compareWorlds(step: Int, operation: String) -> ModelMismatch? {
        let truthSummary = canonicalTruthSummary(self.world)
        let modelSummary = canonicalModelSummary(syncModelSummary(server: self.model))
        if truthSummary != modelSummary {
            return ModelMismatch(seed: self.seed, step: step, operation: operation, truth: truthSummary, model: modelSummary)
        }
        for chat in self.world.chats() {
            let truth = canonicalTruthMessages(self.world, chat)
            let model = canonicalModelMessages(syncModelExisting(server: self.model, chat: modelPeer(chat)))
            if truth != model {
                return ModelMismatch(seed: self.seed, step: step, operation: "\(operation): messages of \(chat)", truth: truth, model: model)
            }
        }
        if self.world.shape.readStates {
            let truth = canonicalTruthReadMarks(self.world)
            let model = canonicalModelReadMarks(syncModelReadMarks(server: self.model))
            if truth != model {
                return ModelMismatch(seed: self.seed, step: step, operation: "\(operation): read marks", truth: truth, model: model)
            }
        }
        if self.world.shape.outbox {
            let truth = canonicalTruthOutbox(self.world)
            let model = canonicalModelOutbox(syncModelOutboxCopies(server: self.model))
            if truth != model {
                return ModelMismatch(seed: self.seed, step: step, operation: "\(operation): outbox copies", truth: truth, model: model)
            }
        }
        for forumId in self.world.forums {
            let truth = canonicalTruthTopics(self.world, .channel(forumId))
            let model = canonicalModelTopics(syncModelTopics(server: self.model, forum: UInt64(forumId)))
            if truth != model {
                return ModelMismatch(seed: self.seed, step: step, operation: "\(operation): topics of \(forumId)", truth: truth, model: model)
            }
        }
        return nil
    }

    /// Applies the operation to both sides; the two texts to compare.
    func apply(_ operation: ModelOperation) -> (String, String) {
        switch operation {
        case let .receive(chat, from):
            let truth = self.world.receive(in: chat, from: from, text: "m")
            let model = syncModelReceive(server: self.model, chat: modelPeer(chat), fromUser: from.map(UInt64.init))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .sendFromOtherDevice(chat):
            let truth = self.world.sendFromOtherDevice(in: chat, text: "out")
            let model = syncModelSendFromOtherDevice(server: self.model, chat: modelPeer(chat))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .edit(chat, id):
            let truth = self.world.edit(chat, id, text: "edited \(self.world.pts)")
            let model = syncModelEdit(server: self.model, chat: modelPeer(chat), id: UInt64(id))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .delete(chat, ids):
            let truth = self.world.delete(chat, ids)
            let model = syncModelDelete(server: self.model, chat: modelPeer(chat), ids: ids.map(UInt64.init))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .clearHistory(chat):
            let truth = self.world.clearHistory(chat)
            let model = syncModelClearHistory(server: self.model, chat: modelPeer(chat))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .holdsClock(holds):
            self.world.holdsClock = holds
            syncModelSetHoldsClock(server: self.model, holds: holds)
            return ("", "")
        case let .noteDelivered(channelId, pts):
            self.world.deliveredChannelPts[channelId] = max(self.world.deliveredChannelPts[channelId] ?? 0, pts)
            syncModelNoteDelivered(server: self.model, channelId: UInt64(channelId), pts: UInt64(pts))
            return ("", "")
        case let .request(request):
            let truthValue = truthAnswer(request, world: self.world, limits: self.limits)
            let model = syncModelAnswerExt(server: self.model, limits: self.limitsModel, request: modelRequest(request))
            if case .getDialogs = request, let dialogs = truthValue as? Api.messages.Dialogs {
                self.noteLastDialog(dialogs)
            }
            if case .getForumTopics = request, let topics = truthValue as? Api.messages.ForumTopics {
                self.noteLastTopic(topics)
            }
            if case .getSavedDialogs = request, let saved = truthValue as? Api.messages.SavedDialogs {
                self.noteLastSaved(saved)
            }
            return (canonicalTruthAnswer(truthValue), canonicalModelAnswer(model))
        case let .createTopic(forum, from, closed, hidden, pinned):
            let truth = self.world.createTopic(.channel(forum), closed: closed, hidden: hidden, pinned: pinned, from: from)
            let model = syncModelCreateTopic(server: self.model, forum: UInt64(forum), fromUser: from.map(UInt64.init), closed: closed, hidden: hidden, pinned: pinned)
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .receiveInTopic(forum, topic, from):
            let truth = self.world.receiveInTopic(.channel(forum), topic: topic, from: from)
            let model = syncModelReceiveInTopic(server: self.model, forum: UInt64(forum), topic: topic.map(UInt64.init), fromUser: from.map(UInt64.init))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .deleteTopic(forum, topic):
            let truth = self.world.deleteTopic(.channel(forum), topic)
            let model = syncModelDeleteTopic(server: self.model, forum: UInt64(forum), topic: UInt64(topic))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .saveMessage(savedPeer):
            let truth = self.world.saveMessage(savedPeer: savedPeer)
            let model = syncModelSaveMessage(server: self.model, savedPeer: UInt64(savedPeer))
            return (canonicalTruthEntry(truth), canonicalModelEntry(model))
        case let .readElsewhere(chat, outbox, maxId):
            let truth = self.world.readElsewhere(chat, outbox: outbox, maxId: maxId)
            let model = syncModelReadElsewhere(server: self.model, chat: modelPeer(chat), outbox: outbox, maxId: UInt64(maxId))
            return (canonicalTruthEntry(truth), canonicalModelReadEntry(model))
        case let .readTopicElsewhere(forum, topic, maxId):
            let truth = self.world.readTopicElsewhere(.channel(forum), topic: topic, maxId: maxId) != nil
            let model = syncModelReadTopicElsewhere(server: self.model, forum: UInt64(forum), topic: UInt64(topic), maxId: UInt64(maxId)) != nil
            return ("moved=\(truth)", "moved=\(model)")
        case let .pinnedElsewhere(order):
            let truth = self.world.pinnedElsewhere(order).map { entry -> String in
                if case let .pinnedOrder(pinned) = entry.event {
                    return pinned.map { $0.description }.joined(separator: ",")
                }
                return "?"
            } ?? "none"
            let model = syncModelPinnedElsewhere(server: self.model, order: order.map(modelPeer)).map { $0.map(modelPeerDescription).joined(separator: ",") } ?? "none"
            return (truth, model)
        case let .archiveElsewhere(chat, archive):
            let truth = self.world.editFolders([TruthFolderPeer(peer: chat, folderId: archive ? 1 : 0)])
            let model = syncModelEditFolders(server: self.model, peers: [SyncModelFolderPeer(peer: modelPeer(chat), folderId: archive ? 1 : 0)])
            return (canonicalTruthEntry(truth), canonicalModelFolderEntry(model))
        case let .draftElsewhere(chat, text):
            let truth = self.world.draftElsewhere(chat, text: text).map { canonicalTruthEntry($0) } ?? "none"
            let model = syncModelDraftElsewhere(server: self.model, chat: modelPeer(chat), text: text).map { "draft \(modelPeerDescription($0.chat)):\($0.text)" } ?? "none"
            return (truth, model)
        }
    }

    /// The last topic of a `getForumTopics` page: the next page's offset.
    private func noteLastTopic(_ answer: Api.messages.ForumTopics) {
        let payload = answer.payload
        guard case let .forumTopic(topic)? = payload.topics.last else {
            return
        }
        let date = payload.messages.compactMap { message -> Int32? in
            if case let .message(m) = message, m.id == topic.topMessage {
                return m.date
            }
            if case let .messageService(m) = message, m.id == topic.topMessage {
                return m.date
            }
            return nil
        }.first ?? topic.date
        self.lastTopic = (date, topic.topMessage, topic.id)
    }

    /// The last saved dialog of a `getSavedDialogs` page: the next page's offset.
    private func noteLastSaved(_ answer: Api.messages.SavedDialogs) {
        let messages: [Api.Message]
        switch answer {
        case let .savedDialogs(data):
            messages = data.messages
        case let .savedDialogsSlice(data):
            messages = data.messages
        case .savedDialogsNotModified:
            messages = []
        }
        if case let .message(m)? = messages.last {
            self.lastSaved = (m.date, m.id)
        }
    }

    /// The chat list's next page: from the last dialog of the previous `getDialogs` answer, or from the top.
    func nextDialogsPage(limit: Int32) -> ModelOperation {
        guard let last = self.lastDialog else {
            return .request(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: limit))
        }
        return .request(.getDialogs(folderId: nil, offsetDate: last.date, offsetId: last.id, offsetPeer: last.peer, limit: limit))
    }

    private func noteLastDialog(_ dialogs: Api.messages.Dialogs) {
        let messages: [Api.Message]
        switch dialogs {
        case let .dialogs(data):
            messages = data.messages
        case let .dialogsSlice(data):
            messages = data.messages
        case .dialogsNotModified:
            messages = []
        }
        guard let last = messages.last else {
            return
        }
        switch last {
        case let .message(data):
            self.lastDialog = (data.date, data.id, truthPeer(data.peerId))
        case let .messageService(data):
            self.lastDialog = (data.date, data.id, truthPeer(data.peerId))
        case .messageEmpty:
            break
        }
    }

    // MARK: Drawing operations

    private func draw(_ count: Int) -> Int {
        return Int(self.random.next() % UInt64(count))
    }

    private func pick<T>(_ items: [T]) -> T {
        return items[self.draw(items.count)]
    }

    private var nextAccountId: Int32 {
        var largest: Int32 = 0
        for entry in self.world.accountLog {
            if case let .newMessage(message) = entry.event {
                largest = max(largest, message.id)
            }
        }
        return largest + 1
    }

    private func draw() -> ModelOperation {
        while true {
            if let operation = self.drawOnce() {
                return operation
            }
        }
    }

    /// One operation, or nil when the draw would make the Swift world stop (an edit in an empty chat): draw again.
    private func drawOnce() -> ModelOperation? {
        // The outbox (M6b) draws from its own stream, one operation in four, with its copies only.
        if self.world.shape.outbox && self.outboxRandom.next() % 4 == 0 {
            return self.drawOutboxOperation()
        }
        // Read state (M6a) draws from its own stream, one operation in four, with read states only.
        if self.world.shape.readStates && self.readRandom.next() % 4 == 0 {
            return self.drawReadOperation()
        }
        // Forums and saved messages (M5c) draw from their own stream, one operation in three; never the other draws'
        // chats, so a shape without them draws what it always drew.
        if !self.world.topicLists.isEmpty && self.topicRandom.next() % 3 == 0 {
            return self.drawTopicOperation()
        }
        let chats = self.world.chats().filter { !self.world.isForum($0) && $0 != .selfUser }
        let regular = chats.filter { !$0.isChannel }
        let channels = self.world.channels
        let roll = self.draw(100)
        switch roll {
        case 0 ..< 10:
            let chat = self.pick(chats)
            let from: Int64? = self.draw(2) == 0 ? nil : self.pick(self.world.members(of: chat))
            return .receive(chat, from: from)
        case 10 ..< 14:
            return .sendFromOtherDevice(self.pick(chats))
        case 14 ..< 19:
            let chat = self.pick(chats)
            let existing = self.world.existing(chat)
            guard !existing.isEmpty else {
                return nil
            }
            return .edit(chat, id: self.pick(existing).id)
        case 19 ..< 23:
            let chat = self.pick(chats)
            var existing = self.world.existing(chat).map { $0.id }
            guard !existing.isEmpty else {
                return nil
            }
            var ids: [Int32] = []
            let count = 1 + self.draw(3)
            while ids.count < count && !existing.isEmpty {
                ids.append(existing.remove(at: self.draw(existing.count)))
            }
            return .delete(chat, ids: ids.sorted())
        case 23 ..< 25:
            return .clearHistory(self.pick(regular))
        case 25 ..< 30:
            return .holdsClock(!self.world.holdsClock)
        case 30 ..< 34:
            let channelId = self.pick(channels)
            let delivered = self.world.deliveredChannelPts[channelId] ?? 0
            let pts = self.world.channelPts[channelId] ?? 0
            guard pts >= delivered else {
                return nil
            }
            return .noteDelivered(channelId: channelId, pts: delivered + Int32(self.draw(Int(pts - delivered) + 1)))
        default:
            let request = self.drawRequest()
            return self.truthServerTraps(request) ? nil : .request(request)
        }
    }

    private func drawTopic(_ count: Int) -> Int {
        return Int(self.topicRandom.next() % UInt64(count))
    }

    private func drawOutbox(_ count: Int) -> Int {
        return Int(self.outboxRandom.next() % UInt64(count))
    }

    /// Up to three of `chats` (an unknown user one time in five), in a drawn order.
    private func drawOutboxOrder(_ chats: [TruthPeer]) -> [TruthPeer] {
        var order: [TruthPeer] = []
        for _ in 0 ..< self.drawOutbox(4) {
            order.append(self.drawOutbox(5) == 0 ? .user(999) : chats[self.drawOutbox(chats.count)])
        }
        return order
    }

    /// One outbox operation or request (M6b); nil to draw again.
    private func drawOutboxOperation() -> ModelOperation? {
        let chats = self.world.chats()
        let chat = chats[self.drawOutbox(chats.count)]
        let text = self.drawOutbox(3) == 0 ? "" : "d\(self.drawOutbox(4))"
        switch self.drawOutbox(11) {
        case 0:
            return .pinnedElsewhere(order: self.drawOutboxOrder(chats))
        case 1:
            return .archiveElsewhere(chat: chat, archive: self.drawOutbox(2) == 0)
        case 2:
            return .draftElsewhere(chat: chat, text: text)
        case 3:
            return .request(.reorderPinnedDialogs(folderId: self.drawOutbox(4) == 0 ? 1 : 0, order: self.drawOutboxOrder(chats)))
        case 4:
            let peers = (0 ..< 1 + self.drawOutbox(2)).map { _ in TruthFolderPeer(peer: self.drawOutbox(6) == 0 ? .user(999) : chats[self.drawOutbox(chats.count)], folderId: Int32(self.drawOutbox(3))) }
            return .request(.editPeerFolders(peers: peers))
        case 5:
            return .request(.saveDraft(peer: chat, text: text))
        case 6:
            let ids = (0 ..< 1 + self.drawOutbox(3)).map { _ in Int32(1 + self.drawOutbox(Int(self.nextAccountId) + 2)) }
            return .request(.deleteMessages(ids: ids, revoke: self.drawOutbox(2) == 0))
        case 7:
            guard let channelId = self.world.channels.isEmpty ? nil : self.world.channels[self.drawOutbox(self.world.channels.count)] else {
                return nil
            }
            let top = self.world.existing(.channel(channelId)).last?.id ?? 0
            let ids = (0 ..< 1 + self.drawOutbox(3)).map { _ in Int32(1 + self.drawOutbox(Int(top) + 3)) }
            return .request(.channelsDeleteMessages(channelId: channelId, ids: ids))
        case 8:
            let top = self.world.existing(chat).last?.id ?? 0
            return .request(.deleteHistory(peer: chat, maxId: Int32(self.drawOutbox(Int(top) + 3)), justClear: true, revoke: false))
        case 9:
            return .request(.getDialogs(folderId: [nil, 0, 1][self.drawOutbox(3)], offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: [1, 3, 100][self.drawOutbox(3)]))
        default:
            return .request(.getPinnedDialogs(folderId: Int32(self.drawOutbox(2))))
        }
    }

    private func drawRead(_ count: Int) -> Int {
        return Int(self.readRandom.next() % UInt64(count))
    }

    /// One read operation or request (M6a); nil to draw again.
    private func drawReadOperation() -> ModelOperation? {
        let chats = self.world.chats()
        let chat = chats[self.drawRead(chats.count)]
        let top = self.world.existing(chat).last?.id ?? 0
        let maxId = Int32(self.drawRead(Int(top) + 3))
        switch self.drawRead(9) {
        case 0, 1:
            return .readElsewhere(chat: chat, outbox: self.drawRead(3) == 0, maxId: maxId)
        case 2:
            guard let forum = self.world.forums.first else {
                return nil
            }
            let topics = self.world.topics(.channel(forum)).map { $0.id } + [999]
            let topMessage = self.world.existing(.channel(forum)).last?.id ?? 0
            return .readTopicElsewhere(forum: forum, topic: topics[self.drawRead(topics.count)], maxId: Int32(self.drawRead(Int(topMessage) + 3)))
        case 3, 4:
            // A channel's readHistory moves nothing (the app asks channels.readHistory there).
            return .request(.readHistory(peer: chat, maxId: maxId))
        case 5:
            guard case let .channel(channelId) = chat else {
                return nil
            }
            return .request(.channelsReadHistory(channelId: channelId, maxId: maxId))
        case 6:
            return .request(.markDialogUnread(peer: chat, unread: self.drawRead(2) == 0))
        case 7:
            guard let forum = self.world.forums.first else {
                return nil
            }
            let topics = self.world.topics(.channel(forum)).map { $0.id } + [999]
            let topMessage = self.world.existing(.channel(forum)).last?.id ?? 0
            return .request(.readDiscussion(peer: self.drawRead(6) == 0 ? .channel(302) : .channel(forum), msgId: topics[self.drawRead(topics.count)], readMaxId: Int32(self.drawRead(Int(topMessage) + 3))))
        default:
            return .request(.getPeerDialogs(peers: (0 ..< 1 + self.drawRead(3)).map { _ in chats[self.drawRead(chats.count)] }))
        }
    }

    /// One operation of a forum or the saved messages, or a request of theirs; nil to draw again.
    private func drawTopicOperation() -> ModelOperation? {
        let forums = self.world.forums
        let savedPeers = self.world.shape.savedPeers
        switch self.drawTopic(14) {
        case 0 where !forums.isEmpty:
            let from: Int64? = self.drawTopic(2) == 0 ? nil : self.world.shape.groupMembers[self.drawTopic(self.world.shape.groupMembers.count)]
            return .createTopic(forum: forums[self.drawTopic(forums.count)], from: from, closed: self.drawTopic(4) == 0, hidden: self.drawTopic(6) == 0, pinned: self.drawTopic(4) == 0)
        case 1, 2:
            guard !forums.isEmpty else {
                return nil
            }
            let forum = forums[self.drawTopic(forums.count)]
            // Sometimes a topic the forum does not have (none on both sides).
            let topics = self.world.topics(.channel(forum)).map { $0.id }.filter { $0 != 1 } + [999]
            let pick = self.drawTopic(topics.count + 1)
            let from: Int64? = self.drawTopic(2) == 0 ? nil : self.world.shape.groupMembers[self.drawTopic(self.world.shape.groupMembers.count)]
            return .receiveInTopic(forum: forum, topic: pick < topics.count ? topics[pick] : nil, from: from)
        case 3 where !forums.isEmpty:
            let forum = forums[self.drawTopic(forums.count)]
            let topics = self.world.topics(.channel(forum)).map { $0.id } + [999]
            return .deleteTopic(forum: forum, topic: topics[self.drawTopic(topics.count)])
        case 4 where !forums.isEmpty:
            let forum = TruthPeer.channel(forums[self.drawTopic(forums.count)])
            let candidates = self.world.existing(forum).filter { !$0.createsTopic }.map { $0.id }
            guard !candidates.isEmpty else {
                return nil
            }
            return .delete(forum, ids: [candidates[self.drawTopic(candidates.count)]])
        case 5 where self.world.shape.savedMessages, 6 where self.world.shape.savedMessages:
            return .saveMessage(savedPeer: savedPeers[self.drawTopic(savedPeers.count)])
        case 7 where self.world.shape.savedMessages:
            let saved = self.world.existing(.selfUser)
            guard !saved.isEmpty else {
                return nil
            }
            let target = saved[self.drawTopic(saved.count)]
            let ids = self.drawTopic(2) == 0 ? [target.id] : saved.filter { $0.savedPeer == target.savedPeer }.map { $0.id }
            return .delete(.selfUser, ids: ids)
        case 8, 9:
            guard !forums.isEmpty else {
                return nil
            }
            let forum = TruthPeer.channel(forums[self.drawTopic(forums.count)])
            let limit: Int32 = [1, 2, 20, 100][self.drawTopic(4)]
            if self.drawTopic(2) == 0, let last = self.lastTopic {
                return .request(.getForumTopics(peer: forum, offsetDate: last.date, offsetId: last.id, offsetTopic: last.topic, limit: limit))
            }
            // From the top, or a peer that is no forum.
            let peer: TruthPeer = self.drawTopic(8) == 0 ? .channel(self.world.megagroups.first ?? 302) : forum
            return .request(.getForumTopics(peer: peer, offsetDate: 0, offsetId: 0, offsetTopic: 0, limit: limit))
        case 10:
            guard !forums.isEmpty else {
                return nil
            }
            let forum = TruthPeer.channel(forums[self.drawTopic(forums.count)])
            let known = self.world.topics(forum).map { $0.id }
            let ids = (0 ..< 1 + self.drawTopic(4)).map { _ in self.drawTopic(3) == 0 ? Int32(1 + self.drawTopic(40)) : (known.isEmpty ? 1 : known[self.drawTopic(known.count)]) }
            return .request(.getForumTopicsByID(peer: forum, topics: ids))
        case 11, 12:
            guard self.world.shape.savedMessages else {
                return nil
            }
            let limit: Int32 = [1, 2, 20, 100][self.drawTopic(4)]
            if self.drawTopic(2) == 0, let last = self.lastSaved {
                return .request(.getSavedDialogs(parentPeer: nil, offsetDate: last.date, offsetId: last.id, offsetPeer: nil, limit: limit))
            }
            return .request(.getSavedDialogs(parentPeer: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: limit))
        case 13:
            guard self.world.shape.savedMessages else {
                return nil
            }
            let candidates = self.world.users.prefix(4).map { TruthPeer.user($0) } + [TruthPeer.chat(self.world.basicGroups.first ?? 801)]
            return .request(.getSavedDialogsByID(parentPeer: nil, ids: (0 ..< 1 + self.drawTopic(3)).map { _ in candidates[self.drawTopic(candidates.count)] }))
        default:
            return nil
        }
    }

    /// A request the truth server cannot answer (`truthChannelDifference`'s `taken.last!`): a channel difference from
    /// below the channel's pts when its log holds nothing after it (a channel at pts 1 without messages, asked from 0).
    private func truthServerTraps(_ request: TruthRequest) -> Bool {
        if case let .getChannelDifference(channelId, pts, _) = request {
            return pts < (self.world.channelPts[channelId] ?? 0) && self.world.channelLog(channelId, after: pts).isEmpty
        }
        return false
    }

    private func drawRequest() -> TruthRequest {
        let chats = self.world.chats()
        let channels = self.world.channels
        switch self.draw(12) {
        case 0:
            return .getState
        case 1, 2:
            let pts = self.draw(10) == 0 ? self.world.pts + 1 : max(1, self.world.pts - Int32(self.draw(46)))
            let ptsTotalLimit: Int32? = self.draw(2) == 0 ? nil : Int32(10 + self.draw(31))
            return .getDifference(pts: pts, ptsLimit: nil, ptsTotalLimit: ptsTotalLimit, date: self.world.date, qts: 0)
        case 3, 4:
            let channelId = self.pick(channels)
            let pts = max(0, (self.world.channelPts[channelId] ?? 0) - Int32(self.draw(71)))
            return .getChannelDifference(channelId: channelId, pts: pts, limit: self.pick([0, 1, 5, 100]))
        case 5, 6:
            let peer = self.draw(15) == 0 ? TruthPeer.selfUser : self.pick(chats)
            let ids = self.world.existing(peer).map { $0.id }
            let anId = ids.isEmpty ? 1 : self.pick(ids)
            let offsetId: Int32 = self.pick([0, anId, anId + 1, max(0, anId - 1), (ids.last ?? 0) + 5])
            let addOffset: Int32 = self.pick([0, -1, -10, -50, -110, 5])
            let limit: Int32 = self.pick([0, 1, 20, 100])
            let maxId: Int32 = self.draw(3) == 0 ? anId + 1 : 0
            let minId: Int32 = self.draw(3) == 0 ? max(0, anId - 1) : 0
            return .getHistory(peer: peer, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId)
        case 7:
            let ids = (0 ..< self.draw(6)).map { _ in Int32(1 + self.draw(Int(self.nextAccountId) + 2)) }
            return .getMessages(ids: ids)
        case 8:
            let channelId = self.pick(channels)
            let top = self.world.existing(.channel(channelId)).last?.id ?? 0
            let ids = (0 ..< self.draw(6)).map { _ in Int32(1 + self.draw(Int(top) + 3)) }
            return .channelsGetMessages(channelId: channelId, ids: ids)
        case 9, 10:
            let folderId: Int32? = self.pick([nil, 0, 1])
            let limit: Int32 = self.pick([1, 20, 100])
            switch self.draw(3) {
            case 0:
                return .getDialogs(folderId: folderId, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: limit)
            case 1:
                if let last = self.lastDialog {
                    return .getDialogs(folderId: folderId, offsetDate: last.date, offsetId: last.id, offsetPeer: last.peer, limit: limit)
                }
                return .getDialogs(folderId: folderId, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: limit)
            default:
                let date = ServerModelDriver.baseDate + Int32(self.draw(Int(self.world.date - ServerModelDriver.baseDate) + 2))
                let peer: TruthPeer? = self.draw(3) == 0 ? nil : self.pick(chats)
                return .getDialogs(folderId: folderId, offsetDate: date, offsetId: Int32(self.draw(50)), offsetPeer: peer, limit: limit)
            }
        default:
            switch self.draw(3) {
            case 0:
                return .getPinnedDialogs(folderId: Int32(self.draw(2)))
            case 1:
                return .other(name: "messages.getFullChat")
            default:
                let candidates = chats + [.selfUser]
                return .getPeerDialogs(peers: (0 ..< self.draw(5)).map { _ in self.pick(candidates) })
            }
        }
    }
}

/// The model's peer as `TruthPeer.description` writes it.
func modelPeerDescription(_ peer: SyncModelPeer) -> String {
    switch peer {
    case let .user(id):
        return "user\(id)"
    case let .chat(id):
        return "chat\(id)"
    case let .channel(id):
        return "channel\(id)"
    case .selfUser:
        return "self"
    }
}

func modelPeer(_ peer: TruthPeer) -> SyncModelPeer {
    switch peer {
    case let .user(id):
        return .user(id: UInt64(id))
    case let .chat(id):
        return .chat(id: UInt64(id))
    case let .channel(id):
        return .channel(id: UInt64(id))
    case .selfUser:
        return .selfUser
    }
}

private func truthPeer(_ peer: Api.Peer) -> TruthPeer {
    switch peer {
    case let .peerUser(data):
        return data.userId == TruthWorld.accountId ? .selfUser : .user(data.userId)
    case let .peerChat(data):
        return .chat(data.chatId)
    case let .peerChannel(data):
        return .channel(data.channelId)
    }
}

func modelRequest(_ request: TruthRequest) -> SyncModelWireRequest {
    switch request {
    case .getState:
        return .getState
    // Drafts made elsewhere and differences that carry what has no pts (decision 9, the owner's Q5 answer) are left out
    // (decision 3): the model's shapes never set `TruthShape.drafts` or `differenceCarries`.
    case let .getDifference(pts, ptsLimit, ptsTotalLimit, date, qts):
        return .getDifference(pts: UInt64(pts), ptsLimit: ptsLimit.map(UInt64.init), ptsTotalLimit: ptsTotalLimit.map(UInt64.init), date: UInt64(date), qts: UInt64(qts))
    case let .getChannelDifference(channelId, pts, limit):
        return .getChannelDifference(channelId: UInt64(channelId), pts: UInt64(pts), limit: UInt64(limit))
    case let .getHistory(peer, offsetId, addOffset, limit, maxId, minId):
        return .getHistory(peer: modelPeer(peer), offsetId: UInt64(offsetId), addOffset: Int64(addOffset), limit: UInt64(limit), maxId: UInt64(maxId), minId: UInt64(minId))
    case let .getMessages(ids):
        return .getMessages(ids: ids.map(UInt64.init))
    case let .channelsGetMessages(channelId, ids):
        return .channelsGetMessages(channelId: UInt64(channelId), ids: ids.map(UInt64.init))
    case let .getDialogs(folderId, offsetDate, offsetId, offsetPeer, limit):
        return .getDialogs(folderId: folderId.map(UInt64.init), offsetDate: UInt64(offsetDate), offsetId: UInt64(offsetId), offsetPeer: offsetPeer.map(modelPeer), limit: UInt64(limit))
    case let .getPinnedDialogs(folderId):
        return .getPinnedDialogs(folderId: UInt64(folderId))
    case let .getPeerDialogs(peers):
        return .getPeerDialogs(peers: peers.map(modelPeer))
    case let .getForumTopics(peer, offsetDate, offsetId, offsetTopic, limit):
        return .getForumTopics(peer: modelPeer(peer), offsetDate: UInt64(offsetDate), offsetId: UInt64(offsetId), offsetTopic: UInt64(offsetTopic), limit: UInt64(limit))
    case let .getForumTopicsByID(peer, topics):
        return .getForumTopicsByID(peer: modelPeer(peer), topics: topics.map(UInt64.init))
    case let .getSavedDialogs(parentPeer, offsetDate, offsetId, _, limit):
        // A monoforum's (`parentPeer`): the truth server has them (decision 8 of the truth-server plan), the Lean model
        // server does not, and the model diff leaves them out (its decision 3): its worlds have no monoforum.
        return parentPeer == nil ? .getSavedDialogs(offsetDate: UInt64(offsetDate), offsetId: UInt64(offsetId), limit: UInt64(limit)) : .other
    case let .getSavedDialogsByID(parentPeer, ids):
        return parentPeer == nil ? .getSavedDialogsByID(ids: ids.map(modelPeer)) : .other
    case let .readHistory(peer, maxId):
        return .readHistory(peer: modelPeer(peer), maxId: UInt64(maxId))
    case let .channelsReadHistory(channelId, maxId):
        return .channelsReadHistory(channelId: UInt64(channelId), maxId: UInt64(maxId))
    case let .markDialogUnread(peer, unread):
        // A monoforum's or a folder's (no peer): neither server has one.
        return peer.map { .markDialogUnread(peer: modelPeer($0), unread: unread) } ?? .other
    case let .readDiscussion(peer, msgId, readMaxId):
        return .readDiscussion(peer: modelPeer(peer), msgId: UInt64(msgId), readMaxId: UInt64(readMaxId))
    case let .reorderPinnedDialogs(folderId, order):
        return .reorderPinnedDialogs(folderId: UInt64(folderId), order: order.map(modelPeer))
    case let .editPeerFolders(peers):
        return .editPeerFolders(peers: peers.map { SyncModelFolderPeer(peer: modelPeer($0.peer), folderId: UInt64($0.folderId)) })
    case let .saveDraft(peer, text):
        return .saveDraft(peer: modelPeer(peer), text: text)
    case let .deleteMessages(ids, revoke):
        return .deleteMessages(ids: ids.map(UInt64.init), revoke: revoke)
    case let .channelsDeleteMessages(channelId, ids):
        return .channelsDeleteMessages(channelId: UInt64(channelId), ids: ids.map(UInt64.init))
    case let .deleteHistory(peer, maxId, justClear, revoke):
        return .deleteHistory(peer: modelPeer(peer), maxId: UInt64(maxId), justClear: justClear, revoke: revoke)
    case .getReplies, .searchPinned, .getMessagesReplyTo, .channelsGetMessagesReplyTo:
        // Threads and tags (M5b) and reply targets (F-1) are the truth server's alone; the model server's sessions draw
        // none of them.
        return .other
    case .getDialogFilters, .updateDialogFilter, .updateDialogFiltersOrder, .getSuggestedDialogFilters:
        // Chat folders: the truth server has them (decision 4 of the truth-server plan), the Lean model server does not,
        // and the model diff leaves them out (its decision 3): its worlds have no folder.
        return .other
    case .getAllStickers, .getEmojiStickers, .getMaskStickers, .getStickerSet, .installStickerSet, .uninstallStickerSet, .toggleStickerSets, .reorderStickerSets, .getCustomEmojiDocuments:
        // Stickers and custom emoji: the truth server's (decision 6), left out of the model diff (decision 3) as folders.
        return .other
    case .getStoriesByID, .getPeerStories, .getPeerMaxIDs:
        // Stories: the truth server's (decision 5), left out of the model diff (decision 3) as stickers.
        return .other
    case .getPinnedSavedDialogs, .toggleSavedDialogPin, .reorderPinnedSavedDialogs:
        // Pinned saved chats: the truth server's (decision 7), left out of the model diff (decision 3) as stories.
        return .other
    case .readMessageContents, .channelsReadMessageContents, .readMentions, .readReactions, .readPollVotes, .getUnread:
        // Unread counters read here (plan 2b) and their fills (plan 3): left out of the model diff as the counters are.
        return .other
    case .getAvailableReactions, .getAttachMenuBots, .getAppConfig, .getTopPeers:
        // The refresh machine's entries (launch sync time, Part 4a): the truth server's, left out of the model diff as
        // the counters are.
        return .other
    case .other:
        return .other
    }
}

/// Differential test 1 (spec section 8): the Lean model server (`SyncCore/Model/`) answers every request as the truth
/// server does, on random sessions.
final class ServerModelDifferentialTests: XCTestCase {
    private static let steps = 150

    private func check(seeds: ClosedRange<UInt64>, shape: TruthShape, limits: TruthLimits, initialMessagesPerChat: ClosedRange<Int> = 3 ... 8, label: String) {
        for seed in seeds {
            if let mismatch = ServerModelDriver(seed: seed, shape: shape, limits: limits, initialMessagesPerChat: initialMessagesPerChat).run(steps: ServerModelDifferentialTests.steps) {
                XCTFail("\(label): \(mismatch)")
            }
        }
    }

    func testModelAgreesWithTheTruthServer() {
        self.check(seeds: 1 ... 60, shape: .small, limits: TruthLimits(), label: "small")
        self.check(seeds: 1 ... 10, shape: .large, limits: TruthLimits(), label: "large")
        self.check(seeds: 1 ... 30, shape: .small, limits: .small, label: "small limits")
        self.check(seeds: 1 ... 30, shape: .small, limits: TruthLimits(), initialMessagesPerChat: 0 ... 0, label: "empty start")
        self.check(seeds: 1 ... 60, shape: TruthShape.small.withTopicLists, limits: TruthLimits(), label: "topic lists")
        self.check(seeds: 1 ... 20, shape: TruthShape.small.withTopicLists, limits: .small, initialMessagesPerChat: 0 ... 0, label: "topic lists, empty start")
        self.check(seeds: 1 ... 60, shape: TruthShape.small.withTopicLists.withReadStates, limits: TruthLimits(), label: "read states")
        self.check(seeds: 1 ... 20, shape: TruthShape.small.withReadStates, limits: .small, initialMessagesPerChat: 0 ... 0, label: "read states, empty start")
        self.check(seeds: 1 ... 60, shape: TruthShape.small.withTopicLists.withReadStates.withOutbox, limits: TruthLimits(), label: "outbox")
        self.check(seeds: 1 ... 20, shape: TruthShape.small.withOutbox, limits: .small, initialMessagesPerChat: 0 ... 0, label: "outbox, empty start")
    }

    /// The chat list's tie-break across peer kinds: under a held clock user 201, channel 301 and channel 302 all top at
    /// (base date, id 1), so only `PeerId.toInt64()` orders them; every page, one dialog at a time from the previous
    /// page's last, must be the truth server's.
    func testTheChatListTieBreakMatchesTheTruthServer() {
        let driver = ServerModelDriver(seed: 1, shape: .small, limits: TruthLimits(), initialMessagesPerChat: 0 ... 0)
        let setup: [ModelOperation] = [.holdsClock(true), .receive(.user(201), from: nil), .receive(.channel(301), from: nil), .receive(.chat(801), from: nil), .receive(.channel(302), from: nil), .receive(.user(202), from: nil)]
        for operation in setup {
            let (truth, model) = driver.apply(operation)
            XCTAssertEqual(truth, model, "\(operation)")
        }
        for page in 1 ... 6 {
            let (truth, model) = driver.apply(driver.nextDialogsPage(limit: 1))
            XCTAssertEqual(truth, model, "page \(page)")
        }
        // The tie is there: the whole list (asked last, so the pages above start from the top).
        let (whole, wholeModel) = driver.apply(.request(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100)))
        XCTAssertEqual(whole, wholeModel)
        let order = whole.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("dialog ") }.compactMap { $0.components(separatedBy: " ").dropFirst().first }
        XCTAssertEqual(order, ["user202", "chat801", "channel302", "channel301", "user201"], whole)
    }

    /// `MODEL_SEEDS=<first>-<last>` from the test environment, skipped without it; `MODEL_SHAPE=large`,
    /// `MODEL_LIMITS=small`; topic lists (a forum and saved messages, M5c) unless `MODEL_TOPICS=0`, read states (M6a)
    /// unless `MODEL_READS=0`, the outbox's copies (M6b) unless `MODEL_OUTBOX=0`. One line per seed,
    /// then a summary (`run-model-diff.sh` collects them).
    func testModelAgreesLong() throws {
        let environment = ProcessInfo.processInfo.environment
        let range = environment["MODEL_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        try XCTSkipIf(range.count != 2 || range[0] > range[1], "MODEL_SEEDS=<first>-<last> is not set")
        let baseShape: TruthShape = environment["MODEL_SHAPE"] == "large" ? .large : .small
        var shape = environment["MODEL_TOPICS"] == "0" ? baseShape : baseShape.withTopicLists
        if environment["MODEL_READS"] != "0" {
            shape = shape.withReadStates
        }
        if environment["MODEL_OUTBOX"] != "0" {
            shape = shape.withOutbox
        }
        let limits: TruthLimits = environment["MODEL_LIMITS"] == "small" ? .small : TruthLimits()
        var ok = 0
        for seed in range[0] ... range[1] {
            if let mismatch = ServerModelDriver(seed: seed, shape: shape, limits: limits).run(steps: ServerModelDifferentialTests.steps) {
                print("MODEL seed=\(seed) result=mismatch step=\(mismatch.step)")
                XCTFail("\(mismatch)")
            } else {
                print("MODEL seed=\(seed) result=ok")
                ok += 1
            }
        }
        print("MODEL summary seeds=\(range[1] - range[0] + 1) ok=\(ok)")
    }

    /// The truth side's canonical text carries each field the model represents: a form that dropped one would let the
    /// differential test pass whatever the model answers there.
    func testTheCanonicalFormsSeeEveryField() {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: ServerModelDriver.baseDate)
        world.receive(in: .user(201), from: nil, text: "a")
        world.edit(.user(201), 1, text: "b")
        world.receive(in: .channel(301), from: nil, text: "post")
        world.receive(in: .user(202), from: nil, text: "c")
        world.clearHistory(.user(202))
        let base = ServerModelDriver.baseDate
        let difference = canonicalTruthAnswer(truthAnswer(.getDifference(pts: 1, ptsLimit: nil, ptsTotalLimit: nil, date: 0, qts: 0), world: world, limits: TruthLimits()))
        XCTAssertTrue(difference.contains("delete [2] pts=5 count=1"), difference)
        XCTAssertTrue(difference.contains("tooLong 301 pts=2"), difference)
        XCTAssertTrue(difference.contains("state pts=5 qts=0 date=\(base + 4) seq=1"), difference)
        let history = canonicalTruthAnswer(truthAnswer(.getHistory(peer: .user(201), offsetId: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0), world: world, limits: TruthLimits()))
        XCTAssertTrue(history.contains("msg user201 1 date=\(ServerModelDriver.baseDate + 1) out=0 from=201 post=0 edit=\(ServerModelDriver.baseDate + 2)"), history)
        let dialogs = canonicalTruthAnswer(truthAnswer(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world: world, limits: TruthLimits()))
        XCTAssertTrue(dialogs.contains("post=1"), dialogs)
        XCTAssertTrue(dialogs.contains("clear user202 2 date=\(base + 4)"), dialogs)
        XCTAssertTrue(dialogs.contains("dialog channel301 top=1 in=1 out=1 unread=0 pts=2"), dialogs)

        // Topic lists (M5c): a topic's fields, a message's topic, a root, a deleted topic, a saved dialog and its message.
        let forumWorld = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: base, shape: TruthShape.small.withTopicLists)
        let initialTopics = forumWorld.topics(.channel(305)).count
        let topicEntry = forumWorld.createTopic(.channel(305), closed: true, hidden: true, pinned: true, from: 202)
        guard case let .newMessage(root)? = topicEntry?.event else {
            return XCTFail("no topic made")
        }
        forumWorld.receiveInTopic(.channel(305), topic: root.id, from: 201)
        XCTAssertEqual(forumWorld.topics(.channel(305)).count, initialTopics + 1)
        let topics = canonicalTruthAnswer(truthAnswer(.getForumTopicsByID(peer: .channel(305), topics: [root.id, 999]), world: forumWorld, limits: TruthLimits()))
        XCTAssertTrue(topics.contains("forumTopics count=2 pts=\(forumWorld.channelPts[305]!)"), topics)
        XCTAssertTrue(topics.contains("topic \(root.id) date=\(root.date) top=\(root.id + 1) in=\(root.id + 1) out=\(root.id + 1) unread=0 closed=1 hidden=1 pinned=1"), topics)
        XCTAssertTrue(topics.contains("topicDeleted 999"), topics)
        XCTAssertTrue(topics.contains("topic=\(root.id)"), topics)
        let forumHistory = canonicalTruthAnswer(truthAnswer(.getHistory(peer: .channel(305), offsetId: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0), world: forumWorld, limits: TruthLimits()))
        XCTAssertTrue(forumHistory.contains("msg channel305 \(root.id) date=\(root.date) out=0 from=202 post=0 edit=- createsTopic"), forumHistory)
        let summary = canonicalTruthTopics(forumWorld, .channel(305))
        XCTAssertTrue(summary.contains("topic \(root.id) date=\(root.date) closed=1 hidden=1 pinned=1 max=\(root.id + 1)"), summary)
        let savedEntry = forumWorld.saveMessage(savedPeer: 202)
        guard case let .newMessage(saved)? = savedEntry?.event else {
            return XCTFail("no message saved")
        }
        let savedDialogs = canonicalTruthAnswer(truthAnswer(.getSavedDialogsByID(parentPeer: nil, ids: [.user(202)]), world: forumWorld, limits: TruthLimits()))
        XCTAssertTrue(savedDialogs.contains("savedDialog 202 top=\(saved.id)"), savedDialogs)
        XCTAssertTrue(savedDialogs.contains("msg self \(saved.id) date=\(saved.date) out=1 from=- post=0 edit=- saved=202"), savedDialogs)
        XCTAssertTrue(canonicalTruthEntry(savedEntry).contains("saved=202"), canonicalTruthEntry(savedEntry))

        // Read state (M6a): a dialog's marks and unread count and unread mark, a read entry and its update, the marks.
        let readWorld = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: base, shape: TruthShape.small.withReadStates)
        readWorld.receive(in: .user(201), from: nil, text: "a")
        readWorld.receive(in: .user(201), from: nil, text: "b")
        readWorld.markUnread(.user(201), true)
        let readDialogs = canonicalTruthAnswer(truthAnswer(.getPeerDialogs(peers: [.user(201)]), world: readWorld, limits: TruthLimits()))
        XCTAssertTrue(readDialogs.contains("dialog user201 top=2 in=0 out=0 unread=2 pts=- marked"), readDialogs)
        let readAnswer = canonicalTruthAnswer(truthAnswer(.readHistory(peer: .user(201), maxId: 1), world: readWorld, limits: TruthLimits()))
        XCTAssertEqual(readAnswer, "affectedMessages pts=4 count=1")
        let readEntry = canonicalTruthEntry(readWorld.readElsewhere(.user(201), outbox: true, maxId: 2))
        XCTAssertEqual(readEntry, "read pts=5 count=1 user201 outbox 2")
        let readDifference = canonicalTruthAnswer(truthAnswer(.getDifference(pts: 3, ptsLimit: nil, ptsTotalLimit: nil, date: 0, qts: 0), world: readWorld, limits: TruthLimits()))
        XCTAssertTrue(readDifference.contains("readInbox user201 max=1 unread=1 pts=4 count=1"), readDifference)
        XCTAssertTrue(readDifference.contains("readOutbox user201 max=2 unread=- pts=5 count=1"), readDifference)
        XCTAssertTrue(canonicalTruthReadMarks(readWorld).contains("marks user201 in=1 out=2 marked=0"), canonicalTruthReadMarks(readWorld))
        XCTAssertTrue(canonicalTruthAnswer(truthAnswer(.channelsReadHistory(channelId: 301, maxId: 1), world: readWorld, limits: TruthLimits())) == "bool 1")

        // The outbox (M6b): a dialog's pinned and folder flags, an archive move's update and entry, a clear's answer, the
        // copies.
        let outboxWorld = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: base, shape: TruthShape.small.withOutbox)
        outboxWorld.receive(in: .user(201), from: nil, text: "a")
        outboxWorld.receive(in: .user(202), from: nil, text: "b")
        outboxWorld.reorderPinned([.user(201)])
        let moved = canonicalTruthAnswer(truthAnswer(.editPeerFolders(peers: [TruthFolderPeer(peer: .user(202), folderId: 1)]), world: outboxWorld, limits: TruthLimits()))
        XCTAssertEqual(moved, "updates\n  folders [user202:1] pts=4 count=1")
        let outboxDialogs = canonicalTruthAnswer(truthAnswer(.getPeerDialogs(peers: [.user(201), .user(202)]), world: outboxWorld, limits: TruthLimits()))
        XCTAssertTrue(outboxDialogs.contains("dialog user201 top=1 in=1 out=1 unread=0 pts=- pinned"), outboxDialogs)
        XCTAssertTrue(outboxDialogs.contains("dialog user202 top=2 in=2 out=2 unread=0 pts=- folder=1"), outboxDialogs)
        XCTAssertEqual(canonicalTruthEntry(outboxWorld.editFolders([TruthFolderPeer(peer: .user(202), folderId: 0)])), "folders [user202:0] pts=5 count=1")
        outboxWorld.saveDraft(.user(201), text: "hello")
        XCTAssertEqual(canonicalTruthOutbox(outboxWorld), "pinned [user201] archived [] drafts [user201:hello]")
        XCTAssertEqual(canonicalTruthAnswer(truthAnswer(.deleteHistory(peer: .user(202), maxId: 2, justClear: true, revoke: false), world: outboxWorld, limits: TruthLimits())), "affectedHistory pts=6 count=1 offset=0")
    }
}
