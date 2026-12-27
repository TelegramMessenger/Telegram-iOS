import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func installStickerBytes(_ data: Data) -> Data {
    var result: Data
    if data.count < 254 {
        result = Data([UInt8(data.count)])
    } else {
        result = Data([254, UInt8(truncatingIfNeeded: data.count), UInt8(truncatingIfNeeded: data.count >> 8), UInt8(truncatingIfNeeded: data.count >> 16)])
    }
    result.append(data)
    result.append(Data(count: (4 - result.count % 4) % 4))
    return result
}

private func installStickerString(_ value: String) -> Data {
    installStickerBytes(Data(value.utf8))
}

private func installStickerPack(_ id: Int64, title: String, flags: UInt32 = 0, count: UInt32 = 1) -> Data {
    let installedDate = flags & 1 == 0 ? Data() : wireWords(7200)
    let identity = wireWords(0x2dd14edc, flags) + installedDate + wireLong(id) + wireLong(-id)
    let thumbnail = flags & 0x100 == 0 ? Data() : wireLong(9_007_199_254_740_997)
    let names = installStickerString(title) + installStickerString("set_\(id)")
    return identity + names + thumbnail + wireWords(count, 703)
}

private func installStickerDocument(_ id: Int64) -> Data {
    let identity = wireWords(0x8fd4c4d8, 0) + wireLong(id) + wireLong(-52)
    let data = installStickerBytes(Data([0, 128, 255])) + wireWords(7200) + installStickerString("image/webp")
    let filename = wireWords(0x15590068) + installStickerString("fixture.webp")
    return identity + data + wireLong(123) + wireWords(2) + wireVector([filename])
}

private func installStickerEmptyDocument(_ id: Int64) -> Data {
    wireWords(0x36f8c871) + wireLong(id)
}

private func installStickerEmoji(_ emoji: String, ids: [Int64]) -> Data {
    wireWords(0x12b299d4) + installStickerString(emoji) + wireVector(ids.map(wireLong))
}

private func installStickerKeyword(_ id: Int64, _ keywords: [String]) -> Data {
    wireWords(0xfcfeb29c) + wireLong(id) + wireVector(keywords.map(installStickerString))
}

private func installStickerResponse(_ set: Data, emoji: [Data] = [], keywords: [Data] = [], documents: [Data] = []) -> Data {
    wireWords(0x6e153f16) + set + wireVector(emoji) + wireVector(keywords) + wireVector(documents)
}

private func installStickerCoveredSets() -> [Data] {
    let single = wireWords(0x6410a5d2) + installStickerPack(61, title: "Single", flags: 2) + installStickerDocument(611)
    let multiple = wireWords(0x3407e51b) + installStickerPack(62, title: "Multiple", flags: 2, count: 3)
    let multipleFiles = wireVector([installStickerEmptyDocument(620), installStickerDocument(621), installStickerDocument(622)])
    let noCover = wireWords(0x77b15d1c) + installStickerPack(63, title: "Empty", flags: 2)
    let full = wireWords(0x40d13c0e) + installStickerPack(64, title: "Full", flags: 2, count: 3)
    let emoji = wireVector([installStickerEmoji("🙂", ids: [641, 999])])
    let keywords = wireVector([installStickerKeyword(641, ["smile", "happy"])])
    let fullFiles = wireVector([installStickerDocument(641), installStickerEmptyDocument(640), installStickerDocument(642)])
    return [single, multiple + multipleFiles, noCover, full + emoji + keywords + fullFiles]
}

private let installStickerSuccess = wireWords(0x38641628)
private let installStickerTrue = wireWords(0x997275b5)
private let installStickerFalse = wireWords(0xbc799737)

final class StickerInstallContracts: OfflineAccountCase {
    private func value<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let result = try first(signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) }, file: file, line: line)
        return try XCTUnwrap(result, file: file, line: line)
    }

    private func info(_ id: Int64, title: String = "Installed", namespace: ItemCollectionId.Namespace = Namespaces.ItemCollection.CloudStickerPacks, hash: Int32 = 10, count: Int32 = 1) -> StickerPackCollectionInfo {
        StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: namespace, id: id), flags: [], accessHash: -id, title: title, shortName: "local_\(id)",
            thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: hash, count: count
        )
    }

    private func item(_ id: Int64, index: Int32 = 0, keys: [String] = []) -> StickerPackItem {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: -52, size: 123, fileReference: nil, fileName: nil)
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp",
            size: 123, attributes: [], alternativeRepresentations: []
        )
        return StickerPackItem(index: ItemCollectionItemIndex(index: index, id: id), file: file, indexKeys: keys.map { ValueBoxKey($0).toMemoryBuffer() })
    }

    private func seed(_ account: Account, _ sets: [(StickerPackCollectionInfo, [StickerPackItem])], namespace: ItemCollectionId.Namespace = Namespaces.ItemCollection.CloudStickerPacks) throws {
        _ = try first(account.postbox.transaction { transaction in
            transaction.replaceItemCollections(namespace: namespace, itemCollections: sets.map { ($0.0.id, $0.0, $0.1) })
        })
    }

    private func installed(_ account: Account, namespace: ItemCollectionId.Namespace = Namespaces.ItemCollection.CloudStickerPacks) throws -> [(StickerPackCollectionInfo, [StickerPackItem])] {
        try first(account.postbox.transaction { transaction in
            transaction.getCollectionsItems(namespace: namespace).compactMap { collection in
                (collection.1 as? StickerPackCollectionInfo).map { ($0, collection.2.compactMap { $0 as? StickerPackItem }) }
            }
        })
    }

    private func lookup(_ account: Account, _ reference: StickerPackReference) -> Signal<RequestStickerSetResult, RequestStickerSetError> {
        _internal_requestStickerSet(postbox: account.postbox, network: account.network, reference: reference)
    }

    private func inputSet(_ id: Int64, hash: Int64) -> Data {
        wireWords(0x9de7a269) + wireLong(id) + wireLong(hash)
    }

    private func installPayload(_ id: Int64, hash: Int64) -> Data {
        wireWords(0xc78fe460) + inputSet(id, hash: hash) + installStickerFalse
    }

    func testStickerSetLookupUsesInstalledIDAndStillRequestsShortName() throws {
        try withAccount { account, engine in
            let method = "messages.getStickerSet"
            let id: Int64 = 9_007_199_254_740_993
            let info = self.info(id, title: "Local")
            let old = item(700, keys: ["local"])
            try seed(account, [(info, [old])])
            engine.enqueue(method, [.value(installStickerResponse(
                installStickerPack(id, title: "Remote", flags: 1), documents: [installStickerDocument(701)]
            ))])

            let local = try value(lookup(account, .id(id: id, accessHash: 51)))
            guard case let .local(localInfo, localItems) = local else { return XCTFail("Expected installed collection") }
            XCTAssertEqual(localInfo as? StickerPackCollectionInfo, info)
            XCTAssertEqual(localItems.compactMap { $0 as? StickerPackItem }, [old])
            XCTAssertEqual(local.items.map { $0.index.id }, [700])
            XCTAssertTrue(engine.payloads(method).isEmpty)

            let remote = try value(lookup(account, .name("remote_pack")))
            guard case let .remote(remoteInfo, rows, installed) = remote else { return XCTFail("Expected network collection") }
            XCTAssertEqual((remoteInfo as? StickerPackCollectionInfo)?.title, "Remote")
            XCTAssertEqual(rows.map { $0.index.id }, [701])
            XCTAssertEqual(remote.items.map { $0.index.id }, [701])
            XCTAssertTrue(installed)
            XCTAssertEqual(try self.installed(account).first?.0.title, "Local")
            XCTAssertEqual(try self.installed(account).first?.1, [old])
            let expected: [Data] = [wireWords(0xc8a0ec74, 0x861cc8a0) + installStickerString("remote_pack") + wireWords(0)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testColdStickerSetMapsMetadataAndMergesEmojiAndKeywordIndexesInDocumentOrder() throws {
        try withAccount { account, engine in
            let method = "messages.getStickerSet"
            let id: Int64 = 9_007_199_254_740_993
            let indexed: Int64 = 9_007_199_254_740_995
            let set = installStickerPack(id, title: "Remote set", flags: 0x0f8c, count: 3)
            let emoji = [installStickerEmoji("🙂", ids: [indexed, 777]), installStickerEmoji("🎈", ids: [indexed])]
            let keywords = [installStickerKeyword(777, ["unused"]), installStickerKeyword(701, ["solo"]), installStickerKeyword(indexed, ["happy", "party"])]
            let files = [installStickerEmptyDocument(700), installStickerDocument(indexed), installStickerDocument(701), installStickerDocument(702)]
            engine.enqueue(method, [.value(installStickerResponse(set, emoji: emoji, keywords: keywords, documents: files))])

            let value = try value(lookup(account, .id(id: id, accessHash: -101)))
            guard case let .remote(collection, rows, installed) = value else { return XCTFail("Expected remote result") }
            XCTAssertFalse(installed)
            let result = try XCTUnwrap(collection as? StickerPackCollectionInfo)
            XCTAssertEqual(result.id, ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id))
            XCTAssertEqual(result.accessHash, -id)
            XCTAssertEqual(result.title, "Remote set")
            XCTAssertEqual(result.shortName, "set_\(id)")
            XCTAssertEqual(result.hash, 703)
            XCTAssertEqual(result.count, 3)
            XCTAssertEqual(result.flags, [.isOfficial, .isMasks, .isEmoji, .isCustomTemplateEmoji, .isAvailableAsChannelStatus, .isCreator])
            XCTAssertEqual(result.thumbnailFileId, 9_007_199_254_740_997)
            let items = rows.compactMap { $0 as? StickerPackItem }
            XCTAssertEqual(items.map(\.index.index), [0, 1, 2])
            XCTAssertEqual(items.map(\.index.id), [indexed, 701, 702])
            XCTAssertEqual(items.map { $0.getStringRepresentationsOfIndexKeys() }, [["🙂", "🎈", "happy", "party"], ["solo"], []])
            XCTAssertEqual(items.first?.file._parse().mimeType, "image/webp")
            let resource = try XCTUnwrap(items.first?.file._parse().resource as? CloudDocumentMediaResource)
            XCTAssertEqual(resource.fileReference, Data([0, 128, 255]))
            XCTAssertEqual(resource.accessHash, -52)
            XCTAssertTrue(try self.installed(account).isEmpty)
            let expected: [Data] = [wireWords(0xc8a0ec74) + inputSet(id, hash: -101) + wireWords(0)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testSpecialStickerReferencesUseDistinctConstructorsAndNotModifiedCompletesWithoutValue() throws {
        try withAccount { account, engine in
            let method = "messages.getStickerSet"
            let cases: [(StickerPackReference, Data)] = [
                (.animatedEmoji, wireWords(0x028703c8)),
                (.dice("🎯"), wireWords(0xe67f520e) + installStickerString("🎯")),
                (.animatedEmojiAnimations, wireWords(0x0cde3739)),
                (.premiumGifts, wireWords(0xc88b3b02)),
                (.emojiGenericAnimations, wireWords(0x04c4d4ce)),
                (.iconStatusEmoji, wireWords(0x29d0f5ee)),
                (.iconChannelStatusEmoji, wireWords(0x49748553)),
                (.iconTopicEmoji, wireWords(0x44c1f8e9)),
                (.tonGifts, wireWords(0x1cf671a0))
            ]
            engine.enqueue(method, Array(repeating: .value(wireWords(0xd3f924eb)), count: cases.count) + [.error("STICKERSET_INVALID")])
            for (reference, _) in cases {
                let completed = expectation(description: "Not modified completed")
                let subscription = lookup(account, reference).start(next: { _ in XCTFail("Unexpected sticker set value") }, error: { _ in
                    XCTFail("Unexpected request error")
                    completed.fulfill()
                }, completed: { completed.fulfill() })
                wait(for: [completed], timeout: 5)
                subscription.dispose()
            }
            let outcome = lookup(account, .name("missing"))
                |> map { _ in "value" }
                |> `catch` { error -> Signal<String, NoError> in
                    switch error {
                    case .invalid: return .single("invalid")
                    case .generic: return .single("generic")
                    }
                }
            XCTAssertEqual(try first(outcome), "invalid")
            let names = cases.map(\.1) + [wireWords(0x861cc8a0) + installStickerString("missing")]
            let expected: [Data] = names.map { wireWords(0xc8a0ec74) + $0 + wireWords(0) }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testSuccessfulInstallMovesReplacementToFrontWithinItsNamespace() throws {
        try withAccount { account, engine in
            let method = "messages.installStickerSet"
            let pack = self.info(5, title: "Replacement", hash: 99, count: 2)
            let former = self.info(5, title: "Former")
            let first = self.info(4, title: "First")
            let last = self.info(6, title: "Last")
            let emoji = self.info(5, title: "Other namespace", namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            let replacements = [item(506, keys: ["🙂"]), item(507, index: 1, keys: ["party"])]
            try seed(account, [(first, [item(401)]), (former, [item(500)]), (last, [item(601)])])
            try seed(account, [(emoji, [item(599)])], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            engine.enqueue(method, [.value(installStickerSuccess)])

            guard case .successful = try value(_internal_installStickerSetInteractively(account: account, info: pack, items: replacements)) else {
                return XCTFail("Expected successful installation")
            }
            let stored = try installed(account)
            XCTAssertEqual(stored.map(\.0), [pack, first, last])
            XCTAssertEqual(stored.map { $0.1.map(\.index.id) }, [[506, 507], [401], [601]])
            XCTAssertEqual(stored.first?.1, replacements)
            let other = try installed(account, namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            XCTAssertEqual(other.map(\.0), [emoji])
            XCTAssertEqual(other.first?.1.map(\.index.id), [599])
            let expected: [Data] = [installPayload(5, hash: -5)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testInstallArchiveReturnsEveryCoverKindAndRemovesOnlyListedInstalledPacks() throws {
        try withAccount { account, engine in
            let method = "messages.installStickerSet"
            let new = self.info(70, title: "New")
            let keepA = self.info(67, title: "Keep A")
            let keepB = self.info(68, title: "Keep B")
            let keepEmoji = self.info(61, title: "Keep Emoji", namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            let existing: [(StickerPackCollectionInfo, [StickerPackItem])] = [
                (self.info(64), [item(640)]), (keepA, [item(670)]), (self.info(61), [item(610)]),
                (self.info(62), [item(620)]), (keepB, [item(680)])
            ]
            try seed(account, existing)
            try seed(account, [(keepEmoji, [item(999)])], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            let archived = wireWords(0x35e410a8) + wireVector(installStickerCoveredSets())
            engine.enqueue(method, [.value(archived)])

            let addItems = [item(701, keys: ["new"])]
            guard case let .archived(sets) = try value(_internal_installStickerSetInteractively(account: account, info: new, items: addItems)) else {
                return XCTFail("Expected archived sticker sets")
            }
            XCTAssertEqual(sets.map { $0.info.id.id }, [61, 62, 63, 64])
            XCTAssertEqual(sets.map { $0.info.title }, ["Single", "Multiple", "Empty", "Full"])
            XCTAssertEqual(sets.map { $0.items.map(\.index.id) }, [[611], [621, 622], [], [641, 642]])
            XCTAssertEqual(sets.map { $0.items.map(\.index.index) }, [[0], [0, 1], [], [0, 1]])
            XCTAssertEqual(sets.map { $0.items.map { $0.getStringRepresentationsOfIndexKeys() } }, [[[]], [[], []], [], [[], []]])
            let stored = try installed(account)
            XCTAssertEqual(stored.map(\.0), [new, keepA, keepB])
            XCTAssertEqual(stored.map { $0.1.map(\.index.id) }, [[701], [670], [680]])
            XCTAssertEqual(try installed(account, namespace: Namespaces.ItemCollection.CloudEmojiPacks).map(\.0), [keepEmoji])
            let expected: [Data] = [installPayload(70, hash: -70)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testFailedInstallAndRejectionOrFailureUninstallPreserveCollectionsUntilAcknowledged() throws {
        try withAccount { account, engine in
            let install = "messages.installStickerSet"
            let uninstall = "messages.uninstallStickerSet"
            let emojiNamespace = Namespaces.ItemCollection.CloudEmojiPacks
            let removed = self.info(5, title: "Remove emoji", namespace: emojiNamespace)
            let retained = self.info(7, title: "Keep emoji", namespace: emojiNamespace)
            let stickers = self.info(5, title: "Keep stickers")
            let proposed = self.info(9, title: "Do not add", namespace: emojiNamespace)
            try seed(account, [(removed, [item(51)]), (retained, [item(71)])], namespace: emojiNamespace)
            try seed(account, [(stickers, [item(501)])])
            engine.enqueue(install, [.error("STICKERSET_INVALID")])
            engine.enqueue(uninstall, [.value(installStickerFalse), .error("STICKERSET_INVALID"), .value(installStickerTrue), .value(installStickerTrue)])

            XCTAssertFalse(try terminal(_internal_installStickerSetInteractively(account: account, info: proposed, items: [item(91)])))
            XCTAssertEqual(try installed(account, namespace: emojiNamespace).map(\.0), [removed, retained])
            for _ in 0 ..< 2 {
                XCTAssertTrue(try terminal(_internal_uninstallStickerSetInteractively(account: account, info: removed)))
                let stored = try installed(account, namespace: emojiNamespace)
                XCTAssertEqual(stored.map(\.0), [removed, retained])
                XCTAssertEqual(stored.map { $0.1.map(\.index.id) }, [[51], [71]])
            }
            XCTAssertTrue(try terminal(_internal_uninstallStickerSetInteractively(account: account, info: removed)))
            XCTAssertTrue(try terminal(_internal_uninstallStickerSetInteractively(account: account, info: proposed)))
            XCTAssertEqual(try installed(account, namespace: emojiNamespace).map(\.0), [retained])
            XCTAssertEqual(try installed(account).map(\.0), [stickers])

            let expectedInstall: [Data] = [installPayload(9, hash: -9)]
            let header = wireWords(0xf96e55de)
            let expectedUninstall: [Data] = Array(repeating: header + inputSet(5, hash: -5), count: 3) + [header + inputSet(9, hash: -9)]
            XCTAssertEqual(engine.payloads(install), expectedInstall)
            XCTAssertEqual(engine.payloads(uninstall), expectedUninstall)
        }
    }

    func testArchivedListsSelectNamespaceAndDecodePreviewItemsAndKeys() throws {
        try withAccount { account, engine in
            let method = "messages.getArchivedStickers"
            let archive = wireWords(0x4fcba9c8, 99) + wireVector(installStickerCoveredSets())
            engine.enqueue(method, [.value(archive), .value(archive), .value(archive), .error("STICKERSET_INVALID")])
            let cases: [(ArchivedStickerPacksNamespace, ItemCollectionId.Namespace)] = [
                (.stickers, Namespaces.ItemCollection.CloudStickerPacks),
                (.masks, Namespaces.ItemCollection.CloudMaskPacks),
                (.emoji, Namespaces.ItemCollection.CloudEmojiPacks)
            ]
            for (kind, namespace) in cases {
                let sets = try first(_internal_archivedStickerPacks(account: account, namespace: kind))
                XCTAssertEqual(sets.map { $0.info.id.namespace }, Array(repeating: namespace, count: 4))
                XCTAssertEqual(sets.map { $0.info.id.id }, [61, 62, 63, 64])
                XCTAssertEqual(sets.map { $0.topItems.map(\.index.id) }, [[611], [621, 622], [], [641, 642]])
                XCTAssertEqual(sets.map { $0.topItems.map(\.index.index) }, [[0], [0, 0], [], [0, 0]])
                XCTAssertEqual(sets.map { $0.topItems.map { $0.getStringRepresentationsOfIndexKeys() } }, [[[]], [[], []], [], [["🙂", "smile", "happy"], []]])
                XCTAssertTrue(try installed(account, namespace: namespace).isEmpty)
            }
            XCTAssertTrue(try first(_internal_archivedStickerPacks(account: account)).isEmpty)
            let expected: [Data] = ([0, 1, 2, 0] as [UInt32]).map { wireWords(0x57f17692, $0) + wireLong(0) + wireWords(200) }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testRemovingArchivedPackSwallowsRPCFailureAndPreservesInstalledPackWithSameID() throws {
        try withAccount { account, engine in
            let method = "messages.uninstallStickerSet"
            let existing = self.info(61)
            try seed(account, [(existing, [item(611)])])
            engine.enqueue(method, [.value(installStickerTrue), .value(installStickerFalse), .error("STICKERSET_INVALID")])

            for _ in 0 ..< 3 {
                XCTAssertTrue(try terminal(_internal_removeArchivedStickerPack(account: account, info: existing)))
                let current = try installed(account)
                XCTAssertEqual(current.map(\.0), [existing])
                XCTAssertEqual(current.first?.1.map(\.index.id), [611])
            }
            let expected: [Data] = Array(repeating: wireWords(0xf96e55de) + inputSet(61, hash: -61), count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testInteractiveArchiveAndRemovalStoreUndoPayloadAndMergeMaskOperation() throws {
        try withAccount { account, _ in
            let namespace = Namespaces.ItemCollection.CloudMaskPacks
            let one = self.info(81, namespace: namespace)
            let two = self.info(82, namespace: namespace)
            let three = self.info(83, namespace: namespace)
            let oneItem = item(811)
            let twoItem = item(821)
            let threeItem = item(831)
            try seed(account, [(one, [oneItem]), (two, [twoItem]), (three, [threeItem])], namespace: namespace)

            let archived = try first(_internal_removeStickerPacksInteractively(postbox: account.postbox, ids: [two.id, three.id], option: .archive))
            XCTAssertEqual(archived?.0, 1)
            XCTAssertEqual(archived?.1.compactMap { $0 as? StickerPackItem }, [twoItem])
            XCTAssertEqual(try installed(account, namespace: namespace).map(\.0), [one])
            let removedItems = try first(account.postbox.transaction { transaction in
                [transaction.getItemCollectionItems(collectionId: two.id).count, transaction.getItemCollectionItems(collectionId: three.id).count]
            })
            XCTAssertEqual(removedItems, [0, 0])

            let deleted = try first(_internal_removeStickerPackInteractively(postbox: account.postbox, id: two.id, option: .delete))
            XCTAssertNil(deleted)
            let operation = try XCTUnwrap(first(account.postbox.transaction { transaction in
                currentSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .masks)
            }))
            XCTAssertEqual(operation.previousPacks, [one.id, two.id, three.id])
            XCTAssertEqual(operation.archivedPacks, [three.id])
            XCTAssertFalse(operation.noDelay)

            let replacement = item(832, index: 10, keys: ["restore"])
            _ = try first(_internal_addStickerPackInteractively(postbox: account.postbox, info: three, items: [replacement], positionInList: 1, noDelay: true))
            let reinstalled = try installed(account, namespace: namespace)
            XCTAssertEqual(reinstalled.map(\.0), [one, three])
            XCTAssertEqual(reinstalled.last?.1.map(\.index.index), [0])
            XCTAssertEqual(reinstalled.last?.1.map(\.index.id), [832])
            XCTAssertEqual(reinstalled.last?.1.first?.getStringRepresentationsOfIndexKeys(), ["restore"])
            let merged = try XCTUnwrap(first(account.postbox.transaction { transaction in
                currentSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .masks)
            }))
            XCTAssertEqual(merged.previousPacks, [one.id, two.id, three.id])
            XCTAssertTrue(merged.archivedPacks.isEmpty)
            XCTAssertTrue(merged.noDelay)
        }
    }
}
