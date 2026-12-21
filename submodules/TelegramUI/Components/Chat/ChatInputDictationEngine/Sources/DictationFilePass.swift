import Foundation

/// Transcribes a dictation's whole capture on `route` in one full-context pass (the guide, §7.1: at stop, when the last
/// verdict names another route). `completion` gets the text, or nil when it couldn't run or was cancelled; any queue.
/// Returns its cancel.
public typealias DictationFileTranscriber = (_ route: SpeechRoute, _ samples: [Float], _ completion: @escaping (DictationTranscript?) -> Void) -> () -> Void

/// tinyasr's whole-file mode over a dictation's capture.
public enum DictationFilePass {
    /// Blocks the caller (never the store's queue) until done. Nil when the pack doesn't load, tinyasr won't take the
    /// languages, or `isCancelled` turns true between pieces. `preferredCodes`: the pack's code for a label that has
    /// several (`TinyASRLanguageCodes`: "uz": "uz-Cyrl", from the person's keyboard). `encoder`: the store's host
    /// encoder for the pack if it has one (the GPU's), or tinyasr's own and why; the pass logs which to the store's log
    /// (the host encoder's line when the pass ends, cancelled too).
    public static func run(pack: TinyASRPack, languages: [String], samples: [Float], store: DictationModelStore, beam: UInt32, preferredCodes: [String: String] = [:], encoder: FilePassEncoder = .own(reason: "not asked"), isCancelled: () -> Bool) -> DictationTranscript? {
        final class Box: @unchecked Sendable {
            var models: TinyASRModels?
            var encoder: TinyASRHostEncoder?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        store.recognizerModels(pack) { models in
            box.models = models
            box.encoder = encoder == .host ? store.hostEncoder(for: pack) : nil
            semaphore.signal()
        }
        semaphore.wait()
        guard let models = box.models, let file = TinyASRFile(models: models, samples: samples, languages: languages, beam: beam, preferredCodes: preferredCodes, encoder: box.encoder) else {
            return nil
        }
        if box.encoder != nil {
            file.encoderPassEnd = { line in
                store.log?(line)
            }
        } else {
            switch encoder {
            case let .own(reason):
                store.log?(FilePassEncoder.ownLine(reason))
            case .host:
                store.log?(FilePassEncoder.ownLine("no host encoder for \(pack.name)"))
            }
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
