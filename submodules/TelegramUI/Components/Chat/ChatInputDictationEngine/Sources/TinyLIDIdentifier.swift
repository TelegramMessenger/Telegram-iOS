import Foundation

/// tinylid behind `DictationLanguageIdentifying`: predictions on a queue of their own, so model loads (on the store's
/// queue) are never stuck behind them.
public final class TinyLIDIdentifier: DictationLanguageIdentifying {
    private let store: DictationModelStore
    private let queue = DispatchQueue(label: "org.telegram.dictation.languageIdentification", qos: .userInitiated)

    public init(store: DictationModelStore) {
        self.store = store
    }

    public func identify(_ samples: [Float], exact: Bool, completion: @escaping ([String: Double]?) -> Void) {
        self.store.languageIdentifier { model in
            self.queue.async {
                completion(model.map { $0.predict(samples, exact: exact) })
            }
        }
    }
}
