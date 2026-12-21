import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext
import ChatInputDictationEngine

/// Live captions in group calls (spec docs/superpowers/specs/2026-12-07-group-call-captions-tinyasr-design.md): when a
/// call offers them, and the engine the call screen runs, on its own store of two packs with tinylid on the CPU, packs
/// downloading through the speech library on use.
public enum ChatInputDictationCallCaptions {
    /// Any value hides Live Captions and stops them, in a running call too, at the call screen's next update.
    public static let killswitchKey = "ios_killswitch_disable_call_captions"

    public static func isOffered(speechOffered: Bool, killswitchPresent: Bool, isBroadcastMode: Bool, isStream: Bool) -> Bool {
        return speechOffered && !killswitchPresent && !isBroadcastMode && !isStream
    }

    /// Main queue.
    public static func isOffered(context: AccountContext, isBroadcastMode: Bool, isStream: Bool) -> Bool {
        return ChatInputDictationCallCaptions.isOffered(speechOffered: ChatInputDictationModels.isOfferedOnDevice(context: context), killswitchPresent: context.getAppConfigValue(ChatInputDictationCallCaptions.killswitchKey) != nil, isBroadcastMode: isBroadcastMode, isStream: isStream)
    }

    /// The user's last dictation language, where their own speech starts.
    public static func lastDictationLanguage(context: AccountContext) -> Signal<String?, NoError> {
        return context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.dictationLanguageUsage))
        |> map { entry -> String? in
            return entry?.get(DictationLanguageUsage.self)?.lastDictationLanguage
        }
    }

    /// Each speaker's caption language from before, by who they are (`CallCaptionLanguages`).
    public static func callCaptionLanguages(context: AccountContext) -> Signal<CallCaptionLanguages, NoError> {
        return context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.callCaptionLanguages))
        |> map { entry -> CallCaptionLanguages in
            return entry?.get(CallCaptionLanguages.self) ?? .default
        }
    }

    /// Keeps `language` as `peerId`'s caption language for the next sessions and calls.
    public static func rememberCallCaptionLanguage(context: AccountContext, peerId: EnginePeer.Id, language: String) {
        let _ = updateCallCaptionLanguages(engine: context.engine, { languages in
            return languages.remembering(language, of: peerId.toInt64())
        }).startStandalone()
    }

    /// The downloads the engine asked for, each held until it completes.
    private final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var nextId = 0
        private var requests: [Int: SpeechModelRequest] = [:]
        private var completed = Set<Int>()

        func reserve() -> Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            self.nextId += 1
            return self.nextId
        }

        func hold(_ request: SpeechModelRequest, id: Int) {
            self.lock.lock()
            // A request that completed inside `ensure` is not held.
            if self.completed.remove(id) == nil {
                self.requests[id] = request
            }
            self.lock.unlock()
        }

        func complete(id: Int) {
            self.lock.lock()
            if self.requests.removeValue(forKey: id) == nil {
                self.completed.insert(id)
            }
            self.lock.unlock()
        }
    }

    /// An engine reading `drain` (the call's tap) and logging `tapStatistics` (its counts), its captions and status on
    /// the main queue. `startLanguages` are the user's (`ChatInputDictationLanguages.callCaptionStartLanguages`), where
    /// someone the captions know nothing of starts. `rememberedLanguage` and `languageFound` are each speaker's language
    /// from before and what tinylid found for them (`CallCaptionsEngine.Configuration`, on the engine's queue).
    public static func makeEngine(userLanguage: String?, startLanguages: [String], rememberedLanguage: ((UInt32) -> String?)?, languageFound: ((UInt32, String) -> Void)?, drain: @escaping () -> [UInt32: [Float]], tapStatistics: (() -> String?)?, captionsChanged: @escaping ([CallCaption]) -> Void, status: @escaping (CallCaptionsEngine.Status) -> Void) -> CallCaptionsEngine {
        let library = ChatInputDictationModels.library
        let store = DictationModelStore(locations: {
            return ChatInputDictationModels.locations(catalog: library.catalog, localURL: { library.localURL(for: $0) })
        }, maximumPacks: 2, log: { line in
            dictationLog("[Captions] \(line)")
        })
        store.refused = { url in
            library.fileDidNotLoad(at: url)
        }
        store.loaded = { url, codes in
            library.noteLanguages(codes, ofFileAt: url)
        }
        var configuration = CallCaptionsEngine.Configuration(routing: {
            // Someone else's speech: no candidates, never the keyboard's (as a message's).
            let catalog = library.catalog
            let records = DictationDeviceCapability.supportsTinyASR ? catalog.packs : []
            return MessageTranscriber.routing(packs: records.compactMap(\.pack), downloaded: Set(records.filter { library.localURL(for: $0) != nil }.compactMap(\.pack)), qualities: catalog.packQualities, fileLanguages: library.fileLanguages(of: records))
        })
        configuration.userLanguage = userLanguage
        configuration.startLanguages = startLanguages
        configuration.rememberedLanguage = rememberedLanguage
        configuration.languageFound = languageFound
        configuration.preferredCodes = ChatInputDictationModels.speechSettings.variants
        configuration.tapStatistics = tapStatistics
        let requests = Requests()
        return CallCaptionsEngine(configuration: configuration, store: store, identifier: TinyLIDIdentifier(store: store), drain: drain, prepare: { need, completion in
            let catalog = library.catalog
            let records: [SpeechModelRecord]
            switch need {
            case .languageIdentifier:
                guard let record = catalog.languageIdentifier else {
                    completion(false)
                    return
                }
                records = [record]
            case let .recognizer(pack):
                guard let record = catalog.packs.first(where: { $0.pack == pack }), let voiceActivity = catalog.voiceActivity else {
                    completion(false)
                    return
                }
                records = [record, voiceActivity]
            }
            // Downloads on use, on any network (the user, 2026-11-25 and 2026-12-07).
            let id = requests.reserve()
            let request = library.ensure(records, progress: { _ in
            }, completion: { success in
                requests.complete(id: id)
                completion(success)
            })
            requests.hold(request, id: id)
        }, captionsChanged: captionsChanged, status: status, log: { line in
            dictationLog("[Captions] \(line)")
        })
    }
}
