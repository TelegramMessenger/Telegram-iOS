import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PeerPhotoNetworkContracts: OfflineAccountCase {
    private typealias StatusSignal = Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>

    func testAccountMarkupUpdatesPeerPhotoAndKeepsFallbackSeparate() throws {
        try withAccount { account, engine in
            try self.seedUsers([1000], in: account)
            try self.seedCache(account, account.peerId, CachedUserData())
            let resource = LocalFileMediaResource(fileId: 11)
            let content = Data([32, 17, 56, 23])
            account.postbox.mediaBox.storeResourceData(resource.id, data: content, synchronous: true)
            let primary = self.photo(101, rich: true)
            let fallback = self.photo(102)
            engine.enqueue("photos.uploadProfilePhoto", [.value(self.photoReply(primary)), .value(self.photoReply(fallback))])
            engine.enqueue("users.getFullUser", [.value(self.userFull(1000, photo: primary)), .value(self.userFull(1000, photo: primary, fallback: fallback))])
            engine.enqueue("account.getConnectedBots", Array(repeating: .value(self.noConnectedBots), count: 2))

            let emoji = UploadPeerPhotoMarkup.emoji(fileId: 99, backgroundColors: [0x112233, -3])
            let first = try self.complete(_internal_updateAccountPhoto(account: account, resource: resource, videoResource: nil, videoStartTimestamp: nil, markup: emoji, fallback: false, mapResourceToAvatarSizes: self.unusedMapper))
            XCTAssertEqual(first.map(\.dimensions.width), [96, 640])
            XCTAssertEqual(first.map(\.progressiveSizes), [[], [80, 180]])
            XCTAssertEqual(self.photoIds(first), [101, 101])
            XCTAssertEqual(try self.photoIds(self.user(account, account.peerId).photo), [101, 101])
            let firstCache = try self.userCache(account, account.peerId)
            let cachedPhoto = try XCTUnwrap(self.image(firstCache.photo))
            XCTAssertEqual(cachedPhoto.imageId.id, 101)
            XCTAssertEqual(cachedPhoto.videoRepresentations.first?.startTimestamp, 1.25)
            XCTAssertEqual(firstCache.fallbackPhoto, .known(nil))
            for representation in first {
                XCTAssertEqual(try self.stored(account, representation.resource.id), content)
            }

            let last = try self.complete(_internal_updateAccountPhoto(account: account, resource: resource, videoResource: nil, videoStartTimestamp: nil, markup: emoji, fallback: true, mapResourceToAvatarSizes: self.unusedMapper))
            XCTAssertEqual(self.photoIds(last), [102, 102])
            XCTAssertEqual(try self.photoIds(self.user(account, account.peerId).photo), [101, 101])
            let secondCache = try self.userCache(account, account.peerId)
            XCTAssertEqual(self.image(secondCache.photo)?.imageId.id, 101)
            XCTAssertEqual(self.image(secondCache.fallbackPhoto)?.imageId.id, 102)
            let markup = wireWords(0xf85c413c) + wireLong(99) + wireVector([wireWords(0x112233), wireWords(0xfffffffd)])
            let uploads: [Data] = [wireWords(0x0388a3b5, 16) + markup, wireWords(0x0388a3b5, 24) + markup]
            let refreshes: [Data] = Array(repeating: wireWords(0xb60f5918, 0xf7c1b13f), count: 2)
            XCTAssertEqual(engine.payloads("photos.uploadProfilePhoto"), uploads)
            XCTAssertEqual(engine.payloads("users.getFullUser"), refreshes)
            XCTAssertTrue(engine.payloads("upload.saveFilePart").isEmpty)
        }
    }

    func testContactMarkupDistinguishesCustomSuggestCombinedAndRemoval() throws {
        try withAccount { account, engine in
            let peer = PeerId(41)
            try self.seedUsers([41], in: account)
            try self.seedCache(account, peer, CachedUserData())
            let resource = LocalFileMediaResource(fileId: 12)
            let custom = self.photo(201)
            let suggested = self.photo(202)
            let combined = self.photo(203)
            let removed = self.photoReply(self.emptyPhoto(203), users: [self.userWire(41, photoId: 204)])
            engine.enqueue("photos.uploadContactProfilePhoto", [
                .value(self.photoReply(custom)), .value(self.photoReply(suggested)), .value(self.photoReply(combined)), .value(removed), .error("CONTACT_PHOTO_REJECTED")
            ])
            engine.enqueue("users.getFullUser", [
                .value(self.userFull(41, personal: custom)),
                .value(self.userFull(41, personal: custom)),
                .value(self.userFull(41, personal: custom))
            ])
            let sticker = UploadPeerPhotoMarkup.sticker(packReference: .id(id: 51, accessHash: 61), fileId: 71, backgroundColors: [0x445566])
            let cases: [(SetCustomPeerPhotoMode, Int64, Int64)] = [(.custom, 201, 201), (.suggest, 202, 201), (.customAndSuggest, 203, 203)]
            for (mode, returnedId, peerId) in cases {
                let signal = _internal_updateContactPhoto(account: account, peerId: peer, resource: resource, videoResource: nil, videoStartTimestamp: nil, markup: sticker, mode: mode, mapResourceToAvatarSizes: self.unusedMapper)
                XCTAssertEqual(self.photoIds(try self.complete(signal)), [returnedId, returnedId])
                XCTAssertEqual(try self.photoIds(self.user(account, peer).photo), [peerId, peerId])
                XCTAssertEqual(self.image(try self.userCache(account, peer).personalPhoto)?.imageId.id, 201)
            }
            let clear = _internal_updateContactPhoto(account: account, peerId: peer, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom, mapResourceToAvatarSizes: self.unusedMapper)
            XCTAssertTrue(try self.complete(clear).isEmpty)
            XCTAssertEqual(try self.photoIds(self.user(account, peer).photo), [204, 204])
            XCTAssertEqual(try self.userCache(account, peer).personalPhoto, .known(nil))
            XCTAssertFalse(try self.terminal(clear))
            XCTAssertEqual(try self.photoIds(self.user(account, peer).photo), [204, 204])

            let input = self.inputUser(41)
            let pack = wireWords(0x0da082fe, 0x9de7a269) + wireLong(51) + wireLong(61) + wireLong(71)
            let markup = pack + wireVector([wireWords(0x445566)])
            let expected: [Data] = [
                wireWords(0xe14c4a71, 48) + input + markup,
                wireWords(0xe14c4a71, 40) + input + markup,
                wireWords(0xe14c4a71, 56) + input + markup,
                wireWords(0xe14c4a71, 16) + input,
                wireWords(0xe14c4a71, 16) + input
            ]
            let refreshes: [Data] = Array(repeating: wireWords(0xb60f5918) + input, count: 3)
            XCTAssertEqual(engine.payloads("photos.uploadContactProfilePhoto"), expected)
            XCTAssertEqual(engine.payloads("users.getFullUser"), refreshes)
            XCTAssertTrue(engine.payloads("upload.saveFilePart").isEmpty)
        }
    }

    func testClearingProfileFallbackAndEditableBotUsesSeparateCachePaths() throws {
        try withAccount { account, engine in
            let own = self.fixtureUser(1000).withUpdatedPhoto([self.peerRepresentation(311, .small)])
            let bot = self.editableBot(42).withUpdatedPhoto([self.peerRepresentation(312, .small)])
            try self.seed(account, [own, bot])
            let initial = CachedUserData().withUpdatedFallbackPhoto(.known(self.localImage(313))).withUpdatedPersonalPhoto(.known(self.localImage(314)))
            try self.seedCache(account, own.id, initial)
            try self.seedCache(account, bot.id, initial)
            engine.enqueue("photos.updateProfilePhoto", [
                .value(self.photoReply(self.emptyPhoto(313))),
                .value(self.photoReply(self.photo(315, rich: true))),
                .value(self.photoReply(self.emptyPhoto(312))),
                .value(self.photoReply(self.photo(316)))
            ])

            let clearFallback = _internal_updateAccountPhoto(account: account, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, fallback: true, mapResourceToAvatarSizes: self.unusedMapper)
            XCTAssertTrue(try self.complete(clearFallback).isEmpty)
            XCTAssertEqual(try self.photoIds(self.user(account, own.id).photo), [311])
            XCTAssertEqual(try self.userCache(account, own.id).fallbackPhoto, .known(nil))
            XCTAssertEqual(self.image(try self.userCache(account, own.id).personalPhoto)?.imageId.id, 314)

            let clearPrimary = _internal_updateAccountPhoto(account: account, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, fallback: false, mapResourceToAvatarSizes: self.unusedMapper)
            XCTAssertTrue(try self.complete(clearPrimary).isEmpty)
            XCTAssertEqual(try self.photoIds(self.user(account, own.id).photo), [315, 315])
            XCTAssertEqual(try self.user(account, own.id).photo.map(\.progressiveSizes), [[], [80, 180]])
            XCTAssertEqual(self.image(try self.userCache(account, own.id).personalPhoto)?.imageId.id, 315)

            let clearBot = self.mutate(account, bot.id)
            XCTAssertTrue(try self.complete(clearBot).isEmpty)
            XCTAssertTrue(try self.user(account, bot.id).photo.isEmpty)
            XCTAssertTrue(try self.complete(clearBot).isEmpty)
            XCTAssertEqual(try self.photoIds(self.user(account, bot.id).photo), [316, 316])
            XCTAssertEqual(try self.user(account, bot.id).photo.map(\.dimensions.width), [80, 640])
            let botRequest = wireWords(0x09e82039, 2) + self.inputUser(42) + wireWords(0x1cd7bf0d)
            let expected: [Data] = [
                wireWords(0x09e82039, 1, 0x1cd7bf0d),
                wireWords(0x09e82039, 0, 0x1cd7bf0d),
                botRequest, botRequest
            ]
            XCTAssertEqual(engine.payloads("photos.updateProfilePhoto"), expected)
            XCTAssertTrue(engine.payloads("users.getFullUser").isEmpty)
        }
    }

    func testDeletePhotoRefreshesAccountOnlyAfterConfirmedPrimaryRemoval() throws {
        try withAccount { account, engine in
            let own = self.fixtureUser(1000).withUpdatedPhoto([self.peerRepresentation(401, .small)])
            try self.seed(account, [own])
            try self.seedCache(account, own.id, CachedUserData().withUpdatedFallbackPhoto(.known(self.localImage(402))))
            let primary = TelegramMediaImageReference.cloud(imageId: 401, accessHash: 2401, fileReference: Data([9, 2]))
            let fallback = TelegramMediaImageReference.cloud(imageId: 402, accessHash: 2402, fileReference: Data([8, 3]))
            let omitted = TelegramMediaImageReference.cloud(imageId: 403, accessHash: 2403, fileReference: nil)
            engine.enqueue("photos.deletePhotos", [
                .value(wireVector([])), .error("DELETE_PHOTO_REJECTED"), .value(wireVector([wireLong(402)])), .value(wireVector([wireLong(401)]))
            ])
            engine.enqueue("photos.updateProfilePhoto", [.value(self.photoReply(self.emptyPhoto(404))), .value(self.photoReply(self.emptyPhoto(404)))])
            engine.enqueue("users.getUsers", [.value(wireVector([self.userWire(1000, photoId: 404)])), .error("ACCOUNT_REFRESH_REJECTED")])

            XCTAssertTrue(try self.terminal(_internal_removeAccountPhoto(account: account, reference: omitted, fallback: false)))
            for _ in 0 ..< 2 {
                XCTAssertTrue(try self.terminal(_internal_removeAccountPhoto(account: account, reference: primary, fallback: false)))
                XCTAssertEqual(try self.photoIds(self.user(account, own.id).photo), [401])
            }
            XCTAssertTrue(engine.payloads("users.getUsers").isEmpty)
            XCTAssertTrue(try self.terminal(_internal_removeAccountPhoto(account: account, reference: fallback, fallback: true)))
            XCTAssertEqual(try self.userCache(account, own.id).fallbackPhoto, .known(nil))
            XCTAssertTrue(engine.payloads("users.getUsers").isEmpty)
            XCTAssertTrue(try self.terminal(_internal_removeAccountPhoto(account: account, reference: primary, fallback: false)))
            XCTAssertEqual(try self.photoIds(self.user(account, own.id).photo), [404, 404])
            try self.seedCache(account, own.id, CachedUserData().withUpdatedFallbackPhoto(.known(self.localImage(405))))
            XCTAssertTrue(try self.terminal(_internal_removeAccountPhoto(account: account, reference: nil, fallback: true)))
            XCTAssertEqual(try self.userCache(account, own.id).fallbackPhoto, .known(nil))
            XCTAssertTrue(try self.terminal(_internal_removeAccountPhoto(account: account, reference: nil, fallback: false)))
            XCTAssertEqual(try self.photoIds(self.user(account, own.id).photo), [404, 404])

            let first = wireWords(0x87cf7f2f) + wireVector([self.inputPhoto(401, hash: 2401, reference: Data([9, 2]))])
            let second = wireWords(0x87cf7f2f) + wireVector([self.inputPhoto(402, hash: 2402, reference: Data([8, 3]))])
            let deletions: [Data] = [first, first, second, first]
            let clears: [Data] = [wireWords(0x09e82039, 1, 0x1cd7bf0d), wireWords(0x09e82039, 0, 0x1cd7bf0d)]
            let refreshes: [Data] = Array(repeating: wireWords(0x0d91a548) + wireVector([wireWords(0xf7c1b13f)]), count: 2)
            XCTAssertEqual(engine.payloads("photos.deletePhotos"), deletions)
            XCTAssertEqual(engine.payloads("photos.updateProfilePhoto"), clears)
            XCTAssertEqual(engine.payloads("users.getUsers"), refreshes)
        }
    }

    func testRealPhotoAndVideoUploadsFeedTheProfileRequestAndStoreBothAssets() throws {
        try withAccount { account, engine in
            try self.seedUsers([1000], in: account)
            try self.seedCache(account, account.peerId, CachedUserData())
            let imageData = Data([3, 9, 5, 8])
            let videoData = Data([31, 91, 51, 81, 21, 11])
            let image = LocalFileMediaResource(fileId: 51, size: Int64(imageData.count))
            let video = LocalFileMediaResource(fileId: 52, size: Int64(videoData.count))
            account.postbox.mediaBox.storeResourceData(image.id, data: imageData, synchronous: true)
            account.postbox.mediaBox.storeResourceData(video.id, data: videoData, synchronous: true)
            let uploaded = self.photo(501, rich: true)
            engine.enqueue("upload.saveFilePart", Array(repeating: .value(wireWords(0x997275b5)), count: 2))
            engine.enqueue("photos.uploadProfilePhoto", [.value(self.photoReply(uploaded))])
            engine.enqueue("users.getFullUser", [.value(self.userFull(1000, photo: uploaded))])
            engine.enqueue("account.getConnectedBots", [.value(self.noConnectedBots)])

            let signal = _internal_updateAccountPhoto(account: account, resource: image, videoResource: video, videoStartTimestamp: 1.25, markup: nil, fallback: false, mapResourceToAvatarSizes: self.unusedMapper)
            let result = try self.complete(signal)
            XCTAssertEqual(self.photoIds(result), [501, 501])
            XCTAssertEqual(try self.photoIds(self.user(account, account.peerId).photo), [501, 501])
            let cache = try XCTUnwrap(self.image(try self.userCache(account, account.peerId).photo))
            let returnedVideo = try XCTUnwrap(cache.videoRepresentations.first)
            XCTAssertEqual(returnedVideo.startTimestamp, 1.25)
            XCTAssertEqual(try self.stored(account, returnedVideo.resource.id), videoData)
            for representation in result {
                XCTAssertEqual(try self.stored(account, representation.resource.id), imageData)
            }

            let parts = engine.payloads("upload.saveFilePart")
            XCTAssertEqual(parts.count, 2)
            let encodedImage = self.bytes(imageData)
            let encodedVideo = self.bytes(videoData)
            let first = try XCTUnwrap(parts.first { $0.suffix(encodedImage.count).elementsEqual(encodedImage) })
            let second = try XCTUnwrap(parts.first { $0.suffix(encodedVideo.count).elementsEqual(encodedVideo) })
            let firstId = Data(first.dropFirst(4).prefix(8))
            let secondId = Data(second.dropFirst(4).prefix(8))
            XCTAssertEqual(first, wireWords(0xb304a621) + firstId + wireWords(0) + encodedImage)
            XCTAssertEqual(second, wireWords(0xb304a621) + secondId + wireWords(0) + encodedVideo)
            let expected: [Data] = [
                wireWords(0x0388a3b5, 7) + self.inputFile(firstId) + self.inputFile(secondId) + wireLong(Int64(bitPattern: Double(1.25).bitPattern))
            ]
            XCTAssertEqual(engine.payloads("photos.uploadProfilePhoto"), expected)
        }
    }

    func testExistingPhotoCopiesDownloadedSizesWithoutReplacingSavedDestination() throws {
        try withAccount { account, engine in
            let user = self.fixtureUser(1000).withUpdatedPhoto([self.peerRepresentation(601, .small)])
            try self.seed(account, [user])
            try self.seedCache(account, account.peerId, CachedUserData())
            let originalSmall = self.photoResource(601, "a")
            let originalLarge = self.photoResource(601, "c")
            let originalVideo = self.photoResource(601, "v")
            let missing = self.photoResource(601, "b")
            let destinationLarge = self.photoResource(602, "c")
            let mediaBox = account.postbox.mediaBox
            mediaBox.storeResourceData(originalSmall.id, data: Data([1, 2, 3]), synchronous: true)
            mediaBox.storeResourceData(originalLarge.id, data: Data([4, 5, 6]), synchronous: true)
            mediaBox.storeResourceData(originalVideo.id, data: Data([7, 8]), synchronous: true)
            mediaBox.storeResourceData(destinationLarge.id, data: Data([0xee]), synchronous: true)
            let representations = [
                self.representation(originalSmall, width: 96),
                self.representation(originalLarge, width: 640),
                self.representation(missing, width: 160)
            ]
            let video = TelegramMediaImage.VideoRepresentation(dimensions: PixelDimensions(width: 320, height: 320), resource: originalVideo, startTimestamp: 1.25)
            let reference = TelegramMediaImageReference.cloud(imageId: 601, accessHash: 2601, fileReference: Data([3, 7]))
            let uploaded = self.photo(602, rich: true, stripped: true)
            engine.enqueue("photos.updateProfilePhoto", [.value(self.photoReply(uploaded, users: [self.userWire(62, photoId: 603)])), .error("SELECT_PHOTO_REJECTED")])

            let request = _internal_updatePeerPhotoExisting(account: account, reference: reference, representations: representations, videoRepresentations: [video])
            let updated = try XCTUnwrap(try self.first(request))
            XCTAssertEqual(updated.imageId.id, 602)
            let gallery = updated.representations.compactMap { $0.resource as? CloudPhotoSizeMediaResource }
            XCTAssertEqual(gallery.map(\.sizeSpec), ["a", "b", "c"])
            XCTAssertEqual(try self.stored(account, self.photoResource(602, "a").id), Data([1, 2, 3]))
            XCTAssertNil(mediaBox.completedResourceStoragePath(id: self.photoResource(602, "b").id))
            XCTAssertEqual(try self.stored(account, destinationLarge.id), Data([0xee]))
            XCTAssertEqual(try self.stored(account, self.photoResource(602, "v").id), Data([7, 8]))
            let peerPhoto = try self.user(account, account.peerId).photo
            XCTAssertEqual(self.photoIds(peerPhoto), [602, 602])
            XCTAssertEqual(peerPhoto.map(\.hasVideo), [true, true])
            XCTAssertEqual(peerPhoto.map(\.immediateThumbnailData), [Data([1, 2, 3]), Data([1, 2, 3])])
            XCTAssertEqual(try self.stored(account, try XCTUnwrap(peerPhoto.first).resource.id), Data([1, 2, 3]))
            XCTAssertEqual(try self.stored(account, try XCTUnwrap(peerPhoto.last).resource.id), Data([4, 5, 6]))
            XCTAssertEqual(self.image(try self.userCache(account, account.peerId).photo)?.imageId.id, 602)
            XCTAssertEqual(try self.photoIds(self.user(account, PeerId(62)).photo), [603, 603])
            XCTAssertTrue(try self.terminal(request))
            XCTAssertEqual(try self.photoIds(self.user(account, account.peerId).photo), [602, 602])

            let expected: [Data] = Array(repeating: wireWords(0x09e82039, 0) + self.inputPhoto(601, hash: 2601, reference: Data([3, 7])), count: 2)
            XCTAssertEqual(engine.payloads("photos.updateProfilePhoto"), expected)
        }
    }

    func testGroupUploadStoresGeneratedSizesAndClearingRemovesGroupAndChannelPhotos() throws {
        try withAccount { account, engine in
            let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(71)), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
            let channel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(72)), accessHash: .personal(1072), title: "Channel", username: nil, photo: [self.peerRepresentation(703, .small)], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            try self.seed(account, [group, channel])
            try self.seedCache(account, group.id, CachedGroupData())
            try self.seedCache(account, channel.id, CachedChannelData().withUpdatedPhoto(self.localImage(703)))

            let resource = LocalFileMediaResource(fileId: 71)
            let groupUpdate = self.groupWire(71, photoId: 701)
            let uploaded = self.photo(701)
            engine.enqueue("messages.editChatPhoto", [
                .value(self.updates(chats: [groupUpdate])),
                .value(self.updates(chats: [self.groupWire(97)])),
                .value(self.updates(chats: [self.groupWire(71)])),
                .value(self.updates(chats: []))
            ])
            engine.enqueue("messages.getFullChat", [.value(self.groupFull(71, photo: uploaded))])
            engine.enqueue("channels.editPhoto", [.value(self.updates(chats: [self.channelWire(72)]))])

            let mapped = Atomic<[[MediaResourceId]]>(value: [])
            let mapper: (MediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { input, representations in
                XCTAssertEqual(input.id, resource.id)
                _ = mapped.modify { $0 + [representations.map { $0.resource.id }] }
                return .single([0: Data([11]), 1: Data([21, 22])])
            }
            let set = _internal_updatePeerPhoto(postbox: account.postbox, network: account.network, stateManager: nil, accountPeerId: account.peerId, peerId: group.id, photo: .single(UploadedPeerPhotoData.withResource(resource)), markup: .emoji(fileId: 33, backgroundColors: []), mapResourceToAvatarSizes: mapper)
            let result = try self.complete(set)
            XCTAssertEqual(self.photoIds(result), [701, 701])
            XCTAssertEqual(mapped.with { $0 }, [result.map { $0.resource.id }])
            XCTAssertEqual(try self.stored(account, try XCTUnwrap(result.first).resource.id), Data([11]))
            XCTAssertEqual(try self.stored(account, try XCTUnwrap(result.last).resource.id), Data([21, 22]))
            XCTAssertEqual(try self.cache(account, group.id, CachedGroupData.self).photo?.imageId.id, 701)

            let clearGroup = self.mutate(account, group.id)
            XCTAssertFalse(try self.terminal(clearGroup))
            XCTAssertEqual(try self.cache(account, group.id, CachedGroupData.self).photo?.imageId.id, 701)
            XCTAssertTrue(try self.complete(clearGroup).isEmpty)
            XCTAssertNil(try self.cache(account, group.id, CachedGroupData.self).photo)
            XCTAssertNil(try self.first(account.postbox.transaction { $0.getPeer(group.id)?.profileImageRepresentations.first }))
            XCTAssertFalse(try self.terminal(set))
            XCTAssertTrue(try self.complete(self.mutate(account, channel.id)).isEmpty)
            XCTAssertNil(try self.cache(account, channel.id, CachedChannelData.self).photo)
            XCTAssertNil(try self.first(account.postbox.transaction { $0.getPeer(channel.id)?.profileImageRepresentations.first }))

            let markup = wireWords(0xf85c413c) + wireLong(33) + wireVector([])
            let empty = wireWords(0x35ddd674) + wireLong(71) + wireWords(0x1ca48f57)
            let fakeFile = wireWords(0xf52ff27f) + wireLong(0) + wireWords(0) + self.string("") + self.string("")
            let groupSet = wireWords(0x35ddd674) + wireLong(71) + wireWords(0xbdcdaec0, 9) + fakeFile + markup
            let groupRequests: [Data] = [groupSet, empty, empty, groupSet]
            let channelRequests: [Data] = [wireWords(0xf12e57c9, 0xf35aec28) + wireLong(72) + wireLong(1072) + wireWords(0x1ca48f57)]
            let refreshes: [Data] = [wireWords(0xaeb00b34) + wireLong(71)]
            XCTAssertEqual(engine.payloads("messages.editChatPhoto"), groupRequests)
            XCTAssertEqual(engine.payloads("channels.editPhoto"), channelRequests)
            XCTAssertEqual(engine.payloads("messages.getFullChat"), refreshes)
        }
    }

    private func mutate(_ account: Account, _ peer: PeerId) -> StatusSignal {
        return _internal_updatePeerPhoto(postbox: account.postbox, network: account.network, stateManager: nil, accountPeerId: account.peerId, peerId: peer, photo: nil, mapResourceToAvatarSizes: self.unusedMapper)
    }

    private func unusedMapper(_ resource: MediaResource, _ sizes: [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> {
        XCTFail("This response should not regenerate avatar sizes")
        return .single([:])
    }

    private func complete(_ signal: StatusSignal) throws -> [TelegramMediaImageRepresentation] {
        let mapped = signal
        |> mapToSignal { value -> Signal<[TelegramMediaImageRepresentation]?, UploadPeerPhotoError> in
            if case let .complete(representations) = value {
                return .single(representations)
            }
            return .complete()
        }
        |> `catch` { _ -> Signal<[TelegramMediaImageRepresentation]?, NoError> in .single(nil) }
        return try XCTUnwrap(try self.first(mapped))
    }

    private func seed(_ account: Account, _ peers: [Peer]) throws {
        _ = try self.first(account.postbox.transaction {
            updatePeersCustom(transaction: $0, peers: peers, update: { _, updated in updated })
        })
    }

    private func seedCache(_ account: Account, _ id: PeerId, _ data: CachedPeerData) throws {
        _ = try self.first(account.postbox.transaction {
            $0.updatePeerCachedData(peerIds: [id], update: { _, _ in data })
        })
    }

    private func user(_ account: Account, _ id: PeerId) throws -> TelegramUser {
        return try XCTUnwrap(try self.first(account.postbox.transaction { $0.getPeer(id) as? TelegramUser }))
    }

    private func userCache(_ account: Account, _ id: PeerId) throws -> CachedUserData {
        return try self.cache(account, id, CachedUserData.self)
    }

    private func cache<T: CachedPeerData>(_ account: Account, _ id: PeerId, _ type: T.Type) throws -> T {
        return try XCTUnwrap(try self.first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? T }))
    }

    private func image(_ photo: CachedPeerProfilePhoto) -> TelegramMediaImage? {
        if case let .known(image) = photo { return image }
        return nil
    }

    private func photoIds(_ representations: [TelegramMediaImageRepresentation]) -> [Int64] {
        return representations.compactMap { ($0.resource as? CloudPeerPhotoSizeMediaResource)?.photoId }
    }

    private func stored(_ account: Account, _ id: MediaResourceId) throws -> Data {
        account.postbox.mediaBox.dataQueue.sync {}
        let path = try XCTUnwrap(account.postbox.mediaBox.completedResourceStoragePath(id: id))
        return try XCTUnwrap(MediaBoxContent.read(path: path))
    }

    private func localImage(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func editableBot(_ id: Int64) -> TelegramUser {
        let info = BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil)
        return TelegramUser(id: PeerId(id), accessHash: .personal(id + 1000), firstName: "Fixture Bot", lastName: nil, username: nil, phone: nil, photo: [], botInfo: info, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func photoResource(_ id: Int64, _ spec: String) -> CloudPhotoSizeMediaResource {
        return CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: 2000 + id, sizeSpec: spec, size: nil, fileReference: nil)
    }

    private func peerRepresentation(_ id: Int64, _ spec: CloudPeerPhotoSizeSpec) -> TelegramMediaImageRepresentation {
        let resource = CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: id, sizeSpec: spec, volumeId: nil, localId: nil)
        return self.representation(resource, width: spec == .small ? 80 : 640)
    }

    private func representation(_ resource: TelegramMediaResource, width: Int32) -> TelegramMediaImageRepresentation {
        return TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: width), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    }

    private var noConnectedBots: Data {
        return wireWords(0x17d7f87b) + wireVector([]) + wireVector([])
    }

    private func inputUser(_ id: Int64) -> Data {
        return wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputPhoto(_ id: Int64, hash: Int64, reference: Data) -> Data {
        return wireWords(0x3bb3b94a) + wireLong(id) + wireLong(hash) + self.bytes(reference)
    }

    private func inputFile(_ wireId: Data) -> Data {
        return wireWords(0xf52ff27f) + wireId + wireWords(1) + self.string("file.jpg") + self.string("")
    }

    private func userFull(_ id: Int64, photo: Data? = nil, personal: Data? = nil, fallback: Data? = nil) -> Data {
        var flags: UInt32 = 0
        if photo != nil { flags |= 1 << 2 }
        if personal != nil { flags |= 1 << 21 }
        if fallback != nil { flags |= 1 << 22 }
        var data = wireWords(0x3b6d152e, 0x12c774ad, flags, 0) + wireLong(id) + wireWords(0x2441c84b, 0)
        if let personal { data += personal }
        if let photo { data += photo }
        if let fallback { data += fallback }
        data += wireWords(0x99622c0c, 0, 0)
        return data + wireVector([]) + wireVector([])
    }

    private func userWire(_ id: Int64, photoId: Int64) -> Data {
        let user = wireWords(0xb1b8cc83, id == 1000 ? 1059 : 35, 0) + wireLong(id) + wireLong(id + 1000)
        return user + self.string("Updated") + wireWords(0x82d1f706, 0) + wireLong(photoId) + wireWords(2)
    }

    private func groupWire(_ id: Int64, photoId: Int64? = nil) -> Data {
        var data = wireWords(0x41cbf256, 0) + wireLong(id) + self.string("Group Updated")
        data += self.chatPhoto(photoId)
        return data + wireWords(2, 7200, 2)
    }

    private func channelWire(_ id: Int64) -> Data {
        var data = wireWords(0x7ad15240, 0x2100, 0) + wireLong(id) + wireLong(id + 1000)
        data += self.string("Channel Updated")
        return data + self.chatPhoto(nil) + wireWords(7200)
    }

    private func groupFull(_ id: Int64, photo: Data) -> Data {
        var data = wireWords(0xe5d7d19c, 0x2633421b, 4) + wireLong(id) + self.string("Group About")
        data += wireWords(0x8763d3e1, 0) + wireLong(id)
        data += photo + wireWords(0x99622c0c, 0)
        return data + wireVector([]) + wireVector([])
    }

    private func updates(chats: [Data]) -> Data {
        return wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector(chats) + wireWords(7200, 0)
    }

    private func chatPhoto(_ id: Int64?) -> Data {
        guard let id else { return wireWords(0x37c1011c) }
        return wireWords(0x1c6e1c11, 0) + wireLong(id) + wireWords(2)
    }

    private func emptyPhoto(_ id: Int64) -> Data {
        return wireWords(0x2331b22d) + wireLong(id)
    }

    private func photoReply(_ photo: Data, users: [Data] = []) -> Data {
        return wireWords(0x20212ca8) + photo + wireVector(users)
    }

    private func photo(_ id: Int64, rich: Bool = false, stripped: Bool = false) -> Data {
        var sizes = [wireWords(0x75c78e60) + self.string("a") + wireWords(96, 96, 14)]
        if rich {
            sizes.append(wireWords(0x75c78e60) + self.string("b") + wireWords(160, 160, 39))
            sizes.append(wireWords(0xfa3efb95) + self.string("c") + wireWords(640, 640) + wireVector([wireWords(80), wireWords(180)]))
        } else {
            sizes.append(wireWords(0x75c78e60) + self.string("c") + wireWords(640, 640, 55))
        }
        if stripped {
            sizes.append(wireWords(0xe0b0bc2e) + self.string("i") + self.bytes(Data([1, 2, 3])))
        }
        var data = wireWords(0xfb197a65, rich ? 2 : 0) + wireLong(id) + wireLong(id + 2000)
        data += self.bytes(Data([5, 6])) + wireWords(7200) + wireVector(sizes)
        if rich {
            var video = wireWords(0xde33b094, 1) + self.string("v") + wireWords(320, 320, 23)
            video += wireLong(Int64(bitPattern: Double(1.25).bitPattern))
            data += wireVector([video, wireWords(0xf85c413c) + wireLong(98) + wireVector([])])
        }
        return data + wireWords(2)
    }

    private func string(_ value: String) -> Data {
        return self.bytes(Data(value.utf8))
    }

    private func bytes(_ value: Data) -> Data {
        var data = Data([UInt8(value.count)])
        data += value
        data += Data(count: (4 - data.count % 4) % 4)
        return data
    }
}
