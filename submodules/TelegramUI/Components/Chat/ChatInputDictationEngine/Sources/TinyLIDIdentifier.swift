import Foundation

/// tinylid behind `DictationLanguageIdentifying`: predictions on a queue of their own, so model loads (on the store's
/// queue) are never stuck behind them.
public final class TinyLIDIdentifier: DictationLanguageIdentifying {
    private let store: DictationModelStore
    /// The languages tinylid may answer (`TinyLIDModel.restricted`, `tinylid_restrict`), for the person's own speech: with
    /// Auto-Detect, the keyboards' languages, the system language and the languages of the models on the device (the user,
    /// 2026-11-26; `SpeechRouting.identifiableLanguages(keyboardLanguages:systemLanguage:)`, less the close folds); with
    /// Auto-Detect off and several languages checked, those (the user,
    /// 2026-11-24: one language per tinyasr session, so a dictation in several languages needs tinylid to choose among
    /// them). Nil: every class, as tinylid answers (other people's speech: a message).
    private let restrictedTo: [String]?
    private let queue = DispatchQueue(label: "org.telegram.dictation.languageIdentification", qos: .userInitiated)

    public init(store: DictationModelStore, restrictedTo: [String]? = nil) {
        self.store = store
        self.restrictedTo = restrictedTo
    }

    public func identify(_ samples: [Float], exact: Bool, completion: @escaping ([String: Double]?) -> Void) {
        let restrictedTo = self.restrictedTo
        self.store.languageIdentifier { model in
            self.queue.async {
                completion(model.map { model in
                    let scores = model.predict(samples, exact: exact)
                    if let restrictedTo {
                        return model.restricted(scores, to: restrictedTo)
                    }
                    return scores
                })
            }
        }
    }
}
