import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class ThemeNetworkContracts: OfflineAccountCase {
    func testChatThemeCacheKeepsItsHashUntilTheThemeListChanges() throws {
        try withAccount { account, engine in
            try self.withManager { manager in
                let method = "account.getChatThemes"
                let moon = self.theme(11, slug: "moon", title: "Moon", emoticon: "🌙")
                let sun = self.theme(12, slug: "sun", title: "Sun")
                engine.enqueue(method, [
                    .value(self.themes(hash: 71, [moon])),
                    .value(self.themes(hash: 72, [moon])),
                    .value(wireWords(0xf41eb622)),
                    .error("FROZEN_METHOD_INVALID"),
                    .value(self.themes(hash: 73, [sun])),
                    .error("CHAT_THEMES_REJECTED"),
                    .value(self.themes(hash: 74, [sun])),
                    .value(self.themes(hash: 75, [sun, moon]))
                ])
                let cold = _internal_getChatThemes(accountManager: manager, network: account.network, onlyCached: true)
                let coldLists = try self.first(self.collect(cold))
                XCTAssertEqual(coldLists.map { $0.map(\.id) }, [[], [11]])
                XCTAssertEqual(coldLists.last?.first?.emoticon, "🌙")
                XCTAssertEqual(try self.cachedChatThemes(manager)?.hash, 71)

                let warm = _internal_getChatThemes(accountManager: manager, network: account.network, onlyCached: true)
                XCTAssertEqual(try self.first(self.collect(warm)).map { $0.map(\.id) }, [[11]])
                let polling = _internal_getChatThemes(accountManager: manager, network: account.network)
                for _ in 0 ..< 3 {
                    XCTAssertEqual(try self.first(self.collect(polling)).map { $0.map(\.id) }, [[11]])
                }
                XCTAssertEqual(try self.cachedChatThemes(manager)?.hash, 71)

                let forced = _internal_getChatThemes(accountManager: manager, network: account.network, forceUpdate: true, onlyCached: true)
                XCTAssertEqual(try self.first(self.collect(forced)).map { $0.map(\.id) }, [[12]])
                XCTAssertEqual(try self.cachedChatThemes(manager)?.hash, 73)

                XCTAssertEqual(try self.first(synchronizeChatThemesOnce(accountManager: manager, network: account.network, sendsHash: true, enabled: false)), .answered(nextMillis: nil))
                XCTAssertEqual(try self.first(synchronizeChatThemesOnce(accountManager: manager, network: account.network, sendsHash: true, enabled: true)), .refused)
                XCTAssertEqual(try self.first(synchronizeChatThemesOnce(accountManager: manager, network: account.network, sendsHash: false, enabled: true)), .answered(nextMillis: nil))
                XCTAssertEqual(try self.cachedChatThemes(manager)?.hash, 73)
                XCTAssertEqual(try self.first(synchronizeChatThemesOnce(accountManager: manager, network: account.network, sendsHash: true, enabled: true)), .answered(nextMillis: nil))
                let cached = try self.cachedChatThemes(manager)
                XCTAssertEqual(cached?.hash, 75)
                XCTAssertEqual(cached?.chatThemes.map(\.id), [12, 11])
                let expected: [Data] = [0, 71, 71, 71, 0, 73, 0, 73].map { wireWords(0xd638de89) + wireLong($0) }
                XCTAssertEqual(engine.payloads(method), expected)
            }
        }
    }

    func testCloudThemeFetchApplySaveAndDeleteUpdateBothStores() throws {
        try withAccount { account, engine in
            try self.withManager { manager in
                let initial = self.theme(21, slug: "first", title: "First")
                let changed = self.theme(21, slug: "first", title: "First Updated")
                let second = self.theme(22, slug: "second", title: "Second")
                engine.enqueue("account.getThemes", [
                    .value(self.themes(hash: 91, [initial, second])),
                    .value(wireWords(0xf41eb622)),
                    .value(self.themes(hash: 92, [second, changed]))
                ])
                let list = _internal_telegramThemes(postbox: account.postbox, network: account.network, accountManager: manager)
                let responses = try self.first(self.collect(list |> take(2)))
                XCTAssertEqual(responses.map { $0.map(\.id) }, [[], [21, 22]])
                let firstTheme = try XCTUnwrap(responses.last?.first)
                let secondTheme = try XCTUnwrap(responses.last?.last)
                XCTAssertEqual(try self.cloudHash(account), 91)

                let warmResponses = try self.first(self.collect(list |> take(2)))
                XCTAssertEqual(warmResponses.map { $0.map(\.id) }, [[21, 22], [21, 22]])
                engine.enqueue("account.installTheme", [.value(wireWords(0x997275b5)), .error("INSTALL_REJECTED")])
                XCTAssertTrue(try self.terminal(applyTheme(accountManager: manager, account: account, theme: firstTheme)))
                XCTAssertEqual(try self.selected(manager)?.title, "First")

                engine.enqueue("account.saveTheme", [.value(wireWords(0x997275b5)), .error("DELETE_REJECTED")])
                XCTAssertTrue(try self.terminal(saveThemeInteractively(account: account, accountManager: manager, theme: secondTheme)))
                XCTAssertEqual(try self.cloudList(account).map(\.id), [22, 21])
                XCTAssertEqual(try self.cloudHash(account), 92)
                XCTAssertEqual(try self.selected(manager)?.title, "First Updated")
                XCTAssertTrue(try self.terminal(deleteThemeInteractively(account: account, accountManager: manager, theme: firstTheme)))
                XCTAssertEqual(try self.cloudList(account).map(\.id), [22])

                XCTAssertTrue(try self.terminal(applyTheme(accountManager: manager, account: account, theme: secondTheme, autoNight: true)))
                XCTAssertEqual(try self.selected(manager)?.id, 22)
                XCTAssertTrue(try self.terminal(applyTheme(accountManager: manager, account: account, theme: nil)))
                XCTAssertNil(try self.selected(manager))

                let expectedGet: [Data] = [0, 91, 0].map { wireWords(0x7206e458) + self.string(self.format) + wireLong($0) }
                let expectedInstall: [Data] = [
                    wireWords(0xc727bb3b, 6) + self.inputTheme(21) + self.string(self.format),
                    wireWords(0xc727bb3b, 7) + self.inputTheme(22) + self.string(self.format)
                ]
                let expectedSave: [Data] = [
                    wireWords(0xf257106c) + self.inputTheme(22) + wireWords(0xbc799737),
                    wireWords(0xf257106c) + self.inputTheme(21) + wireWords(0x997275b5)
                ]
                XCTAssertEqual(engine.payloads("account.getThemes"), expectedGet)
                XCTAssertEqual(engine.payloads("account.installTheme"), expectedInstall)
                XCTAssertEqual(engine.payloads("account.saveTheme"), expectedSave)
            }
        }
    }

    func testCloudThemeRefreshWritesSelectedThemeAndActualizationReadsBothStores() throws {
        try withAccount { account, engine in
            try self.withManager { manager in
                let first = self.theme(31, slug: "bay", title: "Bay")
                let updated = self.theme(31, slug: "new_bay", title: "Bay", emoticon: "🌊", settings: [self.remoteStyle()])
                let other = self.theme(32, slug: "hill", title: "Hill")
                engine.enqueue("account.getThemes", [.value(self.themes(hash: 101, [first, other]))])
                engine.enqueue("account.getTheme", [.error("THEME_REJECTED"), .value(updated)])
                let original = try self.first(_internal_telegramThemes(postbox: account.postbox, network: account.network, accountManager: nil, forceUpdate: true))
                let oldTheme = try XCTUnwrap(original.first)
                let otherTheme = try XCTUnwrap(original.last)
                let refresh = synchronizeCloudThemeOnce(accountManager: manager, postbox: account.postbox, network: account.network)
                XCTAssertEqual(try self.first(refresh), .answered(nextMillis: nil))
                XCTAssertEqual(engine.payloads("account.getTheme"), [])
                try self.setSelected(manager, oldTheme)
                XCTAssertEqual(try self.first(refresh), .refused)
                XCTAssertEqual(try self.selected(manager)?.slug, "bay")
                XCTAssertEqual(try self.first(refresh), .answered(nextMillis: nil))
                XCTAssertEqual(try self.selected(manager)?.slug, "new_bay")
                XCTAssertEqual(try self.cloudList(account).map(\.slug), ["new_bay", "hill"])
                let shared = try self.first(actualizedTheme(account: account, accountManager: manager, theme: oldTheme))
                XCTAssertEqual(shared.slug, "new_bay")
                XCTAssertEqual(shared.emoticon, "🌊")
                XCTAssertEqual(shared.settings?.first?.baseTheme, .night)
                XCTAssertEqual(shared.settings?.first?.accentColor, 0x8000000a)
                XCTAssertEqual(shared.settings?.first?.wallpaper, .color(0x112233))
                let identical = try self.first(actualizedTheme(account: account, accountManager: manager, theme: shared))
                XCTAssertEqual(identical, shared)
                try self.setSelected(manager, otherTheme)
                let fromList = try self.first(actualizedTheme(account: account, accountManager: manager, theme: oldTheme))
                XCTAssertEqual(fromList, shared)
                let missing = TelegramTheme(id: 34, accessHash: 0, slug: "missing", emoticon: nil, title: "Missing", file: nil, settings: nil, isCreator: false, isDefault: false, installCount: nil)
                XCTAssertEqual(try self.first(actualizedTheme(account: account, accountManager: manager, theme: missing)), missing)
                let request = wireWords(0x3a5869ec) + self.string(self.format) + self.inputTheme(31)
                let expected: [Data] = [request, request]
                XCTAssertEqual(engine.payloads("account.getTheme"), expected)
            }
        }
    }

    func testThemeLookupAndMutationSendExactFieldsAndMapErrors() throws {
        try withAccount { account, engine in
            try self.withManager { manager in
                let first = self.theme(41, slug: "sand", title: "Sand", emoticon: "🏖", settings: [self.remoteStyle()])
                engine.enqueue("account.getTheme", [.value(first), .error("THEME_FORMAT_INVALID"), .error("THEME_SLUG_INVALID"), .error("OTHER")])
                let lookedUp = try self.requireValue(getTheme(account: account, slug: "sand"))
                XCTAssertEqual(lookedUp.slug, "sand")
                XCTAssertEqual(lookedUp.emoticon, "🏖")
                XCTAssertEqual(lookedUp.settings?.first?.messageColors, [0x223344, 0xfedcba98])
                XCTAssertEqual(lookedUp.settings?.first?.outgoingAccentColor, 0x8000000b)
                XCTAssertTrue(lookedUp.settings?.first?.animateMessageColors == true)
                XCTAssertEqual(try self.error(getTheme(account: account, slug: "format")), .unsupported)
                XCTAssertEqual(try self.error(getTheme(account: account, slug: "slug")), .slugInvalid)
                XCTAssertEqual(try self.error(getTheme(account: account, slug: "other")), .generic)

                let settings = TelegramThemeSettings(baseTheme: .tinted, accentColor: 0x800000ff, outgoingAccentColor: 0x00ffffff, messageColors: [0xf0000001, 2], animateMessageColors: true, wallpaper: .emoticon("🌑"))
                engine.enqueue("account.createTheme", [.value(first), .error("THEME_SLUG_INVALID"), .error("THEME_SLUG_OCCUPIED"), .error("OTHER")])
                let created = try self.themeResult(createTheme(account: account, title: "Sand", settings: [settings]))
                XCTAssertEqual(created.id, 41)
                XCTAssertNil(created.emoticon)
                XCTAssertEqual(created.settings, [settings])
                XCTAssertEqual(try self.cloudList(account).map(\.id), [41])
                XCTAssertEqual(try self.error(createTheme(account: account, title: "Bad", settings: nil)), .slugInvalid)
                XCTAssertEqual(try self.error(createTheme(account: account, title: "Taken", settings: nil)), .slugOccupied)
                XCTAssertEqual(try self.error(createTheme(account: account, title: "Other", settings: nil)), .generic)
                try self.setSelected(manager, created)
                engine.enqueue("account.updateTheme", [.value(self.theme(41, slug: "sand_v2", title: "Sand II")), .error("THEME_SLUG_INVALID"), .error("THEME_SLUG_OCCUPIED"), .error("OTHER")])
                let noUpdate = updateTheme(account: account, accountManager: manager, theme: created, title: nil, slug: nil, resource: nil, settings: [settings])
                XCTAssertTrue(try self.terminal(noUpdate))
                let update = updateTheme(account: account, accountManager: manager, theme: created, title: "Sand II", slug: "sand_v2", resource: nil, settings: [])
                let updated = try self.themeResult(update)
                XCTAssertEqual(updated.title, "Sand II")
                XCTAssertEqual(updated.slug, "sand_v2")
                XCTAssertEqual(updated.settings, [])
                XCTAssertEqual(try self.cloudList(account).map(\.title), ["Sand II"])
                XCTAssertEqual(try self.selected(manager)?.title, "Sand II")
                for (slug, error) in [("bad", CreateThemeError.slugInvalid), ("taken", .slugOccupied), ("other", .generic)] {
                    let mutation = updateTheme(account: account, accountManager: manager, theme: updated, title: nil, slug: slug, resource: nil, settings: nil)
                    XCTAssertEqual(try self.error(mutation), error)
                }
                let expectedGet: [Data] = ["sand", "format", "slug", "other"].map {
                    wireWords(0x3a5869ec) + self.string(self.format) + wireWords(0xf5890df1) + self.string($0)
                }
                var style = wireWords(0x8fde504f, 15, 0x6d5f77ee, 0x800000ff, 0x00ffffff)
                style += wireVector([wireWords(0xf0000001), wireWords(2)])
                style += wireWords(0x967a462e) + wireLong(0)
                style += wireWords(0x372efcd0, 128) + self.string("🌑")
                var expectedCreate: [Data] = [wireWords(0x652e4400, 8) + self.string("") + self.string("Sand") + wireVector([style])]
                expectedCreate += ["Bad", "Taken", "Other"].map { wireWords(0x652e4400, 0) + self.string("") + self.string($0) }
                let prefix = self.string(self.format) + self.inputTheme(41)
                let updateFields = self.string("sand_v2") + self.string("Sand II") + wireVector([])
                var expectedUpdate: [Data] = [wireWords(0x2bf40ccc, 11) + prefix + updateFields]
                expectedUpdate += ["bad", "taken", "other"].map { wireWords(0x2bf40ccc, 1) + prefix + self.string($0) }
                XCTAssertEqual(engine.payloads("account.getTheme"), expectedGet)
                XCTAssertEqual(engine.payloads("account.createTheme"), expectedCreate)
                XCTAssertEqual(engine.payloads("account.updateTheme"), expectedUpdate)
            }
        }
    }

    @MainActor
    func testUniqueGiftChatThemePaginationAndMovingGiftBetweenUsers() throws {
        try withAccount { account, engine in
            let previous = PeerId(51)
            let target = PeerId(52)
            try self.seedUsers([51, 52], in: account)
            let method = "account.getUniqueGiftChatThemes"
            let emoticon = wireWords(0xc3dffc04) + self.string("🌙")
            let unique = self.uniqueChatTheme(previousPeer: 51)
            engine.enqueue(method, [
                .value(self.chatPage([emoticon, unique], next: "page2")),
                .value(self.chatPage([wireWords(0xc3dffc04) + self.string("✨")])),
                .value(wireWords(0xe011e1c4)),
                .error("GIFT_THEME_REJECTED")
            ])
            let context = UniqueGiftChatThemesContext(account: account)
            let initial = try self.first(context.state |> filter { $0.dataState == .ready(canLoadMore: true) })
            XCTAssertEqual(initial.themes.map(\.id), ["🌙", "gift-9"])
            let giftTheme = try XCTUnwrap(initial.themes.last)
            guard case let .gift(.unique(gift), styles) = giftTheme else { return XCTFail("Expected the unique gift theme") }
            XCTAssertEqual(gift.themePeerId, previous)
            XCTAssertEqual(styles.first?.baseTheme, .night)
            XCTAssertEqual(styles.first?.wallpaper, .color(0x112233))
            let packed = try AdaptedPostboxEncoder().encode(giftTheme)
            XCTAssertEqual(try AdaptedPostboxDecoder().decode(ChatTheme.self, from: packed), giftTheme)
            let postboxEncoder = PostboxEncoder()
            giftTheme.encode(postboxEncoder)
            XCTAssertEqual(ChatTheme(decoder: PostboxDecoder(buffer: MemoryBuffer(data: postboxEncoder.makeData()))), giftTheme)

            context.loadMore()
            let second = try self.first(context.state |> filter { $0.dataState == .ready(canLoadMore: false) })
            XCTAssertEqual(second.themes.map(\.id), ["🌙", "gift-9", "✨"])
            context.loadMore()
            let cacheKey = ValueBoxKey(length: 8)
            cacheKey.setInt64(0, value: 0)
            let cacheId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedChatThemes, key: cacheKey)
            let cached = try self.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId) != nil })
            XCTAssertTrue(cached)
            context.reload()
            let reloaded = try self.first(context.state |> filter { $0.themes.isEmpty && $0.dataState == .ready(canLoadMore: false) })
            XCTAssertTrue(reloaded.themes.isEmpty)
            let rejectedContext = UniqueGiftChatThemesContext(account: account)
            let rejected = try self.first(rejectedContext.state |> filter { $0.dataState == .ready(canLoadMore: false) })
            XCTAssertTrue(rejected.themes.isEmpty)

            try self.seedCache(account, [previous: CachedUserData().withUpdatedChatTheme(giftTheme), target: CachedUserData()])
            engine.enqueue("messages.setChatTheme", [.value(self.updates), .error("SET_THEME_REJECTED"), .value(self.updates)])
            XCTAssertTrue(try self.terminal(_internal_setChatTheme(account: account, peerId: target, chatTheme: giftTheme)))
            XCTAssertNil(try self.userCache(account, peer: previous)?.chatTheme)
            guard case let .gift(.unique(moved), _) = try self.userCache(account, peer: target)?.chatTheme else { return XCTFail("Expected moved gift") }
            XCTAssertEqual(moved.themePeerId, target)
            XCTAssertTrue(try self.terminal(_internal_setChatTheme(account: account, peerId: target, chatTheme: .emoticon("🌙"))))
            XCTAssertEqual(try self.userCache(account, peer: target)?.chatTheme, .emoticon("🌙"))
            XCTAssertTrue(try self.terminal(_internal_setChatTheme(account: account, peerId: target, chatTheme: nil)))
            XCTAssertNil(try self.userCache(account, peer: target)?.chatTheme)
            let pageRequests: [Data] = ["", "page2", "", ""].map { wireWords(0xe42ce9c9) + self.string($0) + wireWords(50) + wireLong(0) }
            let prefix = wireWords(0x081202c9) + self.inputPeer(52)
            let setRequests: [Data] = [
                prefix + wireWords(0x87e5dfe4) + self.string("gift-9"),
                prefix + wireWords(0xc93de95c) + self.string("🌙"),
                prefix + wireWords(0x83268483)
            ]
            XCTAssertEqual(engine.payloads(method), pageRequests)
            XCTAssertEqual(engine.payloads("messages.setChatTheme"), setRequests)
        }
    }

    func testChatWallpaperFlagsErrorsAndRevertUpdateTheCachedUser() throws {
        try withAccount { account, engine in
            let peer = PeerId(61)
            try self.seedUsers([61], in: account)
            try self.seedCache(account, [peer: CachedUserData()])
            let method = "messages.setChatWallPaper"
            engine.enqueue(method, [
                .value(self.updates),
                .error("FLOOD_WAIT_17"),
                .error("WALLPAPER_REJECTED"),
                .error("WALLPAPER_NOT_FOUND"),
                .error("OTHER"),
                .value(self.updates)
            ])
            let gradient = TelegramWallpaper.gradient(.init(id: 11, colors: [0x800000ff, 0xaabbcc], settings: WallpaperSettings(rotation: 90)))
            let setBoth = _internal_setChatWallpaper(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: peer, wallpaper: gradient, forBoth: true, applyUpdates: false)
            _ = try self.requireValue(setBoth)
            XCTAssertEqual(try self.userCache(account, peer: peer)?.wallpaper, gradient)

            let clear = _internal_setChatWallpaper(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: peer, wallpaper: nil, forBoth: false)
            XCTAssertEqual(try self.error(clear), .flood)
            XCTAssertNil(try self.userCache(account, peer: peer)?.wallpaper)
            let setColor = _internal_setChatWallpaper(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: peer, wallpaper: .color(0x112233), forBoth: false)
            XCTAssertEqual(try self.error(setColor), .generic)
            XCTAssertEqual(try self.userCache(account, peer: peer)?.wallpaper, .color(0x112233))

            let revert = _internal_revertChatWallpaper(account: account, peerId: peer)
            XCTAssertTrue(try self.terminal(revert))
            XCTAssertNil(try self.userCache(account, peer: peer)?.wallpaper)
            XCTAssertEqual(try self.error(revert), .generic)
            XCTAssertTrue(try self.terminal(revert))

            let input = self.inputPeer(61)
            let noFile = wireWords(0x967a462e)
            let settings = wireWords(0x372efcd0, 17, 0x800000ff, 0xaabbcc, 90)
            let set = wireWords(0x8ffacae1, 13) + input + noFile + wireLong(11) + settings
            let solid = wireWords(0x8ffacae1, 5) + input + noFile + wireLong(0) + wireWords(0x372efcd0, 1, 0x112233)
            let revertRequest = wireWords(0x8ffacae1, 16) + input
            let expected: [Data] = [set, wireWords(0x8ffacae1, 0) + input, solid, revertRequest, revertRequest, revertRequest]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testExistingChatWallpaperUsesMessageIdAndOptionallyOverridesSettings() throws {
        try withAccount { account, engine in
            let peer = PeerId(71)
            try self.seedUsers([71], in: account)
            try self.seedCache(account, [peer: CachedUserData()])
            let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 67)
            let missing = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 68)
            let wallpaper = TelegramWallpaper.gradient(.init(id: 12, colors: [1, 2], settings: WallpaperSettings(rotation: 45)))
            let action = TelegramMediaAction(action: .setChatWallpaper(wallpaper: wallpaper, forBoth: false))
            let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer, text: "", attributes: [], media: [action])
            _ = try self.first(account.postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
            engine.enqueue("messages.setChatWallPaper", [.value(self.updates), .error("SET_EXISTING_REJECTED")])
            XCTAssertTrue(try self.terminal(_internal_setExistingChatWallpaper(account: account, messageId: missing, settings: nil, forBoth: false)))
            XCTAssertTrue(try self.terminal(_internal_setExistingChatWallpaper(account: account, messageId: id, settings: nil, forBoth: false)))
            XCTAssertEqual(try self.userCache(account, peer: peer)?.wallpaper, wallpaper)

            let settings = WallpaperSettings(blur: true, motion: true, colors: [3, 4, 5, 6], intensity: -8, rotation: 180, emoticon: "🌅")
            XCTAssertEqual(try self.error(_internal_setExistingChatWallpaper(account: account, messageId: id, settings: settings, forBoth: true)), .generic)
            XCTAssertEqual(try self.userCache(account, peer: peer)?.wallpaper?.settings, settings)

            let input = self.inputPeer(71)
            let settingsWire = wireWords(0x372efcd0, 255, 3, 4, 5, 6, 0xfffffff8, 180) + self.string("🌅")
            let expected: [Data] = [
                wireWords(0x8ffacae1, 2) + input + wireWords(67),
                wireWords(0x8ffacae1, 14) + input + settingsWire + wireWords(67)
            ]
            XCTAssertEqual(engine.payloads("messages.setChatWallPaper"), expected)
        }
    }

    private func withManager(_ body: (AccountManager<TelegramAccountManagerTypes>) throws -> Void) throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("theme-manager-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: path) }
        var manager: AccountManager<TelegramAccountManagerTypes>? = AccountManager(basePath: path.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer {
            if let manager { drainManager(manager) }
            manager = nil
            AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        }
        try body(try XCTUnwrap(manager))
    }

    private func collect<T>(_ signal: Signal<T, NoError>) -> Signal<[T], NoError> {
        return signal
        |> map { [$0] }
        |> reduceLeft(value: []) { $0 + $1 }
    }

    private func requireValue<T, E>(_ signal: Signal<T, E>) throws -> T {
        let value = try self.first(signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) })
        return try XCTUnwrap(value)
    }

    private func error<T, E>(_ signal: Signal<T, E>) throws -> E {
        let error = try self.first(signal |> map { _ -> E? in nil } |> `catch` { failure -> Signal<E?, NoError> in .single(failure) })
        return try XCTUnwrap(error)
    }

    private func themeResult(_ signal: Signal<CreateThemeResult, CreateThemeError>) throws -> TelegramTheme {
        switch try self.requireValue(signal) {
        case let .result(theme):
            return theme
        case .progress:
            return try XCTUnwrap(nil, "Expected a theme result from a settings-only mutation")
        }
    }

    private func cachedChatThemes(_ manager: AccountManager<TelegramAccountManagerTypes>) throws -> ChatThemes? {
        return try self.first(manager.transaction { $0.getSharedData(SharedDataKeys.chatThemes)?.get(ChatThemes.self) })
    }

    private func selected(_ manager: AccountManager<TelegramAccountManagerTypes>) throws -> TelegramTheme? {
        return try self.first(manager.transaction { $0.getSharedData(SharedDataKeys.themeSettings)?.get(ThemeSettings.self)?.currentTheme })
    }

    private func setSelected(_ manager: AccountManager<TelegramAccountManagerTypes>, _ theme: TelegramTheme) throws {
        _ = try self.first(manager.transaction {
            $0.updateSharedData(SharedDataKeys.themeSettings, { _ in PreferencesEntry(ThemeSettings(currentTheme: theme)) })
        })
    }

    private func cloudHash(_ account: Account) throws -> Int64? {
        let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedThemesConfiguration, key: ValueBoxKey(length: 0))
        return try self.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id)?.get(CachedThemesConfiguration.self)?.hash })
    }

    private func cloudList(_ account: Account) throws -> [TelegramTheme] {
        return try self.first(account.postbox.transaction {
            $0.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudThemes).compactMap { $0.contents.get(TelegramThemeNativeCodable.self)?.value }
        })
    }

    private func seedCache(_ account: Account, _ peers: [PeerId: CachedUserData]) throws {
        _ = try self.first(account.postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: Set(peers.keys), update: { id, _ in peers[id] })
        })
    }

    private func userCache(_ account: Account, peer: PeerId) throws -> CachedUserData? {
        return try self.first(account.postbox.transaction { $0.getPeerCachedData(peerId: peer) as? CachedUserData })
    }

    private var format: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }

    private var updates: Data {
        return wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
    }

    private func string(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        var result = Data([UInt8(bytes.count)])
        result += bytes
        result += Data(count: (4 - result.count % 4) % 4)
        return result
    }

    private func inputPeer(_ id: Int64) -> Data {
        return wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputTheme(_ id: Int64) -> Data {
        return wireWords(0x3c5693e9) + wireLong(id) + wireLong(id + 2000)
    }

    private func theme(_ id: Int64, slug: String, title: String, emoticon: String? = nil, settings: [Data]? = nil) -> Data {
        var flags: UInt32 = 17
        if emoticon != nil { flags |= 64 }
        if settings != nil { flags |= 8 }
        var data = wireWords(0xa00e67d6, flags) + wireLong(id) + wireLong(id + 2000)
        data += self.string(slug)
        data += self.string(title)
        if let settings { data += wireVector(settings) }
        if let emoticon { data += self.string(emoticon) }
        data += wireWords(7)
        return data
    }

    private func themes(hash: Int64, _ themes: [Data]) -> Data {
        return wireWords(0x9a3d8c6d) + wireLong(hash) + wireVector(themes)
    }

    private func remoteStyle() -> Data {
        var data = wireWords(0xfa58b6d4, 15, 0xb7b31ea8, 0x8000000a, 0x8000000b)
        data += wireVector([wireWords(0x223344), wireWords(0xfedcba98)])
        data += wireWords(0xe0804116) + wireLong(0)
        data += wireWords(4, 0x372efcd0, 1, 0x112233)
        return data
    }

    private func chatPage(_ themes: [Data], next: String? = nil) -> Data {
        var data = wireWords(0xbe098173, next == nil ? 0 : 1) + wireLong(0)
        data += wireVector(themes)
        data += wireVector([])
        data += wireVector([])
        if let next { data += self.string(next) }
        return data
    }

    private func uniqueChatTheme(previousPeer: Int64) -> Data {
        var data = wireWords(0x3458f9c8, 0xc6f3afb3, 1536) + wireLong(91) + wireLong(21)
        data += self.string("Gift") + self.string("gift-9") + wireWords(9)
        data += wireVector([]) + wireWords(4, 16)
        data += wireWords(0x59511722) + wireLong(previousPeer)
        data += wireVector([self.remoteStyle()])
        return data
    }
}
