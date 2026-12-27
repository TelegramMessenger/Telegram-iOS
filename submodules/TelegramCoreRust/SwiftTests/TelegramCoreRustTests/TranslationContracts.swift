import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func stringTL(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func textTL(_ text: String, _ entities: [Data] = []) -> Data {
    wireWords(0x751f3146) + stringTL(text) + wireVector(entities)
}

private func translationsTL(_ texts: [Data]) -> Data {
    wireWords(0x33db32f8) + wireVector(texts)
}

private func blocksTL(_ text: String) -> Data {
    wireVector([wireWords(0x467a0766, 0x744694e0) + stringTL(text)])
}

private func richTL(_ text: String) -> Data {
    wireWords(0xbaf39d8b, 0) + blocksTL(text) + wireVector([]) + wireVector([])
}

private func page(_ text: String) -> InstantPage {
    InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
}

private let translationPeer = wireWords(0xdde8a54c) + wireLong(41) + wireLong(1041)
private let translationFailures: [(String, TranslationError)] = [
    ("FLOOD_WAIT", .limitExceeded), ("MSG_ID_INVALID", .invalidMessageId),
    ("INPUT_TEXT_EMPTY", .textIsEmpty), ("INPUT_TEXT_TOO_LONG", .textTooLong),
    ("TO_LANG_INVALID", .invalidLanguage), ("UNKNOWN", .generic)
]

final class TranslationContracts: OfflineAccountCase {
    private typealias Style = TelegramComposeAIMessageMode.CloudStyle

    private func value<T, E>(_ signal: Signal<T, E>) throws -> T {
        let box = Atomic<T?>(value: nil)
        XCTAssertTrue(try terminal(signal |> map { item -> T in
            _ = box.swap(.some(item))
            return item
        }))
        return try XCTUnwrap(box.with { $0 })
    }

    private func failure<T, E>(_ signal: Signal<T, E>) throws -> E {
        let box = Atomic<E?>(value: nil)
        XCTAssertFalse(try terminal(signal |> mapError { error -> E in
            _ = box.swap(error)
            return error
        }))
        return try XCTUnwrap(box.with { $0 })
    }

    @MainActor
    func testSingleAndBatchTranslationWireFormatAndErrors() throws {
        try withAccount { account, engine in
            let method = "messages.translateText"
            let source = textTL("🦊 Hi", [wireWords(0xbd610bc9, 3, 2)])
            let bold = MessageTextEntity(range: 3..<5, type: .Bold)
            let italic = MessageTextEntity(range: 0..<3, type: .Italic)
            let reply = translationsTL([textTL("Oui", [wireWords(0x826f8b60, 0, 3)]), textTL("Non")])
            engine.enqueue(method, [.value(reply), .value(translationsTL([])), .value(reply)])
            let one = try XCTUnwrap(try value(_internal_translate(network: account.network, text: "🦊 Hi", toLang: "fr", entities: [bold], tone: .formal)))
            XCTAssertEqual(one.0, "Oui")
            XCTAssertEqual(one.1, [italic])
            XCTAssertNil(try value(_internal_translate(network: account.network, text: "x", toLang: "fr")))
            let many = try value(_internal_translateTexts(network: account.network, texts: [("🦊 Hi", [bold]), ("No", [])], toLang: "fr", tone: .casual))
            XCTAssertEqual(many.map { $0.0 }, ["Oui", "Non"])
            XCTAssertEqual(many.map { $0.1 }, [[italic], []])
            let expectedPayloads: [Data] = [
                wireWords(0xf635d2ef, 6) + wireVector([source]) + stringTL("fr") + stringTL("formal"),
                wireWords(0xf635d2ef, 2) + wireVector([textTL("x")]) + stringTL("fr"),
                wireWords(0xf635d2ef, 6) + wireVector([source, textTL("No")]) + stringTL("fr") + stringTL("casual")
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
            for (code, expected) in translationFailures + [("TRANSLATIONS_DISABLED_ALT", .tryAlternative)] {
                engine.enqueue(method, [.error(code), .error(code)])
                XCTAssertEqual(try failure(_internal_translate(network: account.network, text: "x", toLang: "es")), expected)
                XCTAssertEqual(try failure(_internal_translateTexts(network: account.network, texts: [("x", [])], toLang: "es")), expected == .tryAlternative ? .generic : expected)
            }
        }
    }

    private func store(_ account: Account, _ number: Int32, attributes: [MessageAttribute], media: [Media] = []) throws -> MessageId {
        let id = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: number)
        let old = TranslationMessageAttribute(text: "Old", entities: [], toLang: "en")
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1200 + number, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "Original", attributes: attributes + [old], media: media)
        _ = try first(account.postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
        return id
    }

    private func stored(_ account: Account, _ id: MessageId) throws -> TranslationMessageAttribute {
        let message = try XCTUnwrap(try first(account.postbox.transaction { $0.getMessage(id) }))
        XCTAssertEqual(message.text, "Original")
        XCTAssertEqual(message.timestamp, 1200 + id.id)
        let translations = message.attributes.compactMap { $0 as? TranslationMessageAttribute }
        XCTAssertEqual(translations.count, 1)
        return try XCTUnwrap(translations.first)
    }

    @MainActor
    func testRichAndPlainRequestsReplaceOnlyTranslationsAndRetainSuccessAfterErrors() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let plain = try store(account, 7, attributes: [])
            let rich = try store(account, 9, attributes: [RichTextMessageAttribute(instantPage: page("Before"), fullInstantPage: nil)])
            let textMethod = "messages.translateText"
            let richMethod = "messages.translateRichMessage"
            engine.enqueue(textMethod, [.value(translationsTL([textTL("Si", [wireWords(0xbd610bc9, 0, 2)]), textTL("Extra")]))])
            engine.enqueue(richMethod, [.value(wireWords(0x4203998f) + wireVector([richTL("Dopo"), richTL("Extra")]))])
            XCTAssertTrue(try terminal(_internal_translateMessages(account: account, messageIds: [plain, rich], fromLang: "en", toLang: "it", enableLocalIfPossible: false, tone: .formal)))
            let suffix = stringTL("it") + stringTL("formal")
            XCTAssertEqual(engine.payloads(textMethod), [wireWords(0xf635d2ef, 5) + translationPeer + wireVector([wireWords(7)]) + suffix])
            XCTAssertEqual(engine.payloads(richMethod), [wireWords(0x0fa72139, 5) + translationPeer + wireVector([wireWords(9)]) + suffix])
            let translated = try stored(account, plain)
            XCTAssertEqual(translated.text, "Si")
            XCTAssertEqual(translated.entities, [MessageTextEntity(range: 0..<2, type: .Bold)])
            XCTAssertEqual(translated.toLang, "it")
            XCTAssertNil(translated.instantPage)
            let structured = try stored(account, rich)
            XCTAssertEqual(structured.text, "")
            XCTAssertEqual(structured.entities, [])
            XCTAssertEqual(structured.toLang, "it")
            XCTAssertEqual(structured.instantPage, page("Dopo"))
            for (code, expected) in translationFailures {
                for (id, method) in [(plain, textMethod), (rich, richMethod)] {
                    engine.enqueue(method, [.error(code)])
                    XCTAssertEqual(try failure(_internal_translateMessages(account: account, messageIds: [id], fromLang: nil, toLang: "fr", enableLocalIfPossible: true)), expected)
                }
            }
            XCTAssertEqual(try stored(account, plain).text, "Si")
            XCTAssertEqual(try stored(account, rich).instantPage, page("Dopo"))
        }
    }

    @MainActor
    func testPollAndTranscriptOverrideGenericTranslationAndRestoreMissingOptions() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let results = TelegramMediaPollResults(voters: [], totalVoters: 0, recentVoters: [], solution: .init(text: "Why", entities: [], media: nil), hasUnseenVotes: false, canViewStats: false)
            let options = ["Yes", "No"].enumerated().map { index, text in
                TelegramMediaPollOption(text: text, entities: [], opaqueIdentifier: Data([UInt8(index)]), date: nil, addedBy: nil)
            }
            let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 21), publicity: .anonymous, kind: .quiz(multipleAnswers: false), text: "Ready?", textEntities: [], options: options, correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let pollId = try store(account, 11, attributes: [], media: [poll])
            let audioId = try store(account, 12, attributes: [AudioTranscriptionMessageAttribute(id: 4, text: "Hello", isPending: false, didRate: false, error: nil)])
            let method = "messages.translateText"
            let prefix = wireWords(0xf635d2ef, 2)
            let pollRequest = prefix + wireVector(["Ready?", "Yes", "No", "Why"].map { textTL($0) }) + stringTL("fr")
            let audioRequest = prefix + wireVector([textTL("Hello")]) + stringTL("fr")
            let idsRequest = wireWords(0xf635d2ef, 1) + translationPeer + wireVector([wireWords(11), wireWords(12)]) + stringTL("fr")
            engine.route(method) { data in
                if data == pollRequest { return .value(translationsTL([textTL(""), textTL("Oui"), textTL(""), textTL("Car")])) }
                if data == audioRequest { return .value(translationsTL([textTL("Salut")])) }
                return .value(translationsTL([textTL("Generic"), textTL("Generic")]))
            }
            XCTAssertTrue(try terminal(_internal_translateMessages(account: account, messageIds: [pollId, audioId], fromLang: nil, toLang: "fr", enableLocalIfPossible: false)))
            XCTAssertEqual(Set(engine.payloads(method)), Set([pollRequest, audioRequest, idsRequest]))
            let translated = try stored(account, pollId)
            XCTAssertEqual(translated.text, "Ready?")
            XCTAssertEqual(translated.additional.map { $0.text }, ["Oui", "No"])
            XCTAssertEqual(translated.pollSolution?.text, "Car")
            XCTAssertEqual(try stored(account, audioId).text, "Salut")
            engine.route(method) { data in
                .value(data == pollRequest ? translationsTL([textTL("Prêt?")]) : translationsTL([]))
            }
            XCTAssertTrue(try terminal(_internal_translateMessages(account: account, messageIds: [pollId], fromLang: nil, toLang: "fr", enableLocalIfPossible: false)))
            let short = try stored(account, pollId)
            XCTAssertEqual(short.text, "Prêt?")
            XCTAssertEqual(short.additional.map { $0.text }, ["Yes", "No"])
            XCTAssertNil(short.pollSolution)
        }
    }

    @MainActor
    func testVisibilityUpdatesLocalFlagsEvenAfterRemoteFailure() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peer]) { _, _ in CachedUserData().withUpdatedFlags([.isBlockedFromStories]) }
            })
            let method = "messages.togglePeerTranslations"
            engine.enqueue(method, [.error("DENIED"), .value(wireWords(0x997275b5))])
            for hidden in [true, false] {
                XCTAssertTrue(try terminal(_internal_togglePeerMessagesTranslationHidden(account: account, peerId: peer, hidden: hidden)))
                let user = try XCTUnwrap(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: peer) as? CachedUserData }))
                XCTAssertEqual(user.flags, hidden ? [.isBlockedFromStories, .translationHidden] : [.isBlockedFromStories])
            }
            XCTAssertEqual(engine.payloads(method), [wireWords(0xe47cb579, 1) + translationPeer, wireWords(0xe47cb579, 0) + translationPeer])
        }
    }

    @MainActor
    func testCompositionFiltersDiffEntitiesAndSerializesModeFlags() throws {
        try withAccount { account, engine in
            let method = "messages.composeMessageWithAI"
            let diff = textTL("New word", [
                wireWords(0x71777116, 0, 3),
                wireWords(0x0652c1c5, 3, 1),
                wireWords(0xc6c1e5a7, 4, 4) + stringTL("term"),
                wireWords(0x71777116, 1, UInt32.max),
                wireWords(0xc6c1e5a7, 2, UInt32.max) + stringTL("invalid"),
                wireWords(0x71777116, 8, 0),
                wireWords(0xbd610bc9, 0, 3)
            ])
            let output = textTL("New word", [wireWords(0x826f8b60, 4, 4)])
            let simple = wireWords(0x90d7adfa, 0) + output
            engine.enqueue(method, [.value(wireWords(0x90d7adfa, 1) + output + diff), .value(simple), .value(simple), .value(simple)])
            let input = ComposedRichMessage.plain(text: "term", entities: [])
            let fixed = try value(_internal_composeAIMessage(account: account, text: input, mode: .proofread))
            let italic = MessageTextEntity(range: 4..<8, type: .Italic)
            XCTAssertEqual(fixed.text, .plain(text: "New word", entities: [italic]))
            XCTAssertEqual(fixed.diffRanges, [0..<3, 4..<8, 8..<8])
            let translated = try value(_internal_composeAIMessage(account: account, text: input, mode: .translate(toLanguage: "en", emojify: true, style: .style(.standard("formal")))))
            XCTAssertEqual(translated.diffRanges, [])
            let prompted = try value(_internal_composeAIMessage(account: account, text: .empty, mode: .stylize(emojify: false, style: .prompt("Short"))))
            XCTAssertEqual(prompted.text, fixed.text)
            let composed = try value(_internal_composeMessageWithAI(account: account, text: "term", entities: [], proofread: true, translateToLang: "en", changeStyle: .custom(id: 34, accessHash: 56), emojify: true))
            XCTAssertEqual(composed.0, "New word")
            XCTAssertEqual(composed.1, [italic])
            let standard = wireWords(0x1fe9a9bf) + stringTL("formal")
            let custom = wireWords(0x0773c080) + wireLong(34) + wireLong(56)
            let expectedPayloads: [Data] = [
                wireWords(0xdaecc589, 1) + textTL("term"),
                wireWords(0xdaecc589, 14) + textTL("term") + stringTL("en") + standard,
                wireWords(0xdaecc589, 4) + textTL("") + wireWords(0x0e0c35af) + stringTL("Short"),
                wireWords(0xdaecc589, 15) + textTL("term") + stringTL("en") + custom
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    @MainActor
    func testRichGenerationOmitsInputAndExplicitPromptOverridesStyle() throws {
        try withAccount { account, engine in
            let method = "messages.composeRichMessageWithAI"
            let response = wireWords(0x4c4537c8) + richTL("Out")
            engine.enqueue(method, Array(repeating: .value(response), count: 3))
            let input = page("In")
            let generated = try value(_internal_composeAIMessage(account: account, text: .rich(instantPage: input), mode: .generate(prompt: "Go")))
            XCTAssertEqual(generated.text, .rich(instantPage: page("Out")))
            XCTAssertEqual(generated.diffRanges, [])
            let edited = try value(_internal_composeAIMessage(account: account, text: .rich(instantPage: input), mode: .stylize(emojify: true, style: .style(.slug("abc")))))
            XCTAssertEqual(edited.text, generated.text)
            XCTAssertEqual(edited.diffRanges, [])
            let direct = try value(_internal_composeRichMessageWithAI(account: account, instantPage: input, proofread: true, translateToLang: "fr", changeStyle: .standard("formal"), customPrompt: "Go", emojify: true))
            XCTAssertEqual(direct, page("Out"))
            let source = wireWords(0xe4c449fc, 0) + blocksTL("In")
            let prompt = wireWords(0x0e0c35af) + stringTL("Go")
            let expectedPayloads: [Data] = [
                wireWords(0x8d7ae6af, 4) + prompt,
                wireWords(0x8d7ae6af, 28) + source + wireWords(0x1fa01357) + stringTL("abc"),
                wireWords(0x8d7ae6af, 31) + source + stringTL("fr") + prompt
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    @MainActor
    func testComposeErrorDomainsDistinguishPremiumLimits() throws {
        try withAccount { account, engine in
            let plain = "messages.composeMessageWithAI"
            let rich = "messages.composeRichMessageWithAI"
            let errors: [(String, TranslationError)] = [
                ("FLOOD_WAIT", .limitExceeded), ("AICOMPOSE_FLOOD_PREMIUM_1", .limitExceeded),
                ("INPUT_TEXT_EMPTY", .textIsEmpty), ("INPUT_TEXT_TOO_LONG", .textTooLong), ("OTHER", .generic)
            ]
            for (code, expected) in errors {
                engine.enqueue(plain, [.error(code)])
                engine.enqueue(rich, [.error(code)])
                XCTAssertEqual(try failure(_internal_composeMessageWithAI(account: account, text: "x", entities: [])), expected)
                XCTAssertEqual(try failure(_internal_composeRichMessageWithAI(account: account, instantPage: nil, changeStyle: .standard("formal"))), expected)
            }
            let failures: [(String, TelegramAIComposeMessageError)] = [("AICOMPOSE_FLOOD_PREMIUM_2", .nonPremiumFlood), ("OTHER", .generic)]
            for (code, expected) in failures {
                engine.enqueue(plain, [.error(code)])
                engine.enqueue(rich, [.error(code), .error(code)])
                XCTAssertEqual(try failure(_internal_composeAIMessage(account: account, text: .empty, mode: .proofread)), expected)
                XCTAssertEqual(try failure(_internal_composeAIMessage(account: account, text: .rich(instantPage: page("x")), mode: .proofread)), expected)
                XCTAssertEqual(try failure(_internal_composeAIMessage(account: account, text: .empty, mode: .generate(prompt: "x"))), expected)
            }
        }
    }

    private func tone(_ title: String) -> Data {
        var data = wireWords(0xcff63ea9, 31) + wireLong(13) + wireLong(71)
        data.append(stringTL("slug") + stringTL(title) + wireLong(99))
        data.append(stringTL("Prompt") + wireWords(7) + wireLong(41))
        return data
    }

    private func custom(_ title: String) -> Style.Custom {
        Style.Custom(isCreator: true, id: 13, accessHash: 71, slug: "slug", emojiFileId: 99, title: title, prompt: "Prompt", userCount: 7, authorId: PeerId(41))
    }

    private func cache(_ account: Account) throws -> CachedCloudAITextStyles {
        try XCTUnwrap(try first(_internal_cachedCloudAITextStyles(postbox: account.postbox)))
    }

    @MainActor
    func testStyleRefreshSendsHashAndKeepsCacheOnFailureAndNotModified() throws {
        try withAccount { account, engine in
            let standard = wireWords(0x9bad6414) + stringTL("brief") + wireLong(90) + stringTL("Brief")
            let response = wireWords(0x6c9d0efe) + wireLong(789) + wireVector([standard, tone("Mine")]) + wireVector([])
            let method = "aicompose.getTones"
            engine.enqueue(method, [.value(response), .value(wireWords(0xc1f46103)), .error("OTHER")])
            XCTAssertNil(try first(_internal_cachedCloudAITextStyles(postbox: account.postbox)))
            let expected = [Style(content: .standard(.init(type: "brief", title: "Brief", emojiFileId: 90))), Style(content: .custom(custom("Mine")))]
            for sendsHash in [true, true, false] {
                _ = try first(synchronizeCloudAITextStylesOnce(postbox: account.postbox, network: account.network, sendsHash: sendsHash))
                let saved = try cache(account)
                XCTAssertEqual(saved.items, expected)
                XCTAssertEqual(saved.hash, 789)
            }
            XCTAssertEqual(engine.payloads(method), [Int64(0), 789, 0].map { wireWords(0xabd59201) + wireLong($0) })
            let lookup = "aicompose.getTone"
            let empty = wireWords(0x6c9d0efe) + wireLong(0) + wireVector([]) + wireVector([])
            engine.enqueue(lookup, [.value(response), .value(empty), .value(wireWords(0xc1f46103)), .error("OTHER")])
            let answer = try XCTUnwrap(try first(_internal_requestAIMessageStyle(account: account, slug: "brief")))
            XCTAssertEqual(answer.style, expected[0])
            XCTAssertNil(answer.initialPreview)
            for _ in 0..<3 {
                XCTAssertNil(try first(_internal_requestAIMessageStyle(account: account, slug: "brief")))
            }
            XCTAssertEqual(engine.payloads(lookup), Array(repeating: wireWords(0xb2e8ba03, 0x1fa01357) + stringTL("brief"), count: 4))
        }
    }

    @MainActor
    func testStyleMutationCacheOrderingAndFailureIsolation() throws {
        try withAccount { account, engine in
            let create = "aicompose.createTone"
            let edit = "aicompose.updateTone"
            let save = "aicompose.saveTone"
            let delete = "aicompose.deleteTone"
            let yes = wireWords(0x997275b5)
            let no = wireWords(0xbc799737)
            let reference = wireWords(0x0773c080) + wireLong(13) + wireLong(71)
            let other = Style(content: .standard(.init(type: "brief", title: "Brief", emojiFileId: 90)))
            _ = try first(account.postbox.transaction { transaction in
                _internal_setCachedCloudAITextStyles(transaction: transaction, styles: CachedCloudAITextStyles(items: [other], hash: 456))
            })
            engine.enqueue(create, [.error("TONES_SAVED_TOO_MANY"), .error("OTHER"), .value(tone("Mine"))])
            for error in [CreateAITextStyleError.premiumRequired, .generic] {
                XCTAssertEqual(try failure(_internal_createAITextStyle(account: account, displayAuthor: false, emojiFileId: 99, title: "Mine", prompt: "Prompt")), error)
                XCTAssertEqual(try cache(account).hash, 456)
            }
            let created = try value(_internal_createAITextStyle(account: account, displayAuthor: true, emojiFileId: 99, title: "Mine", prompt: "Prompt"))
            XCTAssertEqual(created, Style(content: .custom(custom("Mine"))))
            XCTAssertEqual(try cache(account).items, [created, other])
            XCTAssertEqual(try cache(account).hash, 0)
            XCTAssertEqual(engine.payloads(create).last, wireWords(0x4aa83913, 1) + wireLong(99) + stringTL("Mine") + stringTL("Prompt"))
            engine.enqueue(edit, [.error("OTHER"), .value(tone("New"))])
            XCTAssertEqual(try failure(_internal_editAITextStyle(account: account, id: 13, accessHash: 71, displayAuthor: true, emojiFileId: 99, title: "New", prompt: "Prompt")), .generic)
            XCTAssertEqual(try cache(account).items, [created, other])
            let updated = try value(_internal_editAITextStyle(account: account, id: 13, accessHash: 71, displayAuthor: false, emojiFileId: 99, title: "New", prompt: "Prompt"))
            XCTAssertEqual(updated, Style(content: .custom(custom("New"))))
            XCTAssertEqual(try cache(account).items, [updated, other])
            let fields = wireLong(99) + stringTL("New") + stringTL("Prompt")
            XCTAssertEqual(engine.payloads(edit).last, wireWords(0x903bcf59, 15) + reference + no + fields)
            engine.enqueue(save, [.error("OTHER"), .value(yes), .error("OTHER"), .value(yes), .value(yes)])
            XCTAssertEqual(try failure(_internal_installAIMessageStyle(account: account, style: custom("Mine"))), .generic)
            XCTAssertEqual(try cache(account).items, [updated, other])
            XCTAssertTrue(try terminal(_internal_installAIMessageStyle(account: account, style: custom("Mine"))))
            XCTAssertEqual(try cache(account).items, [created, other])
            XCTAssertEqual(try failure(_internal_unsaveAITextStyle(account: account, id: 13, accessHash: 71)), .generic)
            XCTAssertEqual(try cache(account).items, [created, other])
            XCTAssertTrue(try terminal(_internal_unsaveAITextStyle(account: account, id: 13, accessHash: 71)))
            XCTAssertEqual(try cache(account).items, [other])
            XCTAssertTrue(try terminal(_internal_installAIMessageStyle(account: account, style: custom("New"))))
            XCTAssertEqual(engine.payloads(save), [no, no, yes, yes, no].map { wireWords(0x1782cbb1) + reference + $0 })
            engine.enqueue(delete, [.error("OTHER"), .value(yes)])
            XCTAssertEqual(try failure(_internal_deleteAITextStyle(account: account, id: 13, accessHash: 71)), .generic)
            XCTAssertEqual(try cache(account).items, [updated, other])
            XCTAssertTrue(try terminal(_internal_deleteAITextStyle(account: account, id: 13, accessHash: 71)))
            XCTAssertEqual(try cache(account).items, [other])
            XCTAssertEqual(engine.payloads(delete), Array(repeating: wireWords(0xdd39316a) + reference, count: 2))
        }
    }

    @MainActor
    func testPreviewAndToneExampleMapBothSidesAndRecoverWithNil() throws {
        try withAccount { account, engine in
            let method = "aicompose.getToneExample"
            let example = wireWords(0xf1d628ec) + textTL("Hi") + textTL("Hey", [wireWords(0xbd610bc9, 0, 3)])
            let bold = MessageTextEntity(range: 0..<3, type: .Bold)
            let expected = TelegramAIComposeToneExample(from: .init(text: "Hi", entities: []), to: .init(text: "Hey", entities: [bold]))
            engine.enqueue(method, [.value(example), .value(example), .value(example), .error("UNKNOWN"), .error("UNKNOWN"), .error("UNKNOWN")])
            let preview = try XCTUnwrap(try first(_internal_requestAIMessageStylePreview(account: account, reference: .standard("brief"), index: 3)))
            XCTAssertEqual(preview.index, 3)
            XCTAssertEqual(preview.from, .plain(text: "Hi", entities: []))
            XCTAssertEqual(preview.to, .plain(text: "Hey", entities: [bold]))
            XCTAssertEqual(try first(_internal_getAIComposeToneExample(network: account.network, tone: .custom(id: 13, accessHash: 71), num: 4)), expected)
            XCTAssertEqual(try first(_internal_getAIComposeToneExample(network: account.network, slug: "abc", num: 5)), expected)
            XCTAssertNil(try first(_internal_requestAIMessageStylePreview(account: account, reference: .standard("brief"), index: 3)))
            XCTAssertNil(try first(_internal_getAIComposeToneExample(network: account.network, tone: .custom(id: 13, accessHash: 71), num: 4)))
            XCTAssertNil(try first(_internal_getAIComposeToneExample(network: account.network, slug: "abc", num: 5)))
            let requests = [
                wireWords(0xd1b4ab14, 0x1fe9a9bf) + stringTL("brief") + wireWords(3),
                wireWords(0xd1b4ab14, 0x0773c080) + wireLong(13) + wireLong(71) + wireWords(4),
                wireWords(0xd1b4ab14, 0x1fa01357) + stringTL("abc") + wireWords(5)
            ]
            XCTAssertEqual(engine.payloads(method), requests + requests)
        }
    }
}
