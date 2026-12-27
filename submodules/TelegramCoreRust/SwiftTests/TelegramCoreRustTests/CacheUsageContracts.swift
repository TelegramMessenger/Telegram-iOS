import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class CacheUsageContracts: OfflineAccountCase {
    private struct Resource {
        let name: String
        let peer: PeerId
        var type: MediaResourceUserContentType = .file
        var age: TimeInterval? = 12 * 86_400
        var partial = false

        var id: MediaResourceId { MediaResourceId(name) }
    }

    private struct IndexedResource {
        let id: MediaResourceId
        let message: MessageId?
        let type: UInt8
        let size: Int64

        init(_ name: String, _ message: MessageId?, _ type: UInt8, _ size: Int64) {
            self.id = MediaResourceId(name)
            self.message = message
            self.type = type
            self.size = size
        }
    }

    private func indexResources(_ resources: [IndexedResource], in storage: StorageBox) {
        storage.batchAdd(items: resources.map { item in
            let reference = StorageBox.Reference(
                peerId: item.message?.peerId.toInt64() ?? 0,
                messageNamespace: UInt8(item.message?.namespace ?? 0), messageId: item.message?.id ?? 0
            )
            return (reference: reference, id: Data(item.id.stringRepresentation.utf8), contentType: item.type, size: item.size)
        })
    }

    private func cloudMessage(_ peer: Int64, _ id: Int32) -> MessageId {
        MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: id)
    }

    private func storedMessage(_ id: MessageId, media: [Media] = [], attributes: [MessageAttribute] = []) -> StoreMessage {
        StoreMessage(
            id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: 7200 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: id.peerId, text: "Message \(id.id)", attributes: attributes, media: media
        )
    }

    private func message(_ id: MessageId, media: [Media] = [], attributes: [MessageAttribute] = []) -> Message {
        Message(
            stableId: UInt32(id.id), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil,
            groupInfo: nil, threadId: nil, timestamp: 7200 + id.id, flags: [.Incoming], tags: [], globalTags: [],
            localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Cached \(id.id)",
            attributes: attributes, media: media, peers: .init(), associatedMessages: .init(),
            associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
        )
    }

    private func installMessages(_ messages: [StoreMessage], visiblePeers: [PeerId], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            _ = transaction.addMessages(messages, location: .Random)
            for peer in visiblePeers {
                transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            }
        })
    }

    private func writeResource(_ item: IndexedResource, to box: MediaBox) throws {
        try Data(repeating: 7, count: Int(item.size)).write(to: URL(fileURLWithPath: box.storePathsForId(item.id).complete))
    }

    private func representation(_ id: Int64) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 32, height: 24), resource: LocalFileMediaResource(fileId: id),
            progressiveSizes: [], immediateThumbnailData: nil
        )
    }

    private func image(_ id: Int64, resources: [Int64]) -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: resources.map(representation), immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func mediaFile(_ id: Int64, mimeType: String = "application/octet-stream", attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil,
            attributes: attributes, alternativeRepresentations: []
        )
    }

    private func writeBytes(_ count: Int, at path: URL) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: count).write(to: path)
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cache-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func received<Value>(_ subscribe: (@escaping (Value) -> Void) -> (() -> Void)) throws -> Value {
        let ready = expectation(description: "Cache operation finished")
        var result: Value?
        let dispose = subscribe { value in
            result = value
            ready.fulfill()
        }
        defer { dispose() }
        wait(for: [ready], timeout: 10)
        return try XCTUnwrap(result)
    }

    private func peer(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId {
        PeerId(namespace: namespace, id: ._internalFromInt64Value(id))
    }

    private func channel(_ id: PeerId, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(
            id: id, accessHash: nil, title: "Cache fixture", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: info, flags: [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func addResources(_ resources: [Resource], to mediaBox: MediaBox) throws {
        let entries = try resources.enumerated().map { index, resource in
            if let age = resource.age {
                let paths = mediaBox.storePathsForId(resource.id)
                let path = resource.partial ? paths.partial : paths.complete
                try Data([1, 2, 3]).write(to: URL(fileURLWithPath: path))
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: path)
            }
            return (
                reference: StorageBox.Reference(peerId: resource.peer.toInt64(), messageNamespace: 0, messageId: Int32(index + 1)),
                id: Data(resource.name.utf8), contentType: resource.type.rawValue, size: Int64(3)
            )
        }
        mediaBox.storageBox.batchAdd(items: entries)
    }

    private func assertIndex(_ storage: StorageBox, among ids: [Data], contains expected: Set<String>, file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date(timeIntervalSinceNow: 8)
        var observed = Set<String>()
        repeat {
            let entries: [StorageBox.Entry] = try received { done in
                let disposable = storage.get(ids: ids).start(next: done)
                return { disposable.dispose() }
            }
            observed = Set(entries.map { String(decoding: $0.id, as: UTF8.self) })
            if observed == expected {
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        } while Date() < deadline
        XCTAssertEqual(observed, expected, file: file, line: line)
    }

    func testCollectedStorageUsageMapsEveryContentTypeAndFiltersInvisiblePeers() throws {
        try withAccount { account, _ in
            let box = account.postbox.mediaBox
            let empty = try first(_internal_collectStorageUsageStats(account: account))
            XCTAssertTrue(empty.totalStats.categories.isEmpty)
            XCTAssertTrue(empty.peers.isEmpty)

            indexResources([IndexedResource("generated-cache", nil, 0, 10)], in: box.cacheStorageBox)
            let generatedOnly = try first(_internal_collectStorageUsageStats(account: account))
            XCTAssertEqual(generatedOnly.totalStats.categories.mapValues(\.size), [.misc: 10])
            XCTAssertEqual(generatedOnly.totalStats.categories[.misc]?.messages, [:])

            let visible = PeerId(11)
            let unlisted = PeerId(12)
            try seedUsers([11, 12, 13], in: account)
            try installMessages([storedMessage(cloudMessage(11, 1)), storedMessage(cloudMessage(12, 1))], visiblePeers: [visible], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerChatListInclusion(unlisted, inclusion: .notIncluded)
                transaction.updatePeerChatListInclusion(PeerId(13), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
            })
            var visibleRows: [IndexedResource] = []
            for offset in 0 ..< 11 {
                let id = cloudMessage(11, Int32(offset + 1))
                let rawType: UInt8 = offset == 10 ? 200 : UInt8(offset)
                let size = Int64(11 + offset)
                visibleRows.append(IndexedResource("aggregate-\(offset)", id, rawType, size))
            }
            indexResources(visibleRows + [
                IndexedResource("unlisted-file", cloudMessage(12, 1), 4, 22),
                IndexedResource("missing-peer-file", cloudMessage(404, 1), 4, 23),
                IndexedResource("anonymous-file", nil, 0, 24),
                IndexedResource("zero-size-file", cloudMessage(13, 1), 4, 0)
            ], in: box.storageBox)

            let stats = try first(_internal_collectStorageUsageStats(account: account))
            XCTAssertEqual(stats.totalStats.categories.mapValues(\.size), [
                .photos: 12, .videos: 13, .music: 14, .files: 60,
                .stickers: 17, .avatars: 18, .misc: 101, .stories: 20
            ])
            XCTAssertEqual(Set(stats.peers.keys), [visible])
            XCTAssertEqual(stats.peers[visible]?.peer.id, visible)
            XCTAssertEqual(stats.peers[visible]?.stats.categories.mapValues(\.size), [
                .photos: 12, .videos: 13, .music: 14, .files: 15,
                .stickers: 17, .avatars: 18, .misc: 67, .stories: 20
            ])
            XCTAssertEqual(stats.totalStats.categories[.files]?.messages, [
                cloudMessage(11, 5): 15, cloudMessage(12, 1): 22, cloudMessage(404, 1): 23
            ])
            XCTAssertEqual(stats.peers[visible]?.stats.categories[.misc]?.messages, [
                cloudMessage(11, 6): 16, cloudMessage(11, 9): 19, cloudMessage(11, 11): 21
            ])
            XCTAssertGreaterThan(stats.deviceAvailableSpace, 0)
            XCTAssertLessThanOrEqual(stats.deviceFreeSpace, stats.deviceAvailableSpace)
        }
    }

    func testRenderingStorageMessagesUsesPreloadedRowsAndHidesSelfExpiringMedia() throws {
        try withAccount { account, _ in
            try seedUsers([11, 12], in: account)
            let expiring = AutoclearTimeoutMessageAttribute(timeout: 8, countdownBeginTime: nil)
            let visible1 = cloudMessage(11, 1)
            let visible2 = cloudMessage(11, 2)
            let visibleExpiring = cloudMessage(11, 3)
            let unlisted = cloudMessage(12, 1)
            let missing = cloudMessage(11, 88)
            let cached = cloudMessage(99, 1)
            let cachedExpiring = cloudMessage(99, 2)
            let excluded = cloudMessage(99, 3)
            try installMessages([
                storedMessage(visible1), storedMessage(visible2), storedMessage(visibleExpiring, attributes: [expiring]),
                storedMessage(unlisted)
            ], visiblePeers: [PeerId(11)], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerChatListInclusion(PeerId(12), inclusion: .notIncluded)
            })
            let stats = StorageUsageStats(categories: [
                .photos: .init(size: 100, messages: [visible1: 33, visible2: 27, visibleExpiring: 20, unlisted: 11, missing: 9]),
                .files: .init(size: 25, messages: [visible1: 12, cached: 10, cachedExpiring: 3]),
                .videos: .init(size: 3, messages: [excluded: 3])
            ])
            let rendered = try first(_internal_renderStorageUsageStatsMessages(
                account: account, stats: stats, categories: [.photos, .files], existingMessages: [
                    cached: message(cached), cachedExpiring: message(cachedExpiring, attributes: [expiring]), excluded: message(excluded)
                ]
            ))
            XCTAssertEqual(Set(rendered.keys), [visible1, visible2, cached])
            XCTAssertEqual(rendered[visible1]?.text, "Message 1")
            XCTAssertEqual(rendered[cached]?.text, "Cached 1")
            let noCategories = try first(_internal_renderStorageUsageStatsMessages(account: account, stats: stats, categories: [], existingMessages: [:]))
            XCTAssertTrue(noCategories.isEmpty)
        }
    }

    func testRenderingStorageMessagesKeepsTheThousandLargestRows() throws {
        try withAccount { account, _ in
            let ids = (1 ... 1001).map { cloudMessage(11, Int32($0)) }
            let messages = Dictionary(uniqueKeysWithValues: ids.map { ($0, message($0)) })
            let sizes = Dictionary(uniqueKeysWithValues: ids.map { ($0, Int64($0.id)) })
            let stats = StorageUsageStats(categories: [.files: .init(size: 501_501, messages: sizes)])
            let rendered = try first(_internal_renderStorageUsageStatsMessages(account: account, stats: stats, categories: [.files], existingMessages: messages))
            XCTAssertEqual(rendered.count, 1000)
            XCTAssertNil(rendered[cloudMessage(11, 1)])
            XCTAssertNotNil(rendered[cloudMessage(11, 2)])
            XCTAssertNotNil(rendered[cloudMessage(11, 1001)])
        }
    }

    func testLegacyCacheUsageCollectsMessageResourcesAndRecursiveCacheFiles() throws {
        try withAccount { account, _ in
            try seedUsers([11], in: account)
            let box = account.postbox.mediaBox
            let photo = image(101, resources: [101, 105])
            let dimensions = PixelDimensions(width: 32, height: 24)
            let video = mediaFile(102, mimeType: "video/mp4", attributes: [.Video(duration: 2, size: dimensions, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let music = mediaFile(103, mimeType: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 2, title: nil, performer: nil, waveform: nil)])
            let file = mediaFile(104)
            let assets: [(MessageId, Media, IndexedResource)] = [
                (cloudMessage(11, 1), photo, IndexedResource("telegram-local-file-101", cloudMessage(11, 1), 1, 11)),
                (cloudMessage(11, 2), video, IndexedResource("telegram-local-file-102", cloudMessage(11, 2), 2, 12)),
                (cloudMessage(11, 3), music, IndexedResource("telegram-local-file-103", cloudMessage(11, 3), 3, 13)),
                (cloudMessage(11, 4), file, IndexedResource("telegram-local-file-104", cloudMessage(11, 4), 4, 14))
            ]
            try installMessages(assets.map { storedMessage($0.0, media: [$0.1]) }, visiblePeers: [PeerId(11)], in: account)
            let secondPhoto = IndexedResource("telegram-local-file-105", cloudMessage(11, 1), 1, 15)
            let orphan = IndexedResource("legacy-orphan-cache", nil, 0, 16)
            let dangling = IndexedResource("legacy-dangling-cache", cloudMessage(11, 90), 4, 17)
            let missing = IndexedResource("legacy-missing-cache", cloudMessage(11, 1), 1, 18)
            let scanTail = IndexedResource("legacy-scan-tail", nil, 0, 0)
            let assetResources = assets.map { $0.2 }
            for item in assetResources + [secondPhoto, orphan, dangling] {
                try writeResource(item, to: box)
            }
            indexResources(assetResources + [secondPhoto, orphan, dangling, missing, scanTail], in: box.storageBox)

            let base = URL(fileURLWithPath: box.basePath, isDirectory: true)
            try writeBytes(21, at: base.appendingPathComponent("cache/fixture-regular"))
            try writeBytes(22, at: base.appendingPathComponent("animation-cache/nested/fixture-animation"))
            try writeBytes(23, at: base.appendingPathComponent("short-cache/fixture-short"))
            try writeBytes(0, at: base.appendingPathComponent("cache/fixture-empty"))
            try writeBytes(99, at: base.appendingPathComponent("cache/.fixture-hidden"))
            let scratch = URL(fileURLWithPath: account.basePath, isDirectory: true).appendingPathComponent("fixture-extra")
            let additional = scratch.appendingPathComponent("nested/fixture-temp")
            try writeBytes(43, at: additional)
            let alias = scratch.appendingPathComponent("fixture-alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: additional)
            let logs = URL(fileURLWithPath: account.basePath, isDirectory: true).appendingPathComponent("fixture-logs")
            try writeBytes(55, at: logs.appendingPathComponent("fixture.log"))

            let output = try first(_internal_collectCacheUsageStats(account: account, additionalCachePaths: [scratch.path], logFilesPath: logs.path))
            guard case let .result(stats) = output else { return XCTFail("Expected a completed cache report") }
            XCTAssertEqual(stats.media[PeerId(11)]?[.image]?[try XCTUnwrap(photo.id)], 26)
            XCTAssertEqual(stats.media[PeerId(11)]?[.video]?[video.fileId], 12)
            XCTAssertEqual(stats.media[PeerId(11)]?[.audio]?[music.fileId], 13)
            XCTAssertEqual(stats.media[PeerId(11)]?[.file]?[file.fileId], 14)
            XCTAssertEqual(Set(stats.mediaResourceIds[try XCTUnwrap(photo.id)] ?? []), [assets[0].2.id, secondPhoto.id])
            XCTAssertEqual(stats.peers[PeerId(11)]?.id, PeerId(11))
            XCTAssertEqual(stats.otherSize, 16)
            XCTAssertEqual(stats.cacheSize, 66)
            let orphanPaths = box.storePathsForId(orphan.id)
            XCTAssertEqual(Set(stats.otherPaths), [orphanPaths.complete, orphanPaths.partial, "cache/fixture-regular", "animation-cache/nested/fixture-animation", "short-cache/fixture-short"])
            func directoryIdentity(_ url: URL) -> [NSNumber]? {
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                      let device = attributes[.systemNumber] as? NSNumber,
                      let inode = attributes[.systemFileNumber] as? NSNumber else {
                    return nil
                }
                return [device, inode]
            }
            let scratchIdentity = try XCTUnwrap(directoryIdentity(scratch))
            let nestedIdentity = try XCTUnwrap(directoryIdentity(additional.deletingLastPathComponent()))
            let fixturePaths = Set(stats.tempPaths.compactMap { path -> String? in
                let entry = URL(fileURLWithPath: path)
                let parentIdentity = directoryIdentity(entry.deletingLastPathComponent())
                if parentIdentity == scratchIdentity {
                    return entry.lastPathComponent
                }
                if parentIdentity == nestedIdentity {
                    return "nested/\(entry.lastPathComponent)"
                }
                return nil
            })
            #if os(iOS)
            XCTAssertEqual(fixturePaths, ["nested", "nested/fixture-temp", "fixture-alias"])
            #else
            XCTAssertEqual(fixturePaths, ["nested/fixture-temp", "fixture-alias"])
            #endif
            let allocated = try XCTUnwrap(additional.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize)
            #if os(macOS)
            XCTAssertEqual(stats.tempSize, Int64(allocated))
            #else
            XCTAssertGreaterThanOrEqual(stats.tempSize, Int64(allocated))
            #endif
            XCTAssertGreaterThanOrEqual(stats.immutableSize, 55)
        }
    }

    func testAutomaticCacheEvictionUsesStoredPeerTypeExceptionsAndStoryPolicy() throws {
        try withDirectory { directory in
            _ = contractLogger
            initializeAccountManagement()
            let manager = AccountManager<TelegramAccountManagerTypes>(
                basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false,
                useCaches: false, removeDatabaseOnError: true,
                accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {})
            )
            let encryptionParameters = ValueBoxEncryptionParameters(
                forceEncryptionIfNoSet: false,
                key: try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(count: 32))),
                salt: try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(count: 16)))
            )
            let result: PostboxResult = try received { done in
                let disposable = openPostbox(
                    basePath: directory.appendingPathComponent("postbox").path,
                    seedConfiguration: telegramPostboxSeedConfiguration,
                    encryptionParameters: encryptionParameters,
                    timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970),
                    isMainProcess: false, isTemporary: false, isReadOnly: false, useCopy: false,
                    useCaches: false, removeDatabaseOnError: false
                ).start(next: { value in
                    if case .upgrading = value { return }
                    done(value)
                })
                return { disposable.dispose() }
            }
            guard case let .postbox(postbox) = result else { return XCTFail("Fixture Postbox did not open") }
            let user = peer(Namespaces.Peer.CloudUser, 11)
            let secret = peer(Namespaces.Peer.SecretChat, 12)
            let group = peer(Namespaces.Peer.CloudGroup, 13)
            let supergroup = peer(Namespaces.Peer.CloudChannel, 21)
            let broadcast = peer(Namespaces.Peer.CloudChannel, 22)
            let unknownChannel = peer(Namespaces.Peer.CloudChannel, 23)
            let _: Void = try received { done in
                let disposable = postbox.transaction { transaction -> Void in
                    transaction.updatePeersInternal([
                        self.channel(supergroup, info: .group(.init(flags: []))),
                        self.channel(broadcast, info: .broadcast(.init(flags: [])))
                    ], update: { _, updated in updated })
                }.start(next: done)
                return { disposable.dispose() }
            }

            let mediaBox = postbox.mediaBox
            let resources = [
                Resource(name: "user-old", peer: user),
                Resource(name: "user-story-old", peer: user, type: .story),
                Resource(name: "user-story-fresh", peer: user, type: .story, age: 600),
                Resource(name: "user-missing", peer: user, age: nil),
                Resource(name: "secret-old", peer: secret),
                Resource(name: "group-old", peer: group),
                Resource(name: "supergroup-old", peer: supergroup),
                Resource(name: "supergroup-partial", peer: supergroup, partial: true),
                Resource(name: "broadcast-old", peer: broadcast),
                Resource(name: "broadcast-fresh", peer: broadcast, age: 600),
                Resource(name: "broadcast-kept", peer: broadcast),
                Resource(name: "unknown-channel-old", peer: unknownChannel)
            ]
            try addResources(resources, to: mediaBox)
            var expected = Set(resources.map(\.name))
            let indexedIds = resources.map { Data($0.name.utf8) } + [Data("late-story".utf8)]
            try assertIndex(mediaBox.storageBox, among: indexedIds, contains: expected)
            let initial: StorageBox.AllStats = try received { done in
                let disposable = mediaBox.storageBox.getAllStats().start(next: done)
                return { disposable.dispose() }
            }
            XCTAssertEqual(initial.total.contentTypes[4]?.size, 30)
            XCTAssertEqual(initial.total.contentTypes[9]?.size, 6)
            XCTAssertEqual(initial.peers[user]?.contentTypes[9]?.size, 6)
            let kept = mediaBox.keepResource(id: MediaResourceId("broadcast-kept")).start()
            defer { kept.dispose() }
            let eviction = AutomaticCacheEvictionContext(postbox: postbox, accountManager: manager)
            defer { withExtendedLifetime(eviction) {} }

            expected.subtract(["user-story-old", "broadcast-old", "unknown-channel-old"])
            try assertIndex(mediaBox.storageBox, among: indexedIds, contains: expected)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("user-old")), 3)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("group-old")), 3)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("secret-old")), 3)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("broadcast-kept")), 3)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("broadcast-old")), 0)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("user-story-old")), 0)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("user-story-fresh")), 3)

            let _: Void = try received { done in
                let disposable = updateAccountSpecificCacheStorageSettingsInteractively(postbox: postbox) { _ in
                    AccountSpecificCacheStorageSettings(peerStorageTimeoutExceptions: [
                        .init(key: user, value: 86_400), .init(key: user, value: Int32.max),
                        .init(key: group, value: Int32.max)
                    ])
                }.start(next: done)
                return { disposable.dispose() }
            }
            expected.remove("user-old")
            try assertIndex(mediaBox.storageBox, among: indexedIds, contains: expected)
            XCTAssertEqual(mediaBox.resourceUsageWithInfo(id: MediaResourceId("user-missing")), 0)

            try addResources([Resource(name: "late-story", peer: user, type: .story, age: 600)], to: mediaBox)
            expected.insert("late-story")
            let _: Void = try received { done in
                let disposable = updateCacheStorageSettingsInteractively(accountManager: manager) { current in
                    var updated = current
                    updated.categoryStorageTimeout[.groups] = 86_400
                    updated.categoryStorageTimeout[.channels] = Int32.max
                    updated.categoryStorageTimeout[.stories] = Int32.max
                    return updated
                }.start(next: done)
                return { disposable.dispose() }
            }
            expected.subtract(["supergroup-old", "supergroup-partial"])
            try assertIndex(mediaBox.storageBox, among: indexedIds, contains: expected)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("group-old")), 3)
            XCTAssertFalse(FileManager.default.fileExists(atPath: mediaBox.storePathsForId(MediaResourceId("supergroup-partial")).partial))

            let lateStoryPath = mediaBox.storePathsForId(MediaResourceId("late-story")).complete
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -12 * 86_400)], ofItemAtPath: lateStoryPath)
            kept.dispose()
            let _: Void = try received { done in
                let disposable = updateCacheStorageSettingsInteractively(accountManager: manager) { current in
                    var updated = current
                    updated.categoryStorageTimeout[.channels] = 86_400
                    return updated
                }.start(next: done)
                return { disposable.dispose() }
            }
            expected.remove("broadcast-kept")
            try assertIndex(mediaBox.storageBox, among: indexedIds, contains: expected)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("late-story")), 3)
            XCTAssertEqual(mediaBox.resourceUsage(id: MediaResourceId("broadcast-kept")), 0)
        }
    }

    func testStorageUsageReportFormatsNestedFilesSymlinksAndMissingContainer() throws {
        guard let fixtureHome = ProcessInfo.processInfo.environment["TELEGRAM_CORE_TEST_HOME"], !fixtureHome.isEmpty else {
            throw XCTSkip("Storage reporting requires TELEGRAM_CORE_TEST_HOME")
        }
        let home = URL(fileURLWithPath: fixtureHome).resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let standardPaths = [FileManager.SearchPathDirectory.documentDirectory, .cachesDirectory]
            .flatMap { NSSearchPathForDirectoriesInDomains($0, .userDomainMask, true) }
        guard standardPaths.count == 2, standardPaths.allSatisfy({ URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(home) }) else {
            throw XCTSkip("Storage reporting requires Documents and Caches inside TELEGRAM_CORE_TEST_HOME")
        }
        try withDirectory { directory in
            let nested = directory.appendingPathComponent("nested", isDirectory: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            let top = directory.appendingPathComponent("top.bin")
            let child = nested.appendingPathComponent("child.bin")
            try Data(repeating: 7, count: 6_000).write(to: top)
            try Data(repeating: 8, count: 9_000).write(to: child)
            try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("alias"), withDestinationURL: child)
            let topAllocated = try XCTUnwrap(top.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize)
            let childAllocated = try XCTUnwrap(child.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize)
            let lines = collectRawStorageUsageReport(containerPath: directory.path).components(separatedBy: "\n")
            XCTAssertTrue(lines.contains { $0.hasPrefix("Documents (\(standardPaths[0])): ") })
            XCTAssertTrue(lines.contains { $0.hasPrefix("System Cache (\(standardPaths[1])): ") })
            XCTAssertTrue(lines.contains { $0.hasPrefix("Container (\(directory.path)): ") })
            XCTAssertTrue(lines.contains("  top.bin: \(topAllocated)"))
            XCTAssertTrue(lines.contains { $0.hasPrefix("  + nested: ") })
            XCTAssertTrue(lines.contains("    child.bin: \(childAllocated)"))
            XCTAssertTrue(lines.contains("  alias: SYMLINK"))
            let missing = directory.appendingPathComponent("absent").path
            XCTAssertTrue(collectRawStorageUsageReport(containerPath: missing).hasSuffix("Container (\(missing)): 0\n"))
        }
    }

    func testUsageResultsKeepPeerCategoryAndByteScopesIndependent() {
        let peerId = peer(Namespaces.Peer.CloudChannel, 33)
        let enginePeer = EnginePeer(channel(peerId, info: .group(.init(flags: []))))
        let messageId = MessageId(peerId: peerId, namespace: 0, id: 6)
        let mediaId = MediaId(namespace: 5, id: 9_007_199_254_740_993)
        let resource = MediaResourceId("video-resource")
        let counters = CacheUsageStats(
            media: [peerId: [.video: [mediaId: 2048]]], mediaResourceIds: [mediaId: [resource]], peers: [peerId: enginePeer],
            otherSize: 12, otherPaths: ["other"], cacheSize: 21, tempPaths: ["temporary"], tempSize: 33, immutableSize: 45
        )
        guard case let .result(result) = CacheUsageStatsResult.result(counters) else { return XCTFail("Expected a completed usage result") }
        XCTAssertEqual(result.media[peerId]?[.video]?[mediaId], 2048)
        XCTAssertEqual(result.mediaResourceIds[mediaId], [resource])
        XCTAssertEqual(result.peers[peerId]?.id, peerId)
        XCTAssertEqual([result.otherSize, result.cacheSize, result.tempSize, result.immutableSize], [12, 21, 33, 45])
        XCTAssertEqual(result.otherPaths, ["other"])
        XCTAssertEqual(result.tempPaths, ["temporary"])
        let peerStats = StorageUsageStats(categories: [.videos: .init(size: 2048, messages: [messageId: 2048])])
        let total = StorageUsageStats(categories: [.videos: .init(size: 2048, messages: [messageId: 2048]), .misc: .init(size: 8192, messages: [:])])
        let aggregate = AllStorageUsageStats(deviceAvailableSpace: 10_000, deviceFreeSpace: 6000, totalStats: total, peers: [peerId: .init(peer: enginePeer, stats: peerStats)])
        XCTAssertEqual(aggregate.deviceAvailableSpace, 10_000)
        XCTAssertEqual(aggregate.deviceFreeSpace, 6000)
        XCTAssertEqual(aggregate.totalStats.categories[.misc]?.size, 8192)
        XCTAssertNil(aggregate.peers[peerId]?.stats.categories[.misc])
        XCTAssertEqual(aggregate.peers[peerId]?.peer.id, peerId)
        XCTAssertEqual(aggregate.peers[peerId]?.stats.categories[.videos]?.messages, [messageId: 2048])
        if case let .progress(progress) = CacheUsageStatsResult.progress(0.25) {
            XCTAssertEqual(progress, 0.25)
        } else {
            XCTFail("Expected an incremental usage estimate")
        }
    }
}
