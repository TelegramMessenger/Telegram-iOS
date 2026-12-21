import Foundation
import TinyLID

/// tinylid: which language mono 16 kHz speech is in, as a probability for each of the model's classes (the model's own
/// list: `dc720ee`'s 58 languages, ISO 639-1 codes, and `other` for any language outside them; v12 had 15; no silence
/// class). A loaded model is immutable: any thread, shared.
public final class TinyLIDModel {
    private let handle: OpaquePointer
    /// The model's classes, in its order.
    public let languages: [String]

    /// Nil when `data` is not a valid model file (the bytes are copied).
    public init?(data: Data) {
        let handle: OpaquePointer? = data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                return nil
            }
            return tinylid_load(base, raw.count)
        }
        guard let handle else {
            return nil
        }
        self.handle = handle
        var languages: [String] = []
        let count = tinylid_num_languages(handle)
        for i in 0 ..< count {
            if let name = tinylid_language(handle, i) {
                languages.append(String(cString: name))
            } else {
                languages.append("")
            }
        }
        self.languages = languages
    }

    deinit {
        tinylid_free(self.handle)
    }

    /// Probabilities by class for `samples` (16 kHz mono in -1...1; only the first 30 s are used). `exact`: padded to
    /// 30 s as in training, a fixed cost; otherwise only the real audio, faster for short clips. Empty when the audio is.
    public func predict(_ samples: [Float], exact: Bool) -> [String: Double] {
        return self.predict(samples, exact: exact, host: nil, accept: { _ in true }).scores
    }

    /// `predict`, with the classification offered to `host` first (`tinylid_predict_with`, the app's GPU): tinylid
    /// computes the log-mel as always and hands it over; the host's probabilities count only when `accept` (given them
    /// in the model's order) says yes. A host's refusal or a refused answer has tinylid classify the same log-mel on the
    /// CPU, so the scores are then exactly `predict`'s. `classifiedBy` says which ran, and why not the host.
    public func predict(_ samples: [Float], exact: Bool, host: TinyLIDHostClassifier?, accept: ([Float]) -> Bool) -> TinyLIDPrediction {
        guard !samples.isEmpty else {
            return TinyLIDPrediction(scores: [:], classifiedBy: "cpu")
        }
        var probabilities = [Float](repeating: 0.0, count: self.languages.count)
        let languages = self.languages
        let (status, classifiedBy): (Int32, String) = withoutActuallyEscaping(accept) { accept in
            samples.withUnsafeBufferPointer { audio in
                probabilities.withUnsafeMutableBufferPointer { output in
                    guard let host else {
                        return (tinylid_predict(self.handle, audio.baseAddress, audio.count, 16000, exact ? 1 : 0, output.baseAddress), "cpu")
                    }
                    let context = TinyLIDHostContext(host: host, accept: accept, languages: languages)
                    let pointer = Unmanaged.passRetained(context).toOpaque()
                    defer {
                        Unmanaged<TinyLIDHostContext>.fromOpaque(pointer).release()
                    }
                    let status = tinylid_predict_with(self.handle, audio.baseAddress, audio.count, 16000, exact ? 1 : 0, TinyLIDHostContext.callback, pointer, output.baseAddress)
                    return (status, context.outcome)
                }
            }
        }
        guard status == 0 else {
            return TinyLIDPrediction(scores: [:], classifiedBy: classifiedBy)
        }
        var result: [String: Double] = [:]
        for (index, language) in self.languages.enumerated() {
            result[language] = Double(probabilities[index])
        }
        return TinyLIDPrediction(scores: result, classifiedBy: classifiedBy)
    }

    /// `scores` (from `predict`) folded onto `languages` (`tinylid_restrict`, the guide's §6): a language outside them
    /// gives its probability to its most likely listed close language (Ukrainian with only "ru" listed counts as
    /// Russian; the groups are in the model file), else to `other`, so the result sums to 1 over `languages` and
    /// `other`. A code with subtags counts as its base ("uz-Cyrl" → "uz"). No languages: `scores` as they are. For the
    /// user's own speech only, never other people's.
    public func restricted(_ scores: [String: Double], to languages: [String]) -> [String: Double] {
        guard !scores.isEmpty else {
            return scores
        }
        let probabilities = self.languages.map { Float(scores[$0] ?? 0.0) }
        var output = [Float](repeating: 0.0, count: self.languages.count)
        let status = languages.joined(separator: ",").withCString { list in
            probabilities.withUnsafeBufferPointer { input in
                output.withUnsafeMutableBufferPointer { result in
                    tinylid_restrict(self.handle, input.baseAddress, list, result.baseAddress)
                }
            }
        }
        guard status == 0 else {
            return scores
        }
        var result: [String: Double] = [:]
        for (index, language) in self.languages.enumerated() {
            result[language] = Double(output[index])
        }
        return result
    }

    /// The one of `languages` that tinylid counts `language` as when only they are listed (`restricted`, the model
    /// file's close groups: Ukrainian with Russian listed): all of `language`'s probability lands on it. Nil when it
    /// goes to `other` (none of them is close), when `language` is listed itself, or when the model has no class for it.
    /// For `SpeechRouting.closeFolds` (the user, 2026-11-26).
    public func closeLanguage(of language: String, among languages: [String]) -> String? {
        guard !languages.contains(language), self.languages.contains(language) else {
            return nil
        }
        let folded = self.restricted([language: 1.0], to: languages)
        return languages.first(where: { (folded[$0] ?? 0.0) > 0.5 })
    }
}

/// A classifier on the host (the app's GPU, `ChatInputDictationGPU`) for tinylid's log-mel
/// (`TinyLIDModel.predict(_:exact:host:accept:)`). Called on the predicting thread, during the call.
public protocol TinyLIDHostClassifier: AnyObject {
    /// `mel`: frames x melBins floats (row-major), as tinylid computed them; `valid`: the encoder frames tinylid's
    /// pooling reads. Writes `count` probabilities (the model's order) and answers true, or answers false (`refusal` says
    /// why) for tinylid to classify on the CPU.
    func classify(mel: UnsafePointer<Float>, frames: Int, melBins: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>, count: Int) -> Bool
    /// Why the last call answered false.
    var refusal: String { get }
}

/// A verdict and what made it: "gpu" (the host, its answer accepted), "cpu (<why not the host>)", or "cpu" with none.
public struct TinyLIDPrediction {
    public var scores: [String: Double]
    public var classifiedBy: String

    public init(scores: [String: Double], classifiedBy: String) {
        self.scores = scores
        self.classifiedBy = classifiedBy
    }
}

/// One `tinylid_predict_with` call's host, acceptance and outcome, held across the C callback.
private final class TinyLIDHostContext {
    let host: TinyLIDHostClassifier
    let accept: ([Float]) -> Bool
    let languages: [String]
    var outcome = "cpu (the host wasn't asked)"

    init(host: TinyLIDHostClassifier, accept: @escaping ([Float]) -> Bool, languages: [String]) {
        self.host = host
        self.accept = accept
        self.languages = languages
    }

    static let callback: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<Float>?, Int, Int, Int, UnsafeMutablePointer<Float>?, Int) -> Int32 = { context, mel, frames, melBins, valid, probabilities, count in
        guard let context, let mel, let probabilities else {
            return 1
        }
        let call = Unmanaged<TinyLIDHostContext>.fromOpaque(context).takeUnretainedValue()
        guard call.host.classify(mel: mel, frames: frames, melBins: melBins, valid: valid, probabilities: probabilities, count: count) else {
            call.outcome = "cpu (\(call.host.refusal))"
            return 1
        }
        let answer = Array(UnsafeBufferPointer(start: probabilities, count: count))
        guard call.accept(answer) else {
            call.outcome = "cpu (not clear-cut: \(call.topTwo(answer)))"
            return 1
        }
        call.outcome = "gpu"
        return 0
    }

    private func topTwo(_ answer: [Float]) -> String {
        let ranked = answer.indices.sorted { answer[$0] > answer[$1] }.prefix(2)
        return ranked.map { index in
            let name = index < self.languages.count ? self.languages[index] : "#\(index)"
            return "\(name) \(String(format: "%.2f", answer[index]))"
        }.joined(separator: ", ")
    }
}
