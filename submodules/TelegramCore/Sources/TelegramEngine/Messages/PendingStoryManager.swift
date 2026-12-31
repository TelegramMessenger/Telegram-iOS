import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi

public enum PendingStoryUploadPhase: Equatable {
    case processing
    case uploading
}

public struct PendingStoryUploadStatus: Equatable {
    public let progress: Float
    public let phase: PendingStoryUploadPhase
    
    public init(progress: Float, phase: PendingStoryUploadPhase) {
        self.progress = progress
        self.phase = phase
    }
}

public extension Stories {
    enum PendingTarget: Codable {
        private enum CodingKeys: String, CodingKey {
            case discriminator = "tt"
            case peerId = "peerId"
            case language = "language"
        }
        
        case myStories
        case peer(PeerId)
        case botPreview(id: PeerId, language: String?)
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            switch try container.decode(Int32.self, forKey: .discriminator) {
            case 0:
                self = .myStories
            case 1:
                self = .peer(try container.decode(PeerId.self, forKey: .peerId))
            case 2:
                self = .botPreview(id: try container.decode(PeerId.self, forKey: .peerId), language: try container.decodeIfPresent(String.self, forKey: .language))
            default:
                self = .myStories
            }
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            switch self {
            case .myStories:
                try container.encode(0 as Int32, forKey: .discriminator)
            case let .peer(peerId):
                try container.encode(1 as Int32, forKey: .discriminator)
                try container.encode(peerId, forKey: .peerId)
            case let .botPreview(peerId, language):
                try container.encode(2 as Int32, forKey: .discriminator)
                try container.encode(peerId, forKey: .peerId)
                try container.encodeIfPresent(language, forKey: .language)
            }
        }
    }
    
    struct PendingForwardInfo: Codable, Equatable {
        private enum CodingKeys: String, CodingKey {
            case peerId = "peerId"
            case storyId = "storyId"
            case isModified = "isModified"
        }
        
        public let peerId: EnginePeer.Id
        public let storyId: Int32
        public let isModified: Bool
        
        public init(peerId: EnginePeer.Id, storyId: Int32, isModified: Bool) {
            self.peerId = peerId
            self.storyId = storyId
            self.isModified = isModified
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            self.peerId = EnginePeer.Id(try container.decode(Int64.self, forKey: .peerId))
            self.storyId = try container.decode(Int32.self, forKey: .storyId)
            self.isModified = try container.decodeIfPresent(Bool.self, forKey: .isModified) ?? false
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            try container.encode(self.peerId.toInt64(), forKey: .peerId)
            try container.encode(self.storyId, forKey: .storyId)
            try container.encode(self.isModified, forKey: .isModified)
        }
    }
    
    final class PendingItem: Equatable, Codable {
        private enum CodingKeys: CodingKey {
            case target
            case stableId
            case timestamp
            case media
            case mediaAreas
            case text
            case entities
            case embeddedStickers
            case pin
            case privacy
            case isForwardingDisabled
            case period
            case randomId
            case forwardInfo
            case folders
            case music
            case uploadInfo
            case price
        }
        
        public let target: PendingTarget
        public let stableId: Int32
        public let timestamp: Int32
        public let media: Media
        public let mediaAreas: [MediaArea]
        public let text: String
        public let entities: [MessageTextEntity]
        public let embeddedStickers: [TelegramMediaFile]
        public let pin: Bool
        public let privacy: EngineStoryPrivacy
        public let isForwardingDisabled: Bool
        public let period: Int32
        public let randomId: Int64
        public let forwardInfo: PendingForwardInfo?
        public let folders: [Int64]
        public let music: TelegramMediaFile?
        public let uploadInfo: StoryUploadInfo?
        /// In Stars; nil for a free story.
        public let price: Int64?
        
        public init(
            target: PendingTarget,
            stableId: Int32,
            timestamp: Int32,
            media: Media,
            mediaAreas: [MediaArea],
            text: String,
            entities: [MessageTextEntity],
            embeddedStickers: [TelegramMediaFile],
            pin: Bool,
            privacy: EngineStoryPrivacy,
            isForwardingDisabled: Bool,
            period: Int32,
            randomId: Int64,
            forwardInfo: PendingForwardInfo?,
            folders: [Int64],
            music: TelegramMediaFile?,
            uploadInfo: StoryUploadInfo?,
            price: Int64?
        ) {
            self.target = target
            self.stableId = stableId
            self.timestamp = timestamp
            self.media = media
            self.mediaAreas = mediaAreas
            self.text = text
            self.entities = entities
            self.embeddedStickers = embeddedStickers
            self.pin = pin
            self.privacy = privacy
            self.isForwardingDisabled = isForwardingDisabled
            self.period = period
            self.randomId = randomId
            self.forwardInfo = forwardInfo
            self.folders = folders
            self.music = music
            self.uploadInfo = uploadInfo
            self.price = price
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            self.target = try container.decodeIfPresent(PendingTarget.self, forKey: .target) ?? .myStories
            self.stableId = try container.decode(Int32.self, forKey: .stableId)
            self.timestamp = try container.decode(Int32.self, forKey: .timestamp)
            
            let mediaData = try container.decode(Data.self, forKey: .media)
            self.media = PostboxDecoder(buffer: MemoryBuffer(data: mediaData)).decodeRootObject() as! Media
            self.mediaAreas = try container.decodeIfPresent([MediaArea].self, forKey: .mediaAreas) ?? []
            
            self.text = try container.decode(String.self, forKey: .text)
            self.entities = try container.decode([MessageTextEntity].self, forKey: .entities)
            
            let stickersData = try container.decode(Data.self, forKey: .embeddedStickers)
            let stickersDecoder = PostboxDecoder(buffer: MemoryBuffer(data: stickersData))
            self.embeddedStickers = (try? stickersDecoder.decodeObjectArrayWithCustomDecoderForKey("stickers", decoder: { TelegramMediaFile(decoder: $0) })) ?? []
            
            self.pin = try container.decode(Bool.self, forKey: .pin)
            self.privacy = try container.decode(EngineStoryPrivacy.self, forKey: .privacy)
            self.isForwardingDisabled = try container.decodeIfPresent(Bool.self, forKey: .isForwardingDisabled) ?? false
            self.period = try container.decode(Int32.self, forKey: .period)
            self.randomId = try container.decode(Int64.self, forKey: .randomId)
            
            self.forwardInfo = try container.decodeIfPresent(PendingForwardInfo.self, forKey: .forwardInfo)
            
            self.folders = try container.decodeIfPresent([Int64].self, forKey: .folders) ?? []
            
            if let musicData = try container.decodeIfPresent(Data.self, forKey: .music) {
                self.music = PostboxDecoder(buffer: MemoryBuffer(data: musicData)).decodeRootObject() as? TelegramMediaFile
            } else {
                self.music = nil
            }
            
            self.uploadInfo = try container.decodeIfPresent(StoryUploadInfo.self, forKey: .uploadInfo)
            self.price = try container.decodeIfPresent(Int64.self, forKey: .price)
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            try container.encode(self.target, forKey: .target)
            
            try container.encode(self.stableId, forKey: .stableId)
            try container.encode(self.timestamp, forKey: .timestamp)
            
            let mediaEncoder = PostboxEncoder()
            mediaEncoder.encodeRootObject(self.media)
            try container.encode(mediaEncoder.makeData(), forKey: .media)
            try container.encode(self.mediaAreas, forKey: .mediaAreas)
            
            try container.encode(self.text, forKey: .text)
            try container.encode(self.entities, forKey: .entities)
            
            let stickersEncoder = PostboxEncoder()
            stickersEncoder.encodeObjectArray(self.embeddedStickers, forKey: "stickers")
            try container.encode(stickersEncoder.makeData(), forKey: .embeddedStickers)
            
            try container.encode(self.pin, forKey: .pin)
            try container.encode(self.privacy, forKey: .privacy)
            try container.encode(self.isForwardingDisabled, forKey: .isForwardingDisabled)
            try container.encode(self.period, forKey: .period)
            try container.encode(self.randomId, forKey: .randomId)
            try container.encodeIfPresent(self.forwardInfo, forKey: .forwardInfo)
            
            if let music = self.music {
                let musicEncoder = PostboxEncoder()
                musicEncoder.encodeRootObject(music)
                try container.encode(musicEncoder.makeData(), forKey: .music)
            }
            
            try container.encode(self.folders, forKey: .folders)
            try container.encodeIfPresent(self.uploadInfo, forKey: .uploadInfo)
            try container.encodeIfPresent(self.price, forKey: .price)
        }
        
        public static func ==(lhs: PendingItem, rhs: PendingItem) -> Bool {
            if lhs.timestamp != rhs.timestamp {
                return false
            }
            if lhs.stableId != rhs.stableId {
                return false
            }
            if !lhs.media.isEqual(to: rhs.media) {
                return false
            }
            if lhs.mediaAreas != rhs.mediaAreas {
                return false
            }
            if lhs.text != rhs.text {
                return false
            }
            if lhs.entities != rhs.entities {
                return false
            }
            if lhs.pin != rhs.pin {
                return false
            }
            if lhs.privacy != rhs.privacy {
                return false
            }
            if lhs.isForwardingDisabled != rhs.isForwardingDisabled {
                return false
            }
            if lhs.period != rhs.period {
                return false
            }
            if lhs.randomId != rhs.randomId {
                return false
            }
            if lhs.forwardInfo != rhs.forwardInfo {
                return false
            }
            if lhs.folders != rhs.folders {
                return false
            }
            if lhs.music != rhs.music {
                return false
            }
            if lhs.uploadInfo != rhs.uploadInfo {
                return false
            }
            if lhs.price != rhs.price {
                return false
            }
            return true
        }
    }
    
    /// A paid story the server did not take. It is out of the queue, and what was made is in the drafts until the author
    /// is told (`TelegramEngine.Messages.refusedPaidStories`).
    struct RefusedItem: Codable, Equatable {
        public let stableId: Int32
        public let price: Int64
        /// The server's error.
        public let error: String
        
        public init(stableId: Int32, price: Int64, error: String) {
            self.stableId = stableId
            self.price = price
            self.error = error
        }
    }
    
    struct LocalState: Equatable, Codable {
        private enum CodingKeys: CodingKey {
            case items
            case refused
        }
        
        public var items: [PendingItem]
        public var refused: [RefusedItem]
        
        public init(
            items: [PendingItem]
        ) {
            self.items = items
            self.refused = []
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            self.items = try container.decode([PendingItem].self, forKey: .items)
            self.refused = try container.decodeIfPresent([RefusedItem].self, forKey: .refused) ?? []
        }
        
        /// An upload the server answered, with its error when it was refused. A refused paid story is kept in the same
        /// write that ends its upload, so nothing between the two can lose it.
        mutating func finish(stableId: Int32, error: String?) {
            guard let index = self.items.firstIndex(where: { $0.stableId == stableId }) else {
                return
            }
            let item = self.items.remove(at: index)
            if let error, let price = item.price {
                self.refused.append(RefusedItem(stableId: stableId, price: price, error: error))
            }
        }
        
        /// Takes an upload out of the queue; the rest of its group closes up.
        mutating func cancel(stableId: Int32) {
            guard let index = self.items.firstIndex(where: { $0.stableId == stableId }) else {
                return
            }
            guard let uploadInfo = self.items.remove(at: index).uploadInfo else {
                return
            }
            self.items = self.items.map { item in
                guard let itemUploadInfo = item.uploadInfo, itemUploadInfo.groupingId == uploadInfo.groupingId else {
                    return item
                }
                return PendingItem(
                    target: item.target,
                    stableId: item.stableId,
                    timestamp: item.timestamp,
                    media: item.media,
                    mediaAreas: item.mediaAreas,
                    text: item.text,
                    entities: item.entities,
                    embeddedStickers: item.embeddedStickers,
                    pin: item.pin,
                    privacy: item.privacy,
                    isForwardingDisabled: item.isForwardingDisabled,
                    period: item.period,
                    randomId: item.randomId,
                    forwardInfo: item.forwardInfo,
                    folders: item.folders,
                    music: item.music,
                    uploadInfo: StoryUploadInfo(
                        groupingId: uploadInfo.groupingId,
                        index: itemUploadInfo.index > uploadInfo.index ? itemUploadInfo.index - 1 : itemUploadInfo.index,
                        total: uploadInfo.total - 1
                    ),
                    price: item.price
                )
            }
        }
    }
}

final class PendingStoryManager {
    private final class PendingItemContext {
        let queue: Queue
        let item: Stories.PendingItem
        let updated: () -> Void
        
        var progress: Float = 0.0
        var phase: PendingStoryUploadPhase = .uploading
        var disposable: Disposable?
        
        init(queue: Queue, item: Stories.PendingItem, updated: @escaping () -> Void) {
            self.queue = queue
            self.item = item
            self.updated = updated
        }
        
        deinit {
            self.disposable?.dispose()
        }
    }
    
    private final class Impl {
        let queue: Queue
        let postbox: Postbox
        let network: Network
        let accountPeerId: PeerId
        let stateManager: AccountStateManager
        let messageMediaPreuploadManager: MessageMediaPreuploadManager
        let revalidationContext: MediaReferenceRevalidationContext
        let auxiliaryMethods: AccountAuxiliaryMethods
        
        var itemsDisposable: Disposable?
        var currentPendingItemContext: PendingItemContext?
        var queuedPendingItems = Set<PeerId>()
        var queuedPendingItemStableIds = Set<Int32>()
        
        var storyObserverContexts: [Int32: Bag<(Float) -> Void>] = [:]
        
        private let allStoriesEventsPipe = ValuePipe<(Int32, Int32)>()
        var allStoriesUploadEvents: Signal<(Int32, Int32), NoError> {
            return self.allStoriesEventsPipe.signal()
        }
        
        private let allStoriesUploadProgressPromise = Promise<[PeerId: Float]>([:])
        private var allStoriesUploadProgressValue: [PeerId: Float] = [:]
        var allStoriesUploadProgress: Signal<[PeerId: Float], NoError> {
            return self.allStoriesUploadProgressPromise.get()
        }
        
        private let pendingStoryUploadsPromise = Promise<[Int32: Float]>([:])
        private var pendingStoryUploadsValue: [Int32: Float] = [:]
        var pendingStoryUploads: Signal<[Int32: Float], NoError> {
            return self.pendingStoryUploadsPromise.get()
        }
        
        private let pendingStoryUploadStatusesPromise = Promise<[Int32: PendingStoryUploadStatus]>([:])
        private var pendingStoryUploadStatusesValue: [Int32: PendingStoryUploadStatus] = [:]
        var pendingStoryUploadStatuses: Signal<[Int32: PendingStoryUploadStatus], NoError> {
            return self.pendingStoryUploadStatusesPromise.get()
        }
        
        private let hasPendingPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
        var hasPending: Signal<Bool, NoError> {
            return self.hasPendingPromise.get()
        }
        
        func storyUploadProgress(stableId: Int32, next: @escaping (Float) -> Void) -> Disposable {
            let bag: Bag<(Float) -> Void>
            if let current = self.storyObserverContexts[stableId] {
                bag = current
            } else {
                bag = Bag()
                self.storyObserverContexts[stableId] = bag
            }
            
            let index = bag.add(next)
            if let currentPendingItemContext = self.currentPendingItemContext, currentPendingItemContext.item.stableId == stableId {
                next(currentPendingItemContext.progress)
            } else {
                next(0.0)
            }
            
            let queue = self.queue
            return ActionDisposable { [weak self, weak bag] in
                queue.async {
                    guard let `self` = self else {
                        return
                    }
                    if let bag = bag, let listBag = self.storyObserverContexts[stableId], listBag === bag {
                        bag.remove(index)
                        if bag.isEmpty {
                            self.storyObserverContexts.removeValue(forKey: stableId)
                        }
                    }
                }
            }
        }

        init(queue: Queue, postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager, messageMediaPreuploadManager: MessageMediaPreuploadManager, revalidationContext: MediaReferenceRevalidationContext, auxiliaryMethods: AccountAuxiliaryMethods) {
            self.queue = queue
            self.postbox = postbox
            self.network = network
            self.accountPeerId = accountPeerId
            self.stateManager = stateManager
            self.messageMediaPreuploadManager = messageMediaPreuploadManager
            self.revalidationContext = revalidationContext
            self.auxiliaryMethods = auxiliaryMethods
            
            self.itemsDisposable = (postbox.combinedView(keys: [PostboxViewKey.storiesState(key: .local)])
            |> deliverOn(self.queue)).start(next: { [weak self] views in
                guard let `self` = self else {
                    return
                }
                guard let view = views.views[PostboxViewKey.storiesState(key: .local)] as? StoryStatesView else {
                    return
                }
                let localState: Stories.LocalState
                if let value = view.value?.get(Stories.LocalState.self) {
                    localState = value
                } else {
                    localState = Stories.LocalState(items: [])
                }
                self.update(localState: localState)
            })
        }

        deinit {
            self.itemsDisposable?.dispose()
        }
        
        private func update(localState: Stories.LocalState) {
            if let currentPendingItemContext = self.currentPendingItemContext, !localState.items.contains(where: { $0.randomId == currentPendingItemContext.item.randomId }) {
                self.currentPendingItemContext = nil
                self.queue.after(0.1, {
                    withExtendedLifetime(currentPendingItemContext) {}
                })
            }
            self.queuedPendingItems = Set(localState.items.compactMap { item -> PeerId? in
                switch item.target {
                case .myStories:
                    return self.accountPeerId
                case let .peer(id):
                    return id
                case .botPreview:
                    return nil
                }
            })
            self.queuedPendingItemStableIds = Set(localState.items.map(\.stableId))
            
            if self.currentPendingItemContext == nil, let firstItem = localState.items.first {
                let queue = self.queue
                let itemStableId = firstItem.stableId
                let pendingItemContext = PendingItemContext(queue: queue, item: firstItem, updated: { [weak self] in
                    queue.async {
                        guard let `self` = self else {
                            return
                        }
                        self.processContextsUpdated()
                        if let pendingItemContext = self.currentPendingItemContext, pendingItemContext.item.stableId == itemStableId, let bag = self.storyObserverContexts[itemStableId] {
                            for f in bag.copyItems() {
                                f(pendingItemContext.progress)
                            }
                        }
                    }
                })
                self.currentPendingItemContext = pendingItemContext
                
                let toPeerId: PeerId
                var isBotPreview = false
                var botPreviewLanguage: String?
                switch firstItem.target {
                case .myStories:
                    toPeerId = self.accountPeerId
                case let .peer(peerId):
                    toPeerId = peerId
                case let .botPreview(peerId, language):
                    toPeerId = peerId
                    botPreviewLanguage = language
                    isBotPreview = true
                }
                                
                let stableId = firstItem.stableId
                if isBotPreview {
                    pendingItemContext.disposable = (_internal_uploadBotPreviewImpl(
                        postbox: self.postbox,
                        network: self.network,
                        accountPeerId: self.accountPeerId,
                        stateManager: self.stateManager,
                        messageMediaPreuploadManager: self.messageMediaPreuploadManager,
                        revalidationContext: self.revalidationContext,
                        auxiliaryMethods: self.auxiliaryMethods,
                        toPeerId: toPeerId,
                        language: botPreviewLanguage,
                        stableId: stableId,
                        media: firstItem.media,
                        mediaAreas: firstItem.mediaAreas,
                        text: firstItem.text,
                        entities: firstItem.entities,
                        embeddedStickers: firstItem.embeddedStickers,
                        randomId: firstItem.randomId
                    )
                    |> deliverOn(self.queue)).start(next: { [weak self] event in
                        guard let self else {
                            return
                        }
                        switch event {
                        case let .progress(progress, phase):
                            if let currentPendingItemContext = self.currentPendingItemContext, currentPendingItemContext.item.stableId == stableId {
                                currentPendingItemContext.progress = progress
                                switch phase {
                                case .processing:
                                    currentPendingItemContext.phase = .processing
                                case .uploading:
                                    currentPendingItemContext.phase = .uploading
                                }
                                currentPendingItemContext.updated()
                            }
                        case let .completed(id):
                            if let id = id {
                                self.allStoriesEventsPipe.putNext((stableId, id))
                            }
                            // wait for the local state to change via Postbox
                            break
                        }
                    })
                } else {
                    if let uploadInfo = pendingItemContext.item.uploadInfo {
                        let partTotalProgress = 1.0 / Float(uploadInfo.total)
                        pendingItemContext.progress = Float(uploadInfo.index) * partTotalProgress
                    }
                    pendingItemContext.disposable = (_internal_uploadStoryImpl(postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, stateManager: self.stateManager, messageMediaPreuploadManager: self.messageMediaPreuploadManager, revalidationContext: self.revalidationContext, auxiliaryMethods: self.auxiliaryMethods, toPeerId: toPeerId, stableId: stableId, media: firstItem.media, mediaAreas: firstItem.mediaAreas, text: firstItem.text, entities: firstItem.entities, embeddedStickers: firstItem.embeddedStickers, pin: firstItem.pin, privacy: firstItem.privacy, isForwardingDisabled: firstItem.isForwardingDisabled, period: Int(firstItem.period), folders: firstItem.folders, music: firstItem.music, randomId: firstItem.randomId, forwardInfo: firstItem.forwardInfo, price: firstItem.price)
                    |> deliverOn(self.queue)).start(next: { [weak self] event in
                        guard let `self` = self else {
                            return
                        }
                        switch event {
                        case let .progress(progress, phase):
                            if let currentPendingItemContext = self.currentPendingItemContext, currentPendingItemContext.item.stableId == stableId {
                                if let uploadInfo = currentPendingItemContext.item.uploadInfo {
                                    let partTotalProgress = 1.0 / Float(uploadInfo.total)
                                    currentPendingItemContext.progress = Float(uploadInfo.index) * partTotalProgress + progress * partTotalProgress
                                } else {
                                    currentPendingItemContext.progress = progress
                                }
                                switch phase {
                                case .processing:
                                    currentPendingItemContext.phase = .processing
                                case .uploading:
                                    currentPendingItemContext.phase = .uploading
                                }
                                currentPendingItemContext.updated()
                            }
                        case let .completed(id):
                            if let id = id {
                                self.allStoriesEventsPipe.putNext((stableId, id))
                            }
                            // wait for the local state to change via Postbox
                            break
                        }
                    })
                }
            }
            
            self.processContextsUpdated()
        }
        
        private func processContextsUpdated() {
            var currentProgress: [PeerId: Float] = [:]
            for peerId in self.queuedPendingItems {
                currentProgress[peerId] = 0.0
            }
            if let currentPendingItemContext = self.currentPendingItemContext {
                switch currentPendingItemContext.item.target {
                case .myStories:
                    currentProgress[self.accountPeerId] = currentPendingItemContext.progress
                case let .peer(id):
                    currentProgress[id] = currentPendingItemContext.progress
                case .botPreview:
                    break
                }
            }
            
            var pendingStoryUploads: [Int32: Float] = [:]
            var pendingStoryUploadStatuses: [Int32: PendingStoryUploadStatus] = [:]
            for stableId in self.queuedPendingItemStableIds {
                pendingStoryUploads[stableId] = 0.0
                pendingStoryUploadStatuses[stableId] = PendingStoryUploadStatus(progress: 0.0, phase: .uploading)
            }
            if let currentPendingItemContext = self.currentPendingItemContext {
                pendingStoryUploads[currentPendingItemContext.item.stableId] = currentPendingItemContext.progress
                pendingStoryUploadStatuses[currentPendingItemContext.item.stableId] = PendingStoryUploadStatus(progress: currentPendingItemContext.progress, phase: currentPendingItemContext.phase)
            }
            
            if self.allStoriesUploadProgressValue != currentProgress {
                let previousProgress = self.allStoriesUploadProgressValue
                self.allStoriesUploadProgressValue = currentProgress
                
                if !previousProgress.isEmpty && currentProgress.isEmpty {
                    // Hack: the UI is updated after 2 Postbox queries
                    let signal: Signal<[PeerId: Float], NoError> = Signal { subscriber in
                        Postbox.sharedQueue.justDispatch {
                            Postbox.sharedQueue.justDispatch {
                                subscriber.putNext([:])
                            }
                        }
                        return EmptyDisposable
                    }
                    |> deliverOnMainQueue
                    
                    self.allStoriesUploadProgressPromise.set(signal)
                } else {
                    self.allStoriesUploadProgressPromise.set(.single(currentProgress))
                }
            }
            if self.pendingStoryUploadsValue != pendingStoryUploads {
                self.pendingStoryUploadsValue = pendingStoryUploads
                self.pendingStoryUploadsPromise.set(.single(pendingStoryUploads))
            }
            if self.pendingStoryUploadStatusesValue != pendingStoryUploadStatuses {
                self.pendingStoryUploadStatusesValue = pendingStoryUploadStatuses
                self.pendingStoryUploadStatusesPromise.set(.single(pendingStoryUploadStatuses))
            }
            
            self.hasPendingPromise.set(self.currentPendingItemContext != nil)
        }
    }

    private let queue: Queue
    private let impl: QueueLocalObject<Impl>
    private let accountPeerId: PeerId
    
    public var allStoriesUploadProgress: Signal<[PeerId: Float], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.allStoriesUploadProgress.start(next: subscriber.putNext)
        }
    }
    
    public var pendingStoryUploads: Signal<[Int32: Float], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.pendingStoryUploads.start(next: subscriber.putNext)
        }
    }
    
    public var pendingStoryUploadStatuses: Signal<[Int32: PendingStoryUploadStatus], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.pendingStoryUploadStatuses.start(next: subscriber.putNext)
        }
    }
    
    public var hasPending: Signal<Bool, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.hasPending.start(next: subscriber.putNext)
        }
    }
    
    public func storyUploadProgress(stableId: Int32) -> Signal<Float, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.storyUploadProgress(stableId: stableId, next: subscriber.putNext)
        }
    }
    
    public func allStoriesUploadEvents() -> Signal<(Int32, Int32), NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.allStoriesUploadEvents.start(next: subscriber.putNext)
        }
    }

    init(postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager, messageMediaPreuploadManager: MessageMediaPreuploadManager, revalidationContext: MediaReferenceRevalidationContext, auxiliaryMethods: AccountAuxiliaryMethods) {
        let queue = Queue.mainQueue()
        self.queue = queue
        self.accountPeerId = accountPeerId
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(queue: queue, postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: stateManager, messageMediaPreuploadManager: messageMediaPreuploadManager, revalidationContext: revalidationContext, auxiliaryMethods: auxiliaryMethods)
        })
    }
    
    func lookUpPendingStoryIdMapping(peerId: PeerId, stableId: Int32) -> Int32? {
        return _internal_lookUpPendingStoryIdMapping(peerId: peerId, stableId: stableId)
    }
}
