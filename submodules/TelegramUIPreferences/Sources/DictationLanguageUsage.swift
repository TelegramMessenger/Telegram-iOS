import Foundation
import SwiftSignalKit
import TelegramCore

/// The languages messages were sent in from this account, each weighted with its recent sends: dictation starts in
/// the most used one (`ChatInputDictationLanguageUsage` keeps the weights).
public struct DictationLanguageUsage: Equatable, Codable {
    public struct Entry: Equatable, Codable {
        /// A language code: "ru", "en".
        public var language: String
        public var weight: Double

        public init(language: String, weight: Double) {
            self.language = language
            self.weight = weight
        }
    }

    public var entries: [Entry]
    /// How many sends have been counted.
    public var count: Int32
    /// The locale the last dictation was found to be in, which the next one starts in.
    public var lastDictationLanguage: String?

    public static var `default`: DictationLanguageUsage {
        return DictationLanguageUsage(entries: [], count: 0)
    }

    public init(entries: [Entry], count: Int32, lastDictationLanguage: String? = nil) {
        self.entries = entries
        self.count = count
        self.lastDictationLanguage = lastDictationLanguage
    }
}

public func updateDictationLanguageUsage(engine: TelegramEngine, _ f: @escaping (DictationLanguageUsage) -> DictationLanguageUsage) -> Signal<Never, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.dictationLanguageUsage, { entry in
        let current = entry?.get(DictationLanguageUsage.self) ?? .default
        return SharedPreferencesEntry(f(current))
    })
}
