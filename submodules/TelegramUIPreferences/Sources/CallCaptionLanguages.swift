import Foundation
import SwiftSignalKit
import TelegramCore

/// Group calls' Live Captions: each speaker's language by who they are (a peer id), the last one tinylid was sure of in
/// their speech that a language pack writes. Their speech starts in it in the next session and call. The newest is
/// last, and at most `maximumEntries` are kept.
public struct CallCaptionLanguages: Equatable, Codable {
    public struct Entry: Equatable, Codable {
        public var peerId: Int64
        /// A language label: "ru", "en".
        public var language: String

        public init(peerId: Int64, language: String) {
            self.peerId = peerId
            self.language = language
        }
    }

    public static let maximumEntries = 500

    public var entries: [Entry]

    public static var `default`: CallCaptionLanguages {
        return CallCaptionLanguages(entries: [])
    }

    public init(entries: [Entry]) {
        self.entries = entries
    }

    public func language(of peerId: Int64) -> String? {
        return self.entries.last(where: { $0.peerId == peerId })?.language
    }

    /// `language` kept for `peerId` as the newest; past the cap the oldest go.
    public func remembering(_ language: String, of peerId: Int64) -> CallCaptionLanguages {
        var entries = self.entries.filter { $0.peerId != peerId }
        entries.append(Entry(peerId: peerId, language: language))
        if entries.count > CallCaptionLanguages.maximumEntries {
            entries.removeFirst(entries.count - CallCaptionLanguages.maximumEntries)
        }
        return CallCaptionLanguages(entries: entries)
    }
}

public func updateCallCaptionLanguages(engine: TelegramEngine, _ f: @escaping (CallCaptionLanguages) -> CallCaptionLanguages) -> Signal<Never, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.callCaptionLanguages, { entry in
        let current = entry?.get(CallCaptionLanguages.self) ?? .default
        return SharedPreferencesEntry(f(current))
    })
}
