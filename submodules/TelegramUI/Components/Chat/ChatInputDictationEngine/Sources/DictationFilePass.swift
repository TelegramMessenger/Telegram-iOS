import Foundation

/// Transcribes a dictation's whole capture on `route` in one full-context pass (the guide, §7.1: at stop, when the last
/// verdict names another route). `completion` gets the text, or nil when it couldn't run or was cancelled; any queue.
/// Returns its cancel.
public typealias DictationFileTranscriber = (_ route: SpeechRoute, _ samples: [Float], _ completion: @escaping (DictationTranscript?) -> Void) -> () -> Void

/// tinyasr's whole-file mode over a dictation's capture.
public enum DictationFilePass {
    /// Blocks the caller (never the store's queue) until done. Nil when the pack doesn't load, tinyasr won't take the
    /// languages, or `isCancelled` turns true between pieces. `preferredCodes`: the pack's code for a label that has
    /// several (`TinyASRLanguageCodes`: "uz": "uz-Cyrl", from the person's keyboard).
    public static func run(pack: TinyASRPack, languages: [String], samples: [Float], store: DictationModelStore, beam: UInt32, preferredCodes: [String: String] = [:], isCancelled: () -> Bool) -> DictationTranscript? {
        final class Box: @unchecked Sendable {
            var value: TinyASRModels?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        store.recognizerModels(pack) { models in
            box.value = models
            semaphore.signal()
        }
        semaphore.wait()
        guard let models = box.value, let file = TinyASRFile(models: models, samples: samples, languages: languages, beam: beam, preferredCodes: preferredCodes) else {
            return nil
        }
        var words: [TinyASRWord] = []
        while let piece = file.next() {
            if isCancelled() {
                return nil
            }
            words += piece.filter { !$0.text.isEmpty }
        }
        if isCancelled() {
            return nil
        }
        // The words' times count from the first sample, as the live recognizers' do.
        let (text, segments) = TinyASRWord.append(words, to: "", segments: [])
        return DictationTranscript(finalized: text, volatile: "", segments: segments)
    }
}
