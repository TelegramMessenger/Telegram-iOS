import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func attachWireBytes(_ bytes: Data) -> Data {
    var result: Data
    if bytes.count < 254 {
        result = Data([UInt8(bytes.count)])
    } else {
        result = Data([254, UInt8(truncatingIfNeeded: bytes.count), UInt8(truncatingIfNeeded: bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count >> 16)])
    }
    result.append(bytes)
    result.append(Data(count: (4 - result.count % 4) % 4))
    return result
}

private func attachWireString(_ value: String) -> Data {
    attachWireBytes(Data(value.utf8))
}

private func attachInputUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func attachInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func attachWireUser(_ id: Int64, name: String, flags: UInt32 = 0x4003) -> Data {
    let identity = wireWords(0xb1b8cc83, flags, 0) + wireLong(id) + wireLong(id + 1000)
    return identity + attachWireString(name) + wireWords(0)
}

private func attachWireDocument(_ id: Int64, mimeType: String = "image/webp") -> Data {
    let identity = wireWords(0x8fd4c4d8, 0) + wireLong(id) + wireLong(-52)
    let metadata = attachWireBytes(Data([8, 9])) + wireWords(7200) + attachWireString(mimeType)
    let filename = wireWords(0x15590068) + attachWireString("fixture.webp")
    return identity + metadata + wireLong(1024) + wireWords(2) + wireVector([filename])
}

private func attachWirePhoto(_ id: Int64) -> Data {
    let identity = wireWords(0xfb197a65, 1) + wireLong(id) + wireLong(-25)
    let size = wireWords(0x75c78e60) + attachWireString("m") + wireWords(64, 32, 123)
    return identity + attachWireBytes(Data([4, 5])) + wireWords(7200) + wireVector([size]) + wireWords(2)
}

private func attachWireIcon(_ name: String, _ document: Data, colors: [Data]? = nil) -> Data {
    wireWords(0xb2a7386b, colors == nil ? 0 : 1) + attachWireString(name) + document + (colors.map(wireVector) ?? Data())
}

private let attachPeerTypes: [Data] = [wireWords(0x7d6be90e), wireWords(0xc32bfa1a), wireWords(0xf146d31f), wireWords(0x0509113f), wireWords(0x7bfbdefc)]

private func attachWireBot(_ id: Int64, name: String, flags: UInt32, icons: [Data], peerTypes: [Data] = attachPeerTypes) -> Data {
    let identity = wireWords(0xd90d8dfe, flags) + wireLong(id) + attachWireString(name)
    return identity + (flags & 8 == 0 ? Data() : wireVector(peerTypes)) + wireVector(icons)
}

private func attachWireList(_ hash: Int64, _ bots: [Data], users: [Data] = []) -> Data {
    wireWords(0x3c4301c0) + wireLong(hash) + wireVector(bots) + wireVector(users)
}

private func attachInlineText(_ text: String) -> Data {
    wireWords(0x8c7f65e2, 0) + attachWireString(text)
}

private func attachInlineResult(_ id: String, type: String = "article", message: Data) -> Data {
    wireWords(0x11965f3a, 0) + attachWireString(id) + attachWireString(type) + message
}

private func attachInlineResults(queryId: Int64, flags: UInt32 = 0, offset: String? = nil, switchPeer: Data = Data(), webView: Data = Data(), results: [Data], cacheTimeout: UInt32 = 0) -> Data {
    let header = wireWords(0xe021f2f6, flags | (offset == nil ? 0 : 2)) + wireLong(queryId)
    let next = offset.map(attachWireString) ?? Data()
    return header + next + switchPeer + webView + wireVector(results) + wireWords(cacheTimeout) + wireVector([])
}

private let attachBoolTrue = wireWords(0x997275b5)
private let attachBoolFalse = wireWords(0xbc799737)
private let attachNotModified = wireWords(0xf1d88a5c)

final class AttachBotNetworkContracts: OfflineAccountCase {
    private func value<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let stored = try first(signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) }, file: file, line: line)
        return try XCTUnwrap(stored, file: file, line: line)
    }

    private func inlineRequest(_ account: Account, query: String, offset: String = "") -> Signal<RequestChatContextResultsResult?, RequestChatContextResultsError> {
        _internal_requestChatContextResults(account: account, botId: PeerId(11), peerId: PeerId(12), query: query, offset: offset)
    }

    private func inlinePayload(_ query: String, offset: String = "") -> Data {
        wireWords(0x514e999d, 0) + attachInputUser(11) + attachInputPeer(12) + attachWireString(query) + attachWireString(offset)
    }

    private func inlineCacheKeysForShowQuery() -> [ItemCacheEntryId] {
        func permutations(_ fields: [String]) -> [[String]] {
            guard !fields.isEmpty else { return [[]] }
            return fields.indices.flatMap { index in
                var rest = fields
                let field = rest.remove(at: index)
                return permutations(rest).map { [field] + $0 }
            }
        }
        let fields = [#""version":"3""#, #""botId":{"iv":11}"#, #""peerId":{"iv":12}"#, #""query":"show""#]
        return permutations(fields).map { ordered in
            let json = "{" + ordered.joined(separator: ",") + "}"
            let key = ValueBoxKey(MemoryBuffer(data: Data(json.utf8)))
            return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedContextResults, key: key)
        }
    }

    func testAttachMenuRefreshMapsIconsFlagsAndPeerTypesAndUsesStoredHash() throws {
        try withAccount { account, engine in
            let method = "messages.getAttachMenuBots"
            let iconNames = ["default_static", "ios_static", "ios_animated", "ios_side_menu_static", "macos_animated", "macos_side_menu_static", "placeholder_static"]
            let accent = wireWords(0x4576f3f0) + attachWireString("accent") + wireWords(0x112233)
            let icons = iconNames.enumerated().map { index, name in
                attachWireIcon(name, attachWireDocument(100 + Int64(index)), colors: index == 0 ? [accent] : nil)
            }
            let invalidIcons = [attachWireIcon("unknown", attachWireDocument(200)), attachWireIcon("ios_static", wireWords(0x36f8c871) + wireLong(201))]
            let hash: Int64 = -9_007_199_254_740_993
            let bots: [Data] = [
                attachWireBot(11, name: "Tools", flags: 63, icons: icons + invalidIcons),
                attachWireBot(12, name: "Hidden", flags: 8, icons: invalidIcons),
                attachWireBot(13, name: "Missing user", flags: 0, icons: [icons[0]])
            ]
            engine.enqueue(method, [
                .value(attachWireList(hash, bots, users: [attachWireUser(11, name: "Tool Bot"), attachWireUser(12, name: "Hidden Bot")])),
                .value(attachNotModified), .error("BOT_INVALID"), .rpcError(500, "INTERNAL_SERVER_ERROR"),
                .value(attachWireList(99, []))
            ])

            XCTAssertTrue(try first(_internal_attachMenuBots(postbox: account.postbox)).isEmpty)
            func refresh(force: Bool = false) throws -> RefreshOutcome {
                try first(synchronizeAttachMenuBotsOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, force: force))
            }
            XCTAssertEqual(try refresh(), .answered(nextMillis: nil))
            let stored = try first(_internal_attachMenuBots(postbox: account.postbox))
            let bot = try XCTUnwrap(stored.first)
            XCTAssertEqual(stored.map { $0.peer.id }, [PeerId(11)])
            XCTAssertEqual(bot.shortName, "Tools")
            XCTAssertEqual(bot.peerTypes, .all)
            XCTAssertEqual(bot.flags, [.hasSettings, .requiresWriteAccess, .showInAttachMenu, .showInSettings, .showInSettingsDisclaimer, .notActivated])
            let expectedIcons: [AttachMenuBots.Bot.IconName: Int64] = [.default: 100, .iOSStatic: 101, .iOSAnimated: 102, .iOSSettingsStatic: 103, .macOSAnimated: 104, .macOSSettingsStatic: 105, .placeholder: 106]
            XCTAssertEqual(bot.icons.mapValues { $0.fileId.id }, expectedIcons)
            let resource = try XCTUnwrap(bot.icons[.default]?.resource as? CloudDocumentMediaResource)
            XCTAssertEqual(resource.accessHash, -52)
            XCTAssertEqual(resource.fileReference, Data([8, 9]))

            XCTAssertEqual(try refresh(), .answered(nextMillis: nil))
            XCTAssertEqual(try refresh(), .refused)
            XCTAssertEqual(try refresh(), .failed)
            XCTAssertEqual(try first(_internal_attachMenuBots(postbox: account.postbox)), stored)
            XCTAssertEqual(try refresh(force: true), .answered(nextMillis: nil))
            XCTAssertTrue(try first(_internal_attachMenuBotsUpdates(postbox: account.postbox)).isEmpty)
            let header = wireWords(0x16fcc2cb)
            let expected: [Data] = [header + wireLong(0), header + wireLong(hash), header + wireLong(hash), header + wireLong(hash), header + wireLong(0)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testAttachMenuLookupUsesCacheOrUpdatesPeersFromNetworkAndHandlesMissingBot() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "messages.getAttachMenuBot"
            let cached = AttachMenuBots.Bot(peerId: PeerId(11), name: "Cached", icons: [:], peerTypes: .default, flags: [.hasSettings, .showInSettingsDisclaimer])
            _ = try first(account.postbox.transaction { transaction in
                setCachedAttachMenuBots(transaction: transaction, attachMenuBots: AttachMenuBots(hash: 63, bots: [cached]))
            })
            let wireBot = attachWireBot(11, name: "Live", flags: 63, icons: [attachWireIcon("default_static", attachWireDocument(111))])
            let replyHeader = wireWords(0x93bf667f) + wireBot
            engine.enqueue(method, [
                .value(replyHeader + wireVector([attachWireUser(12, name: "Auxiliary"), attachWireUser(11, name: "Updated")])),
                .value(replyHeader + wireVector([attachWireUser(12, name: "Other")])),
                .error("BOT_INVALID")
            ])
            func lookup(_ id: Int64 = 11, cached: Bool) -> Signal<AttachMenuBot, GetAttachMenuBotError> {
                _internal_getAttachMenuBot(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, botId: PeerId(id), cached: cached)
            }

            let local = try value(lookup(cached: true))
            XCTAssertEqual(local.shortName, "Cached")
            XCTAssertEqual(local.flags, [.hasSettings, .showInSettingsDisclaimer])
            XCTAssertTrue(engine.payloads(method).isEmpty)
            let live = try value(lookup(cached: false))
            XCTAssertEqual(live.peer.id, PeerId(11))
            XCTAssertEqual(live.shortName, "Live")
            XCTAssertEqual(live.peerTypes, .all)
            XCTAssertEqual(live.flags, [.hasSettings, .requiresWriteAccess, .showInAttachMenu, .showInSettings, .showInSettingsDisclaimer])
            XCTAssertEqual(live.icons[.default]?.fileId.id, 111)
            XCTAssertFalse(try terminal(lookup(cached: false)))
            XCTAssertFalse(try terminal(lookup(12, cached: true)))
            XCTAssertTrue(try terminal(lookup(99, cached: true)))
            let users = try first(account.postbox.transaction { transaction in
                ([11, 12] as [Int64]).map { (transaction.getPeer(PeerId($0)) as? TelegramUser)?.firstName }
            })
            XCTAssertEqual(users, ["Updated", "Other"])
            XCTAssertEqual(try value(lookup(cached: true)).shortName, "Cached")
            let header = wireWords(0x77216192)
            let expected: [Data] = [header + attachInputUser(11), header + attachInputUser(11), header + attachInputUser(12)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testAttachMenuDisclaimerRemovesOnlyItsFlagAndPublishesCacheUpdate() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            XCTAssertTrue(try terminal(_internal_acceptAttachMenuBotDisclaimer(postbox: account.postbox, botId: PeerId(11))))
            let firstBot = AttachMenuBots.Bot(peerId: PeerId(11), name: "Primary", icons: [:], peerTypes: [.user, .channel], flags: [.showInSettings, .hasSettings, .showInSettingsDisclaimer])
            let secondBot = AttachMenuBots.Bot(peerId: PeerId(12), name: "Secondary", icons: [:], peerTypes: [.group], flags: [.showInSettingsDisclaimer])
            _ = try first(account.postbox.transaction { transaction in
                setCachedAttachMenuBots(transaction: transaction, attachMenuBots: AttachMenuBots(hash: 745, bots: [firstBot, secondBot]))
            })
            XCTAssertTrue(try terminal(_internal_acceptAttachMenuBotDisclaimer(postbox: account.postbox, botId: PeerId(99))))
            let before = try first(_internal_attachMenuBotsUpdates(postbox: account.postbox))
            XCTAssertEqual(before.map(\.flags), [firstBot.flags, secondBot.flags])
            let changed = expectation(description: "Publish accepted disclaimer")
            let subscription = (_internal_attachMenuBotsUpdates(postbox: account.postbox)
                |> filter { $0.first?.flags == [.showInSettings, .hasSettings] }
                |> take(1)).start(next: { bots in
                    XCTAssertEqual(bots.map(\.shortName), ["Primary", "Secondary"])
                    XCTAssertEqual(bots.map(\.peerTypes), [[.user, .channel], [.group]])
                    XCTAssertEqual(bots.map(\.flags), [[.showInSettings, .hasSettings], [.showInSettingsDisclaimer]])
                    changed.fulfill()
                })
            defer { subscription.dispose() }
            XCTAssertTrue(try terminal(_internal_acceptAttachMenuBotDisclaimer(postbox: account.postbox, botId: PeerId(11))))
            wait(for: [changed], timeout: 5)
            engine.enqueue("messages.getAttachMenuBots", [.value(attachNotModified)])
            XCTAssertEqual(try first(synchronizeAttachMenuBotsOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, force: false)), .answered(nextMillis: nil))
            let expected: [Data] = [wireWords(0x16fcc2cb) + wireLong(745)]
            XCTAssertEqual(engine.payloads("messages.getAttachMenuBots"), expected)
        }
    }

    func testAttachMenuAddForcesRefreshOnlyAfterTrueToggle() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let toggle = "messages.toggleBotInAttachMenu"
            let refresh = "messages.getAttachMenuBots"
            engine.enqueue(toggle, [.value(attachBoolTrue), .value(attachBoolFalse), .error("BOT_INVALID")])
            let bot = attachWireBot(11, name: "Added", flags: 8, icons: [attachWireIcon("default_static", attachWireDocument(72))])
            engine.enqueue(refresh, [.value(attachWireList(100, [bot]))])

            func add(_ id: Int64 = 11, allowWrite: Bool) -> Signal<Bool, AddBotToAttachMenuError> {
                _internal_addBotToAttachMenu(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, botId: PeerId(id), allowWrite: allowWrite)
            }
            XCTAssertTrue(try value(add(allowWrite: true)))
            XCTAssertEqual(try first(_internal_attachMenuBots(postbox: account.postbox)).map(\.shortName), ["Added"])
            XCTAssertFalse(try terminal(add(allowWrite: false)))
            XCTAssertFalse(try terminal(add(allowWrite: true)))
            XCTAssertTrue(try terminal(add(99, allowWrite: true)))

            let input = attachInputUser(11) + attachBoolTrue
            let expectedToggles: [Data] = [wireWords(0x69f59d69, 1) + input, wireWords(0x69f59d69, 0) + input, wireWords(0x69f59d69, 1) + input]
            let expectedRefresh: [Data] = [wireWords(0x16fcc2cb) + wireLong(0)]
            XCTAssertEqual(engine.payloads(toggle), expectedToggles)
            XCTAssertEqual(engine.payloads(refresh), expectedRefresh)
        }
    }

    func testAttachMenuRemoveRefreshesOnSuccessAndRPCErrorAndFiltersReturnedBot() throws {
        for remoteSuccess in [true, false] {
            try withAccount { account, engine in
                try seedUsers([11, 12], in: account)
                let toggle = "messages.toggleBotInAttachMenu"
                let refresh = "messages.getAttachMenuBots"
                let removed = AttachMenuBots.Bot(peerId: PeerId(11), name: "Remove", icons: [:], peerTypes: [], flags: [])
                let remaining = AttachMenuBots.Bot(peerId: PeerId(12), name: "Keep", icons: [:], peerTypes: [], flags: [])
                _ = try first(account.postbox.transaction { transaction in
                    setCachedAttachMenuBots(transaction: transaction, attachMenuBots: AttachMenuBots(hash: 75, bots: [removed, remaining]))
                })
                let icon = attachWireIcon("default_static", attachWireDocument(77))
                let returned = attachWireBot(11, name: "Returned", flags: 0, icons: [icon])
                let keep = attachWireBot(12, name: "Refreshed", flags: 0, icons: [icon])
                engine.enqueue(toggle, [remoteSuccess ? .value(attachBoolTrue) : .error("BOT_INVALID")])
                engine.enqueue(refresh, [.value(attachWireList(76, [returned, keep]))])

                let remove = _internal_removeBotFromAttachMenu(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, botId: PeerId(11))
                let values = Atomic<[Bool]>(value: [])
                let completed = expectation(description: "Remove toggle completed")
                let subscription = remove.start(next: { result in
                    _ = values.modify { $0 + [result] }
                }, completed: {
                    completed.fulfill()
                })
                defer { subscription.dispose() }
                wait(for: [completed], timeout: 5)
                XCTAssertEqual(values.with { $0 }, [remoteSuccess])
                let updated = try first(_internal_attachMenuBotsUpdates(postbox: account.postbox) |> filter { $0.map(\.shortName) == ["Refreshed"] })
                XCTAssertEqual(updated.map { $0.peer.id }, [PeerId(12)])
                XCTAssertTrue(try terminal(_internal_removeBotFromAttachMenu(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, botId: PeerId(99))))
                let expectedToggles: [Data] = [wireWords(0x69f59d69, 0) + attachInputUser(11) + attachBoolFalse]
                let expectedRefresh: [Data] = [wireWords(0x16fcc2cb) + wireLong(0)]
                XCTAssertEqual(engine.payloads(toggle), expectedToggles)
                XCTAssertEqual(engine.payloads(refresh), expectedRefresh)
            }
        }
    }

    func testBotAppReferencesMapServerFlagsPhotoDocumentAndEarlyCompletion() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "messages.getBotApp"
            let id: Int64 = 9_007_199_254_740_993
            let accessHash: Int64 = -4_294_967_310
            let appHash: Int64 = -9_007_199_254_740_991
            let titles = attachWireString("tracker") + attachWireString("Tracker 📌") + attachWireString("Track items")
            let app = wireWords(0xeb50adf5, 7, 0x95fcd1d6, 1) + wireLong(id) + wireLong(accessHash) + titles
            let simpleApp = wireWords(0xeb50adf5, 0, 0x95fcd1d6, 0) + wireLong(id) + wireLong(accessHash) + titles
            engine.enqueue(method, [
                .value(app + attachWirePhoto(500) + attachWireDocument(600) + wireLong(appHash)),
                .value(simpleApp + wireWords(0x2331b22d) + wireLong(500) + wireLong(appHash)),
                .value(wireWords(0xeb50adf5, 0, 0x5da674b7)),
                .error("BOT_APP_INVALID")
            ])
            let byId = BotAppReference.id(id: id, accessHash: accessHash)
            let byName = BotAppReference.shortName(peerId: PeerId(11), shortName: "tracker")
            let full = try value(_internal_getBotApp(account: account, reference: byId))
            XCTAssertEqual(full.id, id)
            XCTAssertEqual(full.accessHash, accessHash)
            XCTAssertEqual(full.shortName, "tracker")
            XCTAssertEqual(full.title, "Tracker 📌")
            XCTAssertEqual(full.description, "Track items")
            XCTAssertEqual(full.hash, appHash)
            XCTAssertEqual(full.flags, [.notActivated, .requiresWriteAccess, .hasSettings])
            XCTAssertEqual(full.photo?.imageId.id, 500)
            XCTAssertEqual(full.photo?.representations.first?.dimensions.width, 64)
            XCTAssertEqual(full.document?.fileId.id, 600)
            XCTAssertEqual(try JSONDecoder().decode(BotApp.self, from: JSONEncoder().encode(full)), full)

            let simple = try value(_internal_getBotApp(account: account, reference: byName))
            XCTAssertEqual(simple.flags, [])
            XCTAssertNil(simple.photo)
            XCTAssertNil(simple.document)
            XCTAssertNotEqual(full, simple)
            XCTAssertTrue(try terminal(_internal_getBotApp(account: account, reference: byId)))
            XCTAssertFalse(try terminal(_internal_getBotApp(account: account, reference: byName)))
            XCTAssertFalse(try terminal(_internal_getBotApp(account: account, reference: .shortName(peerId: PeerId(99), shortName: "tracker"))))
            let idPayload = wireWords(0x34fdc5c3, 0xa920bd7a) + wireLong(id) + wireLong(accessHash) + wireLong(0)
            let namePayload = wireWords(0x34fdc5c3, 0x908c0407) + attachInputUser(11) + attachWireString("tracker") + wireLong(0)
            let expected: [Data] = [idPayload, namePayload, idPayload, namePayload]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testInlineResultsMapReferencesActionsAndEveryMessagePayloadThroughTheCache() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "messages.getInlineBotResults"
            let queryID: Int64 = 9_007_199_254_740_993
            let markup = wireWords(0xa03e5b85, 4)
            let entities = wireVector([wireWords(0xbd610bc9, 0, 3)])
            let geo = wireWords(0xb2a2f663, 1) + wireLong(Int64(bitPattern: Double(-73.5).bitPattern))
                + wireLong(Int64(bitPattern: Double(40.25).bitPattern)) + wireLong(77) + wireWords(12)
            let webDocument = wireWords(0xf9c8bcc6) + attachWireString("https://example.test/image") + wireWords(900) + attachWireString("image/png") + wireVector([])
            let auto = wireWords(0x764cf810, 6) + attachWireString("Cap 🧭") + entities + markup
            let text = wireWords(0x8c7f65e2, 15) + attachWireString("Bold text") + entities + markup
            let live = wireWords(0x051846fd, 15) + geo + wireWords(90, 120, 50) + markup
            let venueLocation = wireWords(0x8a86659c, 4, 0x1117dd5f) + attachWireString("Venue") + attachWireString("Street")
            let venueDetails = attachWireString("provider") + attachWireString("venue-1") + attachWireString("shop")
            let venue = venueLocation + venueDetails + markup
            let contact = wireWords(0x18d1cdc2, 4) + attachWireString("+1000") + attachWireString("First") + attachWireString("Last") + attachWireString("BEGIN:VCARD") + markup
            let invoiceHeader = wireWords(0x354a9b09, 15) + attachWireString("Invoice") + attachWireString("Description")
            let invoicePhotoAndPrice = webDocument + attachWireString("USD") + wireLong(9_007_199_254_740_993)
            let invoice = invoiceHeader + invoicePhotoAndPrice + markup
            let link = wireWords(0x809ad9a6, 0x19e) + attachWireString("Link") + entities + attachWireString("https://example.test/page") + markup
            let small = wireWords(0x809ad9a6, 0x20) + attachWireString("Small") + attachWireString("https://example.test/small")
            let paragraph = wireWords(0x467a0766, 0x744694e0) + attachWireString("Rich fixture")
            let richHeader = wireWords(0x0a617e7b, 4) + markup
            let richBody = wireWords(0xbaf39d8b, 0) + wireVector([paragraph]) + wireVector([]) + wireVector([])
            let rich = richHeader + richBody
            let rawWidget = Data([0, 0x80, 0xff, 17])
            let widgetState = attachWireString("shared") + wireLong(-123) + attachWireString("room")
            let widgetHeader = wireWords(0xbaa17834, 63, 120, 65) + attachWireBytes(rawWidget)
            let widgetCaption = wireLong(9_007_199_254_740_995) + attachWireString("Widget") + entities
            let widget = widgetHeader + widgetState + markup + widgetCaption
            let externalHeader = wireWords(0x11965f3a, 62) + attachWireString("ext") + attachWireString("photo")
            let externalDetails = attachWireString("Cover") + attachWireString("External") + attachWireString("https://example.test/view")
            let external = externalHeader + externalDetails + webDocument + webDocument + auto
            let internalHeader = wireWords(0x92c86cf3, 15) + attachWireString("int") + attachWireString("file")
            let internalResult = internalHeader + attachWirePhoto(501) + attachWireDocument(601) + attachWireString("Document") + attachWireString("Internal") + text
            let records: [Data] = [
                external, internalResult, attachInlineResult("live", message: live), attachInlineResult("venue", message: venue),
                attachInlineResult("contact", message: contact), attachInlineResult("invoice", message: invoice),
                attachInlineResult("webpage", message: link), attachInlineResult("small", message: small),
                attachInlineResult("rich", message: rich), attachInlineResult("widget", message: widget)
            ]
            let switchPeer = wireWords(0x3c20629f) + attachWireString("Continue") + attachWireString("start-token")
            let webView = wireWords(0xb57295d5) + attachWireString("Open") + attachWireString("https://example.test/app")
            engine.enqueue(method, [.value(attachInlineResults(queryId: queryID, flags: 13, offset: "next", switchPeer: switchPeer, webView: webView, results: records, cacheTimeout: 120))])

            let result = try XCTUnwrap(value(inlineRequest(account, query: "show")))
            let collection = result.results
            XCTAssertFalse(result.isStale)
            XCTAssertEqual(collection.botId, PeerId(11))
            XCTAssertEqual(collection.peerId, PeerId(12))
            XCTAssertEqual(collection.query, "show")
            XCTAssertEqual(collection.queryId, queryID)
            XCTAssertEqual(collection.nextOffset, "next")
            XCTAssertEqual(collection.presentation, .media)
            XCTAssertEqual(collection.cacheTimeout, 120)
            XCTAssertNil(collection.geoPoint)
            XCTAssertEqual(collection.switchPeer?.text, "Continue")
            XCTAssertEqual(collection.switchPeer?.startParam, "start-token")
            XCTAssertEqual(collection.webView?.text, "Open")
            XCTAssertEqual(collection.webView?.url, "https://example.test/app")
            XCTAssertEqual(collection.results.map(\.id), ["ext", "int", "live", "venue", "contact", "invoice", "webpage", "small", "rich", "widget"])
            XCTAssertEqual(collection.results.map(\.queryId), Array(repeating: queryID, count: 10))
            XCTAssertEqual(collection.results.first?.type, "photo")
            XCTAssertEqual(collection.results.first?.title, "Cover")
            XCTAssertEqual(collection.results.first?.description, "External")
            XCTAssertEqual(collection.results.dropFirst().first?.type, "file")
            XCTAssertEqual(collection.results.dropFirst().first?.title, "Document")
            XCTAssertEqual(collection.results.dropFirst().first?.description, "Internal")
            try assertInlineMessages(collection.results, widgetPayload: rawWidget)

            let keys = inlineCacheKeysForShowQuery()
            let stored = try XCTUnwrap(first(account.postbox.transaction { transaction -> CachedChatContextResult? in
                guard let entry = keys.lazy.compactMap({ transaction.retrieveItemCacheEntry(id: $0) }).first,
                      let stored = entry.get(CachedChatContextResult.self) else { return nil }
                for key in keys {
                    transaction.putItemCacheEntry(id: key, entry: entry)
                }
                return stored
            }))
            XCTAssertEqual(try JSONDecoder().decode(ChatContextResultCollection.self, from: stored.data), collection)
            engine.route(method) { _ in .error("UNEXPECTED_INLINE_CACHE_MISS") }
            let cached = try XCTUnwrap(value(inlineRequest(account, query: "show")))
            XCTAssertFalse(cached.isStale)
            XCTAssertEqual(cached.results, collection)
            let expected: [Data] = [inlinePayload("show")]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    private func assertInlineMessages(_ results: [ChatContextResult], widgetPayload: Data) throws {
        guard results.count == 10,
              case let .externalReference(external) = results[0],
              case let .internalReference(internalResult) = results[1],
              case let .auto(caption, autoEntities, autoMarkup) = external.message,
              case let .text(text, textEntities, noRichText, disableURL, preview, textMarkup) = internalResult.message else {
            return XCTFail("Expected external and internal reference fixtures")
        }
        XCTAssertEqual(external.url, "https://example.test/view")
        XCTAssertEqual(external.content?.size, 900)
        XCTAssertEqual(external.thumbnail?.mimeType, "image/png")
        XCTAssertEqual(internalResult.image?.imageId.id, 501)
        XCTAssertEqual(internalResult.file?.fileId.id, 601)
        XCTAssertEqual(caption, "Cap 🧭")
        XCTAssertEqual(autoEntities?.entities, [MessageTextEntity(range: 0 ..< 3, type: .Bold)])
        XCTAssertEqual(autoMarkup?.flags, [.personal])
        XCTAssertEqual(text, "Bold text")
        XCTAssertEqual(textEntities?.entities, autoEntities?.entities)
        XCTAssertNil(noRichText)
        XCTAssertTrue(disableURL)
        XCTAssertEqual(preview?.leadingPreview, true)
        XCTAssertNil(preview?.forceLargeMedia)
        XCTAssertEqual(textMarkup?.flags, [.personal])

        guard case let .mapLocation(live, liveMarkup) = results[2].message,
              case let .mapLocation(venue, venueMarkup) = results[3].message,
              case let .contact(contact, contactMarkup) = results[4].message,
              case let .invoice(invoice, invoiceMarkup) = results[5].message else {
            return XCTFail("Expected live location, venue, contact, and invoice")
        }
        XCTAssertEqual(live.latitude, 40.25)
        XCTAssertEqual(live.longitude, -73.5)
        XCTAssertEqual(live.accuracyRadius, 12)
        XCTAssertEqual(live.heading, 90)
        XCTAssertEqual(live.liveBroadcastingTimeout, 120)
        XCTAssertEqual(live.liveProximityNotificationRadius, 50)
        XCTAssertNil(live.venue)
        XCTAssertEqual(liveMarkup?.flags, [.personal])
        XCTAssertEqual(venue.latitude, 0)
        XCTAssertEqual(venue.venue, MapVenue(title: "Venue", address: "Street", provider: "provider", id: "venue-1", type: "shop"))
        XCTAssertEqual(venueMarkup?.flags, [.personal])
        XCTAssertEqual(contact.firstName, "First")
        XCTAssertEqual(contact.lastName, "Last")
        XCTAssertEqual(contact.phoneNumber, "+1000")
        XCTAssertEqual(contact.vCardData, "BEGIN:VCARD")
        XCTAssertNil(contact.peerId)
        XCTAssertEqual(contactMarkup?.flags, [.personal])
        XCTAssertEqual(invoice.title, "Invoice")
        XCTAssertEqual(invoice.description, "Description")
        XCTAssertEqual(invoice.photo?.mimeType, "image/png")
        XCTAssertEqual(invoice.currency, "USD")
        XCTAssertEqual(invoice.totalAmount, 9_007_199_254_740_993)
        XCTAssertEqual(invoice.flags, [.isTest, .shippingAddressRequested])
        XCTAssertEqual(invoiceMarkup?.flags, [.personal])

        guard case let .webpage(linkText, linkEntities, url, large, webMarkup) = results[6].message,
              case let .webpage(smallText, smallEntities, smallURL, small, smallMarkup) = results[7].message,
              case let .text(richFallback, richEntities, rich, richDisableURL, richPreview, richMarkup) = results[8].message,
              case let .widget(widget, widgetCaption, widgetEntities, widgetMarkup) = results[9].message else {
            return XCTFail("Expected webpage, rich message, and widget")
        }
        XCTAssertEqual(linkText, "Link")
        XCTAssertEqual(linkEntities?.entities, autoEntities?.entities)
        XCTAssertEqual(url, "https://example.test/page")
        XCTAssertEqual(large?.leadingPreview, true)
        XCTAssertEqual(large?.forceLargeMedia, true)
        XCTAssertEqual(large?.isManuallyAdded, true)
        XCTAssertEqual(large?.isSafe, true)
        XCTAssertEqual(webMarkup?.flags, [.personal])
        XCTAssertEqual(smallText, "Small")
        XCTAssertNil(smallEntities)
        XCTAssertEqual(smallURL, "https://example.test/small")
        XCTAssertEqual(small?.leadingPreview, false)
        XCTAssertEqual(small?.forceLargeMedia, false)
        XCTAssertNil(smallMarkup)
        XCTAssertEqual(richFallback, "")
        XCTAssertNil(richEntities)
        XCTAssertEqual(rich?.instantPage.blocks, [.paragraph(.plain("Rich fixture"))])
        XCTAssertFalse(richDisableURL)
        XCTAssertNil(richPreview)
        XCTAssertEqual(richMarkup?.flags, [.personal])
        XCTAssertEqual(widget.width, 120)
        XCTAssertEqual(widget.height, 65)
        XCTAssertEqual(widget.payload, widgetPayload)
        XCTAssertEqual(widget.chatData, Data("room".utf8))
        XCTAssertEqual(widget.publicData, Data("shared".utf8))
        XCTAssertEqual(widget.publicDataHash, -123)
        XCTAssertEqual(widget.widgetId, 9_007_199_254_740_995)
        XCTAssertTrue(widget.invertMedia)
        XCTAssertFalse(widget.isCopy)
        XCTAssertFalse(widget.canQuery)
        XCTAssertFalse(widget.backgroundQuery)
        XCTAssertEqual(widgetCaption, "Widget")
        XCTAssertEqual(widgetEntities?.entities, autoEntities?.entities)
        XCTAssertEqual(widgetMarkup?.flags, [.personal])
    }

    func testInlinePaginationEmitsLargePartialPageAndDeduplicatesByResultID() throws {
        try withAccount { account, scripted in
            try seedUsers([11, 12], in: account)
            let engine = TelegramEngine(account: account)
            let method = "messages.getInlineBotResults"
            let initial = (0 ..< 11).map { attachInlineResult("item-\($0)", message: attachInlineText("original-\($0)")) }
            let duplicate = attachInlineResult("item-0", message: attachInlineText("duplicate"))
            let added = attachInlineResult("item-11", message: attachInlineText("added"))
            scripted.enqueue(method, [
                .value(attachInlineResults(queryId: 60, flags: 1, offset: "page-2", results: initial, cacheTimeout: 5)),
                .value(attachInlineResults(queryId: 61, offset: "page-3", results: [duplicate, added, added])),
                .value(attachInlineResults(queryId: 62, offset: "unused", results: [duplicate]))
            ])

            let pages = requestContextResults(engine: engine, botId: PeerId(11), query: "pages", peerId: PeerId(12), limit: 20)
                |> map { $0.map { [$0.results] } ?? [] }
                |> reduceLeft(value: [ChatContextResultCollection](), f: +)
            let captured = try first(pages)
            XCTAssertEqual(captured.map(\.queryId), [60, 61, 62])
            XCTAssertEqual(captured.map { $0.results.count }, [11, 12, 12])
            XCTAssertEqual(captured.map(\.presentation), [.media, .media, .media])
            XCTAssertEqual(captured.map(\.cacheTimeout), [5, 5, 5])
            let last = try XCTUnwrap(captured.last)
            XCTAssertEqual(last.nextOffset, "unused")
            XCTAssertEqual(last.results.map(\.id), (0 ..< 12).map { "item-\($0)" })
            let expectedQueryIDs: [Int64] = Array(repeating: 60, count: 11) + [61]
            XCTAssertEqual(last.results.map(\.queryId), expectedQueryIDs)
            if case let .text(text, _, _, _, _, _)? = last.results.first?.message {
                XCTAssertEqual(text, "original-0")
            } else {
                XCTFail("Expected original duplicate entry")
            }
            let expected: [Data] = [inlinePayload("pages"), inlinePayload("pages", offset: "page-2"), inlinePayload("pages", offset: "page-3")]
            XCTAssertEqual(scripted.payloads(method), expected)
        }
    }

    func testInlinePaginationSkipsSmallPartialAndStopsAtLimitAndMapsErrorsToNil() throws {
        try withAccount { account, scripted in
            try seedUsers([11, 12], in: account)
            let engine = TelegramEngine(account: account)
            let method = "messages.getInlineBotResults"
            let one = attachInlineResult("one", message: attachInlineText("First"))
            let two = attachInlineResult("two", message: attachInlineText("Second"))
            scripted.enqueue(method, [
                .value(attachInlineResults(queryId: 70, offset: "next", results: [one])),
                .value(attachInlineResults(queryId: 71, offset: "unused", results: [one, two])),
                .error("BOT_INVALID")
            ])

            let pages = requestContextResults(engine: engine, botId: PeerId(11), query: "small", peerId: PeerId(12), limit: 2)
                |> map { $0.map { [$0.results] } ?? [] }
                |> reduceLeft(value: [ChatContextResultCollection](), f: +)
            let single = try first(pages)
            XCTAssertEqual(single.count, 1)
            let page = try XCTUnwrap(single.first)
            XCTAssertEqual(page.queryId, 71)
            XCTAssertEqual(page.nextOffset, "unused")
            XCTAssertEqual(page.results.map(\.id), ["one", "two"])
            XCTAssertEqual(page.presentation, .list)
            XCTAssertNil(page.switchPeer)
            XCTAssertNil(page.webView)
            XCTAssertNil(try first(requestContextResults(engine: engine, botId: PeerId(11), query: "failed", peerId: PeerId(12))))
            XCTAssertNil(try first(requestContextResults(engine: engine, botId: PeerId(99), query: "missing", peerId: PeerId(12))))
            let expected: [Data] = [inlinePayload("small"), inlinePayload("small", offset: "next"), inlinePayload("failed")]
            XCTAssertEqual(scripted.payloads(method), expected)
        }
    }

    func testInlineGeoBotSendsLocationAndUnaddressablePeerAndDoesNotCacheCoordinates() throws {
        try withAccount { account, engine in
            let bot = TelegramUser(
                id: PeerId(11), accessHash: .personal(1011), firstName: "Geo Bot", lastName: nil, username: nil,
                phone: nil, photo: [], botInfo: BotUserInfo(flags: [.requiresGeolocationForInlineRequests], inlinePlaceholder: nil),
                restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
            )
            let peer = TelegramUser(
                id: PeerId(12), accessHash: nil, firstName: "Local Peer", lastName: nil, username: nil,
                phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
            )
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [bot, peer], update: { _, updated in updated })
            })
            let method = "messages.getInlineBotResults"
            engine.enqueue(method, [
                .value(attachInlineResults(queryId: 80, results: [], cacheTimeout: 120)),
                .value(attachInlineResults(queryId: 81, results: [], cacheTimeout: 120)),
                .error("BOT_INLINE_GEO_REQUIRED")
            ])
            for query: Int64 in [80, 81] {
                let request = _internal_requestChatContextResults(account: account, botId: PeerId(11), peerId: PeerId(12), query: "nearby", location: .single((33.25, -70.5)), offset: "")
                let result = try XCTUnwrap(value(request))
                XCTAssertEqual(result.results.queryId, query)
                XCTAssertEqual(result.results.geoPoint, .init(latitude: 33.25, longitude: -70.5))
                XCTAssertTrue(result.results.results.isEmpty)
            }

            let error = _internal_requestChatContextResults(account: account, botId: PeerId(11), peerId: PeerId(12), query: "no-location", offset: "")
                |> map { _ in false }
                |> `catch` { error -> Signal<Bool, NoError> in
                    if case .locationRequired = error {
                        return .single(true)
                    }
                    return .single(false)
                }
            XCTAssertTrue(try first(error))
            let peerPayload = attachInputUser(11) + wireWords(0x7f3b18ea)
            let latitude = wireLong(Int64(bitPattern: Double(33.25).bitPattern))
            let longitude = wireLong(Int64(bitPattern: Double(-70.5).bitPattern))
            let geo = wireWords(0x48222faf, 0) + latitude + longitude
            let located = wireWords(0x514e999d, 1) + peerPayload + geo + attachWireString("nearby") + attachWireString("")
            let unlocated = wireWords(0x514e999d, 0) + peerPayload + attachWireString("no-location") + attachWireString("")
            let expected: [Data] = [located, located, unlocated]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }
}
